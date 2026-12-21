import 'dart:async';

import 'package:flutter_svg/svg.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/player/presentation/danmaku/danmaku_settings_content.dart';
import 'package:livepool/core/player/presentation/danmaku/danmaku_surface_settings.dart';

/// The danmaku, danmaku-settings and video-fit actions every player surface
/// shows.
///
/// These three are the controls a viewer reaches for while watching, and they
/// were the room's own until now: the recording player had a text chip for
/// danmaku, no way into the danmaku settings, and its own private idea of "fit".
/// Keeping them in Core is what makes the two pages the same product — the same
/// SVG glyphs, the same panel, the same six fit modes and the same stored
/// setting — without Core knowing anything about rooms or files.
///
/// Responsibilities:
///
/// - render the danmaku toggle, the settings entry and the fit cycle
/// - open the shared danmaku panel
///
/// It does not:
///
/// - decide what a surface's danmaku look is (the settings source does)
/// - own playback or presentation
/// - draw the picture

/// Danmaku on/off, using the player's own glyphs.
///
/// A room toggles its own switch (`VideoController`), a recording the global
/// one; both arrive here through [DanmakuSettingsSource.danmakuHidden], so the
/// button is the same control either way.
class PlayerDanmakuButton extends StatelessWidget {
  const PlayerDanmakuButton({super.key, required this.controller, this.iconColor = Colors.white});

  final DanmakuSettingsSource controller;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Obx(
      () => IconButton(
        key: const ValueKey('player-danmaku-action'),
        tooltip: i18n('danmaku'),
        visualDensity: VisualDensity.standard,
        constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
        onPressed: () => controller.danmakuHidden.toggle(),
        icon: SizedBox.square(
          dimension: 24,
          child: SvgPicture.asset(
            controller.danmakuHidden.value
                ? 'assets/images/video/danmu_close.svg'
                : 'assets/images/video/danmu_open.svg',
            // ignore: deprecated_member_use
            color: iconColor,
          ),
        ),
      ),
    );
  }
}

/// Opens the shared danmaku panel: the same surface the room's danmaku tab
/// embeds, so a recording and a room offer identical controls and presets.
class PlayerDanmakuSettingsButton extends StatelessWidget {
  const PlayerDanmakuSettingsButton({
    super.key,
    required this.controller,
    this.iconColor = Colors.white,
    this.onOpenChanged,
    this.includePipSettings = false,
  });

  final DanmakuSettingsSource controller;
  final Color iconColor;

  /// Called with true while the panel is up and false once it closes.
  ///
  /// A room uses this to pin its control bar open: the bars auto-hide on a
  /// timer, and a bar that disappears behind an open dialog is a bar the viewer
  /// has to re-summon to close it.
  final ValueChanged<bool>? onOpenChanged;

  /// Picture-in-picture has its own settings page; the fullscreen sheet leaves
  /// it out so the live picture stays visible.
  final bool includePipSettings;

  Future<void> _open(BuildContext context) async {
    onOpenChanged?.call(true);
    try {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.58),
        useSafeArea: true,
        builder: (_) => DanmakuSettingsDialog(controller: controller, includePipSettings: includePipSettings),
      );
    } finally {
      onOpenChanged?.call(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('player-danmaku-settings-action'),
      tooltip: i18n('settings_danmaku_title'),
      visualDensity: VisualDensity.standard,
      constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
      onPressed: () => unawaited(_open(context)),
      icon: SizedBox.square(
        dimension: 24,
        child: SvgPicture.asset(
          'assets/images/video/danmu_setting.svg',
          // ignore: deprecated_member_use
          color: iconColor,
        ),
      ),
    );
  }
}

/// The danmaku panel as a dialog, sized for both orientations.
class DanmakuSettingsDialog extends StatelessWidget {
  const DanmakuSettingsDialog({super.key, required this.controller, this.includePipSettings = false});

  final DanmakuSettingsSource controller;

  /// Picture-in-picture has its own settings page; keeping it out of the short
  /// landscape sheet leaves the picture visible.
  final bool includePipSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;
    final compactLandscape = isLandscape && size.height < 620;
    final targetWidth = isLandscape
        ? (size.width * (compactLandscape ? 0.44 : 0.38)).clamp(340.0, compactLandscape ? 460.0 : 540.0).toDouble()
        : (size.width * 0.92).clamp(300.0, 560.0).toDouble();
    final targetHeight = isLandscape ? size.height - (compactLandscape ? 12 : 24) : size.height * 0.84;

    return Dialog(
      alignment: isLandscape ? Alignment.centerRight : Alignment.center,
      backgroundColor: Colors.transparent,
      shadowColor: theme.shadowColor.withValues(alpha: 0.45),
      elevation: 24,
      insetPadding: EdgeInsets.symmetric(horizontal: isLandscape ? 6 : 12, vertical: isLandscape ? 6 : 12),
      child: Container(
        key: const ValueKey('fullscreen-danmaku-settings-panel'),
        width: targetWidth,
        height: targetHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: isLandscape
              ? const BorderRadius.horizontal(left: Radius.circular(18), right: Radius.circular(8))
              : BorderRadius.circular(16),
          border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.7), width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, compactLandscape ? 6 : 10, 6, compactLandscape ? 6 : 10),
              child: Row(
                children: [
                  Container(
                    width: 3.5,
                    height: 18,
                    decoration: BoxDecoration(color: colorScheme.primary, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i18n('settings_danmaku_title'),
                          style: AppTextStyles.t16Bold.copyWith(color: colorScheme.onSurface),
                        ),
                        Text(
                          i18n('danmaku_realtime_hint'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.t12.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('fullscreen-danmaku-settings-close'),
                    tooltip: i18n('close'),
                    visualDensity: VisualDensity.standard,
                    constraints: const BoxConstraints(
                      minWidth: kMinInteractiveDimension,
                      minHeight: kMinInteractiveDimension,
                    ),
                    color: colorScheme.onSurfaceVariant,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(color: colorScheme.outlineVariant.withValues(alpha: 0.7), height: 1, thickness: 0.8),
            Expanded(
              child: DanmakuSettingsContent(
                controller: controller,
                embedded: true,
                includePipSettings: includePipSettings,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 画幅比例按钮只在横屏出现。
///
/// 竖屏下这个控件没有意义：画面本身就是一个竖长条，「默认比例 / 裁切 / 填充」
/// 六档切过去，肉眼几乎看不出差别，却常年占着控制条里最宝贵的一个位置。竖屏
/// 控制条本来就挤（播放、刷新、两个弹幕、分屏、全屏），省掉这一格正好。
///
/// 用窗口宽高比而不是 `MediaQuery.orientation`：桌面窗口可以自由拖动，宽高比
/// 才是「这一条控制条有多宽」的真实依据；`orientation` 在桌面端只反映设备朝向，
/// 拖成横长条也还是报 portrait。
///
/// 这是生产代码用的判据，不是测试专用 —— 早先误标了 `@visibleForTesting`，
/// `video_controller_panel.dart` 正常调用它，analyze 因此一直报
/// `invalid_use_of_visible_for_testing_member`。
bool shouldShowVideoFitAction(double availableWidth, double availableHeight) {
  if (!availableWidth.isFinite || !availableHeight.isFinite) return true;
  if (availableWidth <= 0 || availableHeight <= 0) return true;
  return availableWidth > availableHeight;
}

/// 控制条里画幅按钮要不要缩成图标。
///
/// 这笔账很直白：文字标签在 15sp 下四个汉字约 60dp，加左右内边距 12dp 是
/// 72dp，而一个图标位只有 48dp。手机内联控制条在 393dp 宽度下，左组四个
/// 按钮 + 右组分屏/画幅 + 钉在滚动区外的全屏按钮，剩下的空间放不下一个字
/// 标签的额外 24dp，溢出部分会被 hardEdge 裁掉 —— 表现就是标签末尾只剩半个
/// 字。窄到这个程度就只画图标，文字交给 tooltip 和语义标签。
///
/// 阈值取 480dp：比任何手机竖屏都宽，又比横向平板窄，横向空间足够时用户仍
/// 能直接看到当前画幅的名字。
///
/// 同 [shouldShowVideoFitAction]：生产代码会调它，不是测试专用。
bool shouldUseCompactVideoFitLabel(double availableWidth) {
  if (!availableWidth.isFinite) return true;
  return availableWidth < 480;
}

/// Cycles the six video-fit modes through one shared stored index.
///
/// The label is the mode's own description from [AppConsts]; the room and a
/// recording both read and write `SettingsService.to.player.videoFitIndex`, so
/// switching modes on one surface is what the other shows next.
///
/// 窄窗口（手机内联控制条）只画图标 —— 原因见
/// [shouldUseCompactVideoFitLabel]，那里把宽度账算清楚了。图标不受用户放大
/// 字号的影响，标签也不会再被裁成半截字。
class PlayerVideoFitButton extends StatelessWidget {
  const PlayerVideoFitButton({super.key, this.labelColor = Colors.white, this.compact = false});

  final Color labelColor;

  /// 只画图标，不画文字标签。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final label = PlayerVideoFitActions.currentLabel;
      return Semantics(
        button: true,
        label: label,
        child: Tooltip(
          // 图标态下 tooltip 是唯一的文字说明，不能省。
          message: label,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const ValueKey('video-fit-action'),
              borderRadius: BorderRadius.circular(8),
              onTap: PlayerVideoFitActions.advance,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: kMinInteractiveDimension,
                  minHeight: kMinInteractiveDimension,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 6),
                  child: Center(
                    child: compact
                        // aspect_ratio 图标本身就是「一个带比例标注的方框」，
                        // 正好对应「画幅比例」这个动作，比通用的 fit_screen 更明确。
                        ? Icon(Remix.aspect_ratio_line, color: labelColor, size: 22)
                        : Text(label, style: AppTextStyles.t15.copyWith(color: labelColor)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Reading and advancing the shared video-fit mode.
abstract final class PlayerVideoFitActions {
  /// The mode currently selected, resolved against the option list.
  static BoxFit get current {
    final options = AppConsts().videoFitType;
    if (options.isEmpty) return BoxFit.contain;
    return options[SettingsService.to.player.resolvedVideoFitIndex]['attr'] as BoxFit;
  }

  /// The localised name of [current].
  static String get currentLabel {
    final key = SettingsService.to.player.resolvedVideoFitDescriptionKey;
    return key.isEmpty ? '' : i18n(key);
  }

  /// Moves to the next mode and returns it.
  static BoxFit advance() {
    final index = SettingsService.to.player.advanceVideoFitIndex();
    if (index == null) return current;
    return AppConsts().videoFitType[index]['attr'] as BoxFit;
  }
}
