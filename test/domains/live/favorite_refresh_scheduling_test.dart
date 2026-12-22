import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/page_settings_controller.dart';
import 'package:livepool/core/config/refresh_config_controller.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/favorite/favorite_controller.dart';
import 'package:livepool/domains/live/presentation/tags/tag_management_controller.dart';
import 'package:livepool/shared/platforms/live_site.dart';

LiveRoom _room(String id, {LiveStatus status = LiveStatus.offline, String? title}) {
  return LiveRoom(
    platform: 'huya',
    roomId: id,
    liveStatus: status,
    status: status == LiveStatus.live,
    title: title ?? 'room-$id',
    nick: 'host-$id',
  );
}

/// 可控的房间详情响应：测试精确观察请求何时发出、刷新期间界面处于什么状态。
class _ControllableRefreshSite extends LiveSite {
  final List<String> requestedRoomIds = <String>[];
  final List<Completer<LiveRoom>> pending = <Completer<LiveRoom>>[];

  void completeNext(LiveRoom room) {
    pending.removeAt(0).complete(room);
  }

  @override
  Future<LiveRoom> getRoomDetail(LiveRoom liveroom) {
    final String roomId = liveroom.roomId ?? '';
    requestedRoomIds.add(roomId);
    final completer = Completer<LiveRoom>();
    pending.add(completer);
    return completer.future;
  }
}

class _ControlledFavoriteController extends FavoriteController {
  _ControlledFavoriteController(this.refreshSite);

  final _ControllableRefreshSite refreshSite;

  @override
  LiveSite createRoomRefreshSite(String platform) => refreshSite;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;

  setUpAll(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() async {
    await box.clear();
    await HivePrefUtil.init();
    Get.reset(clearRouteBindings: false);
    Get.testMode = true;
    Get.put(SettingsService(), permanent: true);
    Get.put(AppSettingsController(), permanent: true);
    Get.put(DanmakuSettingsController(), permanent: true);
    Get.put(FontSettingsController(), permanent: true);
    Get.put(PageSettingsController(), permanent: true);
    Get.put(RefreshConfigController(), permanent: true);
    Get.put(TagManagementController(), permanent: true);
    Get.put(FavoriteRoomController(), permanent: true);
  });

  tearDown(() async {
    if (Get.isRegistered<FavoriteController>()) {
      Get.delete<FavoriteController>(force: true);
    }
    Get.reset(clearRouteBindings: false);
    await box.clear();
  });

  test('进入 App 时启动校验立刻发出请求，且不显示刷新进度条', () async {
    FavoriteRoomController.to.favoriteRooms.v = <LiveRoom>[_room('1', status: LiveStatus.live, title: '缓存标题')];
    final site = _ControllableRefreshSite();

    final controller = _ControlledFavoriteController(site);
    Get.put<FavoriteController>(controller, permanent: true);

    // 还没打开关注页，启动校验已经发出房间请求。
    await Future<void>.delayed(Duration.zero);
    expect(site.requestedRoomIds, <String>['1']);
    // 校验在途时展示进度属于后台刷新，不点亮顶部刷新进度条。
    expect(controller.isVerifyingFavorites.value, isTrue);
    expect(controller.loadding.value, isFalse);

    site.completeNext(_room('1', status: LiveStatus.live, title: '新标题'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(controller.isVerifyingFavorites.value, isFalse);
    expect(controller.loadding.value, isFalse);
    expect(controller.onlineRooms.map((room) => room.title), <String>['新标题']);
    expect(FavoriteRoomController.to.favoriteRooms.v.single.title, '新标题');
  });

  test('切换到关注页：保留当前列表后台刷新，不显示进度条，结果回来后整批更新', () async {
    FavoriteRoomController.to.favoriteRooms.v = <LiveRoom>[_room('1', title: '旧标题')];
    final site = _ControllableRefreshSite();
    final controller = _ControlledFavoriteController(site);
    Get.put<FavoriteController>(controller, permanent: true);

    await Future<void>.delayed(Duration.zero);
    site.completeNext(_room('1', title: '旧标题'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.loadding.value, isFalse);
    expect(controller.offlineRooms.map((room) => room.title), <String>['旧标题']);

    // 进入关注页触发的后台刷新：请求已发出，但旧列表仍在、进度条不出现。
    final background = controller.refreshOnPageVisible();
    await Future<void>.delayed(Duration.zero);
    expect(site.requestedRoomIds, <String>['1', '1']);
    expect(controller.loadding.value, isFalse);
    expect(controller.list.map((room) => room.title), <String>['旧标题']);

    site.completeNext(_room('1', status: LiveStatus.live, title: '新标题'));
    await background;
    expect(controller.loadding.value, isFalse);
    expect(controller.list.map((room) => room.title), <String>['新标题']);
  });

  test('从首页平台进入关注页时选中该平台标签，没有该平台关注时回到全部', () async {
    final site = _ControllableRefreshSite();
    final controller = _ControlledFavoriteController(site);
    Get.put<FavoriteController>(controller, permanent: true);
    await Future<void>.delayed(Duration.zero);

    // 关注页平台栏：全部 / bilibili / huya，顺序跟随平台显示列表。
    FavoriteRoomController.to.favoriteRooms.v = <LiveRoom>[
      LiveRoom(platform: 'bilibili', roomId: '1', title: 'B站主播'),
      LiveRoom(platform: 'huya', roomId: '2', title: '虎牙主播'),
    ];
    FavoriteRoomController.to.hotAreasList.assignAll(<String>['bilibili', 'huya']);

    controller.openFavoriteSiteForPlatform('huya');
    expect(controller.selectedPlatformId, 'huya');
    expect(controller.tabSiteIndex.value, 2);

    // 该平台没有已关注主播时，关注页平台栏里不存在这个标签，退回「全部」。
    controller.openFavoriteSiteForPlatform('douyu');
    expect(controller.selectedPlatformId, 'all');
    expect(controller.tabSiteIndex.value, 0);
  });

  test('显式刷新（下拉刷新）才显示进度条', () async {
    FavoriteRoomController.to.favoriteRooms.v = <LiveRoom>[_room('1')];
    final site = _ControllableRefreshSite();
    final controller = _ControlledFavoriteController(site);
    Get.put<FavoriteController>(controller, permanent: true);

    await Future<void>.delayed(Duration.zero);
    site.completeNext(_room('1'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.loadding.value, isFalse);

    final pull = controller.refreshData();
    await Future<void>.delayed(Duration.zero);
    expect(controller.loadding.value, isTrue);

    site.completeNext(_room('1'));
    await pull;
    expect(controller.loadding.value, isFalse);
  });
}
