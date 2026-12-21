import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/core/interface/live_site.dart';
import 'package:pure_live/core/site/bilibili/bilibili_site.dart';
import 'package:pure_live/core/site/douyin/douyin_site.dart';
import 'package:pure_live/core/site/kuaishou/kuaishou_site.dart';
import 'package:pure_live/model/live_play_quality.dart';
import 'package:pure_live/player/core/engine_codec_policy.dart';
import 'package:pure_live/player/models/player_engine.dart';

void main() {
  group('decideEngineForLine', () {
    test('FLV+HEVC forces mpv even when the user selected Media3', () {
      final decision = decideEngineForLine(
        userEngine: PlayerEngine.media3,
        url: 'https://cdn.test/live.flv?token=1',
        info: const LiveLineCodecInfo(codec: 'hevc', format: 'flv'),
      );

      expect(decision.engine, PlayerEngine.mediaKit);
      expect(decision.forced, isTrue);
      expect(decision.reason, 'flv-hevc-media3-unsupported');
      expect(decision.logLine, contains('codec=hevc container=flv forced=true engine=mediaKit'));
    });

    test('HLS+HEVC stays on the user kernel (hardware decode works)', () {
      final decision = decideEngineForLine(
        userEngine: PlayerEngine.media3,
        url: 'https://cdn.test/live.m3u8',
        info: const LiveLineCodecInfo(codec: 'hevc', format: 'ts'),
      );

      expect(decision.engine, PlayerEngine.media3);
      expect(decision.forced, isFalse);
      expect(decision.container, LiveStreamContainer.hls);
    });

    test('FLV+AVC stays on the user kernel', () {
      final decision = decideEngineForLine(
        userEngine: PlayerEngine.media3,
        url: 'https://cdn.test/live.flv',
        info: const LiveLineCodecInfo(codec: 'avc', format: 'flv'),
      );

      expect(decision.engine, PlayerEngine.media3);
      expect(decision.forced, isFalse);
    });

    test('missing codec evidence stays on the user kernel, container from URL suffix only', () {
      final decision = decideEngineForLine(userEngine: PlayerEngine.media3, url: 'https://cdn.test/live.flv?x=.m3u8');

      expect(decision.engine, PlayerEngine.media3);
      expect(decision.forced, isFalse);
      expect(decision.codec, isEmpty);
      expect(decision.container, LiveStreamContainer.flv, reason: 'query string must not fake the container');
    });

    test('server format wins over URL suffix; h265/h264 spellings normalize', () {
      final decision = decideEngineForLine(
        userEngine: PlayerEngine.media3,
        url: 'https://cdn.test/live.m3u8',
        info: const LiveLineCodecInfo(codec: 'h265', format: 'flv'),
      );

      expect(decision.forced, isTrue);
      expect(normalizeLiveCodec('h264'), 'avc');
      expect(normalizeLiveCodec('HEVC'), 'hevc');
    });

    test('user-selected mpv is never overridden', () {
      final decision = decideEngineForLine(
        userEngine: PlayerEngine.mediaKit,
        url: 'https://cdn.test/live.m3u8',
        info: const LiveLineCodecInfo(codec: 'hevc'),
      );

      expect(decision.engine, PlayerEngine.mediaKit);
      expect(decision.forced, isFalse);
    });
  });

  group('site codec metadata', () {
    test('Douyin tags FLV lines hevc and leaves HLS lines unmarked', () {
      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'options': {
              'qualities': [
                {'name': '高清', 'sdk_key': 'HD1', 'v_bit_rate': 2000000},
              ],
            },
          },
        },
        'flv_pull_url': {'HD1': 'https://cdn.test/hd1.flv'},
        'hls_pull_url_map': {'HD1': 'https://cdn.test/hd1.m3u8'},
      });

      final quality = qualities.single;
      expect(
        quality.codecInfoForUrl('https://cdn.test/hd1.flv'),
        const LiveLineCodecInfo(codec: 'hevc', format: 'flv'),
      );
      expect(quality.codecInfoForUrl('https://cdn.test/hd1.m3u8'), isNull);
      final flv = decideEngineForLine(
        userEngine: PlayerEngine.media3,
        url: 'https://cdn.test/hd1.flv',
        info: quality.codecInfoForUrl('https://cdn.test/hd1.flv'),
      );
      expect(flv.engine, PlayerEngine.mediaKit);
    });

    test('Bilibili carries codec_name+format_name per line into the applied quality', () {
      final response = <String, dynamic>{
        'code': 0,
        'data': {
          'playurl_info': {
            'playurl': {
              'g_qn_desc': [
                {'qn': 10000, 'desc': '原画'},
              ],
              'stream': [
                {
                  'protocol_name': 'http_stream',
                  'format': [
                    {
                      'format_name': 'flv',
                      'codec': [
                        {
                          'codec_name': 'hevc',
                          'current_qn': 10000,
                          'accept_qn': [10000],
                          'base_url': '/live.flv',
                          'url_info': [
                            {'host': 'https://hevc.example', 'extra': '?qn=10000'},
                          ],
                        },
                        {
                          'codec_name': 'avc',
                          'current_qn': 250,
                          'accept_qn': [250],
                          'base_url': '/live250.flv',
                          'url_info': [
                            {'host': 'https://avc.example', 'extra': '?qn=250'},
                          ],
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          },
        },
      };

      final resolution = BiliBiliSite.parsePlayUrlResolution(response, requestedQualityData: 10000);
      expect(
        resolution.lineCodecs['https://hevc.example/live.flv?qn=10000'],
        const LiveLineCodecInfo(codec: 'hevc', format: 'flv'),
      );
      expect(
        resolution.lineCodecs['https://avc.example/live250.flv?qn=250'],
        const LiveLineCodecInfo(codec: 'avc', format: 'flv'),
      );

      final applied = resolveAppliedPlayQuality(
        qualities: [LivePlayQuality(quality: '原画', id: 10000, data: 10000)],
        requested: LivePlayQuality(quality: '原画', id: 10000, data: 10000),
        resolution: resolution.normalized(),
      );
      expect(applied.codecInfoForUrl(resolution.urls.first)?.codec, 'hevc');
    });

    test('Kuaishou tags lines with the chosen descriptor key; direct descriptors stay unmarked', () {
      Map<String, dynamic> descriptor(String prefix) => {
        'adaptationSet': {
          'representation': [
            {'name': '高清', 'level': 30, 'url': 'https://$prefix/hd.flv'},
          ],
        },
      };

      final hevcOnly = KuaishowSite.parsePlayQualities({'h264': <String, dynamic>{}, 'hevc': descriptor('hevc-line')});
      expect(hevcOnly.single.codecInfoForUrl('https://hevc-line/hd.flv')?.codec, 'hevc');
      final decision = decideEngineForLine(
        userEngine: PlayerEngine.media3,
        url: 'https://hevc-line/hd.flv',
        info: hevcOnly.single.codecInfoForUrl('https://hevc-line/hd.flv'),
      );
      expect(decision.engine, PlayerEngine.mediaKit, reason: 'HEVC descriptor + .flv container forces mpv');

      final avc = KuaishowSite.parsePlayQualities({'h264': descriptor('avc-line'), 'hevc': descriptor('hevc-line')});
      expect(avc.single.codecInfoForUrl('https://avc-line/hd.flv')?.codec, 'h264');

      final direct = KuaishowSite.parsePlayQualities([descriptor('direct-line')]);
      expect(direct.single.codecInfoForUrl('https://direct-line/hd.flv'), isNull);
    });
  });
}
