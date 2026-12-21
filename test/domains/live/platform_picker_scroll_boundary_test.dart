import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/platform/desktop_manager.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

void main() {
  testWidgets('平台选择弹窗的内容滚动会被边界拦住', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 600);
    addTearDown(tester.view.reset);

    const List<String> ids = <String>[
      Sites.bilibiliSite,
      Sites.douyuSite,
      Sites.huyaSite,
      Sites.douyinSite,
      Sites.kuaishouSite,
      Sites.ccSite,
      Sites.twitchSite,
      Sites.soopSite,
      Sites.yySite,
      Sites.acfunSite,
      Sites.picartoSite,
      Sites.twitcastingSite,
      Sites.missevanSite,
      Sites.inkeSite,
      Sites.kilakilaSite,
      Sites.xiaohongshuSite,
      Sites.sixRoomSite,
      Sites.lookLiveSite,
      Sites.seventeenLiveSite,
    ];
    final sites = <Site>[
      for (final String id in ids) Site(id: id, liveSite: Sites.of(id).liveSite, logo: '', name: id),
    ];
    expect(sites.length, greaterThan(10));
    final controller = TabController(length: sites.length, vsync: tester);

    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: MyCustomScrollBehavior(),
        home: Scaffold(
          body: Column(
            children: [
              PlatformDropdownSelector(sites: sites, controller: controller),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('platform-picker')));
    await tester.pumpAndSettle();

    final StatefulElement popupScrollable = find
        .byElementPredicate((Element element) {
          if (element is! StatefulElement) return false;
          final State state = element.state;
          if (state is! ScrollableState) return false;
          return state.widget.axisDirection == AxisDirection.down && state.position.maxScrollExtent > 0;
        })
        .evaluate()
        .cast<StatefulElement>()
        .last;
    final ScrollPosition position = (popupScrollable.state as ScrollableState).position;
    expect(position.maxScrollExtent, greaterThan(0));

    final Finder popupScrollView = find.byWidgetPredicate(
      (Widget widget) => widget is SingleChildScrollView && widget.scrollDirection == Axis.vertical,
    );
    final Offset dragOrigin = tester.getCenter(popupScrollView.last);

    // 往上猛拖（越过内容末尾）：松手后不能停在越界位置。
    await tester.dragFrom(dragOrigin, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent + 0.01));
    expect(position.pixels, greaterThanOrEqualTo(position.minScrollExtent - 0.01));

    // 往下猛拖（越过内容开头）：同样必须回到边界内。
    await tester.dragFrom(dragOrigin, const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThanOrEqualTo(position.minScrollExtent - 0.01));
    expect(position.pixels, lessThanOrEqualTo(position.maxScrollExtent + 0.01));

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
