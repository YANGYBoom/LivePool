import 'package:flutter/material.dart';
import 'package:livepool/core/widgets/menu_button.dart';
import 'package:livepool/core/widgets/scrollable_tab_bar.dart';
import 'package:livepool/core/utils/i18n.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

/// Visible platform filters with a compact anchored picker for long lists.
///
/// The strip owns its 16 px content gutter. Most call sites drop it straight
/// into a column or an AppBar bottom, with no wrapper of their own, so the
/// gutter has to live here. A caller that also insets it horizontally will
/// double the gutter and push the first chip to 32 px - see the alignment test
/// in `areas_page_alignment_test.dart`.
class PlatformDropdownSelector extends StatelessWidget {
  const PlatformDropdownSelector({super.key, required this.sites, required this.controller});

  final List<Site> sites;
  final TabController controller;

  /// Horizontal inset applied by the tab strip itself.
  ///
  /// A page that already insets its content must not inset this widget again.
  static const double contentInset = 16;

  static double heightFor(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(14) * 1.4 + 24).clamp(52.0, double.infinity);

  @override
  Widget build(BuildContext context) {
    if (sites.isEmpty || controller.length == 0) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final height = heightFor(context);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => SizedBox(
        height: height,
        child: Row(
          children: [
            Expanded(
              child: ScrollableTabBar(
                controller: controller,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: const EdgeInsets.symmetric(horizontal: contentInset),
                labelPadding: EdgeInsets.zero,
                indicator: const BoxDecoration(),
                indicatorPadding: EdgeInsets.zero,
                dividerHeight: 0,
                dividerColor: Colors.transparent,
                // The tab's default InkWell overlay is rectangular. The chip
                // below owns the selected background, so forwarding the
                // overlay would briefly render a second square selection while
                // a pointer is pressed or a tab animation is settling.
                overlayColor: ScrollableTabBar.noSelectionOverlay,
                splashFactory: ScrollableTabBar.noSelectionSplash,
                tabs: List.generate(sites.length, (index) {
                  final selected = index == controller.index;
                  return Tab(
                    height: height,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: selected ? colors.primaryContainer : colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlatformLogo(site: sites[index], size: 18),
                            const SizedBox(width: 7),
                            Text(
                              sites[index].name,
                              style: const TextStyle(fontSize: 14, height: 1.4).copyWith(
                                color: selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
            if (sites.length > 1)
              PopupMenuButton<int>(
                key: const ValueKey('platform-picker'),
                tooltip: i18nOr('platform_picker_title', '选择直播平台'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                color: colors.surfaceContainerLow,
                position: PopupMenuPosition.under,
                offset: const Offset(0, 8),
                constraints: anchoredMenuConstraints(context),
                onSelected: (index) {
                  if (index >= 0 && index < controller.length) {
                    controller.animateTo(index, curve: Curves.easeOutCubic);
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<int>>[
                  for (int index = 0; index < sites.length; index++)
                    PopupMenuItem<int>(
                      value: index,
                      child: MenuListTile(
                        leading: PlatformLogo(site: sites[index], size: 28),
                        text: sites[index].name,
                        trailing: index == controller.index
                            ? Icon(Icons.check_rounded, color: colors.primary)
                            : null,
                      ),
                    ),
                ],
                child: IgnorePointer(
                  child: IconButton(
                    tooltip: i18nOr('platform_picker_title', '选择直播平台'),
                    onPressed: () {},
                    icon: const Icon(Icons.tune_rounded, size: 20),
                  ),
                ),
              ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
