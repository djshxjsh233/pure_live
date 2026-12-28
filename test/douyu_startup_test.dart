import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/common/http_client.dart';
import 'package:pure_live/core/site/douyu/douyu_site.dart';
import 'package:pure_live/model/live_play_quality.dart';
import 'package:pure_live/modules/live_play/controllers/player_controller.dart';

void main() {
  test('douyu default cap stops at 蓝光4M, manual top tier unaffected by index', () {
    final qualities = [
      LivePlayQuality(quality: '蓝光10M', id: 0),
      LivePlayQuality(quality: '蓝光4M', id: 4),
      LivePlayQuality(quality: '高清', id: 2),
      LivePlayQuality(quality: '流畅', id: 1),
    ];
    expect(capDouyuDefaultQualityIndex(siteId: 'douyu', qualities: qualities, index: 0), 1);
    expect(capDouyuDefaultQualityIndex(siteId: 'douyu', qualities: qualities, index: 2), 2);
    expect(capDouyuDefaultQualityIndex(siteId: 'bilibili', qualities: qualities, index: 0), 0);
    final onlyTop = [LivePlayQuality(quality: '超清', id: 0)];
    expect(capDouyuDefaultQualityIndex(siteId: 'douyu', qualities: onlyTop, index: 0), 0);
  });

  test('getPlayQualites response is reused once instead of a second signed request', () async {
    final previous = HttpClient.instance.dio;
    var playRequests = 0;
    final fixture = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/getEncryption')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'data': {
                      'key': 'fixture',
                      'rand_str': 'fixture',
                      'enc_data': 'fixture',
                      'enc_time': 1,
                      'expire_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                    },
                  },
                ),
              );
              return;
            }
            playRequests++;
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'error': 0,
                  'data': {
                    'rate': 4,
                    'selected_cdn': 'main',
                    'cdnsWithName': [
                      {'cdn': 'main'},
                    ],
                    'multirates': [
                      {'name': '蓝光10M', 'rate': 0},
                      {'name': '蓝光4M', 'rate': 4},
                    ],
                    'rtmp_url': 'https://main.example.test/live',
                    'rtmp_live': 'stream.flv',
                  },
                },
              ),
            );
          },
        ),
      );
    HttpClient.instance.dio = fixture;
    addTearDown(() {
      HttpClient.instance.dio = previous;
      fixture.close(force: true);
    });

    final site = DouyuSite();
    final room = LiveRoom(roomId: '456', platform: 'douyu');
    final qualities = await site.getPlayQualites(detail: room);
    expect(playRequests, 1);
    final capped = qualities[1];
    final result = await site.resolvePlayUrlsRaw(detail: room, quality: capped);
    expect(result.urls, ['https://main.example.test/live/stream.flv']);
    expect(result.appliedQualityData, 4);
    // The prefetched response answered the resolve: no second request.
    expect(playRequests, 1);
    // One-shot: resolving again must fetch a fresh signed URL.
    await site.resolvePlayUrlsRaw(detail: room, quality: capped);
    expect(playRequests, 2);
  });
}
