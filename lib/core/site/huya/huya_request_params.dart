mixin HuyaRequestParams {
  static const String baseUrl = "https://www.huya.com";

  /// Browser-shaped UA for the web endpoints (list/detail/search/anonymous
  /// login and the danmaku handshake). The CDN itself does not check the UA
  /// (verified live with no UA at all); this only keeps the request form
  /// browser-like. It is a fallback constant, not a server-issued value.
  static const String kUserAgent =
      "Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.91 Mobile Safari/537.36 Edg/117.0.0.0";

  /// Desktop-client identity used by the native WUP token path and the
  /// message-board WUP call. Single source: [nativeTarsUserAgent] is derived
  /// from it so the two can never drift to different client versions again
  /// (they previously disagreed: 7090000 here vs 7060000 in the token req).
  static const String hysdkUa = "HYSDK(Windows,30000002)_APP(pc_exe&7090000&official)_SDK(trans&2.35.0.5996)";

  /// `pc_exe&<version>&official` segment of [hysdkUa], as sent in the TARS
  /// `sHuYaUA` field of the native playback token request.
  static String get nativeTarsUserAgent =>
      RegExp(r'pc_exe&[^)]+').firstMatch(hysdkUa)?.group(0) ?? 'pc_exe&7090000&official';

  static Map<String, String> get requestHeaders {
    return {'Origin': baseUrl, 'Referer': baseUrl, 'User-Agent': hysdkUa};
  }
}
