import 'package:pure_live/model/live_play_quality.dart';

import '../models/player_engine.dart';

/// Container of a playback line, from server evidence only: the platform's
/// format name when it reports one, otherwise the URL path suffix. The URL
/// never guesses the codec — only the container.
enum LiveStreamContainer { flv, hls, other, unknown }

/// Outcome of the automatic engine decision for one line.
class EngineCodecDecision {
  const EngineCodecDecision({
    required this.engine,
    required this.forced,
    required this.codec,
    required this.container,
    required this.reason,
  });

  /// Engine this line must open on.
  final PlayerEngine engine;

  /// True only for the FLV+HEVC override; the user's stored kernel is never
  /// rewritten, so the next ordinary line/room returns to it.
  final bool forced;

  /// Normalized server codec (`hevc`/`avc`/raw lower-case value, '' if none).
  final String codec;
  final LiveStreamContainer container;

  /// Short machine-readable path for the decision log line.
  final String reason;

  String get logLine =>
      '[codec-engine] codec=${codec.isEmpty ? 'unknown' : codec} container=${container.name} '
      'forced=$forced engine=${engine.name} reason=$reason';
}

/// Normalizes platform codec spellings: `hevc`/`h265`/`hev1`/`hvc1` are
/// HEVC; `avc`/`h264`/`avc1` are AVC. Anything else is kept lower-cased so
/// the log shows exactly what the server said.
String normalizeLiveCodec(String? raw) {
  final value = (raw ?? '').trim().toLowerCase();
  return switch (value) {
    // Douyin's qualities descriptor reports `v_codec` as bare `264`/`265`.
    'hevc' || 'h265' || 'hev1' || 'hvc1' || '265' => 'hevc',
    'avc' || 'h264' || 'avc1' || '264' => 'avc',
    _ => value,
  };
}

/// Container from the server format name first (`flv`/`ts`/`fmp4` from
/// Bilibili `format_name`; `ts`/`fmp4` ride HLS), then the URL path suffix
/// (`.flv` / `.m3u8`). Query strings never participate.
LiveStreamContainer liveStreamContainer({String? serverFormat, String? url}) {
  final format = (serverFormat ?? '').trim().toLowerCase();
  if (format == 'flv') return LiveStreamContainer.flv;
  if (format == 'hls' || format == 'ts' || format == 'fmp4' || format == 'm3u8') {
    return LiveStreamContainer.hls;
  }
  if (format.isNotEmpty) return LiveStreamContainer.other;
  final path = (Uri.tryParse(url ?? '')?.path ?? '').toLowerCase();
  if (path.endsWith('.flv')) return LiveStreamContainer.flv;
  if (path.endsWith('.m3u8')) return LiveStreamContainer.hls;
  return LiveStreamContainer.unknown;
}

/// Automatic kernel decision (user decision 2026-12-21, every version):
///
/// Media3's FLV extractor cannot parse HEVC-in-FLV (black screen), while
/// HLS+HEVC hardware-decodes fine and libmpv (media_kit) decodes
/// FLV+HEVC. So FLV+HEVC forces media_kit for that line only; every other
/// combination — HLS+HEVC, FLV+AVC, missing codec evidence — opens on the
/// user's selected kernel and keeps the existing error fallback.
EngineCodecDecision decideEngineForLine({
  required PlayerEngine userEngine,
  required String? url,
  LiveLineCodecInfo? info,
}) {
  final codec = normalizeLiveCodec(info?.codec);
  final container = liveStreamContainer(serverFormat: info?.format, url: url);
  if (container == LiveStreamContainer.flv && codec == 'hevc') {
    return EngineCodecDecision(
      engine: PlayerEngine.mediaKit,
      forced: true,
      codec: codec,
      container: container,
      reason: 'flv-hevc-media3-unsupported',
    );
  }
  final reason = codec.isEmpty
      ? 'codec-unknown-user-engine'
      : container == LiveStreamContainer.hls && codec == 'hevc'
      ? 'hls-hevc-user-engine'
      : container == LiveStreamContainer.flv && codec == 'avc'
      ? 'flv-avc-user-engine'
      : 'user-engine';
  return EngineCodecDecision(engine: userEngine, forced: false, codec: codec, container: container, reason: reason);
}
