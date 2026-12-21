mixin DouyinRequestParams {
  // Fallback browser identity only: every Douyin request must present one
  // consistent UA/browser_name/browser_version triple. The official web
  // client derives browser_name from navigator.appCodeName ("Mozilla") and
  // browser_version from navigator.appVersion (the UA without "Mozilla/").
  // A truncated UA (missing "(KHTML, like Gecko)") makes im/fetch answer
  // empty JSON forever (verified 2026-12-21 on Easy-live).
  static const String browserVersion =
      "5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36";
  static const String kDefaultUserAgent = "Mozilla/$browserVersion";
  static const String browserName = "Mozilla";
  static const aidValue = "6383";
  static const versionCodeValue = "180800";
  static const sdkVersion = "1.0.15";
  // room/web/enter version_code in the official bundle (2026-12-21);
  // fallback constant, re-check against the bundle when it changes.
  static const enterVersionCodeValue = "251700";
}
