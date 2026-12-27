import 'dart:convert';

import 'package:pure_live/common/index.dart';
import 'package:pure_live/core/common/core_log.dart';
import 'package:pure_live/core/common/http_client.dart';
import 'package:pure_live/core/site/douyin/douyin_audience.dart';
import 'package:pure_live/core/utils/douyin/douyin_utils.dart';

class DouyinSearch {
  static const String host = 'https://live.douyin.com';
  // Same browser identity the signed params claim (Chrome/134); the old
  // Chrome/120 UA disagreed with browser_version in the a_bogus query.
  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

  static const Map<String, dynamic> defaultHeaders = {
    'User-Agent': userAgent,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
  };

  static String _cookie = '';
  static Future<String>? _cookieRequest;
  static String _configuredCookieSnapshot = '';
  static DateTime? _anonymousCookieAt;
  static DateTime? _loginWallAt;

  /// Anonymous search answers status_code 2483 (login wall). Cache that
  /// verdict briefly so repeat searches go straight to the partition /
  /// live-scan fallback instead of burning two signed requests each time.
  static const Duration loginWallTtl = Duration(minutes: 10);
  static const Duration anonymousCookieTtl = Duration(minutes: 30);

  /// Test seam: drops the cached cookie so the next lookup re-reads settings.
  @visibleForTesting
  static void resetCookieCacheForTesting() {
    _cookie = '';
    _cookieRequest = null;
    _configuredCookieSnapshot = '';
    _anonymousCookieAt = null;
    _loginWallAt = null;
  }

  @visibleForTesting
  static bool loginWallFreshForTesting(DateTime? seenAt, DateTime now) =>
      seenAt != null && now.difference(seenAt) >= Duration.zero && now.difference(seenAt) < loginWallTtl;

  /// Test seam: the headers a search request would carry right now.
  @visibleForTesting
  static Future<Map<String, dynamic>> headersForTesting(String keyword) => _getHeaders(keyword);

  static Future<String> _getCookie() async {
    // The configured account cookie is re-read on every search: logging in
    // (web login or paste) while the process stays alive must take effect
    // immediately. The previous early return kept serving the anonymous
    // ttwid fetched before login, so search stayed "please log in" (2483)
    // until the app restarted.
    final configuredCookie = SettingsService.to.cookieManager.douyinCookie.v.trim();

    if (configuredCookie.isNotEmpty) {
      _configuredCookieSnapshot = configuredCookie;
      _cookie = configuredCookie;
      // Logging in lifts the anonymous login wall immediately.
      _loginWallAt = null;
      return _cookie;
    }

    // A user may clear the account cookie while the process stays alive. Do
    // not keep searching with the old authenticated session.
    if (_configuredCookieSnapshot.isNotEmpty) {
      _configuredCookieSnapshot = '';
      _cookie = '';
    }

    final cookieFresh =
        _anonymousCookieAt != null && DateTime.now().difference(_anonymousCookieAt!) < anonymousCookieTtl;
    if (_cookie.isNotEmpty && cookieFresh) {
      return _cookie;
    }

    try {
      final cookie = await (_cookieRequest ??= _fetchCookie());
      _cookieRequest = null;

      if (cookie.isNotEmpty) {
        _cookie = cookie;
        _anonymousCookieAt = DateTime.now();
      }

      return _cookie;
    } catch (e) {
      _cookieRequest = null;
      CoreLog.error(e);
      return '';
    }
  }

  static Future<String> _fetchCookie() async {
    try {
      final response = await HttpClient.instance.get(
        host,
        queryParameters: const {'from_nav': '1'},
        header: defaultHeaders,
      );

      final setCookieValues = response.headers.map['set-cookie'] ?? const <String>[];

      final cookies = <String>[];

      for (final value in setCookieValues) {
        final cookie = value.split(';').first.trim();

        if (cookie.startsWith('ttwid=') ||
            cookie.startsWith('UIFID_TEMP=') ||
            cookie.startsWith('__ac_nonce=') ||
            cookie.startsWith('msToken=')) {
          cookies.add(cookie);
        }
      }

      return cookies.join('; ');
    } catch (e) {
      CoreLog.error(e);
      return '';
    }
  }

  static Future<Map<String, dynamic>> _getHeaders(String keyword) async {
    final cookie = await _getCookie();

    return {
      ...defaultHeaders,
      'Referer': 'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}?source=switch_tab&type=live',
      'Origin': 'https://www.douyin.com',
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'same-origin',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  /// The web aweme search endpoints reject anonymous visitors without the
  /// same `a_bogus` / `msToken` signature the room enter API uses. Route
  /// them through [DouyinUtils.buildRequestUrl] so a fresh anonymous ttwid
  /// session still returns search cards instead of a 2483/empty risk-control
  /// answer.
  static Future<dynamic> _getSignedSearchJson(String baseUrl, Map<String, dynamic> params, String keyword) async {
    final headers = await _getHeaders(keyword);
    final signedUrl = DouyinUtils.buildRequestUrl(baseUrl, params);
    return HttpClient.instance.getJson(signedUrl, header: headers);
  }

  /// Test seam: expose the signed request URL without touching the network.
  @visibleForTesting
  static String signedUrlForTesting(String baseUrl, Map<String, dynamic> params) =>
      DouyinUtils.buildRequestUrl(baseUrl, params);

  static String _firstNonEmpty(List<dynamic> values) {
    for (final value in values) {
      if (value == null) continue;

      final text = value.toString();

      if (text.isNotEmpty) {
        return text;
      }
    }

    return '';
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }

    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }

    return null;
  }

  static dynamic _mapValue(dynamic value, String key) {
    final map = _asMap(value);
    return map?[key];
  }

  static Map<String, dynamic>? _parseRawLiveData(dynamic item) {
    final itemMap = _asMap(item);

    if (itemMap == null) {
      return null;
    }

    final candidates = <dynamic>[
      _mapValue(_mapValue(itemMap, 'lives'), 'rawdata'),
      _mapValue(_mapValue(itemMap, 'lives'), 'raw_data'),
      _mapValue(_mapValue(itemMap, 'live'), 'rawdata'),
      _mapValue(_mapValue(itemMap, 'live_info'), 'rawdata'),
      _mapValue(_mapValue(_mapValue(itemMap, 'aweme_info'), 'live_info'), 'rawdata'),
      _mapValue(_mapValue(itemMap, 'data'), 'rawdata'),
      itemMap['rawdata'],
      itemMap['lives'],
      itemMap['live'],
      itemMap['live_info'],
      _mapValue(_mapValue(itemMap, 'aweme_info'), 'live_info'),
      itemMap['aweme_info'],
      itemMap['data'],
      itemMap,
    ];

    for (final candidate in candidates) {
      if (candidate is String) {
        try {
          final decoded = jsonDecode(candidate);

          if (decoded is Map) {
            return Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      } else {
        final map = _asMap(candidate);

        if (map != null) {
          return map;
        }
      }
    }

    return null;
  }

  static LiveRoom? _normalizeSearchItem(Map<String, dynamic>? raw, {Map<String, dynamic>? fallback}) {
    if (raw == null) {
      return null;
    }

    fallback ??= {};

    final room = _asMap(raw['room']) ?? {};
    final owner = _asMap(raw['owner']) ?? {};
    final roomOwner = _asMap(room['owner']) ?? {};

    final roomId = _firstNonEmpty([
      raw['id_str'],
      raw['room_id_str'],
      room['id_str'],
      room['id'],
      raw['room_id'],
      raw['roomId'],
    ]);

    if (roomId.isEmpty) {
      return null;
    }

    final webRid = _firstNonEmpty([owner['web_rid'], raw['web_rid'], roomOwner['web_rid']]);

    final nickname = _firstNonEmpty([owner['nickname'], raw['nickname'], roomOwner['nickname'], fallback['nickname']]);

    final title = _firstNonEmpty([raw['title'], room['title'], fallback['title'], nickname]);

    final cover = _asMap(raw['cover']);
    final roomCover = _asMap(room['cover']);
    final avatarLarge = _asMap(owner['avatar_large']);
    final avatarThumb = _asMap(owner['avatar_thumb']);

    final coverList = roomCover?['url_list'];
    final rawCoverList = cover?['url_list'];
    final avatarList = avatarLarge?['url_list'];
    final avatarThumbList = avatarThumb?['url_list'];

    String getFirstUrl(dynamic value) {
      if (value is List && value.isNotEmpty) {
        return value.first?.toString() ?? '';
      }

      return '';
    }

    final pic = _firstNonEmpty([
      getFirstUrl(avatarList),
      getFirstUrl(rawCoverList),
      getFirstUrl(coverList),
      raw['cover_url'],
    ]);

    final roomOnline = douyinOnlineViewers(room);
    final onlineViewers = roomOnline.isNotEmpty ? roomOnline : douyinOnlineViewers(raw);
    final roomTotal = douyinTotalViewers(room);
    final totalViewers = roomTotal.isNotEmpty ? roomTotal : douyinTotalViewers(raw);
    final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

    String? tagText;

    final partitionRoadMap = room['partition_road_map'];

    if (partitionRoadMap is List && partitionRoadMap.isNotEmpty) {
      final firstPartition = _asMap(partitionRoadMap.first);

      tagText = firstPartition?['title']?.toString();
    }

    tagText = _firstNonEmpty([raw['video_feed_tag'], tagText, _mapValue(raw['partition'], 'title'), fallback['tag']]);

    final status =
        (raw['status'] is num ? (raw['status'] as num).toInt() : int.tryParse(raw['status']?.toString() ?? '') ?? 0) ==
        2;

    // No usable web_rid: drop the card instead of keying it by the
    // one-session internal room id, which cannot be reopened as a
    // web_rid and poisons favorites/history identity (Easy-live parity).
    final fallbackWebRid = _firstNonEmpty([fallback['web_rid']]);
    final realWebRid = webRid.isNotEmpty ? webRid : fallbackWebRid;
    if (realWebRid.isEmpty) return null;

    final avatar = _firstNonEmpty([getFirstUrl(avatarThumbList), getFirstUrl(avatarList)]);

    return LiveRoom(
      roomId: realWebRid,
      title: title,
      cover: pic,
      nick: nickname.isNotEmpty ? nickname : '抖音直播',
      avatar: avatar,
      platform: Sites.douyinSite,
      area: tagText,
      status: status,
      liveStatus: status ? LiveStatus.live : LiveStatus.offline,
      watching: nativeAudience,
      totalViewers: totalViewers,
      onlineViewers: onlineViewers,
      audienceMetricType: totalViewers.isNotEmpty ? AudienceMetricType.totalViewers : AudienceMetricType.onlineViewers,
      link: 'https://live.douyin.com/$realWebRid',
    );
  }

  static List<LiveRoom> _extractSearchVideos(dynamic payload) {
    // The live-search endpoint returns data as a list; the general
    // endpoint has also answered with a map carrying lives/list.
    if (payload is Map) {
      payload = payload['lives'] ?? payload['list'];
    }
    if (payload is! List) {
      return [];
    }

    final result = <LiveRoom>[];
    final seen = <String>{};

    for (final item in payload) {
      final raw = _parseRawLiveData(item);

      final itemMap = _asMap(item) ?? {};

      final room = _normalizeSearchItem(
        raw,
        fallback: {
          'nickname': itemMap['nickname'],
          'title': itemMap['title'] ?? itemMap['desc'],
          'tag': itemMap['search_keyword'],
        },
      );

      if (room == null) {
        continue;
      }

      if (seen.contains(room.roomId)) {
        continue;
      }

      seen.add(room.roomId!);
      result.add(room);
    }

    return result;
  }

  @visibleForTesting
  static List<LiveRoom> parseSearchPayloadForTesting(dynamic payload) => _extractSearchVideos(payload);

  static Future<(List<LiveRoom>, int)> _searchByLiveApi(String keyword, int page, int pageSize) async {
    final count = pageSize.clamp(1, 50).toInt();
    final offset = count * (page - 1);

    final params = {
      'device_platform': 'webapp',
      'aid': '6383',
      'channel': 'channel_pc_web',
      'search_channel': 'aweme_live',
      'search_source': 'switch_tab',
      'query_correct_type': '1',
      'need_filter_settings': '1',
      'list_type': 'single',
      'keyword': keyword,
      'offset': offset.toString(),
      'count': count.toString(),
      'os_version': '10',
    };

    final result = await _getSignedSearchJson('https://www.douyin.com/aweme/v1/web/live/search/', params, keyword);

    if (result is! Map) return (const <LiveRoom>[], -1);
    final statusCode = int.tryParse(result['status_code']?.toString() ?? '') ?? -1;
    if (statusCode != 0) return (const <LiveRoom>[], statusCode);
    return (_extractSearchVideos(result['data']), 0);
  }

  static Future<(List<LiveRoom>, int)> _searchByGeneralApi(String keyword, int page, int pageSize) async {
    final count = pageSize.clamp(1, 50).toInt();
    final offset = count * (page - 1);

    final params = {
      'device_platform': 'webapp',
      'aid': '6383',
      'channel': 'channel_pc_web',
      'search_channel': 'aweme_live',
      'keyword': keyword,
      'offset': offset.toString(),
      'count': count.toString(),
      'os_version': '10',
    };

    final result = await _getSignedSearchJson(
      'https://www.douyin.com/aweme/v1/web/general/search/stream/',
      params,
      keyword,
    );

    if (result is! Map) return (const <LiveRoom>[], -1);
    final statusCode = int.tryParse(result['status_code']?.toString() ?? '') ?? -1;
    if (statusCode != 0) return (const <LiveRoom>[], statusCode);
    return (_extractSearchVideos(result['data']), 0);
  }

  static Future<List<LiveRoom>> _searchByPartition(String keyword, int page, int pageSize) async {
    final headers = await _getHeaders(keyword);

    final result = await HttpClient.instance.getJson(
      'https://live.douyin.com/webcast/web/partition/search/',
      queryParameters: {'keyword': keyword, 'aid': '6383'},
      header: headers,
    );

    if (result is! Map) return [];

    final data = _asMap(result['data']);

    final partitions = data?['SearchResult'];

    if (partitions is! List || partitions.isEmpty) {
      return [];
    }

    final merged = <LiveRoom>[];
    final seen = <String>{};

    for (var i = 0; i < partitions.length && i < 3; i++) {
      final partitionItem = _asMap(partitions[i]);

      if (partitionItem == null) {
        continue;
      }

      final partition = _asMap(partitionItem['partition']);

      if (partition == null) {
        continue;
      }

      final partitionId = partition['id_str']?.toString();
      final partitionType = partition['type'];

      if (partitionId == null || partitionId.isEmpty || partitionType == null) {
        continue;
      }

      try {
        final rooms = await _getPartitionRooms(partitionId, partitionType.toString(), page: page, pageSize: pageSize);

        for (final room in rooms) {
          if (seen.contains(room.roomId)) {
            continue;
          }

          seen.add(room.roomId!);

          if (room.area == null || room.area!.isEmpty) {
            merged.add(room.copyWith(area: partition['title']?.toString() ?? keyword));
          } else {
            merged.add(room);
          }

          if (merged.length >= pageSize) {
            return merged;
          }
        }
      } catch (e) {
        CoreLog.error(e);
      }
    }

    return merged;
  }

  static Future<List<LiveRoom>> _getPartitionRooms(
    String partition,
    String partitionType, {
    required int page,
    required int pageSize,
  }) async {
    final count = pageSize.clamp(1, 50).toInt();
    final params = {
      'aid': '6383',
      'app_name': 'douyin_web',
      'live_id': '1',
      'device_platform': 'web',
      'language': 'zh-CN',
      'browser_language': 'zh-CN',
      'browser_platform': 'Win32',
      'browser_name': 'Chrome',
      'browser_version': '120.0.0.0',
      'partition': partition,
      'partition_type': partitionType,
      'count': count.toString(),
      'offset': ((page - 1) * count).toString(),
      'cookie_enabled': 'true',
      'screen_width': '1920',
      'screen_height': '1080',
    };

    final headers = await _getHeaders('');

    final urls = [
      'https://live.douyin.com/webcast/web/partition/detail/room/v2/',
      'https://webcast.amemv.com/webcast/web/partition/detail/room/v2/',
    ];

    for (final url in urls) {
      try {
        final result = await HttpClient.instance.getJson(url, queryParameters: params, header: headers);

        if (result['status_code'] != 0) {
          continue;
        }

        final data = _asMap(result['data']);
        final list = data?['data'];

        if (list is! List || list.isEmpty) {
          continue;
        }

        final rooms = <LiveRoom>[];

        for (final item in list) {
          final itemMap = _asMap(item);

          if (itemMap == null) {
            continue;
          }

          final room = _asMap(itemMap['room']);

          if (room == null) {
            continue;
          }

          final owner = _asMap(room['owner']) ?? {};
          final cover = _asMap(room['cover']) ?? {};
          final avatar = _asMap(owner['avatar_thumb']) ?? {};
          final coverList = cover['url_list'];
          final avatarList = avatar['url_list'];

          final coverUrl = coverList is List && coverList.isNotEmpty ? coverList.first.toString() : '';

          final avatarUrl = avatarList is List && avatarList.isNotEmpty ? avatarList.first.toString() : '';

          final webRid = _firstNonEmpty([itemMap['web_rid'], owner['web_rid']]);

          final roomId = room['id_str']?.toString();

          if (roomId == null || roomId.isEmpty) {
            continue;
          }

          final rid = webRid.isNotEmpty ? webRid : roomId;

          final totalViewers = douyinTotalViewers(room);
          final onlineViewers = douyinOnlineViewers(room);
          final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

          rooms.add(
            LiveRoom(
              roomId: rid,
              title: room['title']?.toString() ?? '',
              cover: coverUrl,
              nick: owner['nickname']?.toString() ?? '',
              avatar: avatarUrl,
              platform: Sites.douyinSite,
              area: itemMap['tag_name']?.toString() ?? '',
              status: true,
              liveStatus: LiveStatus.live,
              watching: nativeAudience,
              totalViewers: totalViewers,
              onlineViewers: onlineViewers,
              audienceMetricType: totalViewers.isNotEmpty
                  ? AudienceMetricType.totalViewers
                  : AudienceMetricType.onlineViewers,
              link: 'https://live.douyin.com/$rid',
            ),
          );
        }

        return rooms;
      } catch (e) {
        CoreLog.error(e);
      }
    }

    return [];
  }

  static Future<List<LiveRoom>> search(String keyword, {int page = 1, int pageSize = 30}) async {
    final kw = keyword.trim();
    final normalizedPage = page < 1 ? 1 : page;
    final normalizedPageSize = pageSize.clamp(1, 50).toInt();

    if (kw.isEmpty) {
      return [];
    }

    try {
      // Signed index first, unless a recent 2483 login-wall verdict is
      // still fresh. On 2483 the second endpoint answers the same wall,
      // so skip it and go straight to partition/live-scan fallback.
      if (!loginWallFreshForTesting(_loginWallAt, DateTime.now())) {
        var anyEndpointOk = false;
        for (final endpoint in [_searchByLiveApi, _searchByGeneralApi]) {
          try {
            final (rooms, statusCode) = await endpoint(kw, normalizedPage, normalizedPageSize);
            CoreLog.d('douyin search keyword=$kw status=$statusCode hits=${rooms.length}');
            if (statusCode == 0) anyEndpointOk = true;
            if (rooms.isNotEmpty) return rankSearchResults(rooms, kw);
            if (statusCode == 2483) {
              if (!anyEndpointOk) _loginWallAt = DateTime.now();
              break;
            }
          } catch (e) {
            CoreLog.error(e);
          }
        }
      } else {
        CoreLog.d('douyin search keyword=$kw login-wall cached, fallback only');
      }

      final partitionRooms = await _searchByPartition(kw, normalizedPage, normalizedPageSize);
      if (partitionRooms.isNotEmpty) {
        return rankSearchResults(partitionRooms, kw);
      }

      // Douyin's keyword search API answers anonymous visitors with
      // status_code 2483 ("please log in first"), even with a fresh ttwid
      // and even for a streamer who is live right now. Without this
      // fallback every streamer/title search on Douyin returns nothing.
      // Scan the public hot-live feed and match nickname/title locally,
      // exact match first, then prefix, then fuzzy contains.
      return await _searchByLiveScan(kw, normalizedPageSize);
    } catch (e) {
      CoreLog.error(e);
      return [];
    }
  }

  /// Match score for the live-scan fallback; higher is better.
  /// Exact nickname > nickname prefix > nickname contains >
  /// exact title > title prefix > title contains.
  @visibleForTesting
  static int liveScanScore(LiveRoom room, String keyword) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return 0;
    final nick = (room.nick ?? '').trim().toLowerCase();
    final title = (room.title ?? '').trim().toLowerCase();
    if (nick == query) return 100;
    if (nick.startsWith(query)) return 80;
    if (nick.contains(query)) return 60;
    if (title == query) return 50;
    if (title.startsWith(query)) return 40;
    if (title.contains(query)) return 30;
    return 0;
  }

  /// Exact nickname/title first for index and partition results too,
  /// keeping every hit (unlike the live-scan ranker, which filters).
  @visibleForTesting
  static List<LiveRoom> rankSearchResults(List<LiveRoom> rooms, String keyword) {
    final scored = <(int, int, LiveRoom)>[
      for (var i = 0; i < rooms.length; i++) (liveScanScore(rooms[i], keyword), i, rooms[i]),
    ];
    scored.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
    });
    return scored.map((entry) => entry.$3).toList(growable: false);
  }

  @visibleForTesting
  static List<LiveRoom> rankLiveScanMatches(Iterable<LiveRoom> rooms, String keyword) {
    final scored = <(int, int, LiveRoom)>[];
    var index = 0;
    for (final room in rooms) {
      final score = liveScanScore(room, keyword);
      if (score > 0) scored.add((score, index, room));
      index++;
    }
    scored.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
    });
    return scored.map((entry) => entry.$3).toList(growable: false);
  }

  /// Parses one hot-feed payload into rooms for the live-scan fallback.
  @visibleForTesting
  static List<LiveRoom> parseFeedRoomsForTesting(dynamic payload) {
    final root = _asMap(payload);
    if (root == null) return const [];
    dynamic rawRooms = root['data'];
    if (rawRooms is Map) rawRooms = rawRooms['data'];
    if (rawRooms is! List) return const [];
    final rooms = <LiveRoom>[];
    final seen = <String>{};
    for (final item in rawRooms) {
      final envelope = _asMap(item);
      if (envelope == null) continue;
      final raw = _parseRawLiveData(envelope);
      final room = _normalizeSearchItem(
        raw,
        fallback: {'nickname': envelope['nickname'], 'title': envelope['title'], 'web_rid': envelope['web_rid']},
      );
      if (room == null || room.roomId == null || !seen.add(room.roomId!)) continue;
      rooms.add(room);
    }
    return rooms;
  }

  static Future<List<LiveRoom>> _searchByLiveScan(String keyword, int pageSize) async {
    final headers = await _getHeaders(keyword);
    final params = {
      'aid': '6383',
      'app_name': 'douyin_web',
      'need_map': '1',
      'is_draw': '1',
      'inner_from_drawer': '0',
      'enter_source': 'web_homepage_hot_web_live_card',
      'source_key': 'web_homepage_hot_web_live_card',
    };
    // The feed rotates rooms between calls; a few parallel pulls widen the
    // net so a currently-live streamer is likely to be in the scan.
    final payloads = await Future.wait(
      List.generate(48, (_) async {
        try {
          return await HttpClient.instance.getJson(
            'https://live.douyin.com/webcast/feed/',
            queryParameters: params,
            header: headers,
          );
        } catch (e) {
          CoreLog.error(e);
          return const <String, dynamic>{};
        }
      }),
    );
    final byId = <String, LiveRoom>{};
    for (final payload in payloads) {
      for (final room in parseFeedRoomsForTesting(payload)) {
        byId.putIfAbsent(room.roomId!, () => room);
      }
    }
    return rankLiveScanMatches(byId.values, keyword).take(pageSize).toList(growable: false);
  }
}
