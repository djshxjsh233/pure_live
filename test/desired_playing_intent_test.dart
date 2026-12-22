import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/get/get.dart';
import 'package:pure_live/modules/live_play/controllers/player_state.dart';
import 'package:pure_live/modules/live_play/widgets/video_player/video_controller.dart';
import 'package:pure_live/modules/live_play/widgets/video_player/video_controller_panel.dart';
import 'package:pure_live/player/core/engine_fallback_manager.dart';
import 'package:pure_live/player/core/line_fallback_manager.dart';
import 'package:pure_live/player/core/player_manager.dart';
import 'package:pure_live/player/global_player_service.dart';
import 'package:pure_live/player/interface/unified_player_interface.dart';
import 'package:pure_live/player/models/player_engine.dart';
import 'package:pure_live/player/models/player_exception.dart';
import 'package:pure_live/player/models/player_state.dart';

/// Buffering is not a user pause. Native players report isPlaying=false
/// while stalled; every user-facing surface (icon, toggle, notification,
/// danmaku gate) must follow playback intent instead, or the icon flips
/// to ▶ mid-stall and toggle re-issues play instead of pausing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    Get.testMode = true;
    Get.put(GlobalPlayerState());
  });
  tearDown(Get.reset);

  PlayerManager managerFor(_FakePlayer fake) {
    return PlayerManager(
      playerCreator: (_) => fake,
      fallbackManager: EngineFallbackManager(
        defaultEngine: PlayerEngine.media3,
        supportedEngines: const [PlayerEngine.media3],
      ),
      lineManager: LineFallbackManager(),
      // Keep recovery watchdogs out of this intent test.
      unexpectedPauseGrace: const Duration(minutes: 5),
      unexpectedPauseFailureGrace: const Duration(minutes: 5),
      bufferingStallTimeout: const Duration(minutes: 5),
      videoFrameStallTimeout: const Duration(minutes: 5),
      useHardStopOnExit: () => false,
      audioModeServiceSync: (_, _) async {},
      audioSessionStart: (_) async {},
    )..configureDefaultEngine(PlayerEngine.media3);
  }

  test('buffering (native playing=false, intent=true) keeps desiredPlaying and toggle pauses', () async {
    final fake = _FakePlayer();
    final manager = managerFor(fake);
    addTearDown(manager.dispose);
    final desiredEvents = <bool>[];
    final sub = manager.onDesiredPlaying.listen(desiredEvents.add);
    addTearDown(sub.cancel);

    await manager.play(
      'https://cdn.example/live/master.m3u8',
      const [],
      const {},
      room: LiveRoom(roomId: 'intent', platform: 'douyin'),
    );
    expect(manager.isPlayingNow, isTrue);
    expect(manager.desiredPlaying, isTrue);
    desiredEvents.clear();

    // Network dip: native stalls and reports playing=false + buffering.
    fake.emitPlaying(false);
    fake.emitLoading(true);
    await pumpEventQueue();

    expect(manager.isPlayingNow, isFalse, reason: 'native truth stays available for watchdogs');
    expect(manager.desiredPlaying, isTrue, reason: 'buffering must not read as a user pause');
    expect(desiredEvents, isNot(contains(false)), reason: 'icon/notification stream never flips during a stall');

    // Toggle during the stall pauses (it must not re-issue play).
    final pausesBefore = fake.pauseCalls;
    final playsBefore = fake.playCalls;
    await manager.togglePlayPause();
    expect(fake.pauseCalls, pausesBefore + 1);
    expect(fake.playCalls, playsBefore);
    expect(manager.desiredPlaying, isFalse);

    // Toggle again resumes.
    await manager.togglePlayPause();
    expect(manager.desiredPlaying, isTrue);
  });

  testWidgets('play/pause icon stays on pause while buffering', (tester) async {
    final fake = _FakePlayer();
    final manager = managerFor(fake);
    addTearDown(manager.dispose);
    GlobalPlayerService.instance.playerManager = manager;

    await tester.runAsync(
      () => manager.play(
        'https://cdn.example/live/master.m3u8',
        const [],
        const {},
        room: LiveRoom(roomId: 'intent-icon', platform: 'douyin'),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlayPauseButton(controller: _FakeVideoController())),
      ),
    );
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

    fake.emitPlaying(false);
    fake.emitLoading(true);
    await tester.pump();
    expect(manager.isPlayingNow, isFalse);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget, reason: 'stall must not flip the icon to play');
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);

    await tester.runAsync(manager.pause);
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });
}

class _FakeVideoController extends Fake implements VideoController {}

class _FakePlayer implements UnifiedPlayer {
  final StreamController<PlayerState> _state = StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(sync: true);
  final StreamController<bool> _loading = StreamController<bool>.broadcast(sync: true);
  final StreamController<bool> _complete = StreamController<bool>.broadcast(sync: true);
  final StreamController<PlayerException> _error = StreamController<PlayerException>.broadcast(sync: true);
  final StreamController<int?> _width = StreamController<int?>.broadcast(sync: true);
  final StreamController<int?> _height = StreamController<int?>.broadcast(sync: true);
  bool _isPlaying = false;
  int playCalls = 0;
  int pauseCalls = 0;

  void emitPlaying(bool playing) {
    _isPlaying = playing;
    _playing.add(playing);
  }

  void emitLoading(bool loading) => _loading.add(loading);

  @override
  PlayerEngine get engine => PlayerEngine.media3;
  @override
  bool get isInitialized => true;
  @override
  bool get isPlayingNow => _isPlaying;
  @override
  bool get isReusable => true;
  @override
  Stream<PlayerState> get onStateChanged => _state.stream;
  @override
  Stream<bool> get onPlaying => _playing.stream;
  @override
  Stream<PlayerException> get onError => _error.stream;
  @override
  Stream<bool> get onLoading => _loading.stream;
  @override
  Stream<bool> get onComplete => _complete.stream;
  @override
  Stream<int?> get width => _width.stream;
  @override
  Stream<int?> get height => _height.stream;

  @override
  Future<void> init({bool audioOnly = false}) async {}
  @override
  Future<void> setDataSource(
    String url,
    List<String> playUrls,
    Map<String, String> headers, {
    LiveRoom? room,
    bool audioOnly = false,
  }) async {
    emitPlaying(true);
  }

  @override
  Future<void> play() async {
    playCalls++;
    emitPlaying(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    emitPlaying(false);
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> softStop() async {}
  @override
  Future<void> setAudioOnly(bool audioOnly) async {}
  @override
  Future<void> hardDispose() async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Widget getVideoWidget({BoxFit? fit}) => const SizedBox.shrink();
}
