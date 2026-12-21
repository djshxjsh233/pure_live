import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:pure_live/common/index.dart';
import 'package:pure_live/model/live_category.dart';
import 'package:pure_live/model/live_anchor_item.dart';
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
  static const List<String> imageExtensions = [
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

  /// Official category roots come from `/live_api/category/config`
  /// (`[{index, type, name}]`, measured 2026-12-21: 1 全部直播 …
  /// 8 科技文化). The hardcoded list is only an offline fallback and
  /// mirrors the last measured official names; `category/data?type=`
  /// takes the same `index`.
  static const List<(String, String)> _fallbackCategoryRoots = [
    ("1", "全部直播"),
    ("2", "PC端游"),
    ("3", "主机游戏"),
    ("4", "手游直播"),
    ("5", "棋牌直播"),
    ("6", "娱乐天地"),
    ("7", "综合直播"),
    ("8", "科技文化"),
  ];

  @visibleForTesting
  static List<LiveCategory> parseCategoryConfig(dynamic raw) {
    final data = raw is Map ? raw['data'] : raw;
    if (data is! List) return const [];
    final roots = <LiveCategory>[];
    for (final item in data) {
      if (item is! Map) continue;
      final index = item['index']?.toString().trim() ?? '';
      final name = item['name']?.toString().trim() ?? '';
      if (index.isEmpty || name.isEmpty) continue;
      roots.add(LiveCategory(id: index, name: name, children: []));
    }
    return roots;
  }

  Future<List<LiveCategory>> _categoryRoots() async {
    try {
      final result = await HttpClient.instance
          .getJson("https://live.kuaishou.com/live_api/category/config", header: headers)
          .timeout(const Duration(seconds: 6));
      final roots = parseCategoryConfig(result);
      if (roots.isNotEmpty) return roots;
    } catch (_) {
      // Fall through to the measured fallback roots.
    }
    return [for (final (id, name) in _fallbackCategoryRoots) LiveCategory(id: id, name: name, children: [])];
  }

  @override
  Future<List<LiveCategory>> getCategores(int page, int pageSize) async {
    final categories = await _categoryRoots();
    for (var item in categories) {
      var items = await getAllSubCategores(item, 1, 30, []);
      item.children.addAll(items);
    }
    return categories;
  }

  /// One complete, self-consistent desktop identity for every Kuaishou
  /// request (API, room page, cookie bootstrap, playback headers use the
  /// same UA). Client hints are quoted per spec and match the UA's
  /// Chrome major version and platform; the previous Chrome/107 UA with
  /// unquoted hints and a random 88–110 fake UA on the room page did not
  /// match any real browser the official site serves.
  static const String desktopUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

  final Map<String, dynamic> headers = {
    'User-Agent': desktopUserAgent,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
    'Referer': 'https://live.kuaishou.com/',
    'sec-ch-ua': '"Google Chrome";v="140", "Chromium";v="140", "Not=A?Brand";v="24"',
    'sec-ch-ua-mobile': '?0',
    'sec-ch-ua-platform': '"macOS"',
    'Sec-Fetch-Dest': 'empty',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Site': 'same-origin',
  };

  Future<List<LiveArea>> getAllSubCategores(
    LiveCategory liveCategory,
    int page,
    int pageSize,
    List<LiveArea> allSubCategores,
  ) async {
    try {
      // `category/data` ignores `size` (always 50 rows, measured
      // 2026-12-21) and reports continuation via `data.hasMore`; paging
      // by "rows >= requested size" only worked by accident.
      var currentPage = page;
      while (true) {
        final (subs, hasMore) = await _getSubCategoresPage(liveCategory, currentPage, pageSize);
        allSubCategores.addAll(subs);
        if (!hasMore || subs.isEmpty) break;
        currentPage++;
      }
      return allSubCategores;
    } catch (e) {
      return allSubCategores;
    }
  }

  Future<List<LiveArea>> getSubCategores(LiveCategory liveCategory, int page, int pageSize) async {
    final (subs, _) = await _getSubCategoresPage(liveCategory, page, pageSize);
    return subs;
  }

  Future<(List<LiveArea>, bool)> _getSubCategoresPage(LiveCategory liveCategory, int page, int pageSize) async {
    var result = await HttpClient.instance.getJson(
      "https://live.kuaishou.com/live_api/category/data",
      queryParameters: {"type": liveCategory.id, "page": page, "size": pageSize},
      header: headers,
    );

    final data = result is Map ? result["data"] : null;
    final list = data is Map ? data["list"] : null;
    List<LiveArea> subs = [];
    for (var item in list is List ? list : const []) {
      if (item is! Map) continue;
      var subCategory = LiveArea(
        areaId: item["id"]?.toString(),
        areaName: item["name"]?.toString(),
        areaType: liveCategory.id,
        platform: Sites.kuaishouSite,
        areaPic: item["poster"]?.toString(),
        typeName: liveCategory.name,
      );
      subs.add(subCategory);
    }

    return (subs, data is Map && data["hasMore"] == true);
  }

  static bool isImage(String url) {
    if (url.isEmpty) {
      return false;
    }
    var ext = url.split('?').first.split('.').last;
    return imageExtensions.contains(ext.toLowerCase());
  }

  /// Poster URLs from list/room payloads are extensionless screenshot
  /// URLs (`.../screenshot/<liveStreamId>~<ts>~1`); the CDN serves the
  /// JPEG when `.jpg` is appended. Missing posters stay empty instead
  /// of becoming the literal string `null.jpg`.
  static String posterUrl(dynamic raw) {
    final url = raw?.toString().trim() ?? '';
    if (url.isEmpty) return '';
    return isImage(url) ? url : '$url.jpg';
  }

  /// Parses one official live-info item. The same shape is returned by
  /// `home/list` (`data.list[].gameLiveInfo[].liveInfo[]`), `home/more`,
  /// `gameboard/list` and `non-gameboard/list` (`data.list[]`):
  /// `{id (liveStreamId), poster, playUrls, caption, statrtTime, author
  /// {id, name, description, avatar, counts, bannedStatus, …}, gameInfo
  /// {id, name, poster}, quality, qualityLabel, watchingCount,
  /// landscape, likeCount, type}` (measured 2026-12-21). `caption` is
  /// the stream title and `poster` the room cover; `author.description`
  /// is the profile bio and `gameInfo.poster` the category artwork.
  /// `author.living`/`living` are false even for live items, so list
  /// membership itself is the live signal.
  @visibleForTesting
  static LiveRoom? parseLiveInfoRoom(dynamic item, {String cookie = ''}) {
    if (item is! Map) return null;
    final author = item['author'] is Map ? item['author'] as Map : const <dynamic, dynamic>{};
    final gameInfo = item['gameInfo'] is Map ? item['gameInfo'] as Map : const <dynamic, dynamic>{};
    final authorId = author['id']?.toString().trim() ?? '';
    if (authorId.isEmpty) return null;
    final liveStreamId = item['id']?.toString().trim() ?? '';
    final description = author['description']?.toString() ?? '';
    final caption = item['caption']?.toString().trim() ?? '';
    final watching = item['watchingCount']?.toString() ?? '0';
    final counts = author['counts'];
    final followers = counts is Map
        ? (counts['fan'] ?? counts['fans'] ?? counts['followerCount'])?.toString() ?? '0'
        : '0';
    final cover = posterUrl(item['poster']);
    return LiveRoom(
      roomId: authorId,
      userId: authorId,
      title: caption.isNotEmpty ? caption : description.replaceAll("\n", " "),
      cover: cover.isNotEmpty ? cover : posterUrl(gameInfo['poster']),
      nick: author['name']?.toString() ?? '',
      watching: watching,
      onlineViewers: watching,
      audienceMetricType: AudienceMetricType.onlineViewers,
      avatar: author['avatar']?.toString() ?? '',
      area: gameInfo['name']?.toString() ?? '',
      introduction: description,
      notice: description,
      followers: followers,
      liveStatus: LiveStatus.live,
      status: true,
      platform: Sites.kuaishouSite,
      link: liveStreamId,
      danmakuData: liveStreamId.isEmpty ? null : KuaishouDanmakuArgs(liveStreamId: liveStreamId, cookie: cookie),
      data: item['playUrls'],
    );
  }

  /// Cursor chains for `non-gameboard/list`: that board paginates by
  /// the opaque `data.cursor` it returns — sending only `page=2`
  /// repeats page 1 verbatim (measured 2026-12-21: 20/20 overlap,
  /// cursor advances with 0 overlap). `gameboard/list` paginates by
  /// `page` normally. Keyed by area+pageSize; index `page-1` holds
  /// the cursor that fetches that page (page 1 uses none).
  final Map<String, List<String>> _nonGameBoardCursors = {};

  @override
  Future<List<LiveRoom>> getCategoryRooms(LiveArea category, {int page = 1, int pageSize = 30}) async {
    final areaId = category.areaId ?? '';
    // Board split measured both ways: short game ids answer on
    // gameboard, 7-char category ids on non-gameboard, and each board
    // returns an empty list for the other kind.
    final isGameBoard = areaId.length < 7;
    final api = isGameBoard
        ? "https://live.kuaishou.com/live_api/gameboard/list"
        : "https://live.kuaishou.com/live_api/non-gameboard/list";
    // The server caps rows at 20 whatever pageSize asks for.
    final effectivePageSize = pageSize.clamp(1, 20);
    if (isGameBoard) {
      final (rooms, _) = await _fetchBoardPage(api, areaId, page, effectivePageSize, '');
      return rooms;
    }
    final key = '$areaId|$effectivePageSize';
    var chain = _nonGameBoardCursors[key];
    if (chain == null || page <= 1) {
      chain = [''];
      _nonGameBoardCursors[key] = chain;
    }
    // Build the cursor chain up to the requested page when the caller
    // jumps ahead (or a fresh site instance starts mid-list).
    while (chain.length < page) {
      final (_, nextCursor) = await _fetchBoardPage(api, areaId, chain.length, effectivePageSize, chain.last);
      chain.add(nextCursor);
      if (nextCursor.isEmpty) break;
    }
    final cursor = page - 1 < chain.length ? chain[page - 1] : '';
    final (rooms, nextCursor) = await _fetchBoardPage(api, areaId, page, effectivePageSize, cursor);
    if (chain.length == page) {
      chain.add(nextCursor);
    } else if (chain.length > page && nextCursor.isNotEmpty) {
      chain[page] = nextCursor;
    }
    return rooms;
  }

  Future<(List<LiveRoom>, String)> _fetchBoardPage(
    String api,
    String areaId,
    int page,
    int pageSize,
    String cursor,
  ) async {
    var result = await HttpClient.instance.getJson(
      api,
      queryParameters: {
        "filterType": 0,
        "pageSize": pageSize,
        "gameId": areaId,
        "page": page,
        if (cursor.isNotEmpty) "cursor": cursor,
      },
      header: headers,
    );
    final data = result is Map ? result["data"] : null;
    final list = data is Map ? data["list"] : null;
    final rooms = <LiveRoom>[];
    for (final item in list is List ? list : const []) {
      final room = parseLiveInfoRoom(item, cookie: _effectiveCookie);
      if (room != null) rooms.add(room);
    }
    final nextCursor = data is Map ? data["cursor"]?.toString() ?? '' : '';
    return (rooms, nextCursor);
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
    final merged = <String, ({String name, int sort, List<String> urls, Map<String, LiveLineCodecInfo> lineCodecs})>{};
    final hiddenMerged =
        <String, ({String name, int sort, List<String> urls, Map<String, LiveLineCodecInfo> lineCodecs})>{};

    for (final rawDescriptor in descriptors) {
      if (rawDescriptor is! Map) continue;
      dynamic descriptor = rawDescriptor;

      // Prefer AVC for broad hardware compatibility. HEVC is a fallback when
      // the platform omits AVC rather than an additional duplicate quality set.
      // The descriptor key is the server's codec evidence for its lines; a
      // direct descriptor without a codec key stays unmarked.
      var descriptorCodec = '';
      for (final codec in const ['h264', 'avc', 'hevc', 'h265']) {
        final candidate = rawDescriptor[codec];
        if (_representationsOf(candidate).isNotEmpty) {
          descriptor = candidate;
          descriptorCodec = codec;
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
        // `hidden` representations are not offered by the official
        // player; keep them only as a last resort when every
        // representation is hidden, rather than failing playback.
        final target = item['hidden'] == true ? hiddenMerged : merged;
        final existing = target[key];
        if (existing == null) {
          target[key] = (
            name: name,
            sort: sort,
            urls: <String>[url],
            lineCodecs: <String, LiveLineCodecInfo>{
              if (descriptorCodec.isNotEmpty) url: LiveLineCodecInfo(codec: descriptorCodec),
            },
          );
        } else if (!existing.urls.contains(url)) {
          existing.urls.add(url);
          if (descriptorCodec.isNotEmpty) {
            existing.lineCodecs[url] = LiveLineCodecInfo(codec: descriptorCodec);
          }
        }
      }
    }

    final qualities = (merged.isEmpty ? hiddenMerged : merged).values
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
            lineCodecs: Map<String, LiveLineCodecInfo>.unmodifiable(entry.lineCodecs),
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

  /// Label ids seen in the last `home/list` response, used to page
  /// `home/more` for recommend pages beyond the first. The measured
  /// fallback (2026-12-21) is only used when page 1 was never loaded
  /// in this process.
  List<int> _homeLabelIds = const [2, 3, 4, 5];

  @override
  Future<List<LiveRoom>> getRecommendRooms({int page = 1, int pageSize = 30}) async {
    try {
      if (page > 1) {
        // `home/list` has no paging; repeating it for page 2+ returned
        // the same rooms. The official home page pages each label
        // section through `home/more?labelId=&page=` (12 rooms per
        // label page, measured 2026-12-21).
        final batches = await Future.wait([
          for (final labelId in _homeLabelIds)
            HttpClient.instance
                .getJson(
                  "https://live.kuaishou.com/live_api/home/more",
                  queryParameters: {"labelId": labelId, "page": page - 1},
                  header: headers,
                )
                .then<dynamic>((value) => value, onError: (_) => null),
        ]);
        final rooms = <LiveRoom>[];
        final seen = <String>{};
        for (final batch in batches) {
          final list = batch is Map && batch['data'] is Map ? batch['data']['list'] : null;
          for (final item in list is List ? list : const []) {
            final room = parseLiveInfoRoom(item, cookie: _effectiveCookie);
            if (room != null && seen.add(room.roomId ?? '')) rooms.add(room);
          }
        }
        return rooms;
      }
      var resultText = await HttpClient.instance.getJson(
        "https://live.kuaishou.com/live_api/home/list",
        header: headers,
      );

      var result = resultText['data']['list'] ?? [];
      final labelIds = <int>[];
      var items = <LiveRoom>[];
      for (var item in result) {
        if (item is Map && item['labelId'] is num) labelIds.add((item['labelId'] as num).toInt());
        for (var sitem in item["gameLiveInfo"] ?? []) {
          for (var titem in sitem["liveInfo"] ?? []) {
            final room = parseLiveInfoRoom(titem, cookie: _effectiveCookie);
            if (room != null) items.add(room);
          }
        }
      }
      if (labelIds.isNotEmpty) _homeLabelIds = labelIds;
      return items;
    } catch (e) {
      throw Exception(e.toString());
    }
  }

  Future registerDid({Map<String, dynamic>? requestHeaders}) async {
    final did = cookieObj['did'];
    if (did == null || did.isEmpty) return null;
    // Best-effort device telemetry. The log endpoint can hang for the
    // full HTTP timeout on some networks (measured 2026-12-21), so it
    // must never hold up room loading beyond a short cap.
    var res = await HttpClient.instance
        .postJson(
          'https://log-sdk.ksapisrv.com/rest/wd/common/log/collect/misc2?v=3.9.49&kpn=KS_GAME_LIVE_PC',
          header: requestHeaders ?? headers,
          data: misc2dic(did),
        )
        .timeout(const Duration(seconds: 3));
    return res;
  }

  static String _randomUuid() {
    final random = math.Random.secure();
    String hex(int count) => List.generate(count, (_) => random.nextInt(16).toRadixString(16)).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-${(8 + random.nextInt(4)).toRadixString(16)}${hex(3)}-${hex(12)}';
  }

  Map<String, Object> misc2dic(String did) {
    // Session/page identities are generated per bootstrap instead of
    // every install reporting the same hardcoded session, and the
    // reported UA matches the desktop identity used for the room page.
    final sessionId = _randomUuid();
    var map = {
      'common': {
        'identity_package': {'device_id': did, 'global_id': ''},
        'app_package': {'language': 'zh-CN', 'platform': 10, 'container': 'WEB', 'product_name': 'KS_GAME_LIVE_PC'},
        'device_package': {'os_version': '10_15_7', 'model': 'Macintosh', 'ua': desktopUserAgent},
        'need_encrypt': 'false',
        'network_package': {'type': 3},
        'h5_extra_attr': '{"sdk_name":"webLogger","sdk_version":"3.9.49","sdk_bundle":"log.common.js","app_version_name":"","host_product":"","resolution":"1600x900","screen_with":1600,"screen_height":900,"device_pixel_ratio":1,"domain":"https://live.kuaishou.com"}',
        'global_attr': '{}',
      },
      'logs': [
        {
          'client_timestamp': DateTime.now().millisecondsSinceEpoch,
          'client_increment_id': math.Random().nextInt(8999) + 1000,
          'session_id': sessionId,
          'time_zone': 'GMT+08:00',
          'event_package': {
            'task_event': {
              'type': 1,
              'status': 0,
              'operation_type': 1,
              'operation_direction': 0,
              'session_id': sessionId,
              'url_package': {'page': 'GAME_DETAL_PAGE', 'identity': _randomUuid(), 'page_type': 2, 'params': '{}'},
              'element_package': {},
            },
          },
        },
      ],
    };
    return map;
  }

  Future getCookie(String url) async {
    // Bootstrap with the same desktop identity as the room request;
    // a bare Dio() sends a Dart UA, which is not a browser the
    // official site ever sees, and has no timeouts.
    final dio = Dio(
      BaseOptions(
        headers: _roomHeaders(),
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
      ),
    );
    final cookieJar = CookieJar();
    dio.interceptors.add(CookieManager(cookieJar));
    try {
      await dio.get(url);
    } finally {
      dio.close(force: true);
    }
    List<Cookie> cookies = await cookieJar.loadForRequest(Uri.parse(url));
    cookie = cookies.map((c) => '${c.name}=${c.value}').join('; ');
    cookieObj.clear();
    for (var c in cookies) {
      cookieObj[c.name] = c.value;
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
    final jsonObj = parseInitialState(resultText);
    if (jsonObj == null) throw const FormatException('Kuaishou initial state is missing');
    return parseRoomDetail(jsonObj, roomId: roomId, cookie: _effectiveCookie, includePlaybackData: includePlaybackData);
  }

  /// Extracts `window.__INITIAL_STATE__` JSON from the room page.
  /// A `[^;]*`-style regex truncates at the first semicolon inside a
  /// JSON string (titles/descriptions), so scan with brace balancing
  /// that respects string literals and escapes.
  @visibleForTesting
  static Map<String, dynamic>? parseInitialState(String html) {
    const marker = 'window.__INITIAL_STATE__=';
    final start = html.indexOf(marker);
    if (start < 0) return null;
    var index = start + marker.length;
    while (index < html.length && html[index].trim().isEmpty) {
      index++;
    }
    if (index >= html.length || html[index] != '{') return null;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = index; i < html.length; i++) {
      final char = html[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == '\\') {
          escaped = true;
        } else if (char == '"') {
          inString = false;
        }
        continue;
      }
      if (char == '"') {
        inString = true;
      } else if (char == '{') {
        depth++;
      } else if (char == '}') {
        depth--;
        if (depth == 0) {
          final decoded = jsonDecode(html.substring(index, i + 1).replaceAll('undefined', 'null'));
          return decoded is Map<String, dynamic> ? decoded : null;
        }
      }
    }
    return null;
  }

  /// Parses the SSR room payload: `liveroom.playList[0]` is
  /// `{liveStream, author, gameInfo, isLiving, errorType}` and
  /// `liveroom` also carries `websocketUrls`/`token` for the desktop
  /// danmaku socket (unused here; danmaku uses the mobile feed, and
  /// the token is never stored). When the site refuses the request
  /// (measured 2026-12-21: `errorType {type: 2, title: 请求过快…}`
  /// with empty liveStream/author/gameInfo and empty
  /// websocketUrls/token) that is an error, not an offline room —
  /// surfacing it lets refresh retry with a session instead of
  /// presenting a blank offline room with a `null.jpg` cover.
  @visibleForTesting
  static LiveRoom parseRoomDetail(
    Map<String, dynamic> jsonObj, {
    required String roomId,
    String cookie = '',
    bool includePlaybackData = true,
  }) {
    final liveroom = jsonObj["liveroom"] is Map ? jsonObj["liveroom"] as Map : const <dynamic, dynamic>{};
    final playList = liveroom["playList"];
    if (playList is! List || playList.isEmpty) throw const FormatException('Kuaishou room metadata is missing');
    final room = playList.first;
    if (room is! Map) throw const FormatException('Kuaishou room metadata has an invalid shape');
    final liveStream = room["liveStream"] is Map ? room["liveStream"] as Map : const <dynamic, dynamic>{};
    final author = room["author"] is Map ? room["author"] as Map : const <dynamic, dynamic>{};
    final gameInfo = room["gameInfo"] is Map ? room["gameInfo"] as Map : const <dynamic, dynamic>{};
    if (liveStream.isEmpty && author.isEmpty) {
      final errorType = room["errorType"];
      final title = errorType is Map ? errorType["title"]?.toString() ?? '' : '';
      throw StateError(title.isNotEmpty ? 'Kuaishou room request rejected: $title' : 'Kuaishou room metadata is empty');
    }
    final rawLiveState = room['isLiving'];
    final live = rawLiveState == true || rawLiveState == 1 || rawLiveState?.toString().toLowerCase() == 'true';
    final description = author["description"]?.toString() ?? '';
    final caption = liveStream["caption"]?.toString().trim() ?? '';
    final liveStreamId = liveStream["id"]?.toString() ?? '';
    // List payloads put watchingCount on the live-info item and
    // gameInfo only carries {id, name, poster}; accept every measured
    // location instead of rendering the literal string "null".
    final watching =
        (liveStream["watchingCount"] ?? room["watchingCount"] ?? gameInfo["watchingCount"])?.toString() ?? '0';
    return LiveRoom(
      cover: posterUrl(liveStream['poster']),
      watching: live ? watching : '0',
      onlineViewers: live ? watching : '0',
      audienceMetricType: AudienceMetricType.onlineViewers,
      roomId: author["id"]?.toString() ?? roomId,
      userId: author["id"]?.toString() ?? roomId,
      area: gameInfo["name"]?.toString() ?? '',
      title: caption.isNotEmpty ? caption : description.replaceAll("\n", " "),
      nick: author["name"]?.toString() ?? '',
      avatar: author["avatar"]?.toString() ?? '',
      introduction: description,
      notice: description,
      status: live,
      liveStatus: live ? LiveStatus.live : LiveStatus.offline,
      platform: Sites.kuaishouSite,
      link: liveStreamId,
      danmakuData: liveStreamId.isEmpty ? null : KuaishouDanmakuArgs(liveStreamId: liveStreamId, cookie: cookie),
      data: includePlaybackData ? liveStream["playUrls"] : null,
    );
  }

  Map<String, dynamic> _roomHeaders() {
    final result = Map<String, dynamic>.from(headers);
    result['Accept'] = 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.9';
    result['Sec-Fetch-Dest'] = 'document';
    result['Sec-Fetch-Mode'] = 'navigate';
    result['Sec-Fetch-Site'] = 'same-origin';
    result['Sec-Fetch-User'] = '?1';
    result['Upgrade-Insecure-Requests'] = '1';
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
          try {
            await getCookie(url);
          } catch (_) {
            // Cookie bootstrap is best-effort; the room page itself is
            // still attempted anonymously instead of failing outright.
          }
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
  Future<List<LiveRoom>> searchRooms(String keyword, {int page = 1, int pageSize = 30}) async {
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
    final configuredCookie = SettingsService.to.cookieManager.kuaishouCookie.v.trim();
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
          .getJson('https://live.kuaishou.com/live_api/category/data', header: headers)
          .timeout(const Duration(seconds: 5));
      final list = result is Map ? (result['data'] is Map ? result['data']['list'] : null) : null;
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
          return await getCategoryRooms(area, page: page).timeout(const Duration(seconds: 7));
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
    String norm(String value) => value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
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
      if (existing == null || _searchCopyScore(room) > _searchCopyScore(existing)) {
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
      return (int.tryParse(b.$2.watching ?? '') ?? 0).compareTo(int.tryParse(a.$2.watching ?? '') ?? 0);
    });
    return [for (final entry in matched) entry.$2];
  }

  static int _searchCopyScore(LiveRoom room) => (room.data != null ? 2 : 0) + (room.isLiveNow ? 1 : 0);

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
