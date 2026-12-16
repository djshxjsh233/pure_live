import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:pure_live/common/services/settings/cookie_settings_controller.dart';
import 'package:pure_live/common/services/utils/hive_rx.dart';
import 'package:pure_live/common/services/settings/font_settings_controller.dart';
import 'package:pure_live/common/services/settings_service.dart';
import 'package:pure_live/common/utils/hive_pref_util.dart';
import 'package:pure_live/core/site/douyin/douyin_search.dart';
import 'package:pure_live/core/site/kuaishou/kuaishou_site.dart';
import 'package:pure_live/get/get.dart';
import 'package:pure_live/modules/account/site_web_login/site_web_login_config.dart';
import 'package:pure_live/modules/account/site_web_login/site_web_login_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory hiveDirectory;
  late CookieSettingsController cookies;

  setUpAll(() async {
    hiveDirectory = await Directory.systemTemp.createTemp('pure-live-site-web-login-test-');
    Hive.init(hiveDirectory.path);
    await HivePrefUtil.init();
  });

  setUp(() async {
    Get.testMode = true;
    Get.reset();
    await HivePrefUtil.clear();
    cookies = CookieSettingsController();
    Get.put<SettingsService>(_TestSettingsService(cookies));
    DouyinSearch.resetCookieCacheForTesting();
  });

  tearDown(() async {
    await HivePrefUtil.flush();
    Get.reset();
  });

  tearDownAll(() async {
    await Hive.close().timeout(const Duration(seconds: 10));
    await hiveDirectory.delete(recursive: true);
  });

  group('session detection', () {
    test('douyin anonymous ttwid is not a login, sessionid is', () {
      expect(douyinWebLoginConfig.harvestHasSession({'www.douyin.com': 'ttwid=abc; msToken=x'}), isFalse);
      expect(
        douyinWebLoginConfig.harvestHasSession({'www.douyin.com': 'ttwid=abc; sessionid=s1; sid_guard=g'}),
        isTrue,
      );
      expect(douyinWebLoginConfig.harvestHasSession({'live.douyin.com': 'sid_tt=t1'}), isTrue);
      expect(douyinWebLoginConfig.harvestHasSession({'www.douyin.com': 'sessionid='}), isFalse);
    });

    test('kuaishou needs the session ticket or passToken with userId', () {
      expect(kuaishouWebLoginConfig.harvestHasSession({'live.kuaishou.com': 'did=web_x; userId=123'}), isFalse);
      expect(kuaishouWebLoginConfig.harvestHasSession({'id.kuaishou.com': 'passToken=p1'}), isFalse);
      expect(kuaishouWebLoginConfig.harvestHasSession({'id.kuaishou.com': 'passToken=p1; userId=123'}), isTrue);
      expect(kuaishouWebLoginConfig.harvestHasSession({'live.kuaishou.com': 'kuaishou.live.web_st=ticket'}), isTrue);
      expect(
        kuaishouWebLoginConfig.harvestHasSession({'www.kuaishou.com': 'kuaishou.server.webday7_st=ticket'}),
        isTrue,
      );
    });

    test('douyu and huya session fields', () {
      expect(douyuWebLoginConfig.harvestHasSession({'www.douyu.com': 'dy_did=d1'}), isFalse);
      expect(douyuWebLoginConfig.harvestHasSession({'www.douyu.com': 'dy_auth=a1; dy_did=d1'}), isTrue);
      expect(douyuWebLoginConfig.harvestHasSession({'m.douyu.com': 'acf_jwt_token=j1'}), isTrue);
      expect(huyaWebLoginConfig.harvestHasSession({'www.huya.com': 'guid=g1'}), isFalse);
      expect(huyaWebLoginConfig.harvestHasSession({'www.huya.com': 'yyuid=12345; guid=g1'}), isTrue);
    });
  });

  group('cookie merge', () {
    test('later domains win and emptied fields are dropped', () {
      final merged = mergeCookieHeaders(['a=1; b=old; c=', 'b=new; d=4']);
      expect(parseCookieHeaderFields(merged), {'a': '1', 'b': 'new', 'd': '4'});
    });

    test('douyin save merges login, live and main domains', () {
      douyinWebLoginConfig.saveHarvest({
        'login.douyin.com': 'passport_csrf_token=csrf; sessionid=from-login',
        'live.douyin.com': 'ttwid=live-ttwid',
        'www.douyin.com': 'sessionid=from-main; sid_guard=guard',
      });
      final saved = parseCookieHeaderFields(cookies.douyinCookie.v);
      expect(saved['sessionid'], 'from-main');
      expect(saved['ttwid'], 'live-ttwid');
      expect(saved['passport_csrf_token'], 'csrf');
      expect(saved['sid_guard'], 'guard');
    });

    test('douyu save keeps passport renewal pair out of the page cookie', () {
      douyuWebLoginConfig.saveHarvest({
        'passport.douyu.com': 'LTP0=long-term; dy_did=device-1; acf_stk=passport-only',
        'm.douyu.com': 'acf_auth=h5-auth',
        'www.douyu.com': 'dy_auth=web-auth; dy_did=device-1',
      });
      final saved = parseCookieHeaderFields(cookies.douyuCookie.v);
      expect(saved['dy_auth'], 'web-auth');
      expect(saved.containsKey('LTP0'), isFalse);
      expect(saved.containsKey('acf_stk'), isFalse);
      expect(cookies.douyuLtp0.v, 'long-term');
      expect(cookies.douyuDid.v, 'device-1');
      expect(cookies.douyuCookieSavedAt.v, greaterThan(0));
    });

    test('kuaishou and huya saves land in their own settings', () {
      kuaishouWebLoginConfig.saveHarvest({
        'id.kuaishou.com': 'passToken=p1; userId=123',
        'live.kuaishou.com': 'kuaishou.live.web_st=ticket; did=web_x',
      });
      expect(parseCookieHeaderFields(cookies.kuaishouCookie.v)['passToken'], 'p1');
      expect(parseCookieHeaderFields(cookies.kuaishouCookie.v)['kuaishou.live.web_st'], 'ticket');

      huyaWebLoginConfig.saveHarvest({'udblgn.huya.com': 'udb_uid=u1', 'www.huya.com': 'yyuid=12345'});
      expect(parseCookieHeaderFields(cookies.huyaCookie.v)['yyuid'], '12345');
      expect(parseCookieHeaderFields(cookies.huyaCookie.v)['udb_uid'], 'u1');
    });
  });

  group('controller', () {
    test('clears stale cookies first, then saves and completes on session', () async {
      final events = <String>[];
      var harvests = 0;
      final controller = SiteWebLoginController(
        douyinWebLoginConfig,
        clearer: (_) async => events.add('clear'),
        harvester: (_) async {
          harvests++;
          return harvests < 2
              ? {'www.douyin.com': 'ttwid=anonymous'}
              : {'www.douyin.com': 'ttwid=anonymous; sessionid=s1'};
        },
        completeLogin: () => events.add('complete'),
        pollInterval: const Duration(days: 1),
        transitionDelay: Duration.zero,
      );
      controller.onInit();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['clear']);
      expect(controller.showWebView.value, isTrue);

      expect(await controller.checkLoginState(), isFalse);
      expect(cookies.douyinCookie.v, isEmpty);

      expect(await controller.checkLoginState(), isTrue);
      expect(parseCookieHeaderFields(cookies.douyinCookie.v)['sessionid'], 's1');
      expect(events, ['clear', 'complete']);

      // A completed login never harvests or saves twice.
      expect(await controller.checkLoginState(), isTrue);
      expect(harvests, 2);
      controller.onClose();
    });

    test('manual paste fallback completes when a cookie was saved there', () async {
      var completed = false;
      String? openedRoute;
      final controller = SiteWebLoginController(
        huyaWebLoginConfig,
        clearer: (_) async {},
        harvester: (_) async => const {},
        completeLogin: () => completed = true,
        openManualCookie: (route) async {
          openedRoute = route;
          cookies.huyaCookie.v = 'yyuid=999';
        },
        pollInterval: const Duration(days: 1),
        transitionDelay: Duration.zero,
      );
      controller.onInit();
      await Future<void>.delayed(Duration.zero);
      await controller.openManualCookie();
      expect(openedRoute, huyaWebLoginConfig.manualCookieRoute);
      expect(completed, isTrue);
      controller.onClose();
    });
  });

  group('search carries the saved login cookie', () {
    test('douyin search adopts a cookie saved after the anonymous cache', () async {
      cookies.douyinCookie.v = 'ttwid=anon; sessionid=first';
      var headers = await DouyinSearch.headersForTesting('主播');
      expect(headers['Cookie'], contains('sessionid=first'));

      // Logging in again (or pasting a fresh cookie) must take effect without
      // an app restart: the old cache kept serving the pre-login identity.
      cookies.douyinCookie.v = 'ttwid=anon; sessionid=second';
      headers = await DouyinSearch.headersForTesting('主播');
      expect(headers['Cookie'], contains('sessionid=second'));
      expect(headers['Cookie'], isNot(contains('sessionid=first')));
    });

    test('kuaishou author search only attaches a stored cookie', () {
      final site = KuaishowSite();
      expect(site.searchHeaders('主播', '').containsKey('Cookie'), isFalse);
      expect(site.searchHeaders('主播', 'passToken=p1; userId=123')['Cookie'], 'passToken=p1; userId=123');
    });
  });
}

class _TestSettingsService extends SettingsService {
  _TestSettingsService(this._cookies) : _font = FontSettingsController();

  final CookieSettingsController _cookies;
  final FontSettingsController _font;

  @override
  CookieSettingsController get cookieManager => _cookies;

  @override
  FontSettingsController get font => _font;

  @override
  // Test fixture intentionally skips production controller registrations.
  // ignore: must_call_super
  void onInit() {}
}
