import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/common/core_error.dart';
import 'package:pure_live/core/site/douyin/douyin_site.dart';

LiveRoom liveRoom(String id) => LiveRoom(
  roomId: id,
  platform: 'douyin',
  status: true,
  liveStatus: LiveStatus.live,
  data: {
    'flv_pull_url': {'FULL_HD1': 'https://example.com/live.flv'},
  },
);

Future<LiveRoom> resolve({
  required Future<LiveRoom> Function() api,
  required Future<LiveRoom> Function() html,
  List<String>? logs,
  void Function()? onRoundRetry,
}) =>
    DouyinSite.resolveRoomDetailApiFirst(
      api: api,
      html: html,
      log: logs?.add,
      retryDelay: Duration.zero,
      onRoundRetry: onRoundRetry,
    );

void main() {
  group('Douyin room fetch order (API first, HTML fallback)', () {
    test('uses the API path first and never calls HTML on success', () async {
      final calls = <String>[];
      final logs = <String>[];
      final room = await resolve(
        api: () async {
          calls.add('api');
          return liveRoom('api-room');
        },
        html: () async {
          calls.add('html');
          return liveRoom('html-room');
        },
        logs: logs,
      );

      expect(calls, ['api']);
      expect(room.roomId, 'api-room');
      expect(logs, contains('douyin fetch via api'));
      expect(logs, contains('douyin fetch attempt=1 via api ok'));
    });

    test('falls back to HTML only after the API path fails', () async {
      final calls = <String>[];
      final logs = <String>[];
      final room = await resolve(
        api: () async {
          calls.add('api');
          throw StateError('render data missing');
        },
        html: () async {
          calls.add('html');
          return liveRoom('html-room');
        },
        logs: logs,
      );

      expect(calls, ['api', 'html']);
      expect(room.roomId, 'html-room');
      expect(logs.any((l) => l.startsWith('douyin fetch via api failed, falling back to html')), isTrue);
      expect(logs.last, 'douyin fetch via html');
    });

    test('offline room returns immediately without HTML or retry', () async {
      var htmlCalls = 0;
      final room = await resolve(
        api: () async => LiveRoom(roomId: 'off', platform: 'douyin', status: false, liveStatus: LiveStatus.offline),
        html: () async {
          htmlCalls++;
          return liveRoom('html-room');
        },
      );
      expect(room.isLiveNow, isFalse);
      expect(htmlCalls, 0);
    });
  });

  group('Douyin room fetch retry (black-screen fix)', () {
    test('both paths failing once retries a whole round and can succeed', () async {
      final calls = <String>[];
      final logs = <String>[];
      var refreshes = 0;
      var htmlAttempts = 0;
      final room = await resolve(
        api: () async {
          calls.add('api');
          throw Exception('发送GET请求失败');
        },
        html: () async {
          calls.add('html');
          if (++htmlAttempts == 1) throw Exception('发送HEAD请求失败');
          return liveRoom('html-room-2');
        },
        logs: logs,
        onRoundRetry: () => refreshes++,
      );
      expect(room.roomId, 'html-room-2');
      expect(calls, ['api', 'html', 'api', 'html']);
      expect(refreshes, 1);
      expect(logs, contains('douyin fetch attempt=1 via html fail reason=network: Exception: 发送HEAD请求失败'));
      expect(logs.any((l) => l.startsWith('douyin fetch retry round=2')), isTrue);
    });

    test('live room without a playable stream counts as failure and falls back', () async {
      final room = await resolve(
        api: () async =>
            LiveRoom(roomId: 'no-stream', platform: 'douyin', status: true, liveStatus: LiveStatus.live, data: {}),
        html: () async => liveRoom('html-room'),
      );
      expect(room.roomId, 'html-room');
    });

    test('final failure throws a classified Chinese error after two rounds', () async {
      var calls = 0;
      await expectLater(
        resolve(
          api: () async {
            calls++;
            throw TimeoutException('slow');
          },
          html: () async {
            calls++;
            throw HttpError('forbidden', statusCode: 403);
          },
        ),
        throwsA(
          isA<DouyinRoomFetchException>()
              .having((e) => e.kind, 'kind', DouyinFetchFailureKind.riskControl)
              .having((e) => e.reason, 'reason', 'risk403')
              .having((e) => e.toString(), 'message', contains('风控')),
        ),
      );
      expect(calls, 4);
    });

    test('not-found does not retry pointlessly', () async {
      var calls = 0;
      await expectLater(
        resolve(
          api: () async {
            calls++;
            throw HttpError('missing', statusCode: 404);
          },
          html: () async {
            calls++;
            return liveRoom('html-room');
          },
        ),
        throwsA(isA<DouyinRoomFetchException>().having((e) => e.kind, 'kind', DouyinFetchFailureKind.notFound)),
      );
      expect(calls, 1);
    });

    test('classifies timeout, network, http, empty and risk errors', () {
      expect(DouyinSite.classifyFetchError(TimeoutException('x')).kind, DouyinFetchFailureKind.timeout);
      expect(DouyinSite.classifyFetchError(Exception('发送GET请求失败')).kind, DouyinFetchFailureKind.network);
      expect(DouyinSite.classifyFetchError(HttpError('x', statusCode: 502)).reason, 'http502');
      expect(DouyinSite.classifyFetchError(const FormatException('bad')).kind, DouyinFetchFailureKind.empty);
      expect(DouyinSite.classifyFetchError(StateError('code 2483')).kind, DouyinFetchFailureKind.riskControl);
      final risk444 = DouyinSite.classifyFetchError(HttpError('x', statusCode: 444));
      expect(risk444.kind, DouyinFetchFailureKind.riskControl);
      expect(risk444.reason, 'risk444');
      expect(risk444.toString(), contains('VPN'));
    });
  });
}
