import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:pure_live/common/index.dart';
import 'package:pure_live/model/live_category.dart';
import 'package:pure_live/model/live_anchor_item.dart';
import 'package:pure_live/plugins/fake_useragent.dart';
import 'package:pure_live/core/common/http_client.dart';
import 'package:pure_live/model/live_play_quality.dart';
import 'package:pure_live/core/interface/live_site.dart';
import 'package:pure_live/core/danmaku/kuaishou_danmaku.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:pure_live/core/interface/live_danmaku.dart';
import 'package:pure_live/modules/live_play/controllers/player_controller.dart';
import 'package:pure_live/core/utils/live_quality_label.dart';

class KuaishowSite implements LiveSite, LiveSiteRoomRefresher, LiveSiteRecordRoomResolver {
  @override
  String id = Sites.kuaishouSite;

  @override
  String name = "快手直播";

  String cookie = '';
  Map<String, String> cookieObj = {};
  Future<void>? _sessionBootstrap;
  DateTime? _sessionUpdatedAt;
  static const Duration _sessionLifetime = Duration(minutes: 30);
  List<String> imageExtensions = [
    'svgz',
    'pjp',
    'png',
    'ico',
    'avif',
    'tiff',
    'tif',
    'jfif',
    'svg',
    'xbm',
    'pjpeg',
    'webp',
    'jpg',
    'jpeg',
    'bmp',
    'gif',
  ];
  @override
  LiveDanmaku getDanmaku() => KuaishouDanmaku();

  @override
  Future<List<LiveCategory>> getCategores(int page, int pageSize) async {
    List<LiveCategory> categories = [
      LiveCategory(id: "1", name: "热门", children: []),
      LiveCategory(id: "2", name: "网游", children: []),
      LiveCategory(id: "3", name: "单机", children: []),
      LiveCategory(id: "4", name: "手游", children: []),
      LiveCategory(id: "5", name: "棋牌", children: []),
      LiveCategory(id: "6", name: "娱乐", children: []),
      LiveCategory(id: "7", name: "综合", children: []),
      LiveCategory(id: "8", name: "文化", children: []),
    ];

    for (var item in categories) {
      var items = await getAllSubCategores(item, 1, 30, []);
      item.children.addAll(items);
    }
    return categories;
  }

  final Map<String, dynamic> headers = {
    'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/107.0.0.0 Safari/537.36',
    'accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3',
    'connection': 'keep-alive',
    'sec-ch-ua': 'Google Chrome;v=107, Chromium;v=107, Not=A?Brand;v=24',
    'sec-ch-ua-platform': 'macOS',
    'Sec-Fetch-Dest': 'document',
    'Sec-Fetch-Mode': 'navigate',
    'Sec-Fetch-Site': 'same-origin',
    'Sec-Fetch-User': '?1',
  };

  Future<List<LiveArea>> getAllSubCategores(
    LiveCategory liveCategory,
    int page,
    int pageSize,
    List<LiveArea> allSubCategores,
  ) async {
    try {
      var subsArea = await getSubCategores(liveCategory, page, pageSize);
      allSubCategores.addAll(subsArea);
      var hasMore = subsArea.length >= pageSize;
      if (hasMore) {
        page++;
        await getAllSubCategores(liveCategory, page, pageSize, allSubCategores);
      }
      return allSubCategores;
    } catch (e) {
      return allSubCategores;
    }
  }

  Future<List<LiveArea>> getSubCategores(LiveCategory liveCategory, int page, int pageSize) async {
    var result = await HttpClient.instance.getJson(
      "https://live.kuaishou.com/live_api/category/data",
      queryParameters: {"type": liveCategory.id, "page": page, "size": pageSize},
      header: headers,
    );

    List<LiveArea> subs = [];
    for (var item in result["data"]["list"] ?? []) {
      var subCategory = LiveArea(
        areaId: item["id"],
        areaName: item["name"],
        areaType: liveCategory.id,
        platform: Sites.kuaishouSite,
        areaPic: item["poster"],
        typeName: liveCategory.name,
      );
      subs.add(subCategory);
    }

    return subs;
  }

  bool isImage(String url) {
    if (url.isEmpty) {
      return false;
    }
    var ext = url.split('.').last;
    return imageExtensions.contains(ext.toLowerCase());
  }

  @override
  Future<List<LiveRoom>> getCategoryRooms(LiveArea category, {int page = 1, int pageSize = 30}) async {
    var api = category.areaId!.length < 7
        ? "https://live.kuaishou.com/live_api/gameboard/list"
        : "https://live.kuaishou.com/live_api/non-gameboard/list";
    var result = await HttpClient.instance.getJson(
      api,
      queryParameters: {"filterType": 0, "pageSize": 20, "gameId": category.areaId, "page": page},
      header: headers,
    );
    var items = <LiveRoom>[];
    for (var item in result["data"]["list"]) {
      final liveStreamId = item['id']?.toString() ?? '';
      var roomItem = LiveRoom(
        roomId: item["author"]["id"] ?? '',
        title: item['caption'] ?? '',
        cover: isImage(item['poster']) ? item['poster'].toString() : '${item['poster'].toString()}.jpg',
        nick: item["author"]["name"].toString(),
        watching: item["watchingCount"].toString(),
        onlineViewers: item["watchingCount"].toString(),
        audienceMetricType: AudienceMetricType.onlineViewers,
        avatar: item["author"]["avatar"],
        area: item["gameInfo"]["name"].toString(),
        liveStatus: LiveStatus.live,
        status: true,
        platform: Sites.kuaishouSite,
        link: liveStreamId,
        danmakuData: liveStreamId.isEmpty
            ? null
            : KuaishouDanmakuArgs(liveStreamId: liveStreamId, cookie: _effectiveCookie),
        data: item["playUrls"],
      );
      items.add(roomItem);
    }
    return items;
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({required LiveRoom detail}) async {
    final qualities = parsePlayQualities(detail.data);
    if (qualities.isEmpty) {
      throw StateError('Kuaishou room has no playable live or replay stream');
    }
    return qualities;
  }

  /// Parses both current Kuaishou room-page and recommendation payloads.
  ///
  /// Room pages expose `{h264: ..., hevc: ...}` while list/replay entries are
  /// usually `[<direct adaptationSet descriptor>]`. Multiple descriptors can
  /// represent CDN lines, so URLs of the same quality are merged and deduped.
  static List<LivePlayQuality> parsePlayQualities(dynamic raw) {
    final descriptors = raw is List ? raw : <dynamic>[raw];
    final merged = <String, ({String name, int sort, List<String> urls})>{};

    for (final rawDescriptor in descriptors) {
      if (rawDescriptor is! Map) continue;
      dynamic descriptor = rawDescriptor;

      // Prefer AVC for broad hardware compatibility. HEVC is a fallback when
      // the platform omits AVC rather than an additional duplicate quality set.
      for (final codec in const ['h264', 'avc', 'hevc', 'h265']) {
        final candidate = rawDescriptor[codec];
        if (_representationsOf(candidate).isNotEmpty) {
          descriptor = candidate;
          break;
        }
      }

      for (final item in _representationsOf(descriptor)) {
        if (item is! Map) continue;
        final url = item['url']?.toString().trim() ?? '';
        if (Uri.tryParse(url)?.isAbsolute != true || (!url.startsWith('http://') && !url.startsWith('https://'))) {
          continue;
        }
        final sort = _asInt(item['level']) ?? _asInt(item['bitrate']) ?? 0;
        final name = item['name']?.toString().trim().isNotEmpty == true
            ? item['name'].toString().trim()
            : item['shortName']?.toString().trim().isNotEmpty == true
            ? item['shortName'].toString().trim()
            : item['qualityType']?.toString().trim().isNotEmpty == true
            ? item['qualityType'].toString().trim()
            : '清晰度 $sort';
        final key = '$name\u0000$sort';
        final existing = merged[key];
        if (existing == null) {
          merged[key] = (name: name, sort: sort, urls: <String>[url]);
        } else if (!existing.urls.contains(url)) {
          existing.urls.add(url);
        }
      }
    }

    final qualities = merged.values
        .map(
          (entry) => LivePlayQuality(
            quality: LiveQualityLabel.normalize(
              platform: Sites.kuaishouSite,
              rawLabel: entry.name,
              id: '${entry.name}\u0000${entry.sort}',
            ),
            id: '${entry.name}\u0000${entry.sort}',
            sort: entry.sort,
            data: List<String>.unmodifiable(entry.urls),
          ),
        )
        .toList(growable: false);
    qualities.sort((a, b) => b.sort.compareTo(a.sort));
    return qualities;
  }

  static List<dynamic> _representationsOf(dynamic descriptor) {
    if (descriptor is! Map) return const [];
    final adaptationSet = descriptor['adaptationSet'];
    final representations = adaptationSet is Map ? adaptationSet['representation'] : descriptor['representation'];
    if (representations is List) return representations;
    return const [];
  }

  static int? _asInt(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  @override
  Future<List<String>> getPlayUrls({required LiveRoom detail, required LivePlayQuality quality}) async {
    final data = quality.data;
    if (data is String && data.isNotEmpty) return <String>[data];
    if (data is List) {
      return data.map((item) => item.toString()).where((url) => url.isNotEmpty).toList(growable: false);
    }
    return const <String>[];
  }

  @override
  Future<List<LiveRoom>> getRecommendRooms({int page = 1, int pageSize = 30}) async {
    try {
      var resultText = await HttpClient.instance.getJson(
        "https://live.kuaishou.com/live_api/home/list",
        header: headers,
      );

      var result = resultText['data']['list'] ?? [];
      var items = <LiveRoom>[];
      for (var item in result) {
        for (var sitem in item["gameLiveInfo"]) {
          for (var titem in sitem["liveInfo"]) {
            var author = titem["author"];
            var gameInfo = titem["gameInfo"];
            final liveStreamId = titem['id']?.toString() ?? '';
            var roomItems = LiveRoom(
              cover: gameInfo['poster'].toString(),
              watching: titem["watchingCount"].toString(),
              onlineViewers: titem["watchingCount"].toString(),
              audienceMetricType: AudienceMetricType.onlineViewers,
              roomId: author["id"],
              area: gameInfo["name"],
              title: author["description"] != null ? author["description"].replaceAll("\n", " ") : '',
              nick: author["name"].toString(),
              avatar: author["avatar"].toString(),
              introduction: author["description"] != null ? author["description"].replaceAll("\n", " ") : '',
              notice: author["description"],
              status: true,
              liveStatus: LiveStatus.live,
              platform: Sites.kuaishouSite,
              link: liveStreamId,
              danmakuData: liveStreamId.isEmpty
                  ? null
                  : KuaishouDanmakuArgs(liveStreamId: liveStreamId, cookie: _effectiveCookie),
              data: titem["playUrls"],
            );
            items.add(roomItems);
          }
        }
      }
      return items;
    } catch (e) {
      throw Exception(e.toString());
    }
  }

  Future registerDid({Map<String, dynamic>? requestHeaders}) async {
    final did = cookieObj['did'];
    if (did == null || did.isEmpty) return null;
    var res = await HttpClient.instance.postJson(
      'https://log-sdk.ksapisrv.com/rest/wd/common/log/collect/misc2?v=3.9.49&kpn=KS_GAME_LIVE_PC',
      header: requestHeaders ?? headers,
      data: misc2dic(did),
    );
    return res;
  }

  Map<String, Object> misc2dic(String did) {
    var map = {
      'common': {
        'identity_package': {'device_id': did, 'global_id': ''},
        'app_package': {'language': 'zh-CN', 'platform': 10, 'container': 'WEB', 'product_name': 'KS_GAME_LIVE_PC'},
        'device_package': {
          'os_version': 'NT 6.1',
          'model': 'Windows',
          'ua': 'Mozilla/5.0 (Windows NT 6.1; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/86.0.4240.198 Safari/537.36',
        },
        'need_encrypt': 'false',
        'network_package': {'type': 3},
        'h5_extra_attr': '{"sdk_name":"webLogger","sdk_version":"3.9.49","sdk_bundle":"log.common.js","app_version_name":"","host_product":"","resolution":"1600x900","screen_with":1600,"screen_height":900,"device_pixel_ratio":1,"domain":"https://live.kuaishou.com"}',
        'global_attr': '{}',
      },
      'logs': [
        {
          'client_timestamp': DateTime.now().millisecondsSinceEpoch,
          'client_increment_id': math.Random().nextInt(8999) + 1000,
          'session_id': '1eb20f88-51ac-4ecf-8dc3-ace5aefcae4f',
          'time_zone': 'GMT+08:00',
          'event_package': {
            'task_event': {
              'type': 1,
              'status': 0,
              'operation_type': 1,
              'operation_direction': 0,
              'session_id': '1eb20f88-51ac-4ecf-8dc3-ace5aefcae4f',
              'url_package': {
                'page': 'GAME_DETAL_PAGE',
                'identity': '5316c78e-f0b6-4be2-a076-c8f9d11ebc0a',
                'page_type': 2,
                'params': '{"game_id":1001,"game_name":"王者荣耀"}',
              },
              'element_package': {},
            },
          },
        },
      ],
    };
    return map;
  }

  Future getCookie(String url) async {
    final dio = Dio();
    final cookieJar = CookieJar();
    dio.interceptors.add(CookieManager(cookieJar));
    await dio.get(url);
    List<Cookie> cookies = await cookieJar.loadForRequest(Uri.parse(url));
    cookie = '';
    cookieObj.clear();
    for (var i = 0; i < cookies.length; i++) {
      if (i != cookies.length - 1) {
        cookie += "${cookies[i].name}=${cookies[i].value};";
      } else {
        cookie += "${cookies[i].name}=${cookies[i].value}";
      }
      cookieObj[cookies[i].name] = cookies[i].value;
    }
  }

  @override
  Future<LiveRoom> getRoomDetail({required String platform, required String roomId}) async {
    try {
      final loaded = await _loadRoom(roomId, includePlaybackData: true, ensureSession: true);
      if (loaded.isLiveNow) return loaded;

      // The public recommendation feed intentionally includes replay cards.
      // Their room page reports offline but the selected card carries signed
      // replay URLs. Preserve that matching card as an explicit recording.
      final current = _matchingCurrentRoom(platform: platform, roomId: roomId);
      if (current != null && parsePlayQualities(current.data).isNotEmpty) {
        return current.copyWith(status: true, liveStatus: LiveStatus.live, isRecord: true);
      }
      return loaded;
    } catch (e) {
      final currentRoom = _matchingCurrentRoom(platform: platform, roomId: roomId);
      if (currentRoom != null) return currentRoom.getLiveRoomWithError();
      return LiveRoom(roomId: roomId, platform: platform).getLiveRoomWithError();
    }
  }

  LiveRoom? _matchingCurrentRoom({required String platform, required String roomId}) {
    if (!Get.isRegistered<PlayerController>()) return null;
    final current = Get.find<PlayerController>().currentRoom;
    if (current?.hasIdentity(platform: platform, roomId: roomId) == true) return current;
    return null;
  }

  @override
  Future<LiveRoom> getRoomDetailForRefresh({required String platform, required String roomId}) async {
    try {
      // The room page is normally available anonymously. Start with that one
      // request; bootstrap/register a device once and retry only when the site
      // actually requires a session for this network.
      return await _loadRoom(roomId, includePlaybackData: false, ensureSession: false);
    } catch (_) {
      return _loadRoom(roomId, includePlaybackData: false, ensureSession: true);
    }
  }

  @override
  Future<LiveRoom> getRoomDetailForRecording({required String platform, required String roomId}) async {
    final loaded = await _loadRoom(roomId, includePlaybackData: true, ensureSession: true);
    if (loaded.isLiveNow) return loaded;

    // Recommendation cards can represent a replay whose room page reports
    // offline. Preserve only a matching card with an actual playable stream;
    // transport/shape failures above still propagate to the recorder retry
    // policy instead of masquerading as offline.
    final current = _matchingCurrentRoom(platform: platform, roomId: roomId);
    if (current != null && parsePlayQualities(current.data).isNotEmpty) {
      return current.copyWith(status: true, liveStatus: LiveStatus.live, isRecord: true);
    }
    return loaded;
  }

  Future<LiveRoom> _loadRoom(String roomId, {required bool includePlaybackData, required bool ensureSession}) async {
    final url = "https://live.kuaishou.com/u/$roomId";
    if (ensureSession) await _ensureSession(url);
    final resultText = await HttpClient.instance.getText(url, queryParameters: const {}, header: _roomHeaders());
    final text = RegExp(r"window\.__INITIAL_STATE__=(.*?);", multiLine: false).firstMatch(resultText)?.group(1);
    if (text == null || text.isEmpty) throw const FormatException('Kuaishou initial state is missing');
    final jsonObj = jsonDecode(text.replaceAll("undefined", "null"));
    final playList = jsonObj["liveroom"]?["playList"];
    if (playList is! List || playList.isEmpty) throw const FormatException('Kuaishou room metadata is missing');
    final room = playList.first;
    if (room is! Map) throw const FormatException('Kuaishou room metadata has an invalid shape');
    final liveStream = room["liveStream"] is Map ? room["liveStream"] as Map : const <dynamic, dynamic>{};
    final author = room["author"] is Map ? room["author"] as Map : const <dynamic, dynamic>{};
    final gameInfo = room["gameInfo"] is Map ? room["gameInfo"] as Map : const <dynamic, dynamic>{};
    final rawLiveState = room['isLiving'];
    final live = rawLiveState == true || rawLiveState == 1 || rawLiveState?.toString().toLowerCase() == 'true';
    final description = author["description"]?.toString() ?? '';
    final liveStreamId = liveStream["id"]?.toString() ?? '';
    return LiveRoom(
      cover: isImage(liveStream['poster']) ? liveStream['poster'].toString() : '${liveStream['poster'].toString()}.jpg',
      watching: live ? gameInfo["watchingCount"].toString() : '0',
      onlineViewers: live ? gameInfo["watchingCount"].toString() : '0',
      audienceMetricType: AudienceMetricType.onlineViewers,
      roomId: author["id"]?.toString() ?? roomId,
      area: gameInfo["name"]?.toString() ?? '',
      title: description.replaceAll("\n", " "),
      nick: author["name"]?.toString() ?? '',
      avatar: author["avatar"]?.toString() ?? '',
      introduction: description,
      notice: description,
      status: live,
      liveStatus: live ? LiveStatus.live : LiveStatus.offline,
      platform: Sites.kuaishouSite,
      link: liveStreamId,
      danmakuData: liveStreamId.isEmpty
          ? null
          : KuaishouDanmakuArgs(liveStreamId: liveStreamId, cookie: _effectiveCookie),
      data: includePlaybackData ? liveStream["playUrls"] : null,
    );
  }

  Map<String, dynamic> _roomHeaders() {
    final result = Map<String, dynamic>.from(headers);
    final fakeUseragent = FakeUserAgent.getRandomUserAgent();
    result['User-Agent'] = fakeUseragent['userAgent'];
    result['sec-ch-ua'] = 'Google Chrome;v=${fakeUseragent['v']}, Chromium;v=${fakeUseragent['v']}, Not=A?Brand;v=24';
    result['sec-ch-ua-platform'] = fakeUseragent['device'];
    result['sec-fetch-dest'] = 'document';
    result['sec-fetch-mode'] = 'navigate';
    result['sec-fetch-site'] = 'same-origin';
    result['sec-fetch-user'] = '?1';
    result['accept'] = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.9';
    if (_effectiveCookie.isNotEmpty) result['cookie'] = _effectiveCookie;
    return result;
  }

  String get _effectiveCookie {
    final configuredCookie = SettingsService.to.cookieManager.kuaishouCookie.v.trim();
    return configuredCookie.isNotEmpty ? configuredCookie : cookie;
  }

  Future<void> _ensureSession(String url) async {
    if (SettingsService.to.cookieManager.kuaishouCookie.v.trim().isNotEmpty) return;
    final updatedAt = _sessionUpdatedAt;
    if (cookie.isNotEmpty && updatedAt != null && DateTime.now().difference(updatedAt) < _sessionLifetime) return;
    final pending = _sessionBootstrap;
    if (pending != null) return pending;

    late final Future<void> operation;
    operation =
        (() async {
          await getCookie(url);
          _sessionUpdatedAt = DateTime.now();
          try {
            await registerDid(requestHeaders: _roomHeaders());
          } catch (_) {
            // Device telemetry is best-effort and must not hold up room metadata.
          }
        })().whenComplete(() {
          if (identical(_sessionBootstrap, operation)) _sessionBootstrap = null;
        });
    _sessionBootstrap = operation;
    return operation;
  }

  // Category-board pool cache: boards are deterministic paginated lists,
  // so a pool built seconds ago still answers the next keyword.
  static List<LiveRoom>? _searchPoolCache;
  static DateTime? _searchPoolCachedAt;

  @override
  Future<List<LiveRoom>> searchRooms(
    String keyword, {
    int page = 1,
    int pageSize = 30,
  }) async {
    // Measured 2026-12-17: the author search answers anonymous visitors
    // with an empty list even for a live streamer's exact name (and the
    // live-stream search answers "服务器繁忙", upstream #881), so relying
    // on it alone made Kuaishou search find nothing on device. The
    // category boards (gameboard/non-gameboard) are deterministic
    // paginated lists of rooms that are live right now: page 1 of every
    // category is ~940 rooms. Search therefore merges the author search
    // (kept for logged-in viewers, whose cookie rides along) with a
    // board-pool scan matched locally, exact streamer name first. The
    // search page gives each site 12 seconds, so every leg is bounded
    // and a partial pool still answers.
    final configuredCookie = SettingsService.to.cookieManager.kuaishouCookie.v
        .trim();
    Future<List<LiveRoom>> authorSearch() async {
      try {
        final result = await HttpClient.instance
            .getJson(
              'https://live.kuaishou.com/live_api/search/author',
              queryParameters: {'keyword': keyword, 'page': page, 'lssid': ''},
              header: searchHeaders(keyword, configuredCookie),
            )
            .timeout(const Duration(seconds: 6));
        return parseAuthorSearch(result);
      } catch (_) {
        return const [];
      }
    }

    if (page > 1) {
      // Later pages only extend the author search; the board pool is a
      // page-1 snapshot and repeating it would just duplicate rooms.
      return (await authorSearch()).take(pageSize).toList(growable: false);
    }

    final stopwatch = Stopwatch()..start();
    final authorFuture = authorSearch();
    var pool = _cachedSearchPool();
    var phase = pool != null ? 'cache' : 'none';
    if (pool == null) {
      final areas = await _searchBoardAreas();
      pool = await _fetchBoardPool(areas, 1);
      phase = '1';
      final exact = pool.any((room) => searchTier(room, keyword) == 0);
      // Phase 2 (board page 2) only when phase 1 found no exact streamer
      // and enough of the site's time budget remains.
      if (!exact && stopwatch.elapsed < const Duration(seconds: 4)) {
        pool = [...pool, ...await _fetchBoardPool(areas, 2)];
        phase = '2';
      }
      if (pool.isNotEmpty) {
        _searchPoolCache = pool;
        _searchPoolCachedAt = DateTime.now();
      }
    }
    final authorRooms = await authorFuture;
    final ranked = rankSearchPool([...authorRooms, ...pool], keyword);
    debugPrint(
      'kuaishou search keyword=$keyword authorHits=${authorRooms.length} '
      'poolRooms=${pool.length} phase=$phase hits=${ranked.length} '
      'elapsedMs=${stopwatch.elapsedMilliseconds}',
    );
    return ranked.take(pageSize).toList(growable: false);
  }

  List<LiveRoom>? _cachedSearchPool() {
    final pool = _searchPoolCache;
    final at = _searchPoolCachedAt;
    if (pool == null || at == null) return null;
    if (DateTime.now().difference(at) > const Duration(seconds: 90)) {
      return null;
    }
    return pool;
  }

  /// The ~50 top categories whose boards make up the search pool.
  Future<List<LiveArea>> _searchBoardAreas() async {
    try {
      final result = await HttpClient.instance
          .getJson(
            'https://live.kuaishou.com/live_api/category/data',
            header: headers,
          )
          .timeout(const Duration(seconds: 5));
      final list = result is Map
          ? (result['data'] is Map ? result['data']['list'] : null)
          : null;
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item is Map && item['id']?.toString().isNotEmpty == true)
            LiveArea(
              areaId: item['id'].toString(),
              areaName: item['name']?.toString() ?? '',
              platform: Sites.kuaishouSite,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<List<LiveRoom>> _fetchBoardPool(List<LiveArea> areas, int page) async {
    if (areas.isEmpty) return const [];
    Future<List<LiveRoom>> board(LiveArea area) async {
      // Boards intermittently drop connections; one retry, then the
      // partial pool still searches.
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          return await getCategoryRooms(
            area,
            page: page,
          ).timeout(const Duration(seconds: 7));
        } catch (_) {
          if (attempt == 1) return const [];
        }
      }
      return const [];
    }

    final batches = await Future.wait(areas.map(board));
    return [for (final batch in batches) ...batch];
  }

  /// Match tier for [keyword]: lower is better, null is no match.
  /// Exact streamer name beats prefix beats contains, then title tiers.
  @visibleForTesting
  static int? searchTier(LiveRoom room, String keyword) {
    String norm(String value) =>
        value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final query = norm(keyword);
    if (query.isEmpty) return null;
    final nick = norm(room.nick ?? '');
    final title = norm(room.title ?? '');
    if (nick == query) return 0;
    if (nick.startsWith(query)) return 1;
    if (nick.contains(query)) return 2;
    if (title == query) return 3;
    if (title.startsWith(query)) return 4;
    if (title.contains(query)) return 5;
    return null;
  }

  /// Dedupe by room id (live board copy with stream data wins over an
  /// author-search copy), keep only matches, exact matches first.
  @visibleForTesting
  static List<LiveRoom> rankSearchPool(List<LiveRoom> rooms, String keyword) {
    final byId = <String, LiveRoom>{};
    for (final room in rooms) {
      final id = room.roomId?.trim() ?? '';
      if (id.isEmpty) continue;
      final existing = byId[id];
      if (existing == null ||
          _searchCopyScore(room) > _searchCopyScore(existing)) {
        byId[id] = room;
      }
    }
    final matched = <(int, LiveRoom)>[];
    for (final room in byId.values) {
      final tier = searchTier(room, keyword);
      if (tier != null) matched.add((tier, room));
    }
    matched.sort((a, b) {
      final byTier = a.$1.compareTo(b.$1);
      if (byTier != 0) return byTier;
      final byLive = (b.$2.isLiveNow ? 1 : 0).compareTo(a.$2.isLiveNow ? 1 : 0);
      if (byLive != 0) return byLive;
      return (int.tryParse(b.$2.watching ?? '') ?? 0).compareTo(
        int.tryParse(a.$2.watching ?? '') ?? 0,
      );
    });
    return [for (final entry in matched) entry.$2];
  }

  static int _searchCopyScore(LiveRoom room) =>
      (room.data != null ? 2 : 0) + (room.isLiveNow ? 1 : 0);

  /// Headers for the author search; the viewer's own login cookie is only
  /// attached when one is actually stored.
  @visibleForTesting
  Map<String, dynamic> searchHeaders(String keyword, String configuredCookie) {
    final cookie = configuredCookie.trim();
    return {
      ...headers,
      'Referer': 'https://live.kuaishou.com/search?keyword=${Uri.encodeQueryComponent(keyword)}',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  @visibleForTesting
  static List<LiveRoom> parseAuthorSearch(dynamic json) {
    final data = json is Map ? json['data'] : null;
    final list = data is Map ? data['list'] : null;
    if (list is! List) return const [];
    final rooms = <LiveRoom>[];
    for (final author in list) {
      if (author is! Map) continue;
      final id = author['id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      final name = author['name']?.toString() ?? '';
      final avatar = author['avatar']?.toString() ?? '';
      final counts = author['counts'];
      final banned = author['bannedStatus'];
      rooms.add(
        LiveRoom(
          platform: Sites.kuaishouSite,
          roomId: id,
          userId: id,
          nick: name,
          title: name,
          avatar: avatar,
          cover: avatar,
          // The author search has no viewer count; an empty value renders as
          // "pending refresh" instead of a fabricated 0.
          watching: '',
          followers: counts is Map ? counts['fan']?.toString() ?? '0' : '0',
          introduction: author['description']?.toString(),
          link: 'https://live.kuaishou.com/u/$id',
          liveStatus: banned is Map && banned['banned'] == true
              ? LiveStatus.banned
              : author['living'] == true
              ? LiveStatus.live
              : LiveStatus.offline,
        ),
      );
    }
    return rooms;
  }

  @override
  Future<List<LiveAnchorItem>> searchAnchors(String keyword, {int page = 1, int pageSize = 30}) async {
    return [];
  }

  @override
  Future<bool> getLiveStatus({required String platform, required String roomId}) async {
    final room = await getRoomDetailForRefresh(platform: platform, roomId: roomId);
    return room.isLiveNow;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({required String roomId}) {
    //尚不支持
    return Future.value([]);
  }
}
