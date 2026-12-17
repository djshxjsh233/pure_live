import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/common/models/live_room.dart';
import 'package:pure_live/core/site/kuaishou/kuaishou_site.dart';
import 'package:pure_live/core/sites.dart';

void main() {
  test('author search maps live, offline and banned streamers to rooms', () {
    final rooms = KuaishowSite.parseAuthorSearch({
      'data': {
        'type': 'authors',
        'result': 1,
        'list': [
          {
            'id': 'live_streamer',
            'name': 'Live streamer',
            'description': 'Nightly at 8',
            'avatar': 'https://example.com/a.jpg',
            'living': true,
            'counts': {'fan': '2960.9w'},
            'bannedStatus': {'banned': false},
          },
          {
            'id': 'offline_streamer',
            'name': 'Offline streamer',
            'living': false,
          },
          {
            'id': 'banned_streamer',
            'name': 'Banned',
            'living': true,
            'bannedStatus': {'banned': true},
          },
          {'id': '', 'name': 'No id'},
          'not a map',
        ],
      },
    });

    expect(rooms.map((room) => room.roomId), [
      'live_streamer',
      'offline_streamer',
      'banned_streamer',
    ]);
    final live = rooms.first;
    expect(live.platform, Sites.kuaishouSite);
    expect(live.nick, 'Live streamer');
    expect(live.avatar, 'https://example.com/a.jpg');
    expect(live.followers, '2960.9w');
    expect(live.introduction, 'Nightly at 8');
    expect(live.link, 'https://live.kuaishou.com/u/live_streamer');
    expect(live.liveStatus, LiveStatus.live);
    expect(
      live.audienceValue(preferRealOnline: false, platformEnabled: false),
      isEmpty,
    );
    expect(rooms[1].liveStatus, LiveStatus.offline);
    expect(rooms[1].followers, '0');
    expect(rooms[2].liveStatus, LiveStatus.banned);
  });

  test(
    'board pool ranking puts exact streamer first and drops non-matches',
    () {
      LiveRoom room(
        String id,
        String nick,
        String title, {
        bool live = true,
        Object? data,
      }) => LiveRoom(
        platform: Sites.kuaishouSite,
        roomId: id,
        nick: nick,
        title: title,
        liveStatus: live ? LiveStatus.live : LiveStatus.offline,
        data: data,
      );
      final ranked = KuaishowSite.rankSearchPool([
        room('title_hit', 'Someone', '今晚音乐专场'),
        room('contains_hit', '小音乐人', '直播中'),
        room('exact_hit', '音乐', '直播中'),
        room('no_hit', '游戏主播', '王者荣耀'),
        room('prefix_hit', '音乐人阿强', '直播中'),
      ], '音乐');
      expect(ranked.map((r) => r.roomId), [
        'exact_hit',
        'prefix_hit',
        'contains_hit',
        'title_hit',
      ]);
    },
  );

  test('board copy with stream data wins over author-search copy', () {
    final authorCopy = LiveRoom(
      platform: Sites.kuaishouSite,
      roomId: 'same',
      nick: '音乐',
      title: '音乐',
      liveStatus: LiveStatus.offline,
    );
    final boardCopy = LiveRoom(
      platform: Sites.kuaishouSite,
      roomId: 'same',
      nick: '音乐',
      title: '音乐专场',
      liveStatus: LiveStatus.live,
      data: const [
        {'adaptationSet': {}},
      ],
    );
    final ranked = KuaishowSite.rankSearchPool([authorCopy, boardCopy], '音乐');
    expect(ranked, hasLength(1));
    expect(ranked.single.title, '音乐专场');
    expect(ranked.single.isLiveNow, isTrue);
  });

  test('a gated or malformed response yields no rooms', () {
    expect(
      KuaishowSite.parseAuthorSearch({
        'data': {'result': 10, 'error_msg': '服务器繁忙，请稍后再试。'},
      }),
      isEmpty,
    );
    expect(KuaishowSite.parseAuthorSearch(null), isEmpty);
    expect(
      KuaishowSite.parseAuthorSearch({
        'data': {'list': 'x'},
      }),
      isEmpty,
    );
  });
}
