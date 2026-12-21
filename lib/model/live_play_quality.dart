import 'dart:convert';

/// Server-reported codec/container evidence for one playback line.
///
/// [codec] is the platform's own value (`avc`/`hevc` from Bilibili
/// `codec_name`, the `h264`/`hevc` descriptor key from Kuaishou, ...).
/// [format] is the platform's container name (`flv`/`ts`/`fmp4` from
/// Bilibili `format_name`) when the platform reports one; empty means the
/// container is derived from the URL suffix instead. Empty [codec] means
/// the platform gave no codec evidence for the line.
class LiveLineCodecInfo {
  const LiveLineCodecInfo({this.codec = '', this.format = ''});

  final String codec;
  final String format;

  bool get isEmpty => codec.trim().isEmpty && format.trim().isEmpty;

  @override
  bool operator ==(Object other) => other is LiveLineCodecInfo && other.codec == codec && other.format == format;

  @override
  int get hashCode => Object.hash(codec, format);

  @override
  String toString() => 'LiveLineCodecInfo(codec: $codec, format: $format)';
}

class LivePlayQuality {
  /// 清晰度
  final String quality;

  /// 清晰度信息
  final dynamic data;

  /// Stable platform identifier used to confirm that a requested quality was
  /// actually applied. Keeping this separate from [data] avoids comparing
  /// mutable URL lists or adapter-specific maps when a stream is switched.
  final Object? id;

  final int sort;

  /// Presentation evidence for the active stream, separate from the option's
  /// requested name/id. Missing acknowledgements must not rename request data.
  final bool isPlaybackUnconfirmed;

  /// Quality-level server codec evidence (e.g. Kuaishou's chosen descriptor
  /// key). Empty when the platform reports codec per line instead — see
  /// [lineCodecs] — or not at all (Huya/Douyu request AVC explicitly and
  /// stay unmarked).
  final String codec;

  /// Quality-level server container/format name, empty when unknown.
  final String format;

  /// Per-line server codec evidence keyed by exact line URL, for platforms
  /// whose lines of one quality mix codecs/containers (Douyin HLS+FLV,
  /// Bilibili AVC/HEVC renditions). Keys are exact signed URLs, never CDN
  /// positions.
  final Map<String, LiveLineCodecInfo> lineCodecs;

  LivePlayQuality({
    required this.quality,
    this.data,
    this.id,
    this.sort = 0,
    this.isPlaybackUnconfirmed = false,
    this.codec = '',
    this.format = '',
    this.lineCodecs = const {},
  });

  LivePlayQuality withPlaybackUnconfirmed(bool value) => value == isPlaybackUnconfirmed
      ? this
      : LivePlayQuality(
          quality: quality,
          data: data,
          id: id,
          sort: sort,
          isPlaybackUnconfirmed: value,
          codec: codec,
          format: format,
          lineCodecs: lineCodecs,
        );

  /// Attaches freshly resolved per-line codec evidence (Bilibili resolves
  /// lines after the quality list exists, so the evidence lands here).
  LivePlayQuality withLineCodecs(Map<String, LiveLineCodecInfo> value) => value.isEmpty
      ? this
      : LivePlayQuality(
          quality: quality,
          data: data,
          id: id,
          sort: sort,
          isPlaybackUnconfirmed: isPlaybackUnconfirmed,
          codec: codec,
          format: format,
          lineCodecs: Map<String, LiveLineCodecInfo>.unmodifiable(value),
        );

  LivePlayQuality renamed(String label) => LivePlayQuality(
    quality: label,
    data: data,
    id: id,
    sort: sort,
    isPlaybackUnconfirmed: isPlaybackUnconfirmed,
    codec: codec,
    format: format,
    lineCodecs: lineCodecs,
  );

  /// Codec evidence for the line about to open: the exact-URL entry wins,
  /// then quality-level evidence, then null (no server evidence).
  LiveLineCodecInfo? codecInfoForUrl(String? url) {
    final line = url == null ? null : lineCodecs[url];
    if (line != null && !line.isEmpty) return line;
    if (codec.trim().isNotEmpty || format.trim().isNotEmpty) {
      return LiveLineCodecInfo(codec: codec, format: format);
    }
    return line;
  }

  /// Never derive identity from [data]: URL lists and request maps are mutable
  /// implementation details and their string form is not a platform contract.
  /// Older adapters without an explicit id fall back to the visible label.
  Object get selectionId => id ?? quality;

  @override
  String toString() {
    return json.encode({"quality": quality, "id": id?.toString(), "data": data?.toString()});
  }
}
