import 'dart:math' as math;

import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';

/// One destination of the home bottom bar, already resolved for drawing.
class HomeNavEntry {
  const HomeNavEntry({required this.key, required this.icon, required this.selectedIcon, required this.label});

  final String key;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// The Flutter-drawn bottom navigation styles offered next to the platform
/// default (`classic`). Selected in Theme settings → 底部导航栏.
enum HomeBottomNavStyle { minimal, capsule, liquid, nightDock }

HomeBottomNavStyle? homeBottomNavStyleFromKey(String key) {
  return switch (key) {
    'minimal' => HomeBottomNavStyle.minimal,
    'capsule' => HomeBottomNavStyle.capsule,
    'liquid' => HomeBottomNavStyle.liquid,
    'nightDock' => HomeBottomNavStyle.nightDock,
    _ => null,
  };
}

/// Bottom padding shared by the Flutter-drawn bars.
///
/// On HarmonyOS the classic bar is the native `GlassNavBar`, whose visual
/// bottom always sits 16vp above the screen bottom. Custom bars must use the
/// same 16vp there: adding `MediaQuery.padding.bottom` on top pushed them ~20vp
/// higher, so switching styles changed the gap to the system navigation bar.
double _bottomPad(double fallback) {
  return GlassNavBar.isSupported ? 16 : fallback;
}

/// 细胶囊宽度：鸿蒙上对齐原生 `GlassNavBar` 的 `barWidth()` 公式。
///
/// 经典底栏由 ArkTS 绘制，宽度是 `clamp(max(base, 72% 视口), …, 520)` 且左右
/// 至少留 16vp（5 个栏目 base=300，普通手机约 300vp）；细胶囊此前只在内层留
/// 14vp，宽度接近满屏（约 视口-28vp），两者切换时胶囊会明显忽宽忽窄。
/// 非鸿蒙平台经典底栏是满宽的 Material NavigationBar，保持原来的 14vp 边距。
double _capsuleBarWidth(BuildContext context, List<HomeNavEntry> entries) {
  final double viewport = MediaQuery.sizeOf(context).width;
  if (!GlassNavBar.isSupported) return viewport - 28;
  const double sideMargin = 16;
  final double base = entries.length >= 5
      ? 300
      : (entries.any((HomeNavEntry item) => item.label.length > 2) ? 320 : 288);
  final double preferred = math.min(math.max(base, viewport * 0.72), 520);
  return math.min(viewport - sideMargin * 2, preferred);
}

/// Flutter-drawn home bottom bar used when the user picks a non-classic style.
///
/// It floats over the page body (same contract as the HarmonyOS native glass
/// bar) so lists keep scrolling underneath; the content inset lists already
/// reserve via [GlassNavBar.contentInset] stays valid for all three styles.
class HomeBottomNavBar extends StatelessWidget {
  const HomeBottomNavBar({
    super.key,
    required this.style,
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    this.onMultiview,
    this.bottomInset = 0,
  });

  final HomeBottomNavStyle style;
  final List<HomeNavEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Opens the multi-window page from the capsule style's floating button.
  /// Null hides the button (feature disabled in settings).
  final VoidCallback? onMultiview;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: switch (style) {
        HomeBottomNavStyle.minimal => _MinimalBar(
          entries: entries,
          selectedIndex: selectedIndex,
          onSelected: onSelected,
          bottomInset: bottomInset,
        ),
        HomeBottomNavStyle.capsule => _CapsuleBar(
          entries: entries,
          selectedIndex: selectedIndex,
          onSelected: onSelected,
          onMultiview: onMultiview,
          bottomInset: bottomInset,
        ),
        HomeBottomNavStyle.liquid => _LiquidBar(
          entries: entries,
          selectedIndex: selectedIndex,
          onSelected: onSelected,
          bottomInset: bottomInset,
        ),
        HomeBottomNavStyle.nightDock => _NightDockBar(
          entries: entries,
          selectedIndex: selectedIndex,
          onSelected: onSelected,
          onMultiview: onMultiview,
          bottomInset: bottomInset,
        ),
      },
    );
  }
}

/// Style A — 极简文字：无图标，纯文字标签，选中项主色 + 发光短线。
class _MinimalBar extends StatelessWidget {
  const _MinimalBar({
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    required this.bottomInset,
  });

  final List<HomeNavEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final Color highlight = colors.primary;
    final Color idle = colors.onSurfaceVariant.withValues(alpha: 0.78);
    return Container(
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.96),
        border: Border(top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.32), width: 0.6)),
      ),
      padding: EdgeInsets.fromLTRB(8, 6, 8, _bottomPad(6 + bottomInset)),
      child: Row(
        children: [
          for (int i = 0; i < entries.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selectedIndex,
                label: entries[i].label,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onSelected(i),
                  child: SizedBox(
                    height: 52,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 160),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: i == selectedIndex ? FontWeight.w700 : FontWeight.w500,
                            color: i == selectedIndex ? highlight : idle,
                            letterSpacing: 0.3,
                          ),
                          child: Text(entries[i].label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(height: 5),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: 2,
                          width: i == selectedIndex ? 18 : 0,
                          decoration: BoxDecoration(
                            color: highlight,
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: i == selectedIndex
                                ? <BoxShadow>[BoxShadow(color: highlight.withValues(alpha: 0.7), blurRadius: 8)]
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Style B — 细胶囊：悬浮的细长深色胶囊 + 右下角独立的多画面悬浮按钮。
class _CapsuleBar extends StatelessWidget {
  const _CapsuleBar({
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    required this.onMultiview,
    required this.bottomInset,
  });

  final List<HomeNavEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback? onMultiview;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color highlight = colors.primary;
    final Color idle = colors.onSurfaceVariant.withValues(alpha: 0.82);

    final double barWidth = _capsuleBarWidth(context, entries);
    return Padding(
      padding: EdgeInsets.only(bottom: _bottomPad(12 + bottomInset)),
      child: Center(
        heightFactor: 1,
        child: SizedBox(
          width: barWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (onMultiview != null)
                Padding(
                  padding: const EdgeInsets.only(right: 2, bottom: 8),
                  child: Semantics(
                    button: true,
                    label: i18n('multiview_title'),
                    child: GestureDetector(
                      onTap: onMultiview,
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[colors.primary, Color.lerp(colors.primary, Colors.white, 0.22)!],
                          ),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: colors.primary.withValues(alpha: 0.45),
                              blurRadius: 18,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Icon(Icons.grid_view_rounded, size: 22, color: colors.onPrimary),
                      ),
                    ),
                  ),
                ),
              Container(
                height: 56,
                decoration: BoxDecoration(
                  color: dark
                      ? colors.surfaceContainer.withValues(alpha: 0.92)
                      : colors.surface.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: colors.outlineVariant.withValues(alpha: dark ? 0.22 : 0.5), width: 0.8),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.42 : 0.12),
                      blurRadius: 22,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    for (int i = 0; i < entries.length; i++)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: i == selectedIndex,
                          label: entries[i].label,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(28),
                            onTap: () => onSelected(i),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  i == selectedIndex ? entries[i].selectedIcon : entries[i].icon,
                                  size: 21,
                                  color: i == selectedIndex ? highlight : idle,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  entries[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.1,
                                    fontWeight: i == selectedIndex ? FontWeight.w600 : FontWeight.w500,
                                    color: i == selectedIndex ? highlight : idle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Style C — 液态玻璃：贴边玻璃质感横栏，选中项用主色圆角滑块包住。
///
/// 不再用 `BackdropFilter`：底栏悬浮在会滚动的页面之上，实时背景模糊要在
/// 每一帧对整条底栏背后的画面做一次离屏高斯模糊（sigma 18 @3x ≈ 54px），
/// 滚动和切换页签时肉眼可见掉帧；而这里底色 alpha 本就在 0.9 以上，模糊出来
/// 的内容几乎看不出来。现在改用接近不透明的渐变底色 + 顶部高光描边模拟玻璃，
/// 选中滑块的阴影也去掉了模糊（改用描边提亮），整条底栏不再逐帧模糊。
class _LiquidBar extends StatelessWidget {
  const _LiquidBar({
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    required this.bottomInset,
  });

  final List<HomeNavEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color idle = colors.onSurfaceVariant.withValues(alpha: 0.82);
    // 上下微微变亮的渐变 + 顶部 0.6 高光线，代替毛玻璃的折射感。
    final Color topTint = Color.alphaBlend(
      Colors.white.withValues(alpha: dark ? 0.06 : 0.55),
      colors.surface,
    );
    final Color bottomTint = colors.surfaceContainerHigh;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            topTint.withValues(alpha: dark ? 0.95 : 0.97),
            bottomTint.withValues(alpha: dark ? 0.93 : 0.95),
          ],
        ),
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: dark ? 0.28 : 0.55), width: 0.6),
        ),
      ),
      padding: EdgeInsets.fromLTRB(8, 6, 8, _bottomPad(6 + bottomInset)),
      child: Row(
        children: [
          for (int i = 0; i < entries.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selectedIndex,
                label: entries[i].label,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelected(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    height: 46,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: i == selectedIndex ? colors.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: i == selectedIndex
                            ? colors.onPrimary.withValues(alpha: 0.22)
                            : Colors.transparent,
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          i == selectedIndex ? entries[i].selectedIcon : entries[i].icon,
                          size: 20,
                          color: i == selectedIndex ? colors.onPrimary : idle,
                        ),
                        if (i == selectedIndex) ...<Widget>[
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              entries[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: colors.onPrimary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 夜场放映厅的底栏 dock：深色玻璃胶囊，栏目均分整条底栏。
class _NightDockBar extends StatelessWidget {
  const _NightDockBar({
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    required this.bottomInset,
  });

  final List<HomeNavEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final Color accent = Theme.of(context).colorScheme.primary;
    final Color idle = const Color(0xFF9FB0AD);

    Widget item(int i) {
      final bool selected = i == selectedIndex;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: entries[i].label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelected(i),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(selected ? entries[i].selectedIcon : entries[i].icon, size: 22, color: selected ? accent : idle),
                const SizedBox(height: 2),
                Text(
                  entries[i].label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? accent : idle,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget multiviewButton({double size = 54}) {
      return Semantics(
        button: true,
        label: i18n('multiview_title'),
        child: GestureDetector(
          onTap: onMultiview,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[const Color(0xFF5FF5DC), accent],
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(color: accent.withValues(alpha: 0.55), blurRadius: 18, offset: const Offset(0, 4)),
              ],
            ),
            child: Icon(Icons.grid_view_rounded, size: size * 0.44, color: const Color(0xFF04211C)),
          ),
        ),
      );
    }

    Widget dockBar(List<Widget> children) {
      return Container(
        height: 60,
        decoration: BoxDecoration(
          color: const Color(0xE612171E),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: accent.withValues(alpha: 0.22), width: 1),
          boxShadow: <BoxShadow>[
            BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 24, offset: const Offset(0, 8)),
            BoxShadow(color: accent.withValues(alpha: 0.12), blurRadius: 22),
          ],
        ),
        child: Row(children: children),
      );
    }

    final double bottomPad = _bottomPad(12 + bottomInset);
    if (!centerInSlot) {
      // 无中央按钮，或奇数栏目：栏目等分整条底栏；多画面按钮悬浮在右上方。
      final List<Widget> children = <Widget>[for (int i = 0; i < entries.length; i++) item(i)];
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            if (showCenter)
              Padding(padding: const EdgeInsets.only(right: 4, bottom: 8), child: multiviewButton(size: 50)),
            dockBar(children),
          ],
        ),
      );
    }

    final int leftCount = entries.length ~/ 2;
    final List<Widget> children = <Widget>[
      for (int i = 0; i < leftCount; i++) item(i),
      const SizedBox(width: 66),
      for (int i = leftCount; i < entries.length; i++) item(i),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPad),
      child: SizedBox(
        height: 64,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[dockBar(children), multiviewButton()],
        ),
      ),
    );
  }
}
