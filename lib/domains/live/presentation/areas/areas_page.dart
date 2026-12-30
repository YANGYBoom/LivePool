import 'areas_grid_view.dart';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/common_appbar_actions.dart';
import 'package:livepool/domains/live/presentation/areas/areas_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

/// 统一页面设计的分区页：一级直达，标题下方就是平台页签与分区内容，
/// 不再先经过平台矩阵卡片墙再进第二层页面。
class AreasPage extends GetView<AreasController> {
  const AreasPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final List<Site> availableSitesList = Sites().availableSites();
      if (availableSitesList.isEmpty) return const Scaffold();
      final ColorScheme colors = Theme.of(context).colorScheme;

      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        i18n('areas_title'),
                        style: TextStyle(
                          fontSize: 34,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                          color: colors.onSurface,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: i18n('favorite_areas'),
                      onPressed: () => Get.toNamed(RoutePath.kFavoriteAreas),
                      icon: const Icon(Remix.heart_add_2_line),
                    ),
                    const CommonAppBarActions(),
                  ],
                ),
              ),
              PlatformDropdownSelector(sites: availableSitesList, controller: controller.tabController),
              Expanded(
                child: TabBarView(
                  controller: controller.tabController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: availableSitesList.map((Site e) => AreaGridView(e.id)).toList(),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
