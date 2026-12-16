import 'package:pure_live/common/index.dart';
import 'package:pure_live/common/services/settings/cookie_value.dart';

/// Cookies harvested from the login WebView, keyed by the host they were read
/// from (for example `www.douyu.com` or `passport.douyu.com`).
///
/// Keeping the sources apart matters: Douyu's passport fields must never be
/// merged into the page cookie (its edge answers that combination with a bare
/// 403), while the other sites want every domain's fields in one header.
typedef SiteCookieHarvest = Map<String, String>;

/// Parses a `Cookie` header value into ordered name/value fields.
///
/// Empty values are dropped: a field the site emptied is a revoked session,
/// and keeping it would resurrect a dead login. Later duplicates win, which is
/// what lets the main-site harvest override a stale passport value.
Map<String, String> parseCookieHeaderFields(String header) {
  final fields = <String, String>{};
  for (final part in normalizeAccountCookie(header).split(';')) {
    final separator = part.indexOf('=');
    if (separator <= 0) continue;
    final name = part.substring(0, separator).trim();
    final value = part.substring(separator + 1).trim();
    if (name.isEmpty || value.isEmpty) continue;
    fields[name] = value;
  }
  return fields;
}

/// Merges cookie headers in order; fields from later headers win.
String mergeCookieHeaders(Iterable<String> headers) {
  final fields = <String, String>{};
  for (final header in headers) {
    fields.addAll(parseCookieHeaderFields(header));
  }
  return fields.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
}

/// One site's official web-login recipe.
///
/// The login itself always happens on the site's own page inside the WebView;
/// this config only says where to open, which domains to read the viewer's own
/// cookies back from, and which fields prove the login actually completed.
class SiteWebLoginConfig {
  const SiteWebLoginConfig({
    required this.siteId,
    required this.siteNameKey,
    required this.loginUrl,
    required this.cookieUrls,
    required this.hasSession,
    required this.manualCookieRoute,
    required this.storedCookie,
    required this.saveHarvest,
  });

  final String siteId;

  /// Translation key of the site's display name, e.g. `site_douyin`.
  final String siteNameKey;

  /// Official page that carries the site's own login entry.
  final String loginUrl;

  /// URLs whose cookies are harvested, in merge order (main site last so its
  /// fields win over passport/login subdomains).
  final List<String> cookieUrls;

  /// Whether the harvested fields contain a real logged-in session.
  final bool Function(Map<String, String> fields) hasSession;

  /// Existing manual-paste page, kept as the fallback entry.
  final String manualCookieRoute;

  /// The cookie currently stored for this site (empty when signed out).
  final String Function() storedCookie;

  /// Persists a successful harvest into the site's cookie settings.
  final void Function(SiteCookieHarvest harvest) saveHarvest;

  String get mergedCookieHostOrder => cookieUrls.map((url) => Uri.parse(url).host).join(',');

  /// All harvested fields merged in [cookieUrls] order.
  Map<String, String> mergedFields(SiteCookieHarvest harvest) {
    final fields = <String, String>{};
    for (final url in cookieUrls) {
      fields.addAll(parseCookieHeaderFields(harvest[Uri.parse(url).host] ?? ''));
    }
    return fields;
  }

  bool harvestHasSession(SiteCookieHarvest harvest) => hasSession(mergedFields(harvest));
}

bool _anyField(Map<String, String> fields, List<String> names) => names.any((name) => (fields[name] ?? '').isNotEmpty);

/// Douyin web login issues `sessionid`/`sid_tt` (+ `sid_guard`, `uid_tt`);
/// anonymous visitors only get `ttwid`, which must not count as a login —
/// search answers that identity with "please log in" (status 2483).
final SiteWebLoginConfig douyinWebLoginConfig = SiteWebLoginConfig(
  siteId: 'douyin',
  siteNameKey: 'site_douyin',
  loginUrl: 'https://www.douyin.com/',
  cookieUrls: const ['https://login.douyin.com/', 'https://live.douyin.com/', 'https://www.douyin.com/'],
  hasSession: (fields) => _anyField(fields, const ['sessionid', 'sessionid_ss', 'sid_tt']),
  manualCookieRoute: RoutePath.kDouyinCookie,
  storedCookie: () => SettingsService.to.cookieManager.douyinCookie.v,
  saveHarvest: (harvest) {
    SettingsService.to.cookieManager.douyinCookie.v = mergeCookieHeaders(
      douyinWebLoginConfig.cookieUrls.map((url) => harvest[Uri.parse(url).host] ?? ''),
    );
  },
);

/// Kuaishou login first issues `passToken` on `id.kuaishou.com`, then the main
/// session ticket (`kuaishou.server.web*_st` / `kuaishou.live.web*_st`).
/// `userId`/`did` alone are not credentials, so a bare `passToken` only counts
/// once the account's `userId` arrived with it.
final SiteWebLoginConfig kuaishouWebLoginConfig = SiteWebLoginConfig(
  siteId: 'kuaishou',
  siteNameKey: 'site_kuaishou',
  loginUrl: 'https://live.kuaishou.com/',
  cookieUrls: const ['https://id.kuaishou.com/', 'https://www.kuaishou.com/', 'https://live.kuaishou.com/'],
  hasSession: (fields) {
    final hasTicket = fields.keys.any(
      (name) =>
          (name.startsWith('kuaishou.server.web') || name.startsWith('kuaishou.live.web')) && name.contains('_st'),
    );
    return hasTicket || ((fields['passToken'] ?? '').isNotEmpty && (fields['userId'] ?? '').isNotEmpty);
  },
  manualCookieRoute: RoutePath.kKuaishouCookie,
  storedCookie: () => SettingsService.to.cookieManager.kuaishouCookie.v,
  saveHarvest: (harvest) {
    SettingsService.to.cookieManager.kuaishouCookie.v = mergeCookieHeaders(
      kuaishouWebLoginConfig.cookieUrls.map((url) => harvest[Uri.parse(url).host] ?? ''),
    );
  },
);

/// Douyu web login issues `dy_auth` on the main site (H5/app flavour:
/// `acf_auth`/`acf_jwt_token`). The passport domain separately holds the
/// long-term renewal pair `LTP0` + `dy_did`; those are stored in their own
/// settings fields, never merged into the page cookie.
final SiteWebLoginConfig douyuWebLoginConfig = SiteWebLoginConfig(
  siteId: 'douyu',
  siteNameKey: 'site_douyu',
  loginUrl: 'https://www.douyu.com/',
  cookieUrls: const ['https://passport.douyu.com/', 'https://m.douyu.com/', 'https://www.douyu.com/'],
  hasSession: (fields) => _anyField(fields, const ['dy_auth', 'acf_auth', 'acf_jwt_token']),
  manualCookieRoute: RoutePath.kDouyuAccountCookie,
  storedCookie: () => SettingsService.to.cookieManager.douyuCookie.v,
  saveHarvest: (harvest) {
    final cookies = SettingsService.to.cookieManager;
    // Page cookie only: passport fields in this header are what Douyu's edge
    // answers with a bare 403.
    cookies.douyuCookie.v = mergeCookieHeaders([harvest['m.douyu.com'] ?? '', harvest['www.douyu.com'] ?? '']);
    final passport = parseCookieHeaderFields(harvest['passport.douyu.com'] ?? '');
    final page = parseCookieHeaderFields(cookies.douyuCookie.v);
    final ltp0 = passport['LTP0'] ?? page['LTP0'] ?? '';
    final did = passport['dy_did'] ?? page['dy_did'] ?? '';
    if (ltp0.isNotEmpty) cookies.douyuLtp0.v = ltp0;
    if (did.isNotEmpty) cookies.douyuDid.v = did;
    // `dy_auth` lives seven days and the header carries no deadline; recording
    // the save moment is what lets playback renew it before it breaks.
    cookies.douyuCookieSavedAt.v = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  },
);

/// Huya's account session is `yyuid` (the same field playback reads as the
/// viewer identity); `udb_uid` is the UDB login counterpart.
final SiteWebLoginConfig huyaWebLoginConfig = SiteWebLoginConfig(
  siteId: 'huya',
  siteNameKey: 'site_huya',
  loginUrl: 'https://www.huya.com/',
  cookieUrls: const ['https://udblgn.huya.com/', 'https://m.huya.com/', 'https://www.huya.com/'],
  hasSession: (fields) => _anyField(fields, const ['yyuid', 'udb_uid']),
  manualCookieRoute: RoutePath.kHuyaCookie,
  storedCookie: () => SettingsService.to.cookieManager.huyaCookie.v,
  saveHarvest: (harvest) {
    SettingsService.to.cookieManager.huyaCookie.v = mergeCookieHeaders(
      huyaWebLoginConfig.cookieUrls.map((url) => harvest[Uri.parse(url).host] ?? ''),
    );
  },
);

const List<String> siteWebLoginSiteIds = ['douyin', 'kuaishou', 'douyu', 'huya'];

SiteWebLoginConfig siteWebLoginConfigFor(String siteId) => switch (siteId) {
  'douyin' => douyinWebLoginConfig,
  'kuaishou' => kuaishouWebLoginConfig,
  'douyu' => douyuWebLoginConfig,
  'huya' => huyaWebLoginConfig,
  _ => throw ArgumentError.value(siteId, 'siteId', 'unknown web-login site'),
};
