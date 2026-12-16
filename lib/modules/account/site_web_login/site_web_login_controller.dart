import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pure_live/common/index.dart';
import 'package:pure_live/common/services/settings/cookie_value.dart';
import 'package:pure_live/modules/account/site_web_login/site_web_login_config.dart';

typedef SiteCookieHarvester = Future<SiteCookieHarvest> Function(SiteWebLoginConfig config);
typedef SiteCookieClearer = Future<void> Function(SiteWebLoginConfig config);
typedef SiteWebLoginCompletion = void Function();
typedef SiteManualCookieNavigator = Future<void> Function(String route);

/// Drives one site's official web login and saves the viewer's own cookie.
///
/// The sites do not redirect to a predictable "logged in" URL (login is a
/// modal on the home page), so completion is detected by polling the WebView
/// cookie jar for the session fields in [SiteWebLoginConfig.hasSession].
/// Polling also covers QR-code confirmation, which changes no URL at all.
class SiteWebLoginController extends GetxController {
  SiteWebLoginController(
    this.config, {
    SiteCookieHarvester? harvester,
    SiteCookieClearer? clearer,
    SiteWebLoginCompletion? completeLogin,
    SiteManualCookieNavigator? openManualCookie,
    this.pollInterval = const Duration(seconds: 2),
    this.transitionDelay = const Duration(milliseconds: 300),
  }) : _harvester = harvester ?? _harvestBrowserCookies,
       _clearer = clearer ?? _clearBrowserCookies,
       _completeLogin = completeLogin ?? _finishLogin,
       _openManualCookie = openManualCookie ?? _navigateToManualCookie;

  final SiteWebLoginConfig config;
  final SiteCookieHarvester _harvester;
  final SiteCookieClearer _clearer;
  final SiteWebLoginCompletion _completeLogin;
  final SiteManualCookieNavigator _openManualCookie;
  final Duration pollInterval;
  final Duration transitionDelay;

  InAppWebViewController? webViewController;

  /// The WebView stays hidden until stale cookies are cleared, so a previous
  /// account's session can neither flash on screen nor be re-saved as if the
  /// viewer had just logged in with it.
  final showWebView = false.obs;
  final isSaving = false.obs;
  final errorMessageKey = ''.obs;

  Timer? _pollTimer;
  Future<void>? _activeCheck;
  bool _completed = false;
  bool _closed = false;

  @override
  void onInit() {
    super.onInit();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    try {
      await _clearer(config);
    } catch (_) {
      // A jar that refuses to clear still lets the viewer log in; the session
      // check below is what decides completion either way.
    }
    if (_closed) return;
    showWebView.value = true;
    _pollTimer = Timer.periodic(pollInterval, (_) => unawaited(checkLoginState()));
  }

  void onWebViewCreated(InAppWebViewController controller) {
    if (_closed) return;
    webViewController = controller;
  }

  void onLoadStop(InAppWebViewController _, WebUri? uri) {
    unawaited(checkLoginState());
  }

  /// One harvest + session check. Returns true once the login was saved.
  Future<bool> checkLoginState() {
    if (_closed || _completed || !showWebView.value) return Future.value(_completed);
    final active = _activeCheck;
    if (active != null) return active.then((_) => _completed);

    late final Future<void> task;
    task = _checkOnce().whenComplete(() {
      if (identical(_activeCheck, task)) _activeCheck = null;
    });
    _activeCheck = task;
    return task.then((_) => _completed);
  }

  Future<void> _checkOnce() async {
    SiteCookieHarvest harvest;
    try {
      harvest = await _harvester(config);
    } catch (_) {
      if (!_closed && !_completed) errorMessageKey.value = 'site_web_login_cookie_failed';
      return;
    }
    if (_closed || _completed) return;
    if (!config.harvestHasSession(harvest)) return;

    _completed = true;
    _pollTimer?.cancel();
    isSaving.value = true;
    errorMessageKey.value = '';
    try {
      config.saveHarvest(harvest);
    } catch (_) {
      _completed = false;
      isSaving.value = false;
      errorMessageKey.value = 'site_web_login_cookie_failed';
      _pollTimer = Timer.periodic(pollInterval, (_) => unawaited(checkLoginState()));
      return;
    }
    await Future<void>.delayed(transitionDelay);
    if (_closed) return;
    isSaving.value = false;
    _completeLogin();
  }

  /// Manual paste stays available as the fallback; if the viewer saved a
  /// cookie there, coming back finishes this page too.
  Future<void> openManualCookie() async {
    if (_closed || _completed) return;
    await _openManualCookie(config.manualCookieRoute);
    if (_closed || _completed) return;
    if (normalizeAccountCookie(config.storedCookie()).isNotEmpty) {
      _completed = true;
      _pollTimer?.cancel();
      _completeLogin();
    }
  }

  @override
  void onClose() {
    _closed = true;
    _pollTimer?.cancel();
    webViewController = null;
    super.onClose();
  }

  static Future<SiteCookieHarvest> _harvestBrowserCookies(SiteWebLoginConfig config) async {
    final manager = CookieManager.instance();
    final harvest = <String, String>{};
    for (final url in config.cookieUrls) {
      final uri = WebUri(url);
      final cookies = await manager.getCookies(url: uri);
      harvest[uri.host] = cookies
          .map((cookie) => normalizeAccountCookie('${cookie.name}=${cookie.value}'))
          .where((cookie) => cookie.isNotEmpty)
          .join('; ');
    }
    return harvest;
  }

  static Future<void> _clearBrowserCookies(SiteWebLoginConfig config) async {
    final manager = CookieManager.instance();
    for (final url in config.cookieUrls) {
      await manager.deleteCookies(url: WebUri(url));
    }
  }

  static void _finishLogin() {
    Get.back(result: true);
  }

  static Future<void> _navigateToManualCookie(String route) async {
    await Get.toNamed(route);
  }
}
