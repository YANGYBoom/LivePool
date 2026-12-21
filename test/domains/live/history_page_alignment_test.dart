import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/app/bootstrap/initial_services.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/domains/live/presentation/history/history_page.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';

/// 历史记录页的卡片必须按行对齐。
///
/// 原来的实现用 `WaterfallFlow`：每列各自向下堆，卡片高度跟着标题行数和是否
/// 有主播名变化，于是两列一错位就一路歪下去。这里用「两行标题 + 一行标题」
/// 混排把那种高度差造出来，再断言同一行两张卡的顶边相同。
LiveRoom _room({
  required String id,
  String? title,
  String? nick,
  String? avatar,
  bool withAudience = true,
}) {
  return LiveRoom(
    roomId: id,
    title: title,
    cover: '',
    nick: nick,
    watching: withAudience ? '1.2万' : '',
    avatar: avatar,
    area: '英雄联盟',
    liveStatus: LiveStatus.live,
    status: true,
    platform: 'douyu',
    isRecord: false,
  );
}

Future<void> _pump(WidgetTester tester, List<LiveRoom> rooms, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  HistoryController.to.historyRooms.v = rooms;
  await tester.pumpWidget(
    const GetMaterialApp(home: HistoryPage()),
  );
  // 卡片封面走网络与缓存，pumpAndSettle 会被加载态拖住。
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;

  setUpAll(() async => Get.testMode = true);

  setUp(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    // 直接用生产的注册表，避免用例里手工拼一套依赖：历史页的卡片链条要
    // SettingsService / Theme / RoomCard / App / Page / Font / Danmaku 全在，
    // 漏一个就在 Card 构建到一半时炸「xxx not found」。
    InitialServices.initGlobalServices();
  });

  tearDown(() async {
    // 不要 Get.reset()：它会清掉所有 permanent 依赖，下一个用例再注册时
    // GetMaterialApp 卸载又会清一遍，依赖就落在「注册了但找不到」的半死状态。
    // 每个用例开头用 isRegistered 兜底重新注册即可。
    await box.clear();
    await box.close();
  });

  testWidgets('双列布局里同一行两张卡片的顶边严格对齐', (tester) async {
    final rooms = <LiveRoom>[
      // 有标题 + 主播行：较高的那种卡。
      _room(id: 'a', title: '【单排第一人】极致身法与极限操作的超长标题测试用例', nick: '邦Sa'),
      // 标题为空、昵称顶标题：RoomCard 会连主播行一起省掉，卡片明显更矮。
      // 这正是截图里左右第 2 行差 58px 的来源，必须造出来才测得到。
      _room(id: 'b', title: null, nick: '许多恩', withAudience: false),
      _room(id: 'c', title: '欢乐时光已经开始了！', nick: '洞主'),
      _room(id: 'd', title: '主播来联盟S2.季前赛day2', nick: '驴酱的冯雨大王'),
    ];
    await _pump(tester, rooms);

    final cards = find.byType(RoomCard, skipOffstage: false);
    expect(cards, findsNWidgets(4));

    final rects = <Rect>[
      for (int i = 0; i < 4; i++) tester.getRect(cards.at(i)),
    ];

    // 第一行两张：左 0 右 1。第二行：左 2 右 3。
    expect(rects[0].top, rects[1].top, reason: '第一行两张卡片必须齐平');
    expect(rects[2].top, rects[3].top, reason: '第二行两张卡片必须齐平');

    // 整页等高：每张卡高度必须一致，否则行与行之间会再次错位。
    for (final r in rects) {
      expect(r.height, rects[0].height, reason: '同一网格里的卡片必须等高');
    }
  });

  testWidgets('宽度变化时卡片仍等高、行仍对齐', (tester) async {
    final rooms = <LiveRoom>[
      _room(id: 'a', title: '【单排第一人】极致身法与极限操作的超长标题测试用例', nick: '邦Sa'),
      _room(id: 'b', title: null, nick: '许多恩', withAudience: false),
      _room(id: 'c', title: '欢乐时光', nick: '洞主'),
      _room(id: 'd', title: '主播来联盟', nick: '驴酱的冯雨大王'),
    ];
    for (final size in <Size>[
      const Size(320, 800),
      const Size(390, 844),
      const Size(430, 900),
    ]) {
      await _pump(tester, rooms, size: size);
      final cards = find.byType(RoomCard, skipOffstage: false);
      final rects = <Rect>[
        for (int i = 0; i < 4; i++) tester.getRect(cards.at(i)),
      ];
      expect(tester.takeException(), isNull, reason: 'size $size 不应溢出');
      for (final r in rects) {
        expect(r.height, rects[0].height, reason: 'size $size 下卡片必须等高');
      }
      expect(rects[0].top, rects[1].top, reason: 'size $size 下第一行必须齐平');
    }
  });
}