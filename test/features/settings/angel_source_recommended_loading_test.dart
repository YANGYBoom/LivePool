import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/network/http_client.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/plugins/angel/install/recommended_sources.dart';
import 'package:livepool/plugins/angel/install/source_cache.dart';
import 'package:livepool/plugins/angel/model/remote_source.dart';
import 'package:livepool/plugins/angel/presentation/angel_source_page.dart';

/// 直接给出响应、不碰真实网络的 dio 适配器；[onFetch] 由用例控制返回时机。
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions options) onFetch;

  /// 真实发出过多少次请求：用来断言「有缓存就不再请求」。
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    calls++;
    return onFetch(options);
  }

  @override
  void close({bool force = false}) {}
}

String _sourceJson() => jsonEncode(<String, Object?>{
  'sourceName': '测试源',
  'plugins': <Object?>[
    <String, Object?>{
      'pluginId': 'demo',
      'version': '1.0.0',
      'platformName': '测试插件',
      'zipURL': 'https://example.com/demo-1.0.0.zip',
    },
  ],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;
  late HttpClientAdapter originalAdapter;

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => call.method == 'getAll' ? <String, Object>{} : true,
    );
    await EasyLocalization.ensureInitialized();
    Get.testMode = true;
  });

  setUp(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    originalAdapter = HttpClient.instance.dio.httpClientAdapter;
  });

  tearDown(() async {
    HttpClient.instance.dio.httpClientAdapter = originalAdapter;
    Get.reset();
    await box.clear();
    await box.close();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    if (!Get.isRegistered<SettingsService>()) Get.put(SettingsService(), permanent: true);
    if (!Get.isRegistered<AppSettingsController>()) Get.put(AppSettingsController(), permanent: true);
    if (!Get.isRegistered<DanmakuSettingsController>()) Get.put(DanmakuSettingsController(), permanent: true);
    if (!Get.isRegistered<FontSettingsController>()) Get.put(FontSettingsController(), permanent: true);
    if (!Get.isRegistered<FavoriteRoomController>()) Get.put(FavoriteRoomController(), permanent: true);
    tester.view.devicePixelRatio = 1;
    // 单元测试里 assets/translations 读不到，界面显示的是原始 key（很长），
    // 视口给宽一点，避免 ListTile 的 trailing 被撑爆而干扰断言。
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        path: 'assets/translations',
        fallbackLocale: const Locale('zh'),
        startLocale: const Locale('zh'),
        child: GetMaterialApp(
          locale: const Locale('zh'),
          theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
          home: const AngelSourcePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('点推荐插件源：不回填地址，loading 出现在该行右箭头左边', (tester) async {
    final Completer<ResponseBody> gate = Completer<ResponseBody>();
    HttpClient.instance.dio.httpClientAdapter = _FakeAdapter((RequestOptions options) => gate.future);
    await pumpPage(tester);

    final AngelRecommendedSource source = AngelRecommendedSources.all.first;
    // 先拿到输入框的 controller：滚动到推荐源后输入框可能被回收。
    final TextEditingController controller = tester.widget<TextField>(find.byType(TextField)).controller!;
    final Finder tile = find.ancestor(of: find.text(source.label), matching: find.byType(ListTile));
    expect(tile, findsOneWidget);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();

    String fieldText() => controller.text;
    expect(fieldText(), isEmpty);

    await tester.tap(tile);
    await tester.pump();

    // 地址栏保持用户自己填的内容，不被推荐源地址覆盖。
    expect(fieldText(), isEmpty, reason: '点推荐源不应把地址写进输入框');
    // 读取按钮不抢 loading：整页只有一个转圈，就是被点的那一行。
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    final Finder rowSpinner = find.descendant(of: tile, matching: find.byType(CircularProgressIndicator));
    expect(rowSpinner, findsOneWidget, reason: '被点的行要立即显示 loading');
    final Finder rowChevron = find.descendant(of: tile, matching: find.byIcon(Icons.chevron_right_rounded));
    expect(rowChevron, findsOneWidget);
    expect(tester.getCenter(rowSpinner).dx < tester.getCenter(rowChevron).dx, isTrue, reason: 'loading 应该在右箭头左边');

    gate.complete(
      ResponseBody.fromString(
        _sourceJson(),
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      ),
    );
    await tester.pumpAndSettle();

    final Finder loadedTile = find.ancestor(of: find.text('测试插件'), matching: find.byType(ListTile));
    expect(loadedTile, findsOneWidget, reason: '读取完成后要直接列出该源的插件');
    expect(rowSpinner, findsNothing);
    expect(fieldText(), isEmpty);
    // 读到的结果写进快照，下次点这个源不用再等网络。
    expect(AngelSourceCache.read(source.url)?.plugins.first.pluginId, 'demo');
    expect(tester.takeException(), isNull);
  });

  testWidgets('已读取过的源直接显示上次结果，只有手动刷新才请求网络', (tester) async {
    final AngelRecommendedSource source = AngelRecommendedSources.all[1];
    await AngelSourceCache.write(
      source.url,
      AngelRemoteSource(
        name: '缓存源',
        url: source.url,
        plugins: const <AngelRemotePlugin>[
          AngelRemotePlugin(
            pluginId: 'cached',
            version: '2.0.0',
            platformName: '缓存插件',
            zipURL: 'https://example.com/cached-2.0.0.zip',
          ),
        ],
      ),
    );
    final Completer<ResponseBody> gate = Completer<ResponseBody>();
    final _FakeAdapter adapter = _FakeAdapter((RequestOptions options) => gate.future);
    HttpClient.instance.dio.httpClientAdapter = adapter;
    await pumpPage(tester);

    final TextEditingController controller = tester.widget<TextField>(find.byType(TextField)).controller!;
    final Finder tile = find.ancestor(of: find.text(source.label), matching: find.byType(ListTile));
    expect(tile, findsOneWidget);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();

    await tester.tap(tile);
    await tester.pump();

    expect(find.text('缓存插件'), findsOneWidget, reason: '有快照要立即展示');
    expect(adapter.calls, 0, reason: '有快照时不再请求网络');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(controller.text, isEmpty);

    // 需要最新版本时点标题行右侧刷新，这时才真的请求。
    final Finder refresh = find.byIcon(Icons.refresh_rounded);
    await tester.ensureVisible(refresh);
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(adapter.calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete(
      ResponseBody.fromString(
        _sourceJson(),
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试插件'), findsOneWidget);
    expect(find.text('缓存插件'), findsNothing);
    expect(adapter.calls, 1);
    expect(tester.takeException(), isNull);
  });
}
