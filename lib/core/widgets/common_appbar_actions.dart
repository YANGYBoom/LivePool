import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';

class CommonAppBarActions extends StatelessWidget {
  /// 关注页有自己的本地搜索（只搜已关注直播间），因此隐藏通用搜索入口。
  final bool showSearch;
  const CommonAppBarActions({super.key, this.showSearch = true});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSearch)
          IconButton(
            tooltip: i18n('search_live'),
            onPressed: () => Get.toNamed(RoutePath.kSearch),
            icon: const Icon(Remix.search_line, size: 22),
          ),
        PopupMenuButton<int>(
          tooltip: i18n("more"),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          offset: const Offset(0, 10),
          position: PopupMenuPosition.under,
          constraints: anchoredMenuConstraints(context),
          onSelected: (index) {
            switch (index) {
              case 0:
                Get.toNamed(RoutePath.kSearch);
                break;
              case 1:
                Get.toNamed(RoutePath.kToolbox);
                break;
              case 2:
                AppNavigator.toMultiview();
                break;
            }
          },

          itemBuilder: (context) => [
            if (showSearch)
              PopupMenuItem(
                value: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(Remix.search_line, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 12),
                    Text(i18n("search_live"), style: AppTextStyles.t14),
                  ],
                ),
              ),

            PopupMenuItem(
              value: 1,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Icon(Remix.link, size: 20, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 12),
                  Text(i18n("open_link"), style: AppTextStyles.t14),
                ],
              ),
            ),
            if (SettingsService.to.app.enableMultiView.v)
              PopupMenuItem(
                value: 2,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(Remix.layout_grid_line, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 12),
                    Text(i18n("multiview_title"), style: AppTextStyles.t14),
                  ],
                ),
              ),
          ],
          child: const SizedBox.square(dimension: kMinInteractiveDimension, child: Icon(Remix.more_2_fill, size: 22)),
        ),

        const SizedBox(width: 4),
      ],
    );
  }
}
