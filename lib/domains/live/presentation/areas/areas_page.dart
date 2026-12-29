import 'areas_grid_view.dart';
import 'night_hall_areas_page.dart';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/widgets/common_appbar_actions.dart';
import 'package:livepool/domains/live/presentation/areas/areas_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

class AreasPage extends GetView<AreasController> {
  const AreasPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraint) {
        return Obx(() {
          // 订阅页面设计：切到夜场设计时改用平台矩阵卡片墙。
          final String pageDesign = SettingsService.to.theme.pageDesign.v;
          final availableSitesList = Sites().availableSites();
          if (availableSitesList.isEmpty) return const Scaffold();
          if (pageDesign == AppConsts.pageDesignNightHall) {
            return NightHallAreasPage(sites: availableSitesList, controller: controller);
          }

          bool showAction = Get.width <= 680;

          return Scaffold(
            appBar: AppBar(
              centerTitle: false,
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  tooltip: i18n('favorite_areas'),
                  onPressed: () => Get.toNamed(RoutePath.kFavoriteAreas),
                  icon: const Icon(Remix.heart_add_2_line),
                ),
                if (showAction) const CommonAppBarActions(),
              ],
              title: Text(i18n('areas_title')),
            ),
            body: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: SearchEntryButton(
                    height: searchEntryHeightFor(context),
                    label: i18n('areas_search_hint'),
                    onPressed: () => Get.toNamed(RoutePath.kSearch),
                  ),
                ),
                Padding(
                  // No horizontal inset here: PlatformDropdownSelector already
                  // applies its own 16 px gutter. Wrapping it in another one
                  // pushed the first platform chip to 32 px while the search
                  // box above stayed at 16 px, so the chip looked shifted right
                  // against every other element on the page.
                  padding: const EdgeInsets.fromLTRB(0, 6, 0, 0),
                  child: PlatformDropdownSelector(sites: availableSitesList, controller: controller.tabController),
                ),
                Expanded(
                  child: TabBarView(
                    controller: controller.tabController,
                    physics: const NeverScrollableScrollPhysics(),
                    children: availableSitesList.map((e) => AreaGridView(e.id)).toList(),
                  ),
                ),
              ],
            ),
          );
        });
      },
    );
  }
}
