import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/sites.dart';
import 'package:pure_live/core/site/douyin/douyin_search.dart';

void main() {
  test('parses live-search rawdata and keeps a stable room identity', () {
    final rooms = DouyinSearch.parseSearchPayloadForTesting([
      {
        'lives': {
          'rawdata': jsonEncode({
            'id_str': 'internal-room-id',
            'status': 2,
            'title': '三角洲行动',
            'owner': {
              'nickname': '主播',
              'web_rid': 'stable-web-rid',
              'avatar_thumb': {
                'url_list': ['https://example.com/avatar.webp'],
              },
            },
            'cover': {
              'url_list': ['https://example.com/cover.webp'],
            },
            'room_view_stats': {'user_count': 321},
          }),
        },
      },
    ]);

    expect(rooms, hasLength(1));
    expect(rooms.single.roomId, 'stable-web-rid');
    expect(rooms.single.link, 'https://live.douyin.com/stable-web-rid');
    expect(rooms.single.liveStatus, LiveStatus.live);
    expect(rooms.single.onlineViewers, '321');
  });

  test('prefers web_rid and removes duplicate search cards', () {
    Map<String, dynamic> item() => {
      'rawdata': jsonEncode({
        'id_str': 'session-id',
        'status': 2,
        'title': '直播标题',
        'owner': {'nickname': '主播', 'web_rid': 'stable-web-rid'},
      }),
    };

    final rooms = DouyinSearch.parseSearchPayloadForTesting([item(), item()]);

    expect(rooms, hasLength(1));
    expect(rooms.single.roomId, 'stable-web-rid');
  });

  test('live-scan fallback ranks exact nickname above fuzzy title matches', () {
    LiveRoom room(String id, String nick, String title) =>
        LiveRoom(roomId: id, nick: nick, title: title, platform: 'douyin', status: true);
    final ranked = DouyinSearch.rankLiveScanMatches([
      room('1', '别人', '金木的直播间'),
      room('2', '金木大魔王', '恐怖游戏'),
      room('3', '金木', '王者荣耀'),
      room('4', '无关主播', '无关标题'),
    ], '金木');
    expect(ranked.map((r) => r.roomId).toList(), ['3', '2', '1']);
  });

  test('live-scan fallback parses hot-feed envelopes into live rooms', () {
    final rooms = DouyinSearch.parseFeedRoomsForTesting({
      'data': [
        {
          'web_rid': 'abc123',
          'data': {
            'id_str': 'internal-1',
            'status': 2,
            'title': '正在直播的标题',
            'owner': {'nickname': '在播主播', 'web_rid': 'abc123'},
          },
        },
      ],
    });
    expect(rooms, hasLength(1));
    expect(rooms.single.nick, '在播主播');
    expect(rooms.single.roomId, 'abc123');
    expect(rooms.single.liveStatus, LiveStatus.live);
  });

  test('signed search URL adds a_bogus and msToken and keeps query params', () {
    final url = DouyinSearch.signedUrlForTesting('https://www.douyin.com/aweme/v1/web/live/search/', const {
      'keyword': '金木',
      'offset': '0',
      'count': '30',
      'aid': '6383',
    });
    final uri = Uri.parse(url);
    expect(uri.host, 'www.douyin.com');
    expect(uri.path, '/aweme/v1/web/live/search/');
    expect(uri.queryParameters['keyword'], '金木');
    expect(uri.queryParameters['offset'], '0');
    expect(uri.queryParameters['count'], '30');
    expect(uri.queryParameters.containsKey('a_bogus'), isTrue);
    expect(uri.queryParameters.containsKey('msToken'), isTrue);
  });

  Map<String, dynamic> roomCard({
    required String id,
    required String nick,
    required String title,
    String? webRid,
    String viewers = '321',
  }) {
    return {
      'lives': {
        'rawdata': jsonEncode({
          'id_str': id,
          'status': 2,
          'title': title,
          'web_rid': webRid,
          'owner': {'nickname': nick, 'web_rid': webRid},
          'cover': {
            'url_list': ['https://example.com/cover-$id.webp'],
          },
          'room_view_stats': {'user_count': int.tryParse(viewers)},
        }),
      },
    };
  }

  test('parses multiple live rooms: nickname samples, room ids and field match', () {
    final rooms = DouyinSearch.parseSearchPayloadForTesting([
      roomCard(id: 'r1', nick: '主播A', title: '王者上分', webRid: 'web-a', viewers: '120'),
      roomCard(id: 'r2', nick: '主播B', title: '恐怖游戏夜', webRid: 'web-b', viewers: '456'),
      roomCard(id: 'r3', nick: '主播C', title: '美食探店', webRid: 'web-c', viewers: '78'),
      // Duplicate card for the same room must collapse to one entry.
      roomCard(id: 'r2', nick: '主播B', title: '恐怖游戏夜', webRid: 'web-b', viewers: '456'),
    ]);

    expect(rooms, hasLength(3));
    final byRid = {for (final r in rooms) r.roomId!: r};

    expect(byRid['web-a']!.nick, '主播A');
    expect(byRid['web-a']!.title, '王者上分');
    expect(byRid['web-b']!.onlineViewers, '456');
    expect(byRid['web-c']!.link, 'https://live.douyin.com/web-c');
    expect(byRid.values.every((r) => r.platform == Sites.douyinSite), isTrue);
    expect(byRid.values.every((r) => r.liveStatus == LiveStatus.live), isTrue);
  });

  test('returns empty list for non-list payloads and null room data', () {
    expect(DouyinSearch.parseSearchPayloadForTesting(null), isEmpty);
    expect(DouyinSearch.parseSearchPayloadForTesting('not-a-list'), isEmpty);
    expect(DouyinSearch.parseSearchPayloadForTesting(<Map<String, dynamic>>[]), isEmpty);
  });

  test('general search stream endpoint signs with the same a_bogus/msToken scheme', () {
    final url = DouyinSearch.signedUrlForTesting('https://www.douyin.com/aweme/v1/web/general/search/stream/', const {
      'keyword': '主播C',
      'offset': '0',
      'count': '30',
    });
    final uri = Uri.parse(url);
    expect(uri.path, '/aweme/v1/web/general/search/stream/');
    expect(uri.queryParameters['keyword'], '主播C');
    expect(uri.queryParameters.containsKey('a_bogus'), isTrue);
    expect(uri.queryParameters.containsKey('msToken'), isTrue);
  });
}
