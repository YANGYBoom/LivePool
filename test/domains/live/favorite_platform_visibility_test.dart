import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/room_grid_view.dart'
    show groupFavoriteRoomsByPlayableStatus;
import 'package:livepool/domains/live/presentation/hot_areas/hot_areas_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_page.dart'
    show selectFavoriteEmptyStateDestination;
import 'package:livepool/get/get.dart';

LiveRoom _room(String platform, String id) => LiveRoom(roomId: id, platform: platform, title: id);

void main() {
  test('the no-favorites action opens the real Popular destination', () {
    final selectedIndex = RxInt(3);
    selectFavoriteEmptyStateDestination(selectedIndex);
    expect(selectedIndex.value, HomeMenu.popular.index);
    selectedIndex.close();
  });

  test('关注状态分组把直播、录播、轮播置前，其余状态保留在未开播组', () {
    final rooms = <LiveRoom>[
      LiveRoom(roomId: 'offline', platform: 'huya', liveStatus: LiveStatus.offline),
      LiveRoom(roomId: 'live', platform: 'huya', liveStatus: LiveStatus.live),
      LiveRoom(roomId: 'unknown', platform: 'huya', liveStatus: LiveStatus.unknown),
      LiveRoom(roomId: 'replay', platform: 'huya', liveStatus: LiveStatus.replay),
      LiveRoom(roomId: 'carousel', platform: 'huya', liveStatus: LiveStatus.carousel),
      LiveRoom(roomId: 'banned', platform: 'huya', liveStatus: LiveStatus.banned),
    ];

    final groups = groupFavoriteRoomsByPlayableStatus(rooms);

    expect(groups.playable.map((room) => room.roomId), ['live', 'replay', 'carousel']);
    expect(groups.notPlayable.map((room) => room.roomId), ['offline', 'unknown', 'banned']);
  });

  test('关注页搜索只在已关注集合内按标题/主播/平台/分区过滤', () {
    final rooms = <LiveRoom>[
      LiveRoom(roomId: '1', platform: 'huya', title: '英雄联盟决赛', nick: '主播甲', area: '游戏'),
      LiveRoom(roomId: '2', platform: 'douyu', title: '深夜音乐台', nick: '主播乙', area: '音乐'),
      LiveRoom(roomId: '3', platform: 'bilibili', title: '日常闲聊', nick: '丙主播', area: '生活'),
    ];
    expect(filterFavoriteRoomsByKeyword(rooms, '').map((r) => r.roomId), ['1', '2', '3']);
    expect(filterFavoriteRoomsByKeyword(rooms, '英雄').map((r) => r.roomId), ['1']);
    expect(filterFavoriteRoomsByKeyword(rooms, '主播乙').map((r) => r.roomId), ['2']);
    expect(filterFavoriteRoomsByKeyword(rooms, '音乐').map((r) => r.roomId), ['2']);
    expect(filterFavoriteRoomsByKeyword(rooms, 'HUYA').map((r) => r.roomId), ['1']);
    expect(filterFavoriteRoomsByKeyword(rooms, '不存在的主播'), isEmpty);
  });

  test('首页平台「全部」进入关注页时定位到该平台，平台不在关注栏时退回全部', () {
    final List<String> siteIds = <String>['all', 'bilibili', 'angel_xiaoxinxin', 'huya'];
    expect(resolveFavoriteEntrySiteIndex(siteIds: siteIds, platformId: 'angel_xiaoxinxin'), 2);
    expect(resolveFavoriteEntrySiteIndex(siteIds: siteIds, platformId: ' HUYA '), 3);
    expect(resolveFavoriteEntrySiteIndex(siteIds: siteIds, platformId: 'douyu'), 0);
    expect(resolveFavoriteEntrySiteIndex(siteIds: siteIds, platformId: 'all'), 0);
    expect(resolveFavoriteEntrySiteIndex(siteIds: siteIds, platformId: ''), 0);
    expect(resolveFavoriteEntrySiteIndex(siteIds: const <String>[], platformId: 'huya'), 0);
  });

  test('平台显示里关掉的平台，其关注直播间不再展示', () {
    final Set<String> shown = favoriteShownPlatformIds(<String>[' Douyu ', 'huya']);
    expect(isFavoriteRoomPlatformShown(_room('douyu', '1'), shown), isTrue);
    expect(isFavoriteRoomPlatformShown(_room('HUYA', '2'), shown), isTrue);
    expect(isFavoriteRoomPlatformShown(_room('bilibili', '3'), shown), isFalse);
    // 平台字段缺失时不做隐藏，避免误伤历史数据。
    expect(isFavoriteRoomPlatformShown(_room('', '4'), shown), isTrue);
  });

  test('重新打开平台后，该平台的关注直播间恢复展示', () {
    final LiveRoom room = _room('bilibili', '3');
    expect(isFavoriteRoomPlatformShown(room, favoriteShownPlatformIds(<String>['douyu'])), isFalse);
    expect(isFavoriteRoomPlatformShown(room, favoriteShownPlatformIds(<String>['douyu', 'bilibili'])), isTrue);
  });

  test('已关显示平台的房间在合并页与相邻平台页都被过滤', () {
    final List<LiveRoom> rooms = <LiveRoom>[_room('douyu', '1'), _room('bilibili', '2'), _room('angel_stripchat', '3')];
    final List<String> shown = <String>['douyu', 'angel_stripchat'];
    expect(roomsOnShownPlatforms(rooms, shown).map((room) => room.roomId).toList(), <String>['1', '3']);
    expect(roomsOnShownPlatforms(rooms, shown).where((room) => room.normalizedPlatformId == 'bilibili'), isEmpty);
  });

  test('关注平台栏只包含已显示平台，空的「全部」页仍然存在', () {
    final List<LiveRoom> rooms = <LiveRoom>[_room('douyu', '1'), _room('bilibili', '2')];
    expect(favoriteSiteIdsForRooms(rooms, <String>['douyu']), <String>{'douyu'});
    expect(favoriteSiteIdsForRooms(rooms, <String>['douyu', 'bilibili']), <String>{'douyu', 'bilibili'});
  });

  test('启动校验只跑显示中的平台，未显示的平台留到重新打开后再验', () {
    final List<LiveRoom> rooms = <LiveRoom>[_room('douyu', '1'), _room('bilibili', '2'), _room('angel_stripchat', '3')];
    expect(
      favoriteStartupRefreshRooms(rooms, <String>['douyu', 'bilibili']).map((room) => room.roomId).toList(),
      <String>['1', '2'],
    );
    expect(
      favoriteStartupRefreshRooms(rooms, <String>[
        'douyu',
        'bilibili',
      ], selectedPlatformId: 'bilibili').map((room) => room.roomId).toList(),
      <String>['2'],
    );
  });

  test('一键置顶把平台移到最前面，其余顺序不变', () {
    expect(movePlatformIdToTop(<String>['douyu', 'huya', 'bilibili'], 'bilibili'), <String>[
      'bilibili',
      'douyu',
      'huya',
    ]);
    expect(movePlatformIdToTop(<String>['douyu', 'huya'], 'douyu'), <String>['douyu', 'huya']);
    expect(movePlatformIdToTop(<String>['douyu', 'huya'], 'missing'), <String>['douyu', 'huya']);
  });
}
