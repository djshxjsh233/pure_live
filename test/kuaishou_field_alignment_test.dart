import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/site/kuaishou/kuaishou_site.dart';

void main() {
  group('Kuaishou official field alignment', () {
    test('category config parses dynamic roots', () {
      final roots = KuaishowSite.parseCategoryConfig({
        'data': [
          {'index': 1, 'type': 'HOT', 'name': '全部直播'},
          {'index': 2, 'type': 'WYJJ', 'name': 'PC端游'},
          {'index': 3, 'name': ''},
          'junk',
        ],
      });
      expect(roots.map((r) => (r.id, r.name)), [('1', '全部直播'), ('2', 'PC端游')]);
      expect(KuaishowSite.parseCategoryConfig(null), isEmpty);
    });

    test('live-info item uses caption as title and poster as cover', () {
      final room = KuaishowSite.parseLiveInfoRoom({
        'id': 'stream-1',
        'poster': 'https://live2.static.yximgs.com/live/game/screenshot/stream-1~123~1',
        'caption': '今晚冲分',
        'watchingCount': 73,
        'author': {
          'id': 'author1',
          'name': '主播甲',
          'description': '个人简介',
          'avatar': 'https://example.com/a.jpg',
          'living': false,
          'counts': {'fan': '1200'},
        },
        'gameInfo': {'id': 1001, 'name': '王者荣耀', 'poster': 'https://example.com/game.png'},
        'playUrls': [
          {
            'adaptationSet': {
              'representation': [
                {'name': '高清', 'level': 30, 'url': 'https://cdn.example/hd.flv'},
              ],
            },
          },
        ],
      });
      expect(room, isNotNull);
      expect(room!.roomId, 'author1');
      expect(room.title, '今晚冲分');
      expect(room.cover, endsWith('~1.jpg'));
      expect(room.area, '王者荣耀');
      expect(room.watching, '73');
      expect(room.followers, '1200');
      expect(room.introduction, '个人简介');
      expect(room.link, 'stream-1');
      expect(room.isLiveNow, isTrue);
    });

    test('live-info item tolerates missing author/gameInfo/poster', () {
      expect(KuaishowSite.parseLiveInfoRoom({'id': 'x'}), isNull);
      final room = KuaishowSite.parseLiveInfoRoom({
        'id': 'stream-2',
        'author': {'id': 'author2', 'name': '主播乙'},
      });
      expect(room!.cover, '');
      expect(room.title, '');
      expect(room.watching, '0');
    });

    test('initial state extraction survives semicolons inside strings', () {
      const html =
          '<script>window.__INITIAL_STATE__={"liveroom":{"playList":[{"liveStream":{"id":"s1","caption":"a;b;c"},"author":{"id":"u1","name":"n;1"},"gameInfo":{"name":"g"},"isLiving":true}]},"websocketUrls":[],"token":""}};window.__CAPTCHA_INFO__={};</script>';
      final json = KuaishowSite.parseInitialState(html);
      expect(json, isNotNull);
      final room = KuaishowSite.parseRoomDetail(json!, roomId: 'u1');
      expect(room.title, 'a;b;c');
      expect(room.nick, 'n;1');
      expect(room.isLiveNow, isTrue);
      expect(room.cover, '');
      expect(room.watching, '0');
    });

    test('rejected room payload is an error, not a blank offline room', () {
      final json = <String, dynamic>{
        'liveroom': {
          'websocketUrls': <dynamic>[],
          'token': '',
          'playList': [
            {
              'liveStream': <String, dynamic>{},
              'author': <String, dynamic>{},
              'gameInfo': <String, dynamic>{},
              'isLiving': false,
              'errorType': {'type': 2, 'title': '请求过快，请稍后重试', 'content': '浏览其他内容', 'url': '/'},
            },
          ],
        },
      };
      expect(() => KuaishowSite.parseRoomDetail(json, roomId: 'u1'), throwsStateError);
    });

    test('offline room with author still parses as offline', () {
      final json = <String, dynamic>{
        'liveroom': {
          'playList': [
            {
              'liveStream': <String, dynamic>{},
              'author': {'id': 'u9', 'name': '主播丙', 'description': '简介'},
              'gameInfo': {'name': '综合'},
              'isLiving': false,
            },
          ],
        },
      };
      final room = KuaishowSite.parseRoomDetail(json, roomId: 'u9');
      expect(room.liveStatus, LiveStatus.offline);
      expect(room.nick, '主播丙');
      expect(room.cover, '');
    });

    test('hidden quality representations are only a last resort', () {
      Map<String, dynamic> descriptor(List<Map<String, dynamic>> reps) => {
        'adaptationSet': {'representation': reps},
      };
      final qualities = KuaishowSite.parsePlayQualities([
        descriptor([
          {'name': '高清', 'level': 30, 'hidden': false, 'url': 'https://cdn.example/hd.flv'},
          {'name': '蓝光', 'level': 70, 'hidden': true, 'url': 'https://cdn.example/bluray.flv'},
        ]),
      ]);
      expect(qualities.map((q) => q.quality), ['高清']);

      final hiddenOnly = KuaishowSite.parsePlayQualities([
        descriptor([
          {'name': '蓝光', 'level': 70, 'hidden': true, 'url': 'https://cdn.example/bluray.flv'},
        ]),
      ]);
      expect(hiddenOnly, hasLength(1));
    });

    test('desktop identity is complete and self-consistent', () {
      final site = KuaishowSite();
      expect(site.headers['User-Agent'], KuaishowSite.desktopUserAgent);
      expect(KuaishowSite.desktopUserAgent, contains('Chrome/140.0.0.0'));
      expect(site.headers['sec-ch-ua'], contains('"Google Chrome";v="140"'));
      expect(site.headers['sec-ch-ua-platform'], '"macOS"');
      expect(site.headers['sec-ch-ua-mobile'], '?0');
      expect(site.headers['Accept-Language'], contains('zh-CN'));
    });
  });
}
