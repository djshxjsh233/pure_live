import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/player/core/engine_fallback_manager.dart';
import 'package:pure_live/player/models/player_engine.dart';
import 'package:pure_live/player/models/player_error_type.dart';
import 'package:pure_live/player/models/player_exception.dart';

void main() {
  test('the first confirmed terminal decoder failure selects another engine', () async {
    final manager = EngineFallbackManager(
      defaultEngine: PlayerEngine.mediaKit,
      supportedEngines: const <PlayerEngine>[PlayerEngine.mediaKit, PlayerEngine.media3],
    );

    final next = await manager.fallback(
      PlayerEngine.mediaKit,
      PlayerException(message: 'decoder initialization failed', type: PlayerErrorType.codec),
    );

    expect(next, PlayerEngine.media3);
  });

  test('an explicit retry budget can retain the same engine before fallback', () async {
    final manager = EngineFallbackManager(
      defaultEngine: PlayerEngine.mediaKit,
      maxRetryCount: 2,
      supportedEngines: const <PlayerEngine>[PlayerEngine.mediaKit, PlayerEngine.media3],
    );
    final error = PlayerException(message: 'source failed', type: PlayerErrorType.source);

    expect(await manager.fallback(PlayerEngine.mediaKit, error), PlayerEngine.mediaKit);
    expect(await manager.fallback(PlayerEngine.mediaKit, error), PlayerEngine.media3);
  });

  test('fallback priority starts from the configured user engine', () async {
    final manager = EngineFallbackManager(
      defaultEngine: PlayerEngine.media3,
      supportedEngines: const <PlayerEngine>[PlayerEngine.mediaKit, PlayerEngine.media3],
    );
    final error = PlayerException(message: 'decoder failed', type: PlayerErrorType.codec);

    expect(await manager.fallback(PlayerEngine.media3, error), PlayerEngine.mediaKit);
  });
}
