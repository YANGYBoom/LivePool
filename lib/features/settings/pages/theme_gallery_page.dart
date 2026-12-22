import 'package:remixicon/remixicon.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/features/settings/widgets/app_color_picker_dialog.dart';

/// The standalone appearance screen.
///
/// Why this exists as its own page instead of a block inside "theme
/// customisation": a palette touches the canvas, the cards, the text and the
/// accent at once, and judging six of them off a 96px swatch is guesswork. This
/// page shows each palette as a miniature of a real screen, plus one full
/// preview that re-renders with the highlighted palette before the user
/// commits.
class ThemeGalleryPage extends GetView<SettingsService> {
  const ThemeGalleryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(title: Text(i18n('theme_gallery_title'))),
      body: Obx(() {
        final ThemeSettingsController theme = SettingsService.to.theme;
        final String activeId = theme.resolvedThemePresetName;
        // The preview follows the real brightness so what a user sees here is
        // what the page will look like, not an idealised light-mode mock.
        final Brightness brightness = Theme.of(context).brightness;

        return ListView(
          physics: const LivePoolScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.paddingOf(context).bottom + 28),
          children: <Widget>[
            _GalleryHeader(activeId: activeId, brightness: brightness),
            const SizedBox(height: 22),

            context.buildGroupTitle(i18n('theme_gallery_mode')),
            context.buildModernCard(<Widget>[
              _ThemeModeSelector(theme: theme),
            ]),
            const SizedBox(height: 22),

            context.buildGroupTitle(i18n('theme_gallery_scheme')),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 10),
              child: Text(
                i18n('theme_gallery_switch_hint'),
                style: AppTextStyles.t12.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
            _PaletteGrid(activeId: activeId, brightness: brightness),
            const SizedBox(height: 22),

            context.buildGroupTitle(i18n('theme_preset_accent_only')),
            context.buildModernCard(<Widget>[
              context.buildTile(
                icon: Remix.palette_line,
                title: i18n('change_theme_color'),
                subtitle: i18n('change_theme_color_subtitle'),
                onTap: () => _openColorPicker(context),
                trailing: ColorIndicator(
                  width: 28,
                  height: 28,
                  borderRadius: 6,
                  color: theme.themeColor,
                  onSelectFocus: false,
                ),
              ),
            ]),
            const SizedBox(height: 22),

            context.buildGroupTitle(i18n('enable_dynamic_color')),
            context.buildModernCard(<Widget>[
              context.buildSwitchTile(
                title: i18n('enable_dynamic_color'),
                subtitle: i18n('enable_dynamic_color_subtitle'),
                value: theme.enableDynamicTheme,
                icon: Remix.magic_line,
              ),
            ]),
          ],
        );
      }),
    );
  }

  Future<void> _openColorPicker(BuildContext context) async {
    final bool isZh = Get.locale?.languageCode == 'zh';
    await showAppColorPickerDialog(
      context: context,
      initialColor: SettingsService.to.theme.themeColor,
      title: i18n('theme_color'),
      enableOpacity: false,
      labels: buildAppColorPickerLabels(translate: (key) => i18n(key), isChinese: isZh, enableOpacity: false),
      customColorSwatchesAndNames: AppConsts.colorsNameMap,
      onColorChanged: (Color color) => SettingsService.to.theme.changeThemeColorSwitch(color.hex),
    );
  }
}

/// Headline block: title, one-line explainer and the live preview card.
class _GalleryHeader extends StatelessWidget {
  const _GalleryHeader({required this.activeId, required this.brightness});

  final String activeId;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeColors colors = AppThemePresets.resolve(activeId, brightness, fallback: theme.colorScheme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(14)),
              child: Icon(Remix.palette_fill, color: colors.primary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              // No title here: the AppBar already carries it, and repeating the
              // same line twice was pure noise at the top of the screen.
              child: Text(
                i18n('theme_gallery_subtitle'),
                style: AppTextStyles.t13.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.35),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // The preview is drawn entirely from the palette's own colours, so the
        // user sees the destination before travelling there.
        _ThemePreviewCard(colors: colors, label: _activeLabel()),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Icon(Remix.eye_line, size: 13, color: theme.colorScheme.outline),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                i18n('theme_gallery_preview_hint'),
                style: AppTextStyles.t11.copyWith(color: theme.colorScheme.outline),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _activeLabel() {
    if (activeId.isEmpty) return i18n('theme_preset_accent_only');
    return i18n(AppThemePresets.byId(activeId).labelKey);
  }
}

/// A miniature screen rendered with an arbitrary palette.
///
/// Everything inside reads from [colors] rather than `Theme.of(context)`: the
/// whole point is to show a palette that is *not* the active one.
class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({required this.colors, required this.label});

  final AppThemeColors colors;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('theme-gallery-preview'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: colors.surfaceContainerHigh, borderRadius: BorderRadius.circular(11)),
                child: Icon(Remix.play_fill, size: 17, color: colors.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      i18n('theme_gallery_card_title'),
                      style: AppTextStyles.t15.copyWith(color: colors.onSurface, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      i18n('theme_gallery_card_subtitle'),
                      style: AppTextStyles.t11.copyWith(color: colors.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // A live dot in the accent colour reads instantly as "this is the
              // colour you would be looking at".
              //
              // The cap matters: a palette name is a free-form translation, and
              // an unconstrained chip with `maxLines: 1` still reports its full
              // intrinsic width, which pushed this row 68px past the edge on a
              // 360dp screen.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 116),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(999)),
                  child: Text(
                    label,
                    style: AppTextStyles.t11.copyWith(color: colors.onPrimaryContainer, fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Card block on top of the canvas: the two surfaces are the thing the
          // old grey-blue always flattened together.
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        i18n('theme_preset'),
                        style: AppTextStyles.t12.copyWith(color: colors.onSurface, fontWeight: FontWeight.w600),
                        maxLines: 1,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        i18n('theme_preset_desc'),
                        style: AppTextStyles.t11.copyWith(color: colors.onSurfaceVariant),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: colors.surfaceContainerLow, borderRadius: BorderRadius.circular(9)),
                  child: Icon(Remix.arrow_right_s_line, size: 15, color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    i18n('theme_gallery_card_action'),
                    style: AppTextStyles.t12.copyWith(color: colors.onPrimary, fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Icon(Remix.star_line, size: 16, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeModeSelector extends StatelessWidget {
  const _ThemeModeSelector({required this.theme});

  final ThemeSettingsController theme;

  @override
  Widget build(BuildContext context) {
    final ThemeData t = Theme.of(context);
    const modeNames = <String>['System', 'Light', 'Dark'];
    final String selectedMode = theme.resolvedThemeModeName;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: SegmentedButton<String>(
        showSelectedIcon: false,
        // No icons here. Three segments in 328dp leave ~100dp each, and an
        // icon plus a two-character CJK label does not fit: the labels broke
        // into three lines. Text-only gives each label the full segment width.
        segments: modeNames
            .map(
              (name) => ButtonSegment<String>(
                value: name,
                label: Text(
                  i18n(AppConsts.themeModeI18n[name]!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
            .toList(),
        selected: <String>{selectedMode},
        onSelectionChanged: (selection) {
          if (selection.isNotEmpty) theme.changeThemeMode(selection.first);
        },
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: t.colorScheme.primaryContainer,
          selectedForegroundColor: t.colorScheme.onPrimaryContainer,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        ),
      ),
    );
  }
}

/// Two-column grid of palette cards, plus the "custom accent" cell at the end.
class _PaletteGrid extends StatelessWidget {
  const _PaletteGrid({required this.activeId, required this.brightness});

  final String activeId;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final List<AppThemePreset> presets = AppThemePresets.all;

    // Two columns from 320dp up. A 360dp phone minus the 16dp page gutters
    // leaves 328dp, which is the common case - a 340 threshold would collapse
    // every normal phone to one column and turn twelve palettes into a very
    // long scroll.
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool twoColumns = constraints.maxWidth >= 320;
        final double gap = 12;
        final double cardWidth = twoColumns ? (constraints.maxWidth - gap) / 2 : constraints.maxWidth;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final AppThemePreset preset in presets)
              SizedBox(
                width: cardWidth,
                child: _PaletteCard(
                  preset: preset,
                  brightness: brightness,
                  selected: activeId == preset.id,
                  onTap: () => SettingsService.to.theme.changeThemePreset(preset.id),
                ),
              ),
            SizedBox(
              width: cardWidth,
              child: _PaletteCard(
                preset: null,
                brightness: brightness,
                selected: activeId.isEmpty,
                onTap: () {
                  // Clearing the preset returns the app to the hand-picked
                  // accent; the colour itself is untouched so nothing is lost.
                  SettingsService.to.theme.changeThemePreset('');
                  _openColorPicker(context);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openColorPicker(BuildContext context) async {
    if (!context.mounted) return;
    final bool isZh = Get.locale?.languageCode == 'zh';
    await showAppColorPickerDialog(
      context: context,
      initialColor: SettingsService.to.theme.themeColor,
      title: i18n('theme_color'),
      enableOpacity: false,
      labels: buildAppColorPickerLabels(translate: (key) => i18n(key), isChinese: isZh, enableOpacity: false),
      customColorSwatchesAndNames: AppConsts.colorsNameMap,
      onColorChanged: (Color color) => SettingsService.to.theme.changeThemeColorSwitch(color.hex),
    );
  }
}

/// One palette tile.
///
/// Draws a miniature of the app - canvas, a card block, two text lines, an
/// accent chip and the nav pill - using that palette's own colours. Identical
/// grey tiles with different dots would defeat the purpose.
class _PaletteCard extends StatelessWidget {
  const _PaletteCard({
    required this.preset,
    required this.brightness,
    required this.selected,
    required this.onTap,
  });

  final AppThemePreset? preset;
  final Brightness brightness;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme current = theme.colorScheme;

    // The "custom accent" cell mirrors the active theme so it reads as "this is
    // what you have right now", rather than pretending to be one more palette.
    final AppThemeColors colors = preset != null
        ? preset!.of(brightness)
        : AppThemeColors.fromScheme(current);

    final String label = preset == null ? i18n('theme_preset_accent_only') : i18n(preset!.labelKey);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? colors.primary : colors.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: _PaletteMiniature(colors: colors),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 11),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        label,
                        style: AppTextStyles.t13.copyWith(
                          color: colors.onSurface,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (selected) ...<Widget>[
                      const SizedBox(width: 6),
                      Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                        child: Icon(Icons.check_rounded, size: 11, color: colors.onPrimary),
                      ),
                    ],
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

/// The miniature inside a palette card: canvas, card, text lines, accent chip
/// and a nav pill. Pure decoration, so it never takes a tap of its own.
class _PaletteMiniature extends StatelessWidget {
  const _PaletteMiniature({required this.colors});

  final AppThemeColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 84,
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(color: colors.surfaceContainer, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 5,
                decoration: BoxDecoration(color: colors.onSurface, borderRadius: BorderRadius.circular(3)),
              ),
              const Spacer(),
              Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
              ),
            ],
          ),
          const SizedBox(height: 7),
          // A card sitting on the canvas - the surface pair the old theme
          // collapsed into one grey.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: colors.outlineVariant, width: 0.6),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(4)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.onSurface.withValues(alpha: 0.82),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 3),
                      FractionallySizedBox(
                        widthFactor: 0.6,
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: colors.onSurfaceVariant.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          // Nav pill: accent-filled selected tab + neutral rest.
          Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: Container(
                  height: 7,
                  decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(4)),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                flex: 2,
                child: Container(
                  height: 7,
                  decoration: BoxDecoration(color: colors.outlineVariant, borderRadius: BorderRadius.circular(4)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}