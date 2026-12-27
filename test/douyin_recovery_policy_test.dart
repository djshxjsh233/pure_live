import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/site/douyin/douyin_search.dart';
import 'package:pure_live/core/site/douyin/douyin_site.dart';
import 'package:pure_live/core/sites.dart';
import 'package:pure_live/model/live_play_quality.dart';
import 'package:pure_live/modules/live_play/controllers/player_controller.dart';

LivePlayQuality tier(String id, int sort) => LivePlayQuality(quality: id, id: id, sort: sort, data: const <String>[]);

void main() {
  final qualities = [tier('origin', 6000000), tier('hd', 4000000), tier('sd', 3000000), tier('ld', 2000000)];
  final now = DateTime(2026, 12, 27, 22);

  group('Douyin recovery quality ladder', () {
    test('first recovery keeps the requested tier', () {
      final applied = DouyinSite.recoveryQualityFor(
        qualities: qualities,
        requestedId: 'hd',
        now: now,
        lastRecovery: null,
      );
      expect(applied.selectionId, 'hd');
    });

    test('recurring stall inside the window steps one tier down', () {
      final applied = DouyinSite.recoveryQualityFor(
        qualities: qualities,
        requestedId: 'hd',
        now: now,
        lastRecovery: (at: now.subtract(const Duration(minutes: 1)), appliedId: 'hd'),
      );
      expect(applied.selectionId, 'sd');
    });

    test('sustained playback resets the ladder', () {
      final applied = DouyinSite.recoveryQualityFor(
        qualities: qualities,
        requestedId: 'hd',
        now: now,
        lastRecovery: (at: now.subtract(const Duration(minutes: 11)), appliedId: 'sd'),
      );
      expect(applied.selectionId, 'hd');
    });

    test('manual raise above last applied tier is respected', () {
      final applied = DouyinSite.recoveryQualityFor(
        qualities: qualities,
        requestedId: 'origin',
        now: now,
        lastRecovery: (at: now.subtract(const Duration(minutes: 1)), appliedId: 'sd'),
      );
      expect(applied.selectionId, 'origin');
    });

    test('ladder floors at the lowest tier', () {
      final applied = DouyinSite.recoveryQualityFor(
        qualities: qualities,
        requestedId: 'ld',
        now: now,
        lastRecovery: (at: now.subtract(const Duration(minutes: 1)), appliedId: 'ld'),
      );
      expect(applied.selectionId, 'ld');
    });
  });

  group('Douyin FLV adaptation', () {
    setUp(DouyinSite.resetRecoveryStateForTesting);

    test('second FLV failure sticks the room to HLS-first recovery lines', () {
      const urls = ['http://cdn.test/a.flv', 'http://cdn.test/a.m3u8'];
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=1');
      expect(DouyinSite.hlsStickyForTesting('room1'), isFalse);
      expect(DouyinSite.orderRecoveryUrls('room1', urls), urls);
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=2');
      expect(DouyinSite.hlsStickyForTesting('room1'), isTrue);
      expect(DouyinSite.orderRecoveryUrls('room1', urls), [urls.last, urls.first]);
      // Other rooms are unaffected.
      expect(DouyinSite.orderRecoveryUrls('room2', urls), urls);
    });

    test('same dead FLV URL counted once across resolver retries', () {
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=1');
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=1');
      expect(DouyinSite.hlsStickyForTesting('room1'), isFalse);
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=2');
      expect(DouyinSite.hlsStickyForTesting('room1'), isTrue);
    });

    test('HLS failures do not count toward FLV stickiness', () {
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.m3u8');
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.m3u8');
      expect(DouyinSite.hlsStickyForTesting('room1'), isFalse);
    });

    test('manual selection clears stickiness', () {
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=1');
      DouyinSite.noteLineFailure(webRid: 'room1', failedUrl: 'http://cdn.test/a.flv?sign=2');
      expect(DouyinSite.hlsStickyForTesting('room1'), isTrue);
      DouyinSite.noteManualSelection('room1');
      expect(DouyinSite.hlsStickyForTesting('room1'), isFalse);
    });
  });

  group('Douyin default quality cap', () {
    test('default stops at hd even when preference is higher', () {
      expect(capDouyinDefaultQualityIndex(siteId: Sites.douyinSite, qualities: qualities, index: 0), 1);
      expect(capDouyinDefaultQualityIndex(siteId: Sites.douyinSite, qualities: qualities, index: 2), 2);
    });

    test('other platforms are not capped', () {
      expect(capDouyinDefaultQualityIndex(siteId: 'bilibili', qualities: qualities, index: 0), 0);
    });
  });

  group('Douyin codec evidence', () {
    test('v_codec 264 tags FLV lines avc, not hevc', () {
      final parsed = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'options': {
              'qualities': [
                {'name': '超清', 'sdk_key': 'hd', 'v_codec': '264', 'v_bit_rate': 6000000},
              ],
            },
          },
        },
        'flv_pull_url': {'HD1': 'http://cdn.test/hd.flv'},
        'hls_pull_url_map': {'HD1': 'http://cdn.test/hd.m3u8'},
      });
      expect(parsed.single.data, ['http://cdn.test/hd.flv', 'http://cdn.test/hd.m3u8']);
      expect(parsed.single.lineCodecs['http://cdn.test/hd.flv']?.codec, '264');
    });
  });

  group('Douyin search parity', () {
    test('map payload with lives list parses', () {
      final rooms = DouyinSearch.parseSearchPayloadForTesting({
        'lives': [
          {'rawdata': '{"id_str":"r1","status":2,"title":"标题","owner":{"nickname":"主播","web_rid":"web-1"}}'},
        ],
      });
      expect(rooms.single.roomId, 'web-1');
    });

    test('cards without web_rid are dropped', () {
      final rooms = DouyinSearch.parseSearchPayloadForTesting([
        {'rawdata': '{"id_str":"r1","status":2,"title":"标题","owner":{"nickname":"主播"}}'},
      ]);
      expect(rooms, isEmpty);
    });

    test('exact nickname ranks first and no hit is dropped', () {
      LiveRoom room(String id, String nick, String title) =>
          LiveRoom(roomId: id, nick: nick, title: title, platform: Sites.douyinSite, status: true);
      final ranked = DouyinSearch.rankSearchResults([
        room('1', '别人', '吕德华的直播间'),
        room('2', '吕德华', '年度第二'),
        room('3', '路人', '无关'),
      ], '吕德华');
      expect(ranked.map((r) => r.roomId), ['2', '1', '3']);
    });

    test('login wall verdict expires after the ttl', () {
      final seen = DateTime(2026, 12, 27, 22);
      expect(DouyinSearch.loginWallFreshForTesting(seen, seen.add(const Duration(minutes: 9))), isTrue);
      expect(DouyinSearch.loginWallFreshForTesting(seen, seen.add(const Duration(minutes: 11))), isFalse);
      expect(DouyinSearch.loginWallFreshForTesting(null, seen), isFalse);
    });
  });
}
