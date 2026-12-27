import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:pure_live/common/index.dart';
import 'package:pure_live/model/live_category.dart';
import 'package:pure_live/core/common/core_error.dart';
import 'package:pure_live/core/common/core_log.dart';
import 'package:pure_live/model/live_anchor_item.dart';
import 'package:pure_live/core/common/http_client.dart';
import 'package:pure_live/model/live_play_quality.dart';
import 'package:pure_live/core/interface/live_site.dart';
import 'package:pure_live/core/danmaku/douyin_danmaku.dart';
import 'package:pure_live/core/site/douyin/douyin_audience.dart';
import 'package:pure_live/core/interface/live_danmaku.dart';
import 'package:pure_live/core/site/douyin/douyin_search.dart';
import 'package:pure_live/core/utils/douyin/douyin_utils.dart';
import 'package:pure_live/core/utils/douyin/douyin_request_params.dart';
import 'package:pure_live/core/utils/live_quality_label.dart';

/// Why a Douyin room fetch failed, classified so the UI can tell the user
/// what to do instead of showing a black screen with a generic toast.
enum DouyinFetchFailureKind { timeout, network, http, empty, parse, riskControl, notFound, unknown }

class DouyinRoomFetchException implements Exception {
  DouyinRoomFetchException(this.kind, this.userMessage, {this.detail = ''});
  final DouyinFetchFailureKind kind;
  final String userMessage;
  final String detail;
  String get reason => switch (kind) {
    DouyinFetchFailureKind.timeout => 'timeout',
    DouyinFetchFailureKind.network => 'network',
    DouyinFetchFailureKind.http => detail.isEmpty ? 'http' : 'http$detail',
    DouyinFetchFailureKind.empty => 'empty',
    DouyinFetchFailureKind.parse => 'parse',
    DouyinFetchFailureKind.riskControl => detail.isEmpty ? 'risk' : 'risk$detail',
    DouyinFetchFailureKind.notFound => 'notfound',
    DouyinFetchFailureKind.unknown => 'unknown',
  };
  bool get retryable => kind != DouyinFetchFailureKind.notFound;
  @override
  String toString() => userMessage;
}

class DouyinSite implements LiveSite, LiveSiteRecordRoomResolver, LivePlayRecoveryResolver {
  @override
  String id = Sites.douyinSite;

  @override
  String name = "抖音直播";

  @override
  LiveDanmaku getDanmaku() => DouyinDanmaku();

  static const String kDefaultReferer = "https://live.douyin.com";

  static const String kDefaultAuthority = "live.douyin.com";

  /// 用户设置的 cookie
  static String cookie = "";
  static Future<String>? _anonymousCookieRequest;
  static final String _anonymousUserUniqueId = generateAnonymousUserUniqueId();

  Map<String, dynamic> headers = {
    "Authority": kDefaultAuthority,
    "Referer": kDefaultReferer,
    "User-Agent": DouyinRequestParams.kDefaultUserAgent,
    "Accept": "application/json, text/plain, */*",
    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
  };

  Future<Map<String, dynamic>> getRequestHeaders({bool forceAnonymous = false}) async {
    try {
      if (forceAnonymous) {
        // Bypass a possibly stale login cookie without deleting it: a
        // flagged/expired session makes Douyin answer HTTP 444 (nginx
        // no-response risk control) while a fresh anonymous ttwid works.
        final fresh = await _fetchAnonymousCookie();
        if (fresh.isNotEmpty) return {...headers, "cookie": fresh};
        return Map<String, dynamic>.from(headers);
      }
      if (cookie.isNotEmpty) {
        return {...headers, "cookie": cookie};
      } else if (SettingsService.to.cookieManager.douyinCookie.v.isNotEmpty) {
        cookie = SettingsService.to.cookieManager.douyinCookie.v;
        return {...headers, "cookie": cookie};
      }

      final anonymousCookie = await (_anonymousCookieRequest ??= _fetchAnonymousCookie());
      _anonymousCookieRequest = null;
      if (anonymousCookie.isNotEmpty) {
        cookie = anonymousCookie;
        return {...headers, "cookie": cookie};
      }
      return Map<String, dynamic>.from(headers);
    } catch (e) {
      _anonymousCookieRequest = null;
      CoreLog.error(e);
      return Map<String, dynamic>.from(headers);
    }
  }

  Future<String> _fetchAnonymousCookie() async {
    final response = await HttpClient.instance.get(
      'https://live.douyin.com/',
      queryParameters: const {'from_nav': '1'},
      header: headers,
    );
    final setCookieValues = response.headers.map['set-cookie'] ?? const <String>[];
    final pairs = <String>[];
    for (final value in setCookieValues) {
      final pair = value.split(';').first.trim();
      if (pair.startsWith('ttwid=') || pair.startsWith('UIFID_TEMP=')) {
        pairs.add(pair);
      }
    }
    return pairs.join('; ');
  }

  Future<Map<String, dynamic>> getUserInfoByCookie(String cookie) async {
    try {
      final url = "https://live.douyin.com/webcast/user/me/";
      final result = await HttpClient.instance.getJson(
        url,
        queryParameters: {"aid": DouyinRequestParams.aidValue},
        header: {
          "user-agent": DouyinRequestParams.kDefaultUserAgent,
          'accept': 'application/json, text/plain, */*',
          'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
          "Cookie": cookie,
        },
      );
      if (result is Map<String, dynamic>) {
        final data = result["data"];
        if (data is Map<String, dynamic>) {
          return data;
        }
      }
      return {};
    } catch (e) {
      CoreLog.error(e);
    }
    return {};
  }

  String extractCategoryDataJson(String source) {
    final startPattern = r'{\"pathname\":\"/\",\"categoryData\":';
    int startIndex = source.indexOf(startPattern);
    if (startIndex == -1) return '';
    int openBraces = 0;
    bool foundFirstBrace = false;
    for (int i = startIndex; i < source.length; i++) {
      if (source[i] == '{') {
        openBraces++;
        foundFirstBrace = true;
      } else if (source[i] == '}') {
        openBraces--;
      }
      if (foundFirstBrace && openBraces == 0) {
        String rawData = source.substring(startIndex, i + 1);
        return rawData.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
      }
    }
    return '';
  }

  /// Douyin encodes a partition as `<id_str>,<type>`. Both halves are required
  /// by the room endpoint (`partition` + `partition_type`), and they stay
  /// concatenated in [LiveArea.areaId] so a single string survives persistence.
  static String partitionKey(Map<String, dynamic> partition) => '${partition["id_str"]},${partition["type"]}';

  static LiveArea _areaFrom({
    required Map<String, dynamic> partition,
    required String parentId,
    required String parentTitle,
    List<LiveArea>? children,
  }) {
    return LiveArea(
      areaId: partitionKey(partition),
      areaType: parentId,
      typeName: parentTitle,
      areaName: partition["title"]?.toString() ?? '',
      areaPic: "",
      platform: Sites.douyinSite,
      children: children,
    );
  }

  /// Builds the directory tree from the page's embedded `categoryData`.
  ///
  /// Only the game partition is three levels deep (游戏 > 竞技游戏 > 英雄联盟).
  /// Every other top-level partition has no children, so its own id already
  /// addresses the complete room list. The previous flat grid mixed level one
  /// and level two into one page and dropped level three entirely, which left
  /// the individual game titles unreachable.
  @visibleForTesting
  static List<LiveCategory> parseCategories(dynamic categoryData) {
    if (categoryData is! List) return const <LiveCategory>[];
    final categories = <LiveCategory>[];
    for (final rawItem in categoryData) {
      final item = _asStringMap(rawItem);
      if (item == null) continue;
      final parent = _asStringMap(item["partition"]);
      if (parent == null) continue;
      final parentId = partitionKey(parent);
      final parentTitle = parent["title"]?.toString() ?? '';

      final subs = <LiveArea>[];
      final rawSubs = item["sub_partition"];
      if (rawSubs is List) {
        for (final rawSub in rawSubs) {
          final sub = _asStringMap(rawSub);
          if (sub == null) continue;
          final subPartition = _asStringMap(sub["partition"]);
          if (subPartition == null) continue;
          final subId = partitionKey(subPartition);
          final subTitle = subPartition["title"]?.toString() ?? '';

          final leaves = <LiveArea>[];
          final rawLeaves = sub["sub_partition"];
          if (rawLeaves is List) {
            for (final rawLeaf in rawLeaves) {
              final leaf = _asStringMap(rawLeaf);
              if (leaf == null) continue;
              final leafPartition = _asStringMap(leaf["partition"]);
              if (leafPartition == null) continue;
              leaves.add(_areaFrom(partition: leafPartition, parentId: subId, parentTitle: subTitle));
            }
          }

          subs.add(
            _areaFrom(
              partition: subPartition,
              parentId: parentId,
              parentTitle: parentTitle,
              children: leaves.isEmpty ? null : leaves,
            ),
          );
        }
      }

      categories.add(LiveCategory(children: subs, id: parentId, name: parentTitle));
    }
    return categories;
  }

  @override
  Future<List<LiveCategory>> getCategores(int page, int pageSize) async {
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/",
      queryParameters: {"from_nav": "1"},
      header: await getRequestHeaders(),
    );

    String extracted = extractCategoryDataJson(result);
    if (extracted.isEmpty) return const <LiveCategory>[];
    var renderDataJson = json.decode(extracted);
    return parseCategories(renderDataJson is Map ? renderDataJson["categoryData"] : null);
  }

  @override
  Future<List<LiveRoom>> getCategoryRooms(LiveArea category, {int page = 1, int pageSize = 30}) async {
    var ids = category.areaId?.split(',');
    var partitionId = ids?[0];
    var partitionType = ids?[1];

    var queryParameters = {
      "aid": '6383',
      "app_name": "douyin_web",
      "live_id": '1',
      "device_platform": "web",
      "language": "zh-CN",
      "enter_from": "link_share",
      "cookie_enabled": "true",
      "screen_width": "1920",
      "screen_height": "1080",
      "browser_language": "zh-CN",
      "browser_platform": "Win32",
      "browser_name": DouyinRequestParams.browserName,
      "browser_version": DouyinRequestParams.browserVersion,
      "browser_online": "true",
      "count": '15',
      "offset": ((page - 1) * 15).toString(),
      "partition": partitionId,
      "partition_type": partitionType,
      "req_from": '2',
    };
    var categoryRoomUrl = "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var targetUrl = DouyinUtils.buildRequestUrl(categoryRoomUrl, queryParameters);
    var result = await HttpClient.instance.getJson(targetUrl, header: await getRequestHeaders());
    var items = <LiveRoom>[];
    for (var item in result["data"]["data"]) {
      final room = item["room"];
      final totalViewers = douyinTotalViewers(room);
      final onlineViewers = douyinOnlineViewers(room);
      final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;
      var roomItem = LiveRoom(
        roomId: item["web_rid"],
        title: room["title"].toString(),
        cover: room["cover"]["url_list"][0].toString(),
        nick: room["owner"]["nickname"].toString(),
        liveStatus: LiveStatus.live,
        avatar: room["owner"]["avatar_thumb"]["url_list"][0].toString(),
        status: true,
        platform: Sites.douyinSite,
        area: item['tag_name'].toString(),
        watching: nativeAudience,
        totalViewers: totalViewers,
        onlineViewers: onlineViewers,
        audienceMetricType: totalViewers.isNotEmpty
            ? AudienceMetricType.totalViewers
            : AudienceMetricType.onlineViewers,
      );
      items.add(roomItem);
    }
    return items;
  }

  @override
  Future<List<LiveRoom>> getRecommendRooms({int page = 1, int pageSize = 30}) async {
    try {
      final result = await HttpClient.instance.getJson(
        "https://live.douyin.com/webcast/feed/",
        queryParameters: {
          "aid": "6383",
          "app_name": "douyin_web",
          "need_map": "1",
          "is_draw": "1",
          "inner_from_drawer": "0",
          "enter_source": "web_homepage_hot_web_live_card",
          "source_key": "web_homepage_hot_web_live_card",
        },
        header: await getRequestHeaders(),
      );
      return parseRecommendRooms(result);
    } catch (e) {
      throw Exception(e.toString());
    }
  }

  /// Parses both generations of Douyin's anonymous feed response.
  ///
  /// The legacy response stored rooms at `data.data`. Since August 2026 the
  /// endpoint returns `data` as a list of feed envelopes and puts the room in
  /// each envelope's `data` field. Indexing that list with the string `data`
  /// produced `type 'String' is not a subtype of type 'int' of 'index'` before
  /// any card could be rendered.
  @visibleForTesting
  static List<LiveRoom> parseRecommendRooms(dynamic payload) {
    final root = _asStringMap(payload);
    if (root == null) throw const FormatException('Douyin feed response is not an object');

    final statusCode = int.tryParse(root['status_code']?.toString() ?? '');
    if (statusCode != null && statusCode != 0) {
      throw StateError('Douyin feed rejected request: code=$statusCode');
    }

    dynamic rawRooms = root['data'];
    if (rawRooms is Map) rawRooms = rawRooms['data'];
    if (rawRooms is! List) throw const FormatException('Douyin feed room list is missing');

    final rooms = <LiveRoom>[];
    final seenRoomIds = <String>{};
    for (final rawItem in rawRooms) {
      final envelope = _asStringMap(rawItem);
      if (envelope == null) continue;

      final embedded = _decodeEmbeddedMap(envelope['data']);
      final nestedRoom = _asStringMap(envelope['room']);
      final room = <Map<String, dynamic>?>[
        embedded,
        nestedRoom,
        envelope,
      ].firstWhere((candidate) => candidate != null && _looksLikeRoom(candidate), orElse: () => null);
      if (room == null) continue;

      final owner = _asStringMap(room['owner']) ?? _asStringMap(envelope['owner']) ?? const <String, dynamic>{};
      final roomId = _firstText([envelope['web_rid'], owner['web_rid'], room['web_rid'], room['id_str'], room['id']]);
      if (roomId.isEmpty || !seenRoomIds.add(roomId)) continue;

      final title = _firstText([room['title'], envelope['title'], owner['nickname']]);
      final nick = _firstText([owner['nickname'], envelope['nickname']]);
      final cover = _firstImageUrl([room['cover'], envelope['cover']]);
      final avatar = _firstImageUrl([owner['avatar_thumb'], owner['avatar_large'], envelope['avatar_thumb']]);
      final totalViewers = douyinTotalViewers(room);
      final onlineViewers = douyinOnlineViewers(room);
      final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

      rooms.add(
        LiveRoom(
          roomId: roomId,
          title: title,
          cover: cover,
          nick: nick,
          platform: Sites.douyinSite,
          area: _douyinFeedArea(envelope, room),
          avatar: avatar,
          watching: nativeAudience,
          totalViewers: totalViewers,
          onlineViewers: onlineViewers,
          audienceMetricType: totalViewers.isNotEmpty
              ? AudienceMetricType.totalViewers
              : AudienceMetricType.onlineViewers,
          status: true,
          liveStatus: LiveStatus.live,
          link: 'https://live.douyin.com/$roomId',
        ),
      );
    }
    return rooms;
  }

  static Map<String, dynamic>? _asStringMap(dynamic value) {
    if (value is! Map) return null;
    return value.map((key, entryValue) => MapEntry(key.toString(), entryValue));
  }

  static Map<String, dynamic>? _decodeEmbeddedMap(dynamic value) {
    final direct = _asStringMap(value);
    if (direct != null) return direct;
    if (value is! String || !value.trimLeft().startsWith('{')) return null;
    try {
      return _asStringMap(json.decode(value));
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeRoom(Map<String, dynamic> value) {
    return value['owner'] is Map || value['title'] != null || value['id_str'] != null || value['stream_url'] is Map;
  }

  static String _firstText(Iterable<dynamic> candidates) {
    for (final value in candidates) {
      if (value == null || value is Map || value is Iterable && value is! String) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty && text != 'null') return text;
    }
    return '';
  }

  static String _firstImageUrl(Iterable<dynamic> candidates) {
    for (final value in candidates) {
      final image = _asStringMap(value);
      final urlList = image?['url_list'];
      if (urlList is List) {
        final url = _firstText(urlList);
        if (url.isNotEmpty) return url;
      }
      final direct = _firstText([value]);
      if (direct.startsWith('http://') || direct.startsWith('https://')) return direct;
    }
    return '';
  }

  static String _douyinFeedArea(Map<String, dynamic> envelope, Map<String, dynamic> room) {
    final direct = _firstText([room['tag_name'], envelope['tag_name']]);
    if (direct.isNotEmpty) return direct;

    for (final source in [room['partition_road_map'], envelope['tags']]) {
      if (source is! List) continue;
      for (final rawTag in source) {
        final tag = _asStringMap(rawTag);
        if (tag == null) continue;
        final text = _firstText([tag['title'], tag['name'], tag['tag_name']]);
        if (text.isNotEmpty) return text;
      }
    }
    return '热门推荐';
  }

  @override
  Future<LiveRoom> getRoomDetail({required String platform, required String roomId}) async {
    if (roomId.length <= 16) {
      return await getRoomDetailByWebRid(roomId);
    }
    return await getRoomDetailByRoomId(roomId);
  }

  @override
  Future<LiveRoom> getRoomDetailForRecording({required String platform, required String roomId}) {
    // Both the API and HTML paths propagate their final error and retain the
    // stream_url envelope required to resolve every advertised sdk_key.
    return getRoomDetail(platform: platform, roomId: roomId);
  }

  Future<LiveRoom> getRoomDetailByRoomId(String roomId) async {
    // 读取房间信息
    var roomData = await _getRoomDataByRoomId(roomId);

    // 通过房间信息获取WebRid
    var webRid = roomData["data"]["room"]["owner"]["web_rid"].toString();

    // Current web clients use a 19-digit anonymous visitor ID. Reuse one ID
    // for the process so switching rooms does not create a new viewer identity.
    var userUniqueId = _anonymousUserUniqueId;

    var room = roomData["data"]["room"];
    var owner = room["owner"];

    final status = int.tryParse(room['status']?.toString() ?? '') ?? 0;

    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // 所以如果roomId对应的直播间状态不是直播中，就通过webRid获取直播间信息
    if (status == 4) {
      var result = await getRoomDetailByWebRid(webRid);
      return result;
    }

    var roomStatus = status == 2;
    final totalViewers = roomStatus ? douyinTotalViewers(room) : '';
    final onlineViewers = roomStatus ? douyinOnlineViewers(room) : '';
    final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;
    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();

    return LiveRoom(
      roomId: webRid,
      title: room["title"].toString(),
      cover: roomStatus ? room["cover"]["url_list"][0].toString() : "",
      nick: owner["nickname"].toString(),
      avatar: owner["avatar_thumb"]["url_list"][0].toString(),
      watching: nativeAudience,
      totalViewers: totalViewers,
      onlineViewers: onlineViewers,
      audienceMetricType: totalViewers.isNotEmpty ? AudienceMetricType.totalViewers : AudienceMetricType.onlineViewers,
      status: roomStatus,
      link: "https://live.douyin.com/$webRid",
      platform: Sites.douyinSite,
      area: '',
      liveStatus: roomStatus ? LiveStatus.live : LiveStatus.offline,
      introduction: owner["signature"].toString(),
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"]?.toString() ?? "",
      ),
      data: room["stream_url"],
    );
  }

  /// 通过WebRid获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoom> getRoomDetailByWebRid(String webRid) async {
    // Signed web API first; the web-page (HTML) scrape is only the fallback
    // when the API payload cannot be returned or parsed. Both paths return
    // the same LiveRoom shape (stream_url envelope for qualities/lines,
    // danmaku args carrying the cookie from getRequestHeaders), so swapping
    // the order does not change downstream playback or danmaku handling.
    return resolveRoomDetailApiFirst(
      api: () => _getRoomDetailByWebRidApi(webRid),
      html: () => _getRoomDetailByWebRidHtml(webRid),
      onRoundRetry: _refreshAnonymousCookie,
    );
  }

  /// Drops a cached anonymous cookie so the next round mints a fresh
  /// ttwid. A user-supplied login cookie is never touched.
  void _refreshAnonymousCookie() {
    try {
      if (SettingsService.to.cookieManager.douyinCookie.v.isEmpty) {
        cookie = '';
        _anonymousCookieRequest = null;
      }
    } catch (_) {
      // Settings not ready (tests); nothing to refresh.
    }
  }

  @visibleForTesting
  static DouyinRoomFetchException classifyFetchError(Object error) {
    if (error is DouyinRoomFetchException) return error;
    if (error is TimeoutException) {
      return DouyinRoomFetchException(DouyinFetchFailureKind.timeout, '抖音取流超时，请检查网络后重试');
    }
    if (error is HttpError && error.statusCode != 0) {
      final code = error.statusCode;
      if (code == 401 || code == 403 || code == 429 || code == 444) {
        // 444 is Douyin/nginx risk control closing the request with no
        // body, commonly a flagged VPN/proxy IP or a stale login cookie.
        return DouyinRoomFetchException(
          DouyinFetchFailureKind.riskControl,
          '抖音风控拦截（HTTP $code），请关掉 VPN/代理或重新登录抖音后重试',
          detail: '$code',
        );
      }
      if (code == 404) {
        return DouyinRoomFetchException(DouyinFetchFailureKind.notFound, '抖音直播间不存在或已下播', detail: '$code');
      }
      return DouyinRoomFetchException(DouyinFetchFailureKind.http, '抖音服务器返回异常（HTTP $code），请稍后重试', detail: '$code');
    }
    final text = error.toString();
    if (text.contains('2483') ||
        text.contains('验证码') ||
        text.toLowerCase().contains('captcha') ||
        text.contains('登录') && text.contains('失效')) {
      return DouyinRoomFetchException(DouyinFetchFailureKind.riskControl, '抖音需要登录或验证，请在设置中登录抖音后重试');
    }
    if (text.contains('发送HEAD请求失败') ||
        text.contains('发送GET请求失败') ||
        text.contains('SocketException') ||
        text.contains('Connection')) {
      return DouyinRoomFetchException(DouyinFetchFailureKind.network, '网络连接失败，请检查网络后重试');
    }
    if (error is FormatException || error is RangeError || error is TypeError || error is NoSuchMethodError) {
      return DouyinRoomFetchException(DouyinFetchFailureKind.empty, '抖音未返回可播放的直播流，请稍后重试');
    }
    return DouyinRoomFetchException(DouyinFetchFailureKind.unknown, '获取抖音直播间失败，请稍后重试');
  }

  /// API-first resolution with HTML fallback and one bounded whole-round
  /// retry. A single transient failure (signed API hiccup, empty render data,
  /// stale anonymous ttwid) used to black-screen the room; now both paths
  /// get a second round after a short backoff and a fresh anonymous
  /// cookie, each attempt is time-boxed, a live room without any playable
  /// stream counts as a failure instead of a black picture, and the final
  /// error is classified for the UI. Offline rooms return immediately.
  @visibleForTesting
  static Future<LiveRoom> resolveRoomDetailApiFirst({
    required Future<LiveRoom> Function() api,
    required Future<LiveRoom> Function() html,
    void Function(String message)? log,
    int maxRounds = 2,
    Duration retryDelay = const Duration(milliseconds: 900),
    Duration attemptTimeout = const Duration(seconds: 15),
    void Function()? onRoundRetry,
  }) async {
    void emit(String message) {
      CoreLog.d(message);
      debugPrint(message);
      log?.call(message);
    }

    Future<LiveRoom> attempt(String via, Future<LiveRoom> Function() fetch, int round) async {
      final room = await fetch().timeout(attemptTimeout);
      if (room.isLiveNow && parseStreamQualities(room.data).isEmpty) {
        throw DouyinRoomFetchException(DouyinFetchFailureKind.empty, '抖音未返回可播放的直播流，请稍后重试');
      }
      emit('douyin fetch attempt=$round via $via ok');
      if (round == 1 && via == 'api') emit('douyin fetch via api');
      if (via == 'html') emit('douyin fetch via html');
      return room;
    }

    DouyinRoomFetchException? lastError;
    for (var round = 1; round <= maxRounds; round++) {
      if (round > 1) {
        emit('douyin fetch retry round=$round reason=${lastError?.reason}');
        onRoundRetry?.call();
        if (retryDelay > Duration.zero) await Future<void>.delayed(retryDelay);
      }
      try {
        return await attempt('api', api, round);
      } catch (e) {
        lastError = classifyFetchError(e);
        CoreLog.error(e);
        emit('douyin fetch attempt=$round via api fail reason=${lastError.reason}: $e');
        if (!lastError.retryable) throw lastError;
        emit('douyin fetch via api failed, falling back to html: $e');
      }
      try {
        return await attempt('html', html, round);
      } catch (e) {
        lastError = classifyFetchError(e);
        CoreLog.error(e);
        emit('douyin fetch attempt=$round via html fail reason=${lastError.reason}: $e');
        if (!lastError.retryable) throw lastError;
      }
    }
    emit('douyin fetch failed after $maxRounds rounds reason=${lastError?.reason}');
    throw lastError ?? DouyinRoomFetchException(DouyinFetchFailureKind.unknown, '获取抖音直播间失败，请稍后重试');
  }

  /// 通过WebRid访问直播间API，从API中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoom> _getRoomDetailByWebRidApi(String webRid) async {
    // Stream URLs are signed and expire: every room open re-runs the
    // enter API for fresh URLs. Nothing here caches a stream URL; only
    // the anonymous ttwid session cookie is reused.
    CoreLog.d('douyin enter api fresh room=$webRid at=${DateTime.now().toIso8601String()}');
    var data = await _getRoomDataByApi(webRid);

    var roomData = data["data"][0];
    var userData = data["user"];
    var roomId = roomData["id_str"].toString();

    var userUniqueId = _anonymousUserUniqueId;

    var owner = roomData["owner"];

    final roomStatus = int.tryParse(roomData['status']?.toString() ?? '') == 2;
    final totalViewers = roomStatus ? douyinTotalViewers(roomData) : '';
    final onlineViewers = roomStatus ? douyinOnlineViewers(roomData) : '';
    final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();
    return LiveRoom(
      roomId: webRid,
      title: roomData["title"].toString(),
      cover: roomStatus ? roomData["cover"]["url_list"][0].toString() : "",
      nick: roomStatus ? owner["nickname"].toString() : userData["nickname"].toString(),
      avatar: roomStatus
          ? owner["avatar_thumb"]["url_list"][0].toString()
          : userData["avatar_thumb"]["url_list"][0].toString(),
      watching: nativeAudience,
      totalViewers: totalViewers,
      onlineViewers: onlineViewers,
      audienceMetricType: totalViewers.isNotEmpty ? AudienceMetricType.totalViewers : AudienceMetricType.onlineViewers,
      status: roomStatus,
      liveStatus: roomStatus ? LiveStatus.live : LiveStatus.offline,
      link: "https://live.douyin.com/$webRid",
      platform: Sites.douyinSite,
      area: '',
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"]?.toString() ?? "",
      ),
      data: roomStatus ? roomData["stream_url"] : {},
    );
  }

  /// 通过WebRid访问直播间网页，从网页HTML中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoom> _getRoomDetailByWebRidHtml(String roomId) async {
    var detail = await _getRoomDataByHtml(roomId);
    var webRid = roomId;

    if (detail["roomStore"]?["roomInfo"]?["room"] == null) {
      throw DouyinRoomFetchException(DouyinFetchFailureKind.empty, '抖音未返回可播放的直播流，请稍后重试');
    }
    var realRoomId = detail["roomStore"]["roomInfo"]["room"]["id_str"].toString();
    final rawUserUniqueId = detail["userStore"]?["odin"]?["user_unique_id"]?.toString() ?? '';
    var userUniqueId = RegExp(r'^\d{19}$').hasMatch(rawUserUniqueId) ? rawUserUniqueId : _anonymousUserUniqueId;
    var roomInfo = detail["roomStore"]["roomInfo"]["room"];
    var owner = roomInfo["owner"];
    var anchor = detail["roomStore"]["roomInfo"]["anchor"];
    final roomStatus = int.tryParse(roomInfo['status']?.toString() ?? '') == 2;
    final totalViewers = roomStatus ? douyinTotalViewers(roomInfo) : '';
    final onlineViewers = roomStatus ? douyinOnlineViewers(roomInfo) : '';
    final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();

    return LiveRoom(
      roomId: roomId,
      title: roomInfo["title"].toString(),
      cover: roomStatus ? roomInfo["cover"]["url_list"][0].toString() : "",
      nick: roomStatus ? owner["nickname"].toString() : anchor["nickname"].toString(),
      avatar: roomStatus
          ? owner["avatar_thumb"]["url_list"][0].toString()
          : anchor["avatar_thumb"]["url_list"][0].toString(),
      watching: nativeAudience,
      totalViewers: totalViewers,
      onlineViewers: onlineViewers,
      audienceMetricType: totalViewers.isNotEmpty ? AudienceMetricType.totalViewers : AudienceMetricType.onlineViewers,
      liveStatus: roomStatus ? LiveStatus.live : LiveStatus.offline,
      link: "https://live.douyin.com/$webRid",
      area: '',
      status: roomStatus,
      platform: Sites.douyinSite,
      introduction: roomInfo["title"].toString(),
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: realRoomId,
        userId: userUniqueId,
        cookie: headers["cookie"]?.toString() ?? "",
      ),
      data: roomStatus ? roomInfo["stream_url"] : {},
    );
  }

  /// 读取用户的唯一ID
  /// - [webRid] 直播间RID
  // ignore: unused_element
  Future<String> _getUserUniqueId(String webRid) async {
    try {
      var webInfo = await _getRoomDataByHtml(webRid);
      return webInfo["userStore"]["odin"]["user_unique_id"].toString();
    } catch (e) {
      return _anonymousUserUniqueId;
    }
  }

  /// 进入直播间前需要先获取cookie
  /// - [webRid] 直播间RID
  Future<String> _getWebCookie(String webRid) async {
    var headResp = await HttpClient.instance.head("https://live.douyin.com/$webRid", header: headers);
    var dyCookie = "";
    headResp.headers["set-cookie"]?.forEach((element) {
      var cookie = element.split(";")[0];
      if (cookie.contains("ttwid")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("__ac_nonce")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("msToken")) {
        dyCookie += "$cookie;";
      }
    });
    return dyCookie;
  }

  Future<String> _getRoomHtmlOnce(String webRid, {required bool anonymous}) async {
    final headCookie = await _getWebCookie(webRid);
    final base = await getRequestHeaders(forceAnonymous: anonymous);
    final merged = <String>{
      if (headCookie.isNotEmpty) headCookie.replaceAll(RegExp(r';+$'), ''),
      if ((base['cookie']?.toString() ?? '').isNotEmpty) base['cookie'].toString(),
    }.join('; ');
    return HttpClient.instance.getText(
      "https://live.douyin.com/$webRid",
      queryParameters: {},
      header: {
        "Authority": kDefaultAuthority,
        "Referer": "https://live.douyin.com/$webRid",
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
        if (merged.isNotEmpty) "Cookie": merged,
        "User-Agent": DouyinRequestParams.kDefaultUserAgent,
      },
    );
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByHtml(String webRid) async {
    String result;
    try {
      result = await _getRoomHtmlOnce(webRid, anonymous: false);
    } catch (e) {
      final code = e is HttpError ? e.statusCode : 0;
      if (code != 444 && code != 403 && code != 429) rethrow;
      CoreLog.d('douyin fetch via html retry anonymous reason=http$code');
      result = await _getRoomHtmlOnce(webRid, anonymous: true);
    }

    var renderData = RegExp(r'\{\\"state\\":\{\\"appStore.*?\]\\n').firstMatch(result)?.group(0) ?? "";
    if (renderData.isEmpty) {
      if (result.contains('验证码') || result.toLowerCase().contains('captcha') || result.contains('verify')) {
        throw DouyinRoomFetchException(DouyinFetchFailureKind.riskControl, '抖音需要验证，请在设置中登录抖音后重试');
      }
      throw DouyinRoomFetchException(DouyinFetchFailureKind.empty, '抖音未返回可播放的直播流，请稍后重试');
    }
    var str = renderData.trim().replaceAll('\\"', '"').replaceAll(r"\\", r"\").replaceAll(']\\n', "");

    var renderDataJson = json.decode(str);
    return renderDataJson["state"];
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByApi(String webRid) async {
    try {
      return await _getRoomDataByApiOnce(webRid, await getRequestHeaders());
    } catch (e) {
      final classified = classifyFetchError(e);
      final code = e is HttpError ? e.statusCode : 0;
      // A stale login cookie or flagged session answers 444/403/429 or an
      // empty body; one bounded retry with a fresh anonymous ttwid (login
      // cookie kept untouched) recovers rooms the HTML path also 444s on.
      if (code == 444 || code == 403 || code == 429 || classified.kind == DouyinFetchFailureKind.empty) {
        CoreLog.d('douyin fetch via api retry anonymous reason=${classified.reason}');
        return _getRoomDataByApiOnce(webRid, await getRequestHeaders(forceAnonymous: true));
      }
      rethrow;
    }
  }

  Future<Map> _getRoomDataByApiOnce(String webRid, Map<String, dynamic> requestHeader) async {
    // Official bundle enter call (2026-12-21): web_rid, enter_source,
    // is_need_double_stream=true, enter_type=1, version_code=251700.
    // app_name/live_id/enter_from are kept for the signed common layer.
    var queryParams = {
      'app_name': 'douyin_web',
      'enter_from': 'web_live',
      'live_id': '1',
      'web_rid': webRid,
      'enter_source': '',
      'enter_type': '1',
      'version_code': DouyinRequestParams.enterVersionCodeValue,
      'is_need_double_stream': "true",
    };
    var targetUrl = DouyinUtils.buildRequestUrl("https://live.douyin.com/webcast/room/web/enter/", queryParams);
    CoreLog.d("targetUrl: $targetUrl");
    var result = await HttpClient.instance.getJson(targetUrl, header: requestHeader);
    final statusCode = int.tryParse(result?["status_code"]?.toString() ?? '') ?? 0;
    if (statusCode != 0) {
      if (statusCode == 2483) {
        throw DouyinRoomFetchException(
          DouyinFetchFailureKind.riskControl,
          '抖音需要登录或验证，请在设置中登录抖音后重试',
          detail: '$statusCode',
        );
      }
      throw DouyinRoomFetchException(DouyinFetchFailureKind.empty, '抖音未返回可播放的直播流，请稍后重试', detail: '$statusCode');
    }
    final data = result?["data"];
    if (data is! Map || data["data"] is! List || (data["data"] as List).isEmpty) {
      throw DouyinRoomFetchException(DouyinFetchFailureKind.empty, '抖音未返回可播放的直播流，请稍后重试');
    }
    return data;
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  Future<Map> _getRoomDataByRoomId(String roomId) async {
    var result = await HttpClient.instance.getJson(
      'https://webcast.amemv.com/webcast/room/reflow/info/',
      queryParameters: {
        "type_id": 0,
        "live_id": 1,
        "room_id": roomId,
        "sec_user_id": "",
        "version_code": "99.99.99",
        "app_id": 6383,
      },
      header: await getRequestHeaders(),
    );
    return result;
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({required LiveRoom detail}) async {
    // A fresh room open resets the FLV adaptation counters for that
    // room; recovery resolution does not pass through here.
    final openedRoom = detail.roomId ?? '';
    _flvFailureCounts.remove(openedRoom);
    _hlsStickyRooms.remove(openedRoom);
    _countedFlvFailures.remove(openedRoom);
    _recoveryState.remove(openedRoom);
    final qualities = parseStreamQualities(detail.data);
    // One line of evidence per room open: tier order, first-line protocol
    // and server codec, so a lag report can be matched to the exact line.
    CoreLog.d(
      'douyin qualities room=${detail.roomId} '
      '${qualities.map((q) {
        final urls = q.data is List ? q.data as List : const [];
        final first = urls.isEmpty ? '' : urls.first.toString();
        final protocol = (Uri.tryParse(first)?.path ?? '').toLowerCase().contains('.m3u8') ? 'hls' : 'flv';
        final codec = q.lineCodecs[first]?.codec ?? '';
        return '${q.selectionId}:$protocol/${codec.isEmpty ? '?' : codec}';
      }).join(' ')}',
    );
    return qualities;
  }

  /// Resolves Douyin qualities by their stable `sdk_key`.
  ///
  /// The former fallback converted URL maps to positional lists and paired
  /// them using `length - level`. JSON map order is not a quality contract, so
  /// multiple buttons could point at the same or the wrong stream. Both the
  /// modern `stream_data.data` payload and legacy pull-url maps are now joined
  /// by key, never by position.
  @visibleForTesting
  static List<LivePlayQuality> parseStreamQualities(dynamic rawStreamUrl) {
    if (rawStreamUrl is! Map) return const <LivePlayQuality>[];
    final liveCore = rawStreamUrl['live_core_sdk_data'];
    final pullData = liveCore is Map ? liveCore['pull_data'] : null;
    final options = pullData is Map ? pullData['options'] : null;
    final optionQualities = options is Map && options['qualities'] is List
        ? (options['qualities'] as List).whereType<Map>().toList(growable: false)
        : const <Map>[];

    Map<dynamic, dynamic> decodedStreams = const {};
    final streamDataText = pullData is Map ? pullData['stream_data']?.toString().trim() ?? '' : '';
    if (streamDataText.startsWith('{')) {
      try {
        final decoded = json.decode(streamDataText);
        if (decoded is Map && decoded['data'] is Map) decodedStreams = decoded['data'] as Map;
      } catch (error) {
        CoreLog.error('Douyin stream_data decode failed: $error');
      }
    }

    final flvMap = rawStreamUrl['flv_pull_url'] is Map
        ? rawStreamUrl['flv_pull_url'] as Map
        : const <dynamic, dynamic>{};
    final hlsMap = rawStreamUrl['hls_pull_url_map'] is Map
        ? rawStreamUrl['hls_pull_url_map'] as Map
        : const <dynamic, dynamic>{};
    final resolutionNames = rawStreamUrl['resolution_name'] is Map
        ? rawStreamUrl['resolution_name'] as Map
        : const <dynamic, dynamic>{};

    // Current web payloads also expose `pull_data.Flv` and `pull_data.Hls`
    // arrays. Some rooms can omit the legacy per-quality maps while keeping
    // these entries, so they are retained as additional line candidates.
    final listUrlMap = <String, List<String>>{};
    final listLabelMap = <String, String>{};
    void collectPullList(dynamic list) {
      if (list is! List) return;
      for (final entry in list) {
        if (entry is! Map) continue;
        final key = entry['quality_name']?.toString().trim() ?? '';
        final url = entry['url']?.toString().trim() ?? '';
        if (key.isEmpty || url.isEmpty) continue;
        final normalizedKey = _canonicalDouyinKey(key);
        listUrlMap.putIfAbsent(normalizedKey, () => <String>[]);
        listLabelMap.putIfAbsent(normalizedKey, () => key);
        _addPlayableUrl(listUrlMap[normalizedKey]!, url);
      }
    }

    collectPullList(pullData is Map ? pullData['Flv'] : null);
    collectPullList(pullData is Map ? pullData['Hls'] : null);

    // `candidate_resolution` is the server's authoritative list of tiers the
    // current room actually offers. Legacy pull maps can still carry a stale
    // URL for a retired tier; without this gate such an entry renders as a
    // selectable but dead quality button.
    final candidateRaw = rawStreamUrl['candidate_resolution'];
    final candidates = <String>{};
    if (candidateRaw is List) {
      for (final entry in candidateRaw) {
        final value = entry.toString().trim().toLowerCase();
        if (value.isNotEmpty) candidates.add(_canonicalDouyinKey(value));
      }
    }

    // Map-scheme keys (FULL_HD1 / HD1 / SD1 / SD2 …) are gated against the
    // candidate list. Option/stream-data aliases (hd / sd / ld / origin) are
    // kept; their duplicate stream URLs are collapsed by the final dedup pass.
    final sdkSchemeKeys = <String>{};
    for (final key in flvMap.keys) {
      sdkSchemeKeys.add(_canonicalDouyinKey(key.toString()));
    }
    for (final key in hlsMap.keys) {
      sdkSchemeKeys.add(_canonicalDouyinKey(key.toString()));
    }

    final descriptors = <String, Map<dynamic, dynamic>>{};
    for (final option in optionQualities) {
      final key = option['sdk_key']?.toString().trim() ?? '';
      if (key.isNotEmpty) descriptors.putIfAbsent(_canonicalDouyinKey(key), () => option);
    }
    for (final key in <dynamic>{...decodedStreams.keys, ...flvMap.keys, ...hlsMap.keys, ...listUrlMap.keys}) {
      final text = key?.toString().trim() ?? '';
      if (text.isNotEmpty) {
        descriptors.putIfAbsent(_canonicalDouyinKey(text), () => <dynamic, dynamic>{'sdk_key': text});
      }
    }

    final qualities = <LivePlayQuality>[];
    for (final entry in descriptors.entries) {
      final key = entry.key;
      final descriptor = entry.value;
      if (candidates.isNotEmpty && sdkSchemeKeys.contains(key) && !candidates.contains(key)) continue;
      final urls = <String>[];
      // Collect every alias of this tier (origin+FULL_HD1, hd+HD1…)
      // from stream_data and both legacy maps, FLV before HLS.
      // Measured 2026-12-27 on live rooms (US egress, so HLS numbers
      // carry node variance): FLV first frame stable 0.5-1.7s, HLS
      // 2.7-14.5s across repeats (playlist fetch plus 4s segments), and
      // current tiers are H.264, so FLV
      // plays on Media3 directly. The old HLS-first order (2026-12-21,
      // when FLV rows were mis-tagged HEVC) made every start and channel
      // switch wait on HLS segments. Recovery advances to the HLS line of
      // the same tier before any quality downgrade, which covers the
      // intermittent CDN FLV EOF seen in the same measurement.
      Map<dynamic, dynamic>? main;
      for (final alias in decodedStreams.keys) {
        if (_canonicalDouyinKey(alias.toString()) != key) continue;
        final stream = decodedStreams[alias];
        if (stream is Map && stream['main'] is Map) {
          main ??= stream['main'] as Map;
          _addPlayableUrl(urls, (stream['main'] as Map)['flv']);
        }
      }
      for (final alias in flvMap.keys) {
        if (_canonicalDouyinKey(alias.toString()) == key) {
          _addPlayableUrl(urls, flvMap[alias]);
        }
      }
      for (final alias in decodedStreams.keys) {
        if (_canonicalDouyinKey(alias.toString()) != key) continue;
        final stream = decodedStreams[alias];
        if (stream is Map && stream['main'] is Map) {
          _addPlayableUrl(urls, (stream['main'] as Map)['hls']);
        }
      }
      for (final alias in hlsMap.keys) {
        if (_canonicalDouyinKey(alias.toString()) == key) {
          _addPlayableUrl(urls, hlsMap[alias]);
        }
      }
      final listUrls = listUrlMap[key];
      if (listUrls != null) {
        for (final url in listUrls) {
          _addPlayableUrl(urls, url);
        }
      }
      if (urls.isEmpty) continue;
      // The pull-list arrays can interleave protocols; enforce FLV before
      // HLS across every source while keeping each protocol's own order.
      bool isHls(String url) => (Uri.tryParse(url)?.path ?? '').toLowerCase().contains('.m3u8');
      final flvFirst = <String>[...urls.where((url) => !isHls(url)), ...urls.where(isHls)];
      urls
        ..clear()
        ..addAll(flvFirst);
      if (!_douyinFallbackLabels.containsKey(key) &&
          RegExp(r'^[A-Za-z0-9_]+$').hasMatch(key) &&
          (descriptor['name']?.toString().trim().isEmpty ?? true)) {
        continue;
      }
      // Douyin may publish an `ao` entry beside its video renditions. It is
      // an audio-only pull URL (`only_audio=1`), not a selectable video
      // quality. Exposing it in the quality menu produced a raw "ao" button
      // and could leave the player without a video track after selection.
      if (_isAudioOnlyVariant(key, urls)) continue;

      final configuredName = descriptor['name']?.toString().trim() ?? '';
      final resolutionName = _caseInsensitiveMapValue(resolutionNames, key)?.toString().trim() ?? '';
      final pullListName = listLabelMap[key] ?? '';
      final sdkParams = _decodeSdkParams(main is Map ? main['sdk_params'] : null);
      final bitRate =
          int.tryParse(descriptor['v_bit_rate']?.toString() ?? '') ??
          int.tryParse(sdkParams['vbitrate']?.toString() ?? '');
      final resolution = descriptor['resolution']?.toString().trim().isNotEmpty == true
          ? descriptor['resolution'].toString()
          : sdkParams['resolution']?.toString();
      final level = int.tryParse(descriptor['level']?.toString() ?? '') ?? 0;
      final knownRank = _douyinQualityRank(key);
      // `v_bit_rate` is a stream property, not the quality hierarchy. Source
      // can legitimately have a lower instantaneous bitrate than a transcoded
      // tier; SDK key/level therefore owns ordering and bitrate is metadata.
      final sort = knownRank > 0
          ? knownRank
          : level > 0
          ? level * 1000000
          : bitRate ?? 0;
      // The qualities descriptor reports the real codec as `v_codec`
      // (`264`/`265`); stream_data sdk_params may carry `vcodec`. Live
      // rooms measured 2026-12-27 are H.264 on every tier, so FLV opens
      // on the user's engine (Media3) instead of being forced to mpv.
      // Only when the server gives no codec evidence at all do we keep
      // the historical HEVC assumption, because Media3's FLV extractor
      // black-screens on HEVC-in-FLV (user-verified 2026-12-21) while
      // mpv plays it.
      final serverCodec = descriptor['v_codec']?.toString().trim().isNotEmpty == true
          ? descriptor['v_codec'].toString().trim()
          : descriptor['codec']?.toString().trim().isNotEmpty == true
          ? descriptor['codec'].toString().trim()
          : sdkParams['vcodec']?.toString().trim().isNotEmpty == true
          ? sdkParams['vcodec'].toString().trim()
          : 'hevc';
      final lineCodecs = <String, LiveLineCodecInfo>{
        for (final url in urls)
          if ((Uri.tryParse(url)?.path ?? '').toLowerCase().endsWith('.flv'))
            url: LiveLineCodecInfo(codec: serverCodec, format: 'flv'),
      };
      qualities.add(
        LivePlayQuality(
          quality: LiveQualityLabel.normalize(
            platform: Sites.douyinSite,
            rawLabel: configuredName.isNotEmpty && !RegExp(r'^[A-Za-z0-9_]+$').hasMatch(configuredName)
                ? configuredName
                : resolutionName.isNotEmpty
                ? resolutionName
                : _douyinFallbackLabels[key] ?? pullListName,
            id: key,
            bitrate: bitRate,
            resolution: resolution,
          ),
          id: key.toLowerCase(),
          sort: sort,
          data: List<String>.unmodifiable(urls),
          lineCodecs: Map<String, LiveLineCodecInfo>.unmodifiable(lineCodecs),
        ),
      );
    }

    qualities.sort((left, right) {
      final rank = right.sort.compareTo(left.sort);
      return rank != 0 ? rank : left.selectionId.toString().compareTo(right.selectionId.toString());
    });

    // Platform aliases can expose the same actual URL under both legacy
    // (`FULL_HD1`) and modern (`uhd`) keys. Presenting both would claim a
    // quality change even though the player receives an identical source.
    final seenStreams = <String>{};
    return qualities
        .where((quality) {
          final urls = (quality.data as List).map((url) => url.toString()).toList()..sort();
          return seenStreams.add(urls.join('\u0000'));
        })
        .toList(growable: false);
  }

  static Map<dynamic, dynamic> _decodeSdkParams(dynamic raw) {
    if (raw is Map) return raw;
    final value = raw?.toString().trim() ?? '';
    if (value.isEmpty) return const <dynamic, dynamic>{};
    try {
      final decoded = jsonDecode(value);
      return decoded is Map ? decoded : const <dynamic, dynamic>{};
    } catch (_) {
      return const <dynamic, dynamic>{};
    }
  }

  static dynamic _caseInsensitiveMapValue(Map<dynamic, dynamic> map, String key) {
    final direct = map[key];
    if (direct != null) return direct;
    final normalized = key.toLowerCase();
    for (final entry in map.entries) {
      if (entry.key?.toString().toLowerCase() == normalized) return entry.value;
    }
    return null;
  }

  static void _addPlayableUrl(List<String> urls, dynamic value) {
    final url = value?.toString().trim() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || !const {'http', 'https'}.contains(uri.scheme) || urls.contains(url)) return;
    urls.add(url);
  }

  static bool _isAudioOnlyVariant(String key, List<String> urls) {
    final token = key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (const {'ao', 'audio', 'audioonly'}.contains(token)) return true;
    if (urls.isEmpty) return false;
    return urls.every((url) {
      final uri = Uri.tryParse(url);
      final value = uri?.queryParameters['only_audio']?.toLowerCase();
      return value == '1' || value == 'true';
    });
  }

  /// Legacy map keys (FULL_HD1/HD1/SD2/SD1) and sdk_key keys
  /// (origin/hd/sd/ld) name the SAME tiers (official options
  /// name<->sdk_key, verified live 2026-12-21). Canonicalise so
  /// the menu never shows duplicate English+Chinese rows.
  static String _canonicalDouyinKey(String key) => switch (key.trim().toLowerCase()) {
    'full_hd1' || 'origion' || 'origin' => 'origin',
    'hd1' || 'hd' => 'hd',
    'sd2' || 'sd' => 'sd',
    'sd1' || 'ld' => 'ld',
    _ => key.trim().toLowerCase(),
  };

  static const _douyinFallbackLabels = <String, String>{
    'origin': '原画',
    'uhd': '蓝光',
    'hd': '超清',
    'sd': '高清',
    'ld': '标清',
    'md': '流畅',
  };

  static int _douyinQualityRank(String key) => switch (key.toUpperCase()) {
    'ORIGION' || 'ORIGIN' => 6000000,
    'FULL_HD1' || 'UHD' => 5000000,
    'HD1' || 'HD' => 4000000,
    'SD2' || 'SD' => 3000000,
    'SD1' || 'LD' => 2000000,
    'MD' => 1000000,
    _ => 0,
  };

  @override
  Future<List<String>> getPlayUrls({required LiveRoom detail, required LivePlayQuality quality}) async {
    final data = quality.data;
    return data is List ? data.map((url) => url.toString()).where((url) => url.isNotEmpty).toList(growable: false) : [];
  }

  // Long-play recovery state, per room: when the last recovery ran and
  // which tier it applied. A stall that returns soon after a recovery
  // means the current tier/line is not sustainable on this network, so
  // the next recovery steps one tier down instead of reopening the same
  // heavy line forever. Sustained playback (no recovery for
  // [recoveryResetWindow]) or a manual quality raise resets the ladder,
  // so the downgrade never oscillates back up on its own.
  static const Duration recoveryDowngradeWindow = Duration(minutes: 3);
  static const Duration recoveryResetWindow = Duration(minutes: 10);
  static final Map<String, ({DateTime at, String appliedId})> _recoveryState = {};

  @visibleForTesting
  static void resetRecoveryStateForTesting() {
    _recoveryState.clear();
    _flvFailureCounts.clear();
    _hlsStickyRooms.clear();
    _countedFlvFailures.clear();
    _manualSelectionRooms.clear();
  }

  // Per-room FLV adaptation for this viewing session. FLV is not
  // generally broken (5/6 measured rooms clean, 20s pulls complete);
  // one CDN node intermittently EOFs. First FLV failure recovers with
  // a fresh signed FLV URL (new node); a second FLV failure in the
  // same room sticks this viewing to same-tier HLS instead of
  // bouncing back to FLV and stalling again. Opening a room resets
  // its counters, so switching rooms starts from FLV again.
  static final Map<String, int> _flvFailureCounts = {};
  static final Set<String> _hlsStickyRooms = {};
  // The manager may call the recovery resolver twice for one stall
  // (fresh line, then advance line) with the same dead URL; count each
  // distinct failed URL once so one stall cannot trip stickiness alone.
  static final Map<String, Set<String>> _countedFlvFailures = {};

  static bool _isHlsUrl(String url) => (Uri.tryParse(url)?.path ?? '').toLowerCase().contains('.m3u8');

  /// Records that the line the player was on just failed. Called by the
  /// playback controller before recovery resolution, with the exact
  /// URL that stalled, so only real FLV failures count.
  static void noteLineFailure({required String webRid, required String? failedUrl}) {
    if (webRid.isEmpty || failedUrl == null || failedUrl.isEmpty || _isHlsUrl(failedUrl)) return;
    if (!(_countedFlvFailures[webRid] ??= <String>{}).add(failedUrl)) return;
    final count = (_flvFailureCounts[webRid] ?? 0) + 1;
    _flvFailureCounts[webRid] = count;
    if (count >= 2 && _hlsStickyRooms.add(webRid)) {
      CoreLog.d('douyin flv sticky-hls room=$webRid flvFailures=$count');
    }
  }

  static bool hlsSticky(String webRid) => _hlsStickyRooms.contains(webRid);

  @visibleForTesting
  static bool hlsStickyForTesting(String webRid) => hlsSticky(webRid);

  // Manual quality/line switches reuse the recovery resolver to get a
  // fresh signed URL; they are not stalls and must not trigger the
  // automatic downgrade or HLS stickiness. The controller marks the
  // room before a manual switch and the resolver consumes the mark.
  static final Set<String> _manualSelectionRooms = {};

  static void noteManualSelection(String webRid) {
    if (webRid.isEmpty) return;
    _manualSelectionRooms.add(webRid);
    _flvFailureCounts.remove(webRid);
    _hlsStickyRooms.remove(webRid);
    _countedFlvFailures.remove(webRid);
  }

  /// Orders recovery lines for the room's adaptation state: FLV first
  /// normally, HLS first once the room is sticky.
  @visibleForTesting
  static List<String> orderRecoveryUrls(String webRid, List<String> urls) {
    if (!_hlsStickyRooms.contains(webRid)) return urls;
    return <String>[...urls.where(_isHlsUrl), ...urls.where((url) => !_isHlsUrl(url))];
  }

  /// Picks the tier a recovery should open: the requested tier normally,
  /// one step below the last applied tier when recoveries keep recurring
  /// inside [recoveryDowngradeWindow]. [qualities] is high-to-low.
  @visibleForTesting
  static LivePlayQuality recoveryQualityFor({
    required List<LivePlayQuality> qualities,
    required String requestedId,
    required DateTime now,
    required ({DateTime at, String appliedId})? lastRecovery,
  }) {
    LivePlayQuality? byId(String id) {
      for (final quality in qualities) {
        if (quality.selectionId.toString() == id) return quality;
      }
      return null;
    }

    final requested = byId(requestedId) ?? qualities.first;
    if (lastRecovery == null) return requested;
    final sinceLast = now.difference(lastRecovery.at);
    if (sinceLast > recoveryResetWindow) return requested;
    final lastApplied = byId(lastRecovery.appliedId);
    if (lastApplied == null) return requested;
    // A manual raise above the last applied tier is the user taking
    // control again; respect it instead of dragging them back down.
    if (requested.sort > lastApplied.sort) return requested;
    if (sinceLast > recoveryDowngradeWindow) return requested;
    // Recurring stall: step below the lower of requested/last applied.
    final ceiling = requested.sort <= lastApplied.sort ? requested : lastApplied;
    for (final quality in qualities) {
      if (quality.sort < ceiling.sort) return quality;
    }
    return qualities.last;
  }

  /// Stall/EOF recovery: re-run the enter API for a fresh signed URL
  /// (and possibly a different CDN node) instead of reopening the dead
  /// line. The manager advances FLV -> HLS within the tier on its second
  /// attempt; recurring recoveries additionally step the tier down via
  /// [recoveryQualityFor] so long playback stays smooth.
  @override
  Future<LivePlayUrlResolution> resolvePlayUrlsForRecoveryRaw({
    required LiveRoom detail,
    required LivePlayQuality quality,
  }) async {
    final webRid = detail.roomId ?? '';
    final fresh = await getRoomDetailByWebRid(webRid);
    final qualities = parseStreamQualities(fresh.data);
    if (qualities.isEmpty) {
      CoreLog.d('douyin recovery room=$webRid no playable stream');
      return const LivePlayUrlResolution(urls: <String>[]);
    }
    final now = DateTime.now();
    final manual = _manualSelectionRooms.remove(webRid);
    final applied = manual
        ? qualities.firstWhere(
            (candidate) => candidate.selectionId.toString() == quality.selectionId.toString(),
            orElse: () => qualities.first,
          )
        : recoveryQualityFor(
            qualities: qualities,
            requestedId: quality.selectionId.toString(),
            now: now,
            lastRecovery: _recoveryState[webRid],
          );
    if (!manual) {
      _recoveryState[webRid] = (at: now, appliedId: applied.selectionId.toString());
    }
    final rawUrls = applied.data is List
        ? (applied.data as List).map((url) => url.toString()).where((url) => url.isNotEmpty).toList(growable: false)
        : const <String>[];
    final urls = orderRecoveryUrls(webRid, rawUrls);
    final protocols = urls
        .map((url) => (Uri.tryParse(url)?.path ?? '').toLowerCase().contains('.m3u8') ? 'hls' : 'flv')
        .join(',');
    CoreLog.d(
      'douyin recovery room=$webRid requested=${quality.selectionId} '
      'applied=${applied.selectionId} protocols=$protocols lines=${urls.length}',
    );
    return LivePlayUrlResolution(urls: urls, appliedQualityData: applied.selectionId, lineCodecs: applied.lineCodecs);
  }

  @override
  Future<List<LiveRoom>> searchRooms(String keyword, {int page = 1, int pageSize = 30}) async {
    return await DouyinSearch.search(keyword, page: page, pageSize: pageSize);
  }

  @override
  Future<List<LiveAnchorItem>> searchAnchors(String keyword, {int page = 1, int pageSize = 30}) async {
    throw Exception("抖音暂不支持搜索主播，请直接搜索直播间");
  }

  @override
  Future<bool> getLiveStatus({required String platform, required String roomId}) async {
    var result = await getRoomDetail(roomId: roomId, platform: platform);
    return result.status!;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({required String roomId}) {
    return Future.value(<LiveSuperChatMessage>[]);
  }

  //生成指定长度的16进制随机字符串
  String generateRandomString(int length) {
    var random = math.Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(16));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item.toRadixString(16));
    }
    return stringBuffer.toString();
  }

  /// Mirrors the numeric visitor-ID range produced by Douyin's current web
  /// client: 7.3e18 (inclusive) through 8e18 (exclusive).
  @visibleForTesting
  static String generateAnonymousUserUniqueId({math.Random? random}) {
    final source = random ?? math.Random.secure();
    final value = StringBuffer('7')..write(3 + source.nextInt(7));
    for (var i = 0; i < 17; i++) {
      value.write(source.nextInt(10));
    }
    return value.toString();
  }

  // 生成随机的数字
  int generateRandomNumber(int length) {
    var random = math.Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(10));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item);
    }
    return int.tryParse(stringBuffer.toString()) ?? math.Random().nextInt(1000000000);
  }
}
