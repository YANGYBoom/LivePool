import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/index.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

class _SelectorHarness extends StatefulWidget {
  const _SelectorHarness({required this.favorite, required this.allSites});

  final FavoriteRoomController favorite;
  final List<Site> allSites;

  @override
  State<_SelectorHarness> createState() => _SelectorHarnessState();
}

class _SelectorHarnessState extends State<_SelectorHarness> with TickerProviderStateMixin {
  late TabController _tabController;
  late List<Site> _sites;
  Worker? _worker;

  List<Site> _resolveSites() {
    final List<String> ids = widget.favorite.hotAreasList.toList(growable: false);
    return <Site>[
      for (final String id in ids) widget.allSites.firstWhere((Site site) => site.id == id),
    ];
  }

  @override
  void initState() {
    super.initState();
    _sites = _resolveSites();
    _tabController = TabController(length: _sites.length, vsync: this);
    _worker = ever(widget.favorite.hotAreasList, (_) {
      if (!mounted) return;
      setState(() {
        _tabController.dispose();
        _sites = _resolveSites();
        _tabController = TabController(length: _sites.length, vsync: this);
      });
    });
  }

  @override
  void dispose() {
    _worker?.dispose();
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: PlatformDropdownSelector(
      sites: _sites,
      controller: _tabController,
      allSites: widget.allSites,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Box<dynamic> box;
  late FavoriteRoomController favorite;
  late List<Site> allSites;

  setUp(() async {
    Get.testMode = true;
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    favorite = FavoriteRoomController();
    Get.put<FavoriteRoomController>(favorite);
    final liveSite = Sites.of(Sites.bilibiliSite).liveSite;
    allSites = <Site>[
      Site(id: 'bilibili', liveSite: liveSite, logo: '', name: '哔哩哔哩'),
      Site(id: 'huya', liveSite: liveSite, logo: '', name: '虎牙'),
      Site(id: 'douyu', liveSite: liveSite, logo: '', name: '斗鱼'),
      Site(id: 'xiaohongshu', liveSite: liveSite, logo: '', name: '小红书'),
    ];
    favorite.hotAreasList.assignAll(<String>['bilibili', 'huya']);
  });

  tearDown(() async {
    Get.reset();
    await box.clear();
    await box.close();
  });

  Future<void> pumpHarness(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: _SelectorHarness(favorite: favorite, allSites: allSites),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('平台栏搜索可过滤已启用平台和更多平台', (WidgetTester tester) async {
    await pumpHarness(tester);

    await tester.tap(find.byKey(const ValueKey('platform-picker')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('platform-enabled-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-more-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-option-bilibili')), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-option-douyu')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('platform-search-field')), '斗鱼');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('platform-option-douyu')), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-option-bilibili')), findsNothing);
    expect(find.byKey(const ValueKey('platform-option-huya')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('platform-search-field')), '不存在的平台');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('platform-search-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('platform-option-douyu')), findsNothing);
  });

  testWidgets('在更多平台中选中平台会启用并切换过去', (WidgetTester tester) async {
    await pumpHarness(tester);

    await tester.tap(find.byKey(const ValueKey('platform-picker')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('platform-search-field')), '斗鱼');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('platform-option-douyu')));
    await tester.pumpAndSettle();

    expect(favorite.hotAreasList, <String>['bilibili', 'huya', 'douyu']);
    expect(find.byKey(const ValueKey('platform-search-field')), findsNothing);
  });
}