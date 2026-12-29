import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/common_appbar_actions.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/areas/areas_controller.dart';
import 'package:livepool/domains/live/presentation/areas/areas_grid_view.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';

/// 「夜场放映厅」设计的分区页：一级直达，标题下方就是平台页签与分区内容，
/// 不再先经过平台矩阵卡片墙再进第二层页面（层级多、卡片信息重复显得繁琐）。
class NightHallAreasPage extends StatelessWidget {
  const NightHallAreasPage({super.key, required this.sites, required this.controller});

  final List<Site> sites;
  final AreasController controller;

  @override
  Widget build(BuildContext context) {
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
                  const CommonAppBarActions(),
                ],
              ),
            ),
            PlatformDropdownSelector(sites: sites, controller: controller.tabController),
            Expanded(
              child: TabBarView(
                controller: controller.tabController,
                physics: const NeverScrollableScrollPhysics(),
                children: sites.map((Site e) => AreaGridView(e.id)).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
