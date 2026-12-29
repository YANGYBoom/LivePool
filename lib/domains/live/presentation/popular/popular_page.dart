import 'popular_grid_view.dart';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/widgets/common_appbar_actions.dart';
import 'package:livepool/domains/live/presentation/popular/popular_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_dropdown_selector.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_auto_runner.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_background_banner.dart';

class PopularPage extends GetView<PopularController> {
  const PopularPage({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraint) {
        return Obx(() {
          // 订阅页面设计：经典 ↔ 夜场切换时首页头部与平台栏立即重排。
          final bool nightHall = SettingsService.to.theme.pageDesign.v == AppConsts.pageDesignNightHall;
          final isCompact = Get.width <= 680;
          // 品牌字标：与「关于」页同源（app_name），按字面长度对半分两色。
          // 如「LivePool」→ Live/Pool。
          final String brandName = i18nOr('app_name', 'LivePool');
          final int brandSplit = brandName.length < 2 ? brandName.length : (brandName.length / 2).ceil();
          final sites = controller.sites;
          // 读一次后台检测状态：开始/结束时整个页面重建，状态条高度随之变化。
          final bool sourceCheckBackgroundRunning = SourceCheckAutoRunner.instance.running.value;

          if (sites.isEmpty) {
            return const Scaffold();
          }

          final colors = Theme.of(context).colorScheme;
          // 后台静默检测进行时，在平台标签下方留出状态条的高度。
          final double bannerHeight = sourceCheckBackgroundRunning ? SourceCheckBackgroundBanner.height : 0;
          final platformHeight = PlatformDropdownSelector.heightFor(context);

          return Scaffold(
            appBar: AppBar(
              centerTitle: false,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              automaticallyImplyLeading: false,
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (nightHall)
                    Container(
                      width: isCompact ? 26 : 30,
                      height: isCompact ? 26 : 30,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[Color(0xFF8AF7E4), Color(0xFF2EE6C5), Color(0xFF1CA9C4)],
                        ),
                      ),
                      child: Icon(Icons.water_drop_rounded, color: const Color(0xFF04211C), size: isCompact ? 16 : 18),
                    )
                  else
                    Icon(Icons.play_circle_fill_rounded, color: colors.primary, size: isCompact ? 25 : 28),
                  const SizedBox(width: 8),
                  RichText(
                    maxLines: 1,
                    text: TextSpan(
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w800,
                        fontSize: isCompact ? 21 : 23,
                        letterSpacing: -0.6,
                      ),
                      children: [
                        TextSpan(text: brandName.substring(0, brandSplit)),
                        TextSpan(
                          text: brandName.substring(brandSplit),
                          style: TextStyle(color: colors.primary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: isCompact
                  ? [
                      IconButton(
                        tooltip: i18n('search_live'),
                        onPressed: () => Get.toNamed(RoutePath.kSearch),
                        icon: const Icon(Icons.search_rounded),
                      ),
                    ]
                  : [const CommonAppBarActions()],
              bottom: PreferredSize(
                preferredSize: Size.fromHeight(platformHeight + bannerHeight),
                child: Column(
                  children: [
                    PlatformDropdownSelector(
                      key: const ValueKey('popular-platform-tabs'),
                      sites: sites,
                      controller: controller.tabController,
                    ),
                    const SourceCheckBackgroundBanner(),
                  ],
                ),
              ),
            ),
            body: TabBarView(
              controller: controller.tabController,
              physics: const LivePoolBoundedScrollPhysics(),
              children: sites.map((site) => PopularGridView(site.id)).toList(),
            ),
          );
        });
      },
    );
  }
}
