import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/index.dart';

/// 子页面标题栏的紧凑间距守卫：返回键触控区 40dp，标题紧随其后（40dp 起），
/// 与播放详情页的 LivePlayHeader 保持一致；不可返回的页面不显示返回键。
void main() {
  testWidgets('可返回页面：返回键宽 40dp，标题紧贴其后', (WidgetTester tester) async {
    final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: ThemeData(useMaterial3: true),
        home: const Scaffold(body: Text('home')),
      ),
    );

    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: const LivePoolAppBar(title: Text('平台显示与授权')),
          body: const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Offset appBarPos = tester.getTopLeft(find.byType(AppBar));
    final Offset titlePos = tester.getTopLeft(find.text('平台显示与授权'));
    final Size backSize = tester.getSize(find.byType(LivePoolBackButton));

    expect(backSize.width, 40);
    expect(titlePos.dx - appBarPos.dx, 40);
  });

  testWidgets('不可返回页面：不显示返回键，标题保留默认左边距', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: const Scaffold(
          appBar: LivePoolAppBar(title: Text('我的')),
          body: SizedBox(),
        ),
      ),
    );

    final Offset appBarPos = tester.getTopLeft(find.byType(AppBar));
    final Offset titlePos = tester.getTopLeft(find.text('我的'));

    expect(find.byType(LivePoolBackButton), findsNothing);
    expect(titlePos.dx - appBarPos.dx, NavigationToolbar.kMiddleSpacing);
  });
}
