import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/core/site/douyin/douyin_site.dart';

void main() {
  group('Douyin quality parsing', () {
    test('joins legacy pull URL maps by sdk key rather than JSON position', () {
      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'stream_data': '',
            'options': {
              'qualities': [
                {'name': '高清', 'sdk_key': 'HD1', 'v_bit_rate': 2000000},
                {'name': '流畅', 'sdk_key': 'SD2', 'v_bit_rate': 500000},
              ],
            },
          },
        },
        // Deliberately reverse insertion order. Positional pairing used to
        // attach these URLs to the opposite quality.
        'flv_pull_url': {'SD2': 'https://cdn.test/sd2.flv', 'HD1': 'https://cdn.test/hd1.flv'},
        'hls_pull_url_map': {'HD1': 'https://cdn.test/hd1.m3u8', 'SD2': 'https://cdn.test/sd2.m3u8'},
      });

      expect(qualities.map((quality) => quality.quality), ['高清', '流畅']);
      expect(qualities.first.selectionId, 'hd');
      expect(qualities.first.data, ['https://cdn.test/hd1.m3u8', 'https://cdn.test/hd1.flv']);
      expect(qualities.last.data, ['https://cdn.test/sd2.m3u8', 'https://cdn.test/sd2.flv']);
    });

    test('reads pull_data Flv/Hls arrays when legacy maps omit the quality', () {
      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'options': {
              'qualities': [
                {'name': '超清', 'sdk_key': 'HD1'},
              ],
            },
            'Flv': [
              {'quality_name': 'HD1', 'url': 'https://cdn.test/list.flv'},
            ],
            'Hls': [
              {'quality_name': 'HD1', 'url': 'https://cdn.test/list.m3u8'},
            ],
          },
        },
      });

      expect(qualities.single.selectionId, 'hd');
      expect(qualities.single.data, [
        'https://cdn.test/list.m3u8',
        'https://cdn.test/list.flv',
      ]);
    });

    test('parses modern stream_data and excludes advertised choices without URLs', () {
      final streamData = jsonEncode({
        'data': {
          'origin': {
            'main': {'flv': 'https://cdn.test/source.flv'},
          },
          'hd': {
            'main': {'flv': 'https://cdn.test/hd.flv', 'hls': 'https://cdn.test/hd.m3u8'},
          },
        },
      });
      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'stream_data': streamData,
            'options': {
              'qualities': [
                {'name': '原画', 'sdk_key': 'origin'},
                {'name': '高清', 'sdk_key': 'HD'},
                {'name': '失效项', 'sdk_key': 'missing'},
              ],
            },
          },
        },
      });

      expect(qualities.map((quality) => quality.quality), ['原画', '高清']);
      expect(qualities.map((quality) => quality.selectionId), ['origin', 'hd']);
    });

    test('localizes SDK labels and ranks semantic tiers before instantaneous bitrate', () {
      final streamData = jsonEncode({
        'data': {
          'origin': {
            'main': {'flv': 'https://cdn.test/source.flv'},
          },
          'hd': {
            'main': {'flv': 'https://cdn.test/hd.flv'},
          },
          'sd': {
            'main': {'flv': 'https://cdn.test/sd.flv'},
          },
          'ld': {
            'main': {'flv': 'https://cdn.test/ld.flv'},
          },
        },
      });
      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'stream_data': streamData,
            'options': {
              'qualities': [
                // A source stream may report a lower instantaneous bitrate
                // than a transcoded tier. sdk_key/level is the hierarchy.
                {'name': 'origin', 'sdk_key': 'origin', 'level': 4, 'v_bit_rate': 1200000},
                {'name': 'HD', 'sdk_key': 'HD', 'level': 3, 'v_bit_rate': 3000000},
                {'name': 'SD', 'sdk_key': 'SD', 'level': 2, 'v_bit_rate': 1500000},
                {'name': 'LD', 'sdk_key': 'LD', 'level': 1, 'v_bit_rate': 600000},
              ],
            },
          },
        },
      });

      expect(qualities.map((quality) => quality.quality), ['原画', '超清', '高清', '标清']);
      expect(qualities.map((quality) => quality.selectionId), ['origin', 'hd', 'sd', 'ld']);
    });

    test('covers legacy quality keys, sdk metadata and duplicate source aliases', () {
      final sharedSource = 'https://cdn.test/source.flv';
      final streamData = jsonEncode({
        'data': {
          'origin': {
            'main': {'flv': sharedSource},
          },
          'FULL_HD1': {
            'main': {'flv': 'https://cdn.test/blue.flv'},
          },
          'HD1': {
            'main': {'flv': 'https://cdn.test/super.flv'},
          },
          'SD2': {
            'main': {'flv': 'https://cdn.test/high.flv'},
          },
          'SD1': {
            'main': {'flv': 'https://cdn.test/standard.flv'},
          },
          'MD': {
            'main': {
              'flv': 'https://cdn.test/smooth.flv',
              'sdk_params': jsonEncode({'vbitrate': 300000, 'resolution': '360x640'}),
            },
          },
          'ORIGION': {
            'main': {'flv': sharedSource},
          },
        },
      });

      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {'stream_data': streamData},
        },
      });

      expect(qualities.map((quality) => quality.quality), ['原画', '超清', '高清', '标清', '流畅']);
      expect(qualities.map((quality) => quality.selectionId), ['origin', 'hd', 'sd', 'ld', 'md']);
      expect(qualities.last.sort, 1000000);
    });

    test('gates map-scheme tiers against candidate_resolution; retired map URLs stay hidden', () {
      final qualities = DouyinSite.parseStreamQualities({
        'candidate_resolution': ['SD1', 'SD2', 'HD1'],
        'flv_pull_url': {
          'FULL_HD1': 'https://cdn.test/full.flv',
          'HD1': 'https://cdn.test/hd1.flv',
          'SD1': 'https://cdn.test/sd1.flv',
          'SD2': 'https://cdn.test/sd2.flv',
        },
        'hls_pull_url_map': {
          'FULL_HD1': 'https://cdn.test/full.m3u8',
          'HD1': 'https://cdn.test/hd1.m3u8',
          'SD1': 'https://cdn.test/sd1.m3u8',
          'SD2': 'https://cdn.test/sd2.m3u8',
        },
      });

      expect(qualities.map((quality) => quality.selectionId), ['hd', 'sd', 'ld']);
      expect(qualities.any((quality) => quality.selectionId == 'origin'), isFalse);
      expect(qualities.first.data, ['https://cdn.test/hd1.m3u8', 'https://cdn.test/hd1.flv']);
    });

    test('uses pull-list quality_name as the label when option and resolution names are absent', () {
      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'Flv': [
              {'quality_name': '超清', 'url': 'https://cdn.test/list.flv'},
            ],
            'Hls': [
              {'quality_name': '超清', 'url': 'https://cdn.test/list.m3u8'},
            ],
          },
        },
      });

      expect(qualities.single.selectionId, '超清');
      expect(qualities.single.quality, '超清');
      expect(qualities.single.data, ['https://cdn.test/list.m3u8', 'https://cdn.test/list.flv']);
    });

    test('does not expose Douyin audio-only renditions as video quality choices', () {
      final streamData = jsonEncode({
        'data': {
          'origin': {
            'main': {'flv': 'https://cdn.test/source.flv?expire=1'},
          },
          'ao': {
            'main': {'flv': 'https://cdn.test/source.flv?expire=1&only_audio=1'},
          },
          'future_audio': {
            'main': {'flv': 'https://cdn.test/future.flv?only_audio=true'},
          },
        },
      });

      final qualities = DouyinSite.parseStreamQualities({
        'live_core_sdk_data': {
          'pull_data': {
            'stream_data': streamData,
            'options': {
              'qualities': [
                {'name': '原画', 'sdk_key': 'origin'},
                {'name': 'ao', 'sdk_key': 'ao'},
                {'name': 'audio', 'sdk_key': 'future_audio'},
              ],
            },
          },
        },
      });

      expect(qualities.map((quality) => quality.selectionId), ['origin']);
      expect(qualities.single.quality, '原画');
    });
    test('merges english sdk_key and chinese legacy tiers into one menu', () {
      final qualities = DouyinSite.parseStreamQualities({
        'hls_pull_url_map': {
          'HD1': 'https://cdn.test/hd1.m3u8',
          'SD2': 'https://cdn.test/sd2.m3u8',
          'SD1': 'https://cdn.test/sd1.m3u8',
        },
        'flv_pull_url': {
          'origin': 'https://cdn.test/origin.flv',
          'hd': 'https://cdn.test/hd.flv',
          'sd': 'https://cdn.test/sd.flv',
          'ld': 'https://cdn.test/ld.flv',
        },
        'live_core_sdk_data': {
          'pull_data': {
            'options': {
              'qualities': [
                {'name': '标清', 'sdk_key': 'ld', 'level': 1},
                {'name': '高清', 'sdk_key': 'sd', 'level': 2},
                {'name': '超清', 'sdk_key': 'hd', 'level': 3},
                {'name': '原画', 'sdk_key': 'origin', 'level': 5},
              ],
            },
          },
        },
      });
      expect(qualities.map((q) => q.quality), ['原画', '超清', '高清', '标清']);
      expect(qualities[1].data.first, 'https://cdn.test/hd1.m3u8');
    });

  });
}