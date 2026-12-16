import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/site/douyin/douyin_site.dart';

void main() {
  group('Douyin room fetch order (HTML first, API fallback)', () {
    test('uses the HTML path first and never calls the API on success', () async {
      final calls = <String>[];
      final logs = <String>[];
      final room = await DouyinSite.resolveRoomDetailHtmlFirst(
        html: () async {
          calls.add('html');
          return LiveRoom(roomId: 'html-room', platform: 'douyin');
        },
        api: () async {
          calls.add('api');
          return LiveRoom(roomId: 'api-room', platform: 'douyin');
        },
        log: logs.add,
      );

      expect(calls, ['html']);
      expect(room.roomId, 'html-room');
      expect(logs, ['douyin fetch via html']);
    });

    test('falls back to the API only after the HTML path fails', () async {
      final calls = <String>[];
      final logs = <String>[];
      final room = await DouyinSite.resolveRoomDetailHtmlFirst(
        html: () async {
          calls.add('html');
          throw StateError('render data missing');
        },
        api: () async {
          calls.add('api');
          return LiveRoom(roomId: 'api-room', platform: 'douyin');
        },
        log: logs.add,
      );

      expect(calls, ['html', 'api']);
      expect(room.roomId, 'api-room');
      expect(logs.first, startsWith('douyin fetch via html failed, falling back to api'));
      expect(logs.last, 'douyin fetch via api');
    });

    test('propagates the API error when both paths fail', () async {
      final logs = <String>[];
      await expectLater(
        DouyinSite.resolveRoomDetailHtmlFirst(
          html: () async => throw StateError('html down'),
          api: () async => throw StateError('api down'),
          log: logs.add,
        ),
        throwsA(isA<StateError>().having((e) => e.message, 'message', 'api down')),
      );
      expect(logs, hasLength(1));
      expect(logs.single, startsWith('douyin fetch via html failed'));
    });
  });
}
