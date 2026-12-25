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
import 'package:livepool/plugins/angel/install/plugin_sources.dart';
import 'package:livepool/plugins/angel/install/recommended_sources.dart';
import 'package:livepool/plugins/angel/install/retired_sources.dart';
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

/// 每个请求都拿到一条我们自己控制何时结束的流。
///
/// 不用 `Completer<ResponseBody>` 一次性发同一个响应体：dio 会按请求里的
/// `receiveTimeout` 起一个定时器，响应流不结束定时器就不撤；被取消或从未被
/// 消费的候选地址会把定时器留到测试结束，报「A Timer is still pending」。
class _GateAdapter implements HttpClientAdapter {
  final List<StreamController<Uint8List>> _pending = <StreamController<Uint8List>>[];

  /// 真实发出过多少次请求：用来断言「有缓存就不再请求」。
  int calls = 0;

  /// 放行之后新发起的请求直接拿到这份响应。
  ///
  /// 插件源索引是「一波候选地址并行 + 失败换下一波」，什么时候发起下一波
  /// 由被测代码决定；只要放行后仍走挂起流，晚发起的请求就会一直悬着，
  /// 测试结尾报「A Timer is still pending」。
  String? _body;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    calls++;
    final String? body = _body;
    if (body != null) {
      return Future<ResponseBody>.value(
        ResponseBody.fromString(
          body,
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>[Headers.jsonContentType],
          },
        ),
      );
    }
    final StreamController<Uint8List> controller = StreamController<Uint8List>();
    _pending.add(controller);
    return Future<ResponseBody>.value(
      ResponseBody(
        controller.stream,
        200,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
      ),
    );
  }

  /// 放行：结束当前挂起的响应，之后发起的请求直接返回同一份内容。
  void respond(String body) {
    _body = body;
    final Uint8List bytes = Uint8List.fromList(utf8.encode(body));
    for (final StreamController<Uint8List> controller in _pending) {
      if (controller.isClosed) continue;
      controller.add(bytes);
      controller.close();
    }
    _pending.clear();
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
  late HttpClientAdapter originalPluginAdapter;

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
    // 插件源索引走插件专用出口（跟随「插件代理」），fake 要装在同一个 dio 上。
    originalPluginAdapter = HttpClient.instance.pluginDio.httpClientAdapter;
  });

  tearDown(() async {
    HttpClient.instance.dio.httpClientAdapter = originalAdapter;
    HttpClient.instance.pluginDio.httpClientAdapter = originalPluginAdapter;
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
    final _GateAdapter adapter = _GateAdapter();
    HttpClient.instance.pluginDio.httpClientAdapter = adapter;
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

    adapter.respond(_sourceJson());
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
    final _GateAdapter adapter = _GateAdapter();
    HttpClient.instance.pluginDio.httpClientAdapter = adapter;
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
    // 首轮会并行请求首选地址和镜像，具体几个请求由候选列表决定；
    // 这里只要求"真的发起了请求"，而加载完成后不能再多发。
    expect(adapter.calls, greaterThanOrEqualTo(1));
    final int callsAfterRefresh = adapter.calls;
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    adapter.respond(_sourceJson());
    await tester.pumpAndSettle();
    expect(find.text('测试插件'), findsOneWidget);
    expect(find.text('缓存插件'), findsNothing);
    expect(adapter.calls, callsAfterRefresh, reason: '加载完成后不应再重复请求');
    expect(tester.takeException(), isNull);
  });

  testWidgets('已下线的官方源：列表项标记为下线，点击与读取都不发请求', (tester) async {
    const String retiredUrl = 'https://plugins.carsonn.works/s/P8ZU4fGkYbaS.json';
    // 旧配置里残留的官方源，打开页面就在「已配置的插件源」里。
    await AngelPluginSourceStore.add(retiredUrl);
    final _FakeAdapter adapter = _FakeAdapter(
      (RequestOptions options) async => throw StateError('已下线的官方源不应发起请求'),
    );
    HttpClient.instance.pluginDio.httpClientAdapter = adapter;
    await pumpPage(tester);

    final AngelRetiredSource retired = AngelRetiredSources.all.first;
    expect(AngelRetiredSources.matchUrl(retiredUrl), same(retired));
    expect(
      AngelRetiredSources.matchUrl('plugins.carsonn.works/api/plugins'),
      same(retired),
      reason: '没有协议头的站点根地址也要识别出来',
    );
    expect(
      AngelRetiredSources.matchUrl('https://raw.githubusercontent.com/MoYuM/angellive-plugins/main/plugins.json'),
      isNull,
    );
    // 当年只写 key 的短链、以及官方深链，同样认为已失效。
    expect(AngelRetiredSources.matchUrl('P8ZU4fGkYbaS'), same(retired), reason: '裸 key 短链已无法展开');
    expect(
      AngelRetiredSources.matchUrl('angellive://install-source?source=P8ZU4fGkYbaS'),
      same(retired),
      reason: '官方深链指向的短链也已失效',
    );
    expect(AngelRetiredSources.matchUrl('demo'), isNull, reason: '太短的字符串不当成短链');
    expect(AngelRetiredSources.matchUrl('localhost'), isNull, reason: '九位主机名不能被当成短链');

    final Finder tile = find.ancestor(of: find.text(retired.label), matching: find.byType(ListTile));
    expect(tile, findsOneWidget, reason: '已下线的官方源要单独标出来');
    expect(
      find.descendant(of: tile, matching: find.byIcon(Icons.link_off_rounded)),
      findsOneWidget,
      reason: '用断链图标表示已下线',
    );

    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(adapter.calls, 0, reason: '整站已停，点击不应再等一次超时');
    // 副标题给出下线原因与改用推荐源的提示（测试环境读不到 assets 文案，显示 key）。
    expect(
      find.descendant(of: tile, matching: find.textContaining('angel_plugin_source_retired_hint')),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: '不发请求就不该转圈');
    expect(tester.takeException(), isNull);

    // 手动把这条地址填进输入框：读取按钮直接不可用。
    await tester.ensureVisible(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), retiredUrl);
    await tester.pumpAndSettle();
    final Finder loadButton = find.byWidgetPredicate((Widget widget) => widget is FilledButton);
    expect(loadButton, findsOneWidget);
    expect(
      tester.widget<FilledButton>(loadButton).onPressed,
      isNull,
      reason: '输入已下线域名时读取按钮应禁用',
    );
    expect(adapter.calls, 0);
    expect(tester.takeException(), isNull);
  });
}
