import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/search/search_controller.dart' as search;
import 'package:livepool/domains/live/presentation/search/search_ranking.dart';
import 'package:livepool/shared/platforms/live_site.dart';
import 'package:livepool/get/get.dart';

Site _site(String id) => Site(id: id, name: id, logo: '', liveSite: LiveSite());

class _FailingSearchSite extends LiveSite {
  @override
  Future<List<LiveRoom>> searchRooms(String keyword, {int page = 1, int pageSize = 30}) async {
    throw Exception('simulated network unavailable');
  }
}

/// Serves a fixed page per request so pagination ordering can be asserted.
class _PagedSearchSite extends LiveSite {
  _PagedSearchSite(this.pages);

  final List<List<LiveRoom>> pages;

  @override
  Future<List<LiveRoom>> searchRooms(String keyword, {int page = 1, int pageSize = 30}) async {
    return page >= 1 && page <= pages.length ? pages[page - 1] : const <LiveRoom>[];
  }
}

LiveRoom _room(String id, String watching) => LiveRoom(
  platform: 'bilibili',
  roomId: id,
  title: id,
  watching: watching,
  status: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    Get.testMode = true;
    // Ranked search results read the audience policy from app settings.
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<AppSettingsController>()) Get.put(AppSettingsController(), permanent: true);
  });

  tearDownAll(Hive.close);

  test('a platform without native search settles into an explanatory no-result state', () async {
    final controller = search.SearchController(searchSites: [_site('unsupported_search_fixture')]);
    controller.index.value = 1;
    controller.searchController.text = 'music';

    await controller.doSearch();

    expect(controller.searched.value, isTrue);
    expect(controller.loading.value, isFalse);
    expect(controller.pendingSiteCount.value, 0);
    expect(controller.results, isEmpty);
    expect(controller.errorMessage.value, isNotEmpty);
    controller.onClose();
  });

  test('switching a searched page with an empty draft clears the old platform results', () async {
    final controller = search.SearchController(searchSites: [_site('first_fixture'), _site('second_fixture')]);
    controller.searched.value = true;
    controller.loading.value = true;
    controller.loadingMore.value = true;
    controller.pendingSiteCount.value = 3;
    controller.hasMore.value = true;
    controller.errorMessage.value = 'old platform failure';
    controller.results.add(LiveRoom(platform: 'first_fixture', roomId: 'old-room', title: 'Old result'));

    controller.selectPlatform(1);

    expect(controller.index.value, 1);
    expect(controller.searched.value, isFalse);
    expect(controller.loading.value, isFalse);
    expect(controller.loadingMore.value, isFalse);
    expect(controller.pendingSiteCount.value, 0);
    expect(controller.hasMore.value, isFalse);
    expect(controller.errorMessage.value, isEmpty);
    expect(controller.results, isEmpty);
    controller.onClose();
  });

  test('switching platforms with a keyword replaces prior results instead of showing stale cards', () async {
    final controller = search.SearchController(searchSites: [_site('first_fixture'), _site('second_fixture')]);
    controller.searched.value = true;
    controller.results.add(LiveRoom(platform: 'first_fixture', roomId: 'old-room', title: 'Old result'));
    controller.searchController.text = 'music';

    controller.selectPlatform(1);
    await Future<void>.delayed(Duration.zero);

    expect(controller.searched.value, isTrue);
    expect(controller.loading.value, isFalse);
    expect(controller.results, isEmpty);
    expect(controller.errorMessage.value, isNotEmpty);
    controller.onClose();
  });

  test('a network failure settles loading and preserves a retryable error state', () async {
    final controller = search.SearchController(
      searchSites: [Site(id: Sites.bilibiliSite, name: 'Test', logo: '', liveSite: _FailingSearchSite())],
    );
    controller.index.value = 1;
    controller.searchController.text = 'music';

    await controller.doSearch();

    expect(controller.searched.value, isTrue);
    expect(controller.loading.value, isFalse);
    expect(controller.loadingMore.value, isFalse);
    expect(controller.pendingSiteCount.value, 0);
    expect(controller.results, isEmpty);
    expect(controller.errorMessage.value, isNotEmpty);
    expect(controller.canSearchNatively, isTrue);
    controller.onClose();
  });

  test('loading another page appends new rooms instead of reordering visible results', () async {
    final controller = search.SearchController(
      searchSites: [
        Site(
          id: Sites.bilibiliSite,
          name: 'Test',
          logo: '',
          liveSite: _PagedSearchSite([
            [_room('a', '1000'), _room('b', '10')],
            [_room('c', '9000')],
          ]),
        ),
      ],
    );
    controller.index.value = 1;
    controller.searchController.text = 'music';

    await controller.doSearch();
    expect(controller.results.map((room) => room.roomId), ['a', 'b']);
    expect(controller.hasMore.value, isTrue);

    await controller.loadMore();

    // The high-audience room from page two stays at the tail; the cards the
    // user already scrolled past keep their indexes.
    expect(controller.results.map((room) => room.roomId), ['a', 'b', 'c']);
    expect(controller.loadingMore.value, isFalse);
    controller.onClose();
  });

  test('an explicit sort change still ranks the whole result pool', () async {
    final controller = search.SearchController(
      searchSites: [
        Site(
          id: Sites.bilibiliSite,
          name: 'Test',
          logo: '',
          liveSite: _PagedSearchSite([
            [_room('a', '1000'), _room('b', '10')],
            [_room('c', '9000')],
          ]),
        ),
      ],
    );
    controller.index.value = 1;
    controller.searchController.text = 'music';

    await controller.doSearch();
    await controller.loadMore();
    controller.setSortMode(LiveSearchSortMode.audience);

    expect(controller.results.map((room) => room.roomId), ['c', 'a', 'b']);
    controller.onClose();
  });
}
