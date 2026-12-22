import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:rxdart/rxdart.dart';

import 'package:pure_live/common/index.dart';
import 'package:pure_live/player/interface/unified_player_interface.dart';
import 'package:pure_live/player/models/player_engine.dart';

import '../core/player_error_classifier.dart';
import '../models/player_error_type.dart';
import '../models/player_exception.dart';
import '../models/player_state.dart';

/// Native Media3/ExoPlayer engine.
///
/// Video is rendered by an Android PlatformView whose PlayerView owns a real
/// SurfaceView; frames never pass through a Flutter Texture. That removes
/// the legacy SurfaceTexture abandonment behind the fvp black-screen bug:
/// after occlusion or backgrounding Android recreates the surface and
/// ExoPlayer re-attaches to it on its own.
class Media3Adapter
    implements
        UnifiedPlayer,
        VideoFitAwarePlayer,
        SourceTransitionAwarePlayer,
        AudioOutputSuppressionAwarePlayer,
        VideoFrameProgressAwarePlayer,
        VideoOutputRestorablePlayer {
  static const MethodChannel _channel = MethodChannel(
    'pure_live/native_media3',
  );
  static const EventChannel _eventChannel = EventChannel(
    'pure_live/native_media3_events',
  );
  static const String _viewType = 'pure_live/native_media3';

  int? _playerId;
  bool _initialized = false;
  bool _disposed = false;
  bool _isAudioOnly = false;
  bool _acceptSourceEvents = false;
  bool _audioOutputSuppressed = false;
  BoxFit _videoFit = BoxFit.contain;
  StreamSubscription<dynamic>? _eventSubscription;

  final _stateSubject = BehaviorSubject<PlayerState>.seeded(PlayerState.idle);
  final _playingSubject = BehaviorSubject<bool>.seeded(false);
  final _loadingSubject = BehaviorSubject<bool>.seeded(false);
  final _errorSubject = PublishSubject<PlayerException>();
  final _completeSubject = BehaviorSubject<bool>.seeded(false);
  final _widthSubject = BehaviorSubject<int?>.seeded(null);
  final _heightSubject = BehaviorSubject<int?>.seeded(null);
  final _frameSubject = PublishSubject<int>();

  // AspectRatioFrameLayout resize modes.
  static int _resizeMode(BoxFit fit) => switch (fit) {
    BoxFit.cover => 4, // RESIZE_MODE_ZOOM
    BoxFit.fill => 3, // RESIZE_MODE_FILL
    _ => 0, // RESIZE_MODE_FIT
  };

  @override
  PlayerEngine get engine => PlayerEngine.media3;

  @override
  Future<void> init({bool audioOnly = false}) async {
    if (_initialized) return;
    _isAudioOnly = audioOnly;
    _playerId = await _channel.invokeMethod<int>('create');
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      _onNativeEvent,
    );
    _initialized = true;
    _stateSubject.add(PlayerState.initialized);
  }

  void _onNativeEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    if (raw['id'] != _playerId) return;
    switch (raw['type']) {
      case 'state':
        if (!_acceptSourceEvents) return;
        // Transition-only logcat evidence for buffering behaviour (stall
        // frequency/duration) without the persistent-log setting.
        debugPrint(
          '[media3-buffer] state=${raw['state']} '
          'playing=${_playingSubject.value}',
        );
        switch (raw['state']) {
          case 'buffering':
            _loadingSubject.add(true);
            _stateSubject.add(PlayerState.buffering);
          case 'ready':
            _loadingSubject.add(false);
            _stateSubject.add(
              _playingSubject.value ? PlayerState.playing : PlayerState.ready,
            );
          case 'ended':
            _completeSubject.add(true);
            _stateSubject.add(PlayerState.completed);
        }
      case 'playing':
        if (!_acceptSourceEvents) return;
        final playing = raw['playing'] == true;
        if (playing != _playingSubject.value) {
          debugPrint(
            '[media3-buffer] playing=$playing '
            'state=${_stateSubject.value.name}',
          );
        }
        _playingSubject.add(playing);
        if (playing) {
          _loadingSubject.add(false);
          _stateSubject.add(PlayerState.playing);
        } else if (_stateSubject.value == PlayerState.playing) {
          _stateSubject.add(PlayerState.paused);
        }
      case 'loading':
        if (!_acceptSourceEvents) return;
        _loadingSubject.add(raw['loading'] == true);
      case 'size':
        if (!_acceptSourceEvents) return;
        final width = (raw['width'] as num?)?.toInt();
        final height = (raw['height'] as num?)?.toInt();
        if (width != null && width > 0) _widthSubject.add(width);
        if (height != null && height > 0) _heightSubject.add(height);
      case 'frame':
        final count = (raw['count'] as num?)?.toInt();
        if (count != null) _frameSubject.add(count);
      case 'error':
        if (!_acceptSourceEvents) return;
        _playingSubject.add(false);
        _loadingSubject.add(false);
        _stateSubject.add(PlayerState.error);
        final message = raw['message']?.toString() ?? 'Media3 playback error';
        final classification = PlayerErrorClassifier.classify(message);
        _safeAddError(
          PlayerException(
            message: message,
            type: classification.type,
            code: raw['code']?.toString(),
          ),
        );
    }
  }

  void _safeAddError(PlayerException exception) {
    if (_disposed || _errorSubject.isClosed) return;
    _errorSubject.add(exception);
  }

  @override
  void beginSourceTransition() {
    if (_disposed) return;
    _acceptSourceEvents = false;
    _playingSubject.add(false);
    _loadingSubject.add(true);
    _completeSubject.add(false);
    _widthSubject.add(null);
    _heightSubject.add(null);
  }

  @override
  Future<void> setDataSource(
    String url,
    List<String> playUrls,
    Map<String, String> headers, {
    LiveRoom? room,
    bool audioOnly = false,
  }) async {
    if (_playerId == null) await init(audioOnly: audioOnly);
    _isAudioOnly = audioOnly;
    _acceptSourceEvents = true;
    _loadingSubject.add(true);
    _stateSubject.add(PlayerState.preparing);
    try {
      await _channel.invokeMethod<void>('setDataSource', {
        'id': _playerId,
        'url': url,
        'headers': headers,
        'audioOnly': audioOnly,
      });
      await setVolume(_audioOutputSuppressed ? 0.0 : 1.0);
    } catch (e, s) {
      _acceptSourceEvents = false;
      final exception = PlayerException(
        message: 'Media3 setDataSource failed',
        type: PlayerErrorType.source,
        error: e,
        stackTrace: s,
      );
      _safeAddError(exception);
      throw exception;
    }
  }

  @override
  Widget getVideoWidget({BoxFit? fit}) {
    if (_isAudioOnly || _playerId == null || !Platform.isAndroid) {
      return const SizedBox.shrink();
    }
    if (fit != null) _videoFit = fit;
    // Hybrid composition: the PlayerView/SurfaceView lives in the real
    // Android view hierarchy, so surface destroy/recreate on
    // backgrounding follows the normal Android lifecycle instead of a
    // virtual-display texture that can go stale (frozen picture, live
    // audio after a long background stay).
    return PlatformViewLink(
      viewType: _viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const {},
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
      onCreatePlatformView: (params) {
        return PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: _viewType,
            layoutDirection: TextDirection.ltr,
            creationParams: {
              'playerId': _playerId,
              'fit': _resizeMode(_videoFit),
            },
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () => params.onFocusChanged(true),
          )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..create();
      },
    );
  }

  @override
  Future<void> restoreVideoOutput() async {
    if (_disposed || _playerId == null || _isAudioOnly) return;
    _loadingSubject.add(true);
    try {
      await _invoke('restoreVideoOutput');
    } catch (e) {
      _safeAddError(
        PlayerException(
          message: 'Media3 restoreVideoOutput failed: $e',
          type: PlayerErrorType.lifecycle,
        ),
      );
    }
  }

  @override
  void setVideoFit(BoxFit fit) {
    if (_videoFit == fit) return;
    _videoFit = fit;
    if (_playerId != null) {
      unawaited(
        _channel.invokeMethod<void>('setFit', {
          'id': _playerId,
          'fit': _resizeMode(fit),
        }),
      );
    }
  }

  @override
  void setAudioOutputSuppressed(bool suppressed) =>
      _audioOutputSuppressed = suppressed;

  Future<void> _invoke(String method, [Map<String, dynamic>? extra]) async {
    if (_playerId == null || _disposed) return;
    await _channel.invokeMethod<void>(method, {'id': _playerId, ...?extra});
  }

  @override
  Future<void> play() => _invoke('play');

  @override
  Future<void> pause() => _invoke('pause');

  @override
  Future<void> stop() async {
    await _invoke('stop');
    _playingSubject.add(false);
    _stateSubject.add(PlayerState.stopped);
  }

  @override
  Future<void> softStop() async {
    await _invoke('softStop');
    _playingSubject.add(false);
  }

  @override
  Future<void> setAudioOnly(bool audioOnly) async {
    if (_disposed) return;
    _isAudioOnly = audioOnly;
    await _invoke('setAudioOnly', {'audioOnly': audioOnly});
  }

  @override
  Future<void> hardDispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    await _eventSubscription?.cancel();
    if (_playerId != null) {
      try {
        await _channel.invokeMethod<void>('dispose', {'id': _playerId});
      } catch (_) {}
      _playerId = null;
    }
    await _stateSubject.close();
    await _playingSubject.close();
    await _loadingSubject.close();
    await _errorSubject.close();
    await _completeSubject.close();
    await _widthSubject.close();
    await _heightSubject.close();
    await _frameSubject.close();
  }

  @override
  Future<void> setVolume(double volume) =>
      _invoke('setVolume', {'volume': volume});

  @override
  bool get isInitialized => _initialized;

  @override
  bool get isPlayingNow => _playingSubject.value;

  @override
  bool get isReusable => true;

  @override
  bool get supportsVideoFrameProgress => true;

  @override
  Stream<int> get onVideoFrameProgress => _frameSubject.stream;

  @override
  Stream<PlayerState> get onStateChanged => _stateSubject.stream;

  @override
  Stream<bool> get onPlaying => _playingSubject.stream;

  @override
  Stream<PlayerException> get onError => _errorSubject.stream;

  @override
  Stream<bool> get onLoading => _loadingSubject.stream;

  @override
  Stream<bool> get onComplete => _completeSubject.stream;

  @override
  Stream<int?> get width => _widthSubject.stream;

  @override
  Stream<int?> get height => _heightSubject.stream;
}
