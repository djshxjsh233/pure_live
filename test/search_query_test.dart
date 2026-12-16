import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/modules/search/search_query.dart';

void main() {
  group('room id detection', () {
    test('numeric input is a room number', () {
      expect(LiveSearchQuery.looksLikeRoomId('9999'), isTrue);
      expect(LiveSearchQuery.looksLikeRoomId(' 123456 '), isTrue);
    });
    test('streamer names stay keywords', () {
      expect(LiveSearchQuery.looksLikeRoomId('yyf'), isFalse);
      expect(LiveSearchQuery.looksLikeRoomId('英雄联盟'), isFalse);
      expect(LiveSearchQuery.looksLikeRoomId(''), isFalse);
    });
    test('alphanumeric id with digit counts', () {
      expect(LiveSearchQuery.looksLikeRoomId('abc123'), isTrue);
    });
  });

  group('room link parsing', () {
    test('parses each platform link', () {
      expect(LiveSearchQuery.parseRoomLink('https://live.bilibili.com/12345')?.platform, 'bilibili');
      expect(LiveSearchQuery.parseRoomLink('https://live.bilibili.com/12345')?.roomId, '12345');
      expect(LiveSearchQuery.parseRoomLink('https://www.douyu.com/9999')?.roomId, '9999');
      expect(LiveSearchQuery.parseRoomLink('https://www.huya.com/998')?.platform, 'huya');
      expect(LiveSearchQuery.parseRoomLink('https://live.douyin.com/123456789')?.platform, 'douyin');
      expect(LiveSearchQuery.parseRoomLink('https://live.kuaishou.com/u/abc123')?.roomId, 'abc123');
      expect(LiveSearchQuery.parseRoomLink('douyu.com/9999')?.roomId, '9999');
    });
    test('rejects non-room links', () {
      expect(LiveSearchQuery.parseRoomLink('https://www.douyu.com/search?kw=x'), isNull);
      expect(LiveSearchQuery.parseRoomLink('英雄联盟'), isNull);
    });
  });

  group('relevance and mode matching', () {
    final room = LiveRoom(roomId: '9999', nick: 'yyfyyf', title: 'DOTA2 天梯冲分', platform: 'douyu');
    test('exact room id wins', () {
      expect(LiveSearchQuery.relevance(room, '9999', LiveSearchMode.smart), greaterThan(90));
    });
    test('streamer mode matches nick only', () {
      expect(LiveSearchQuery.matchesMode(room, 'yyf', LiveSearchMode.streamer), isTrue);
      expect(LiveSearchQuery.matchesMode(room, 'DOTA2', LiveSearchMode.streamer), isFalse);
      expect(LiveSearchQuery.matchesMode(room, 'dota2', LiveSearchMode.title), isTrue);
      expect(LiveSearchQuery.matchesMode(room, 'yyf', LiveSearchMode.title), isFalse);
    });
    test('streamer relevance beats unrelated', () {
      final other = LiveRoom(roomId: '1', nick: 'someone', title: 'yyf 模仿秀', platform: 'douyu');
      expect(
        LiveSearchQuery.relevance(room, 'yyf', LiveSearchMode.streamer),
        greaterThan(LiveSearchQuery.relevance(other, 'yyf', LiveSearchMode.streamer)),
      );
    });
  });
}
