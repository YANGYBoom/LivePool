import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:livepool/features/settings/pages/page_settings_page.dart';
import 'package:livepool/features/settings/pages/font_settings_page.dart';
import 'package:livepool/features/settings/pages/font_family_manager_page.dart';
import 'package:livepool/features/settings/pages/loading_style_settings_page.dart';
import 'package:livepool/features/settings/pages/room_card_settings_page.dart';
import 'package:livepool/features/settings/pages/theme_gallery_page.dart';
import 'package:livepool/features/settings/widgets/app_color_picker_dialog.dart';

class ThemeSettingsPage extends GetView<SettingsService> {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n("theme_customization"))),
      body: ListView(
        physics: const LivePoolScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.paddingOf(context).bottom + 24),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  theme.colorScheme.primaryContainer,
                  theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.72),
                ],
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(Remix.palette_line, color: theme.colorScheme.primary, size: 24),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i18n('theme_customization'),
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        i18n('theme_customization_desc'),
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.auto_awesome_rounded, color: theme.colorScheme.primary.withValues(alpha: 0.8)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('page_design_settings')),
          Obx(() {
            final String current = controller.theme.resolvedPageDesign;
            return SizedBox(
              height: 150,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: _PageDesignPreviewCard(
                      key: const ValueKey('page-design-classic'),
                      designKey: AppConsts.pageDesignClassic,
                      selected: current == AppConsts.pageDesignClassic,
                      onTap: () => controller.theme.changePageDesign(AppConsts.pageDesignClassic),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _PageDesignPreviewCard(
                      key: const ValueKey('page-design-nightHall'),
                      designKey: AppConsts.pageDesignNightHall,
                      selected: current == AppConsts.pageDesignNightHall,
                      onTap: () => controller.theme.changePageDesign(AppConsts.pageDesignNightHall),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('change_theme_mode')),
          context.buildModernCard([
            Padding(
              padding: const EdgeInsets.all(12),
              child: Obx(() {
                const modeNames = <String>['System', 'Light', 'Dark'];
                final selectedMode = controller.theme.resolvedThemeModeName;
                return SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: modeNames
                      .map(
                        (name) => ButtonSegment<String>(
                          value: name,
                          icon: Icon(
                            name == 'System'
                                ? Icons.brightness_auto_rounded
                                : name == 'Light'
                                ? Icons.light_mode_outlined
                                : Icons.dark_mode_outlined,
                            size: 17,
                          ),
                          label: Text(i18n(AppConsts.themeModeI18n[name]!)),
                        ),
                      )
                      .toList(),
                  selected: <String>{selectedMode},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) controller.theme.changeThemeMode(selection.first);
                  },
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: theme.colorScheme.primaryContainer,
                    selectedForegroundColor: theme.colorScheme.onPrimaryContainer,
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
                  ),
                );
              }),
            ),
          ]),
          const SizedBox(height: 20),
          // The full palette picker lives on its own screen: six palettes need
          // room to be shown as miniatures, and this page is already long.
          context.buildGroupTitle(i18n('theme_gallery_title')),
          context.buildModernCard([
            Obx(() {
              final String activeId = SettingsService.to.theme.resolvedThemePresetName;
              final Brightness brightness = Theme.of(context).brightness;
              final AppThemeColors colors = AppThemePresets.resolve(
                activeId,
                brightness,
                fallback: Theme.of(context).colorScheme,
              );
              final String label = activeId.isEmpty
                  ? i18n('theme_preset_accent_only')
                  : i18n(AppThemePresets.byId(activeId).labelKey);

              return KeyedSubtree(
                key: const ValueKey('theme-gallery-entry'),
                child: context.buildTile(
                  icon: Remix.palette_fill,
                  title: i18n('theme_gallery_title'),
                  subtitle: i18n('theme_preset_desc'),
                  onTap: () => Get.to(() => const ThemeGalleryPage()),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // A peek at the actual palette, so the entry itself hints
                      // at what changed without opening the screen.
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: colors.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        child: Center(
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 96),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.t13.copyWith(color: theme.colorScheme.outline),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              );
            }),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n("theme_customization")),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.palette_line,
              title: i18n("change_theme_color"),
              subtitle: i18n("change_theme_color_subtitle"),
              onTap: () => colorPickerDialog(context),
              trailing: Obx(
                () => ColorIndicator(
                  width: 28,
                  height: 28,
                  borderRadius: 6,
                  color: SettingsService.to.theme.themeColor,
                  onSelectFocus: false,
                ),
              ),
            ),
            context.buildSwitchTile(
              title: i18n("enable_dynamic_color"),
              subtitle: i18n("enable_dynamic_color_subtitle"),
              value: SettingsService.to.theme.enableDynamicTheme,
              icon: Remix.magic_line,
            ),
            Obx(
              () => context.buildTile(
                iconWidget: SizedBox(
                  key: ValueKey(SettingsService.to.theme.resolvedLoadingStyle),
                  width: 24,
                  child: AppStatusView(
                    type: AppStatusType.loading,
                    title: i18n('refresh_loading'),
                    subtitle: '',
                    isMini: true,
                  ),
                ),
                title: i18n("change_loading_style"),
                subtitle: i18n("change_loading_style_subtitle"),
                onTap: () => Get.to(() => const LoadingStyleSettingsPage()),
                stackTrailingOnNarrow: true,
                trailing: Obx(() {
                  final String currentKey = SettingsService.to.theme.resolvedLoadingStyle;
                  final String style = AppConsts.loadingStyleKeys.contains(currentKey)
                      ? currentKey
                      : AppConsts.defaultLoadingStyleKey;
                  final String displayName = i18n(AppConsts.loadingStyleLabel(style));

                  return Text(
                    displayName,
                    style: AppTextStyles.t13.copyWith(color: Theme.of(context).colorScheme.outline),
                  );
                }),
              ),
            ),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('bottom_nav_style_settings')),
          context.buildModernCard([
            Obx(() {
              final String style = controller.theme.resolvedBottomNavStyle;
              return context.buildTile(
                icon: Remix.layout_grid_line,
                title: i18n('bottom_nav_style_settings'),
                subtitle: i18n('bottom_nav_style_settings_desc'),
                stackTrailingOnNarrow: true,
                trailing: Text(
                  i18n(AppConsts.bottomNavStyleLabel(style)),
                  style: AppTextStyles.t13.copyWith(color: Theme.of(context).colorScheme.outline),
                ),
                onTap: () async {
                  final String? selected = await showDialog<String>(
                    context: context,
                    builder: (_) => ThemeChoiceDialog<String>(
                      title: i18n('bottom_nav_style_settings'),
                      value: style,
                      items: <String, String>{
                        for (final String key in AppConsts.bottomNavStyleKeys)
                          key: i18n(AppConsts.bottomNavStyleLabel(key)),
                      },
                    ),
                  );
                  if (selected != null) controller.theme.changeBottomNavStyle(selected);
                },
              );
            }),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n('room_card_settings')),
          context.buildModernCard([
            KeyedSubtree(
              key: const ValueKey('room-card-settings-entry'),
              child: context.buildTile(
                icon: Remix.layout_grid_line,
                title: i18n('room_card_settings'),
                subtitle: i18n('room_card_settings_subtitle'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Get.to(() => const RoomCardSettingsPage()),
              ),
            ),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n("grid_spacing_settings")),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.arrow_left_right_line,
              title: i18n("cross_axis_spacing"),
              subtitle: i18n("cross_axis_spacing_subtitle"),
              onTap: () => showCrossAxisSpacingDialog(context),
            ),
            context.buildTile(
              icon: Remix.arrow_up_down_line,
              title: i18n("main_axis_spacing"),
              subtitle: i18n("main_axis_spacing_subtitle"),
              onTap: () => showMainAxisSpacingDialog(context),
            ),
          ]),
          if (Get.width > 680) ...[
            const SizedBox(height: 20),
            context.buildGroupTitle(i18n("page_settings")),
            context.buildModernCard([
              context.buildTile(
                icon: Remix.pages_line,
                title: i18n('page_settings'),
                subtitle: i18n('page_settings_subtitle'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Get.to(() => const PageSettingsPage()),
              ),
            ]),
          ],

          const SizedBox(height: 20),
          context.buildGroupTitle(i18n("localization_settings")),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.global_line,
              title: i18n("change_language"),
              subtitle: i18n("change_language_subtitle"),
              onTap: () => showLanguageSelecterDialog(context),
            ),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n("font_family_settings")),
          context.buildModernCard([
            Obx(
              () => context.buildTile(
                icon: Remix.font_color,
                title: i18n("change_font_family"),
                subtitle:
                    "${i18n("current_font_prefix")}: ${SettingsService.to.font.fontFamilyFileName.v.isNotEmpty ? SettingsService.to.font.fontFamilyFileName.v : SettingsService.to.font.fontFamilyName.v}",
                onTap: () => Get.to(() => const FontFamilyManagerPage()),
              ),
            ),
          ]),
          const SizedBox(height: 20),
          context.buildGroupTitle(i18n("text_size_settings")),
          context.buildModernCard([
            context.buildTile(
              icon: Remix.font_size,
              title: i18n("font_settings_title"),
              subtitle: i18n("font_settings_desc"),
              onTap: () => Get.to(() => const FontSettingsPage()),
            ),
            const SizedBox(height: 20),

            context.buildSwitchTile(
              icon: Remix.smartphone_line,
              title: i18n("follow_system_text_scale"),
              subtitle: i18n("follow_system_text_scale_desc"),
              value: SettingsService.to.font.followSystemTextScale,
            ),
            Obx(
              () => context.buildSliderTile(
                context,
                icon: Remix.text_spacing,
                title: i18n("text_size_title"),
                subtitle: SettingsService.to.font.followSystemTextScale.v
                    ? "${i18n("text_size_effective")} ×${MediaQuery.textScalerOf(context).scale(1).toStringAsFixed(2)}"
                    : null,
                value: SettingsService.to.font.textScaleFactor.v,
                min: FontSettingsController.minTextScaleFactor,
                max: FontSettingsController.maxTextScaleFactor,
                displayValue: SettingsService.to.font.textScaleFactor.v.toStringAsFixed(2),
                onChanged: (val) {
                  SettingsService.to.font.textScaleFactor.v = val;
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Align(
                alignment: Alignment.center,
                child: Text(i18n("text_size_preview"), style: TextStyle(color: theme.colorScheme.outline)),
              ),
            ),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Future<void> showThemeModeSelectorDialog(BuildContext context) async {
    final value = await showDialog<String>(
      context: context,
      builder: (context) => ThemeChoiceDialog<String>(
        title: i18n('change_theme_mode'),
        value: SettingsService.to.theme.resolvedThemeModeName,
        items: {for (final name in AppConsts.themeModes.keys) name: i18n(AppConsts.themeModeI18n[name]!)},
      ),
    );
    if (value != null) SettingsService.to.theme.changeThemeMode(value);
  }

  Future<bool> colorPickerDialog(BuildContext context) async {
    final bool isZh = Get.locale?.languageCode == 'zh';
    final initialColor = SettingsService.to.theme.themeColor;
    return showAppColorPickerDialog(
      context: context,
      initialColor: initialColor,
      title: i18n('theme_color'),
      enableOpacity: false,
      labels: buildAppColorPickerLabels(translate: (key) => i18n(key), isChinese: isZh, enableOpacity: false),
      customColorSwatchesAndNames: AppConsts.colorsNameMap,
      onColorChanged: (Color color) {
        SettingsService.to.theme.themeColorSwitch.v = color.hex;
        final lightTheme = MyTheme(primaryColor: color).lightThemeData;
        final darkTheme = MyTheme(primaryColor: color).darkThemeData;
        Get.changeTheme(lightTheme);
        Get.changeTheme(darkTheme);
      },
    );
  }

  Future<void> showLanguageSelecterDialog(BuildContext pageContext) async {
    final value = await showDialog<String>(
      context: pageContext,
      builder: (context) => ThemeChoiceDialog<String>(
        title: i18n('change_language'),
        value: SettingsService.to.theme.resolvedLanguageName,
        items: {for (final name in AppConsts.languages.keys) name: name},
      ),
    );
    if (value != null && pageContext.mounted) {
      await SettingsService.to.theme.changeLanguage(value, pageContext);
    }
  }

  Future<void> showCrossAxisSpacingDialog(BuildContext context) {
    return showCustomSpacingDialog(
      context: context,
      title: i18n("cross_axis_spacing"),
      hintText: i18n("cross_axis_spacing_subtitle"),
      currentValue: SettingsService.to.theme.resolvedCrossAxisSpacing,
      onSelected: (value) => SettingsService.to.theme.crossAxisSpacing.v = value,
    );
  }

  Future<void> showMainAxisSpacingDialog(BuildContext context) {
    return showCustomSpacingDialog(
      context: context,
      title: i18n("main_axis_spacing"),
      hintText: i18n("main_axis_spacing_subtitle"),
      currentValue: SettingsService.to.theme.resolvedMainAxisSpacing,
      onSelected: (value) => SettingsService.to.theme.mainAxisSpacing.v = value,
    );
  }

  Future<void> showCustomSpacingDialog({
    required BuildContext context,
    required String title,
    required String hintText,
    required double currentValue,
    required ValueChanged<double> onSelected,
  }) async {
    final selectedValue = await showDialog<double>(
      context: context,
      builder: (context) => ThemeSpacingDialog(title: title, hintText: hintText, currentValue: currentValue),
    );
    if (selectedValue != null) onSelected(selectedValue);
  }
}

/// 一张「页面设计」预览卡：经典（浅色）与夜场放映厅（深炭 + 池青）并排对比，
/// 点选即在两套设计之间切换。
class _PageDesignPreviewCard extends StatelessWidget {
  const _PageDesignPreviewCard({super.key, required this.designKey, required this.selected, required this.onTap});

  final String designKey;
  final bool selected;
  final VoidCallback onTap;

  bool get _night => designKey == AppConsts.pageDesignNightHall;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final Color accent = _night ? NightHallPalette.accent : colors.primary;
    final Color canvas = _night ? NightHallPalette.canvas : const Color(0xFFF6F7F8);
    final Color card = _night ? NightHallPalette.card : Colors.white;
    final Color line = _night ? const Color(0xFF2A3440) : const Color(0xFFDDE2E0);
    return Semantics(
      button: true,
      selected: selected,
      label: i18n(AppConsts.pageDesignLabel(designKey)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: canvas,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? accent : line, width: selected ? 2 : 1),
            boxShadow: selected
                ? <BoxShadow>[
                    BoxShadow(color: accent.withValues(alpha: 0.22), blurRadius: 14, offset: const Offset(0, 4)),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Container(
                              height: 8,
                              decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(4)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: line, width: 0.6),
                          ),
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: _night ? NightHallPalette.liveRed : accent.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Container(width: 14, height: 4, color: _night ? Colors.white : accent),
                                  ),
                                  const Spacer(),
                                  Icon(Icons.grid_view_rounded, size: 11, color: accent),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: line.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Container(
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: accent.withValues(alpha: 0.75),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Container(
                                      height: 5,
                                      decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(3)),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                color: _night ? const Color(0xFF12171E) : Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        i18n(AppConsts.pageDesignLabel(designKey)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          color: _night ? const Color(0xFFE8F2F0) : const Color(0xFF15201F),
                        ),
                      ),
                    ),
                    if (selected) Icon(Icons.check_circle_rounded, size: 17, color: accent),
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

class ThemeChoiceDialog<T> extends StatelessWidget {
  const ThemeChoiceDialog({super.key, required this.title, required this.value, required this.items});

  final String title;
  final T value;
  final Map<T, String> items;

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final compact = mediaQuery.size.width < 420 || mediaQuery.textScaler.scale(13) > 18;

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? 12 : 40, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 400, maxHeight: mediaQuery.size.height - 48),
        child: SingleChildScrollView(
          key: const ValueKey('theme-choice-dialog-scroll'),
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 20, compact ? 12 : 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Tooltip(
                  message: title,
                  child: Text(
                    title,
                    key: const ValueKey('theme-choice-dialog-title'),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              RadioGroup<T>(
                groupValue: value,
                onChanged: (selected) {
                  if (selected != null) Navigator.of(context).pop(selected);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: items.entries.map((entry) {
                    return RadioListTile<T>(
                      key: ValueKey('theme-choice-${entry.key}'),
                      title: Tooltip(message: entry.value, child: Text(entry.value)),
                      value: entry.key,
                      activeColor: Theme.of(context).colorScheme.primary,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

abstract final class ThemeSpacingPolicy {
  static const double min = ThemeSettingsController.minSpacing;
  static const double max = ThemeSettingsController.maxSpacing;

  static double? tryParse(String rawValue) {
    final value = double.tryParse(rawValue.trim());
    if (value == null || !value.isFinite || value < min || value > max) return null;
    return value;
  }
}

class ThemeSpacingDialog extends StatefulWidget {
  const ThemeSpacingDialog({super.key, required this.title, required this.hintText, required this.currentValue});

  final String title;
  final String hintText;
  final double currentValue;

  @override
  State<ThemeSpacingDialog> createState() => _ThemeSpacingDialogState();
}

class _ThemeSpacingDialogState extends State<ThemeSpacingDialog> {
  static const _quickOptions = <double>[0, 4, 6, 8, 12, 16];

  late final TextEditingController _textController;
  late double _selectedValue;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selectedValue = ThemeSpacingPolicy.tryParse(_format(widget.currentValue)) ?? 6;
    _textController = TextEditingController(text: _format(_selectedValue));
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  String _format(double value) => value == value.truncateToDouble() ? value.toInt().toString() : value.toString();

  void _select(double value) {
    setState(() {
      _selectedValue = value;
      _errorText = null;
      _textController.value = TextEditingValue(
        text: _format(value),
        selection: TextSelection.collapsed(offset: _format(value).length),
      );
    });
  }

  void _step(double delta) {
    final parsed = ThemeSpacingPolicy.tryParse(_textController.text) ?? _selectedValue;
    _select((parsed + delta).clamp(ThemeSpacingPolicy.min, ThemeSpacingPolicy.max).toDouble());
  }

  void _submit() {
    final value = ThemeSpacingPolicy.tryParse(_textController.text);
    if (value == null) {
      setState(() => _errorText = i18n('spacing_value_invalid'));
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final compact = mediaQuery.size.width < 420 || mediaQuery.textScaler.scale(13) > 18;
    final theme = Theme.of(context);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? 12 : 40, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 400, maxHeight: mediaQuery.size.height - 48),
        child: SingleChildScrollView(
          key: const ValueKey('theme-spacing-dialog-scroll'),
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.all(compact ? 16 : 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: widget.title,
                child: Text(
                  widget.title,
                  key: const ValueKey('theme-spacing-dialog-title'),
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _quickOptions.map((value) {
                  return ChoiceChip(
                    key: ValueKey('theme-spacing-preset-${value.toInt()}'),
                    label: Text('${value.toInt()} px'),
                    selected: value == _selectedValue,
                    showCheckmark: false,
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    onSelected: (selected) {
                      if (selected) _select(value);
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),
              Text(widget.hintText, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('theme-spacing-input'),
                controller: _textController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
                decoration: InputDecoration(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  errorText: _errorText,
                  errorMaxLines: 3,
                  suffixIcon: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const ValueKey('theme-spacing-increment'),
                        tooltip: '+1',
                        constraints: const BoxConstraints(
                          minWidth: kMinInteractiveDimension,
                          minHeight: kMinInteractiveDimension,
                        ),
                        onPressed: () => _step(1),
                        icon: const Icon(Icons.arrow_drop_up),
                      ),
                      IconButton(
                        key: const ValueKey('theme-spacing-decrement'),
                        tooltip: '-1',
                        constraints: const BoxConstraints(
                          minWidth: kMinInteractiveDimension,
                          minHeight: kMinInteractiveDimension,
                        ),
                        onPressed: () => _step(-1),
                        icon: const Icon(Icons.arrow_drop_down),
                      ),
                    ],
                  ),
                ),
                onChanged: (rawValue) {
                  final value = ThemeSpacingPolicy.tryParse(rawValue);
                  setState(() {
                    _errorText = null;
                    if (value != null) _selectedValue = value;
                  });
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 24),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 8,
                children: [
                  TextButton(
                    key: const ValueKey('theme-spacing-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(i18n('cancel')),
                  ),
                  ElevatedButton(
                    key: const ValueKey('theme-spacing-confirm'),
                    onPressed: _submit,
                    child: Text(i18n('confirm')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
