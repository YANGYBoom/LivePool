import 'package:livepool/core/index.dart';
import 'package:livepool/core/platform/platform_utils.dart';

const Color defaultThemeAccent = Color(0xFF59C6F6);

/// 「夜场放映厅」页面设计的色板：深炭底 + 池青强调色，LIVE 徽标用红色。
class NightHallPalette {
  NightHallPalette._();

  static const Color accent = Color(0xFF2EE6C5);
  static const Color canvas = Color(0xFF0B0F14);
  static const Color card = Color(0xFF161A21);
  static const Color liveRed = Color(0xFFFF4D5E);

  static const AppThemeColors colors = AppThemeColors(
    primary: accent,
    onPrimary: Color(0xFF04211C),
    primaryContainer: Color(0xFF123F37),
    onPrimaryContainer: Color(0xFFB4F8EC),
    surface: canvas,
    surfaceContainer: Color(0xFF12171E),
    surfaceContainerLow: card,
    surfaceContainerHigh: Color(0xFF1D242E),
    onSurface: Color(0xFFE8F2F0),
    onSurfaceVariant: Color(0xFF8A9A97),
    outline: Color(0xFF5C6F6C),
    outlineVariant: Color(0xFF232E37),
  );
}

/// 全局标题栏：返回按钮占位与标题间距保持紧凑。
const double kCompactAppBarLeadingWidth = 40;
const double kCompactAppBarTitleSpacing = 0;

/// One complete colour identity for the app: an accent plus the surfaces,
/// text and border roles that go with it.
///
/// The old theme hard-coded a single grey-blue surface set (`#F7F9FB` page,
/// `#EAF0F3` cards) and only derived `primary` from the user's seed colour.
/// Every accent therefore landed on the same washed-out canvas - picking
/// crimson or violet changed a few icons while the page stayed grey-blue, which
/// is why the whole app read as one flat colour in both light and dark.
///
/// A preset owns all of those roles, so switching theme really changes the
/// page rather than tinting one accent. Each preset carries both brightnesses;
/// the pairs are designed together so contrast holds in either mode.
class AppThemePreset {
  const AppThemePreset({required this.id, required this.labelKey, required this.light, required this.dark});

  /// Stable id persisted in settings. Renaming it resets users to the default,
  /// so the key never changes once shipped.
  final String id;

  /// i18n key for the picker label.
  final String labelKey;

  final AppThemeColors light;
  final AppThemeColors dark;

  AppThemeColors of(Brightness brightness) => brightness == Brightness.dark ? dark : light;
}

/// The concrete colour roles of one preset at one brightness.
///
/// Only roles that actually drive the page are listed: adding every Material
/// role here would mean inventing values the theme never reads.
class AppThemeColors {
  const AppThemeColors({
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.surface,
    required this.surfaceContainer,
    required this.surfaceContainerLow,
    required this.surfaceContainerHigh,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.outlineVariant,
  });

  /// Accent used for icons, links, selection and the identity card's wash.
  final Color primary;

  /// Text/icons drawn on top of [primary].
  final Color onPrimary;

  /// Pale accent surface for chips, tab indicators, badges.
  final Color primaryContainer;
  final Color onPrimaryContainer;

  /// The page canvas.
  final Color surface;

  /// A surface one step above [surface] - inputs, sheets.
  final Color surfaceContainer;

  /// Card / list-row surface. This is the role the old theme fixed to one hue.
  final Color surfaceContainerLow;

  /// Raised surface for dialogs.
  final Color surfaceContainerHigh;

  /// Primary text.
  final Color onSurface;

  /// Secondary text, captions, muted icons.
  final Color onSurfaceVariant;

  /// Borders between strong elements.
  final Color outline;

  /// Hairline dividers and card borders.
  final Color outlineVariant;

  /// Views an arbitrary [ColorScheme] as a palette.
  ///
  /// Dynamic colour and the hand-picked accent are real schemes with no preset
  /// behind them; this lets the appearance screen preview them with the same
  /// painting code it uses for the bundled palettes.
  factory AppThemeColors.fromScheme(ColorScheme scheme) {
    return AppThemeColors(
      primary: scheme.primary,
      onPrimary: scheme.onPrimary,
      primaryContainer: scheme.primaryContainer,
      onPrimaryContainer: scheme.onPrimaryContainer,
      surface: scheme.surface,
      surfaceContainer: scheme.surfaceContainer,
      surfaceContainerLow: scheme.surfaceContainerLow,
      surfaceContainerHigh: scheme.surfaceContainerHigh,
      onSurface: scheme.onSurface,
      onSurfaceVariant: scheme.onSurfaceVariant,
      outline: scheme.outline,
      outlineVariant: scheme.outlineVariant,
    );
  }
}

/// The bundled presets.
///
/// Contrast was checked by hand against WCAG AA for body text, and the light /
/// dark pairs are deliberately not the same hue rotated: a preset can read warm
/// in light mode and cool in dark mode if that is what keeps text readable.
class AppThemePresets {
  AppThemePresets._();

  /// Cool ink-teal on a near-neutral canvas. The previous default, cleaned up:
  /// the canvas loses its grey-blue cast so cards read as cards.
  static const AppThemePreset aurora = AppThemePreset(
    id: 'aurora',
    labelKey: 'theme_preset_aurora',
    light: AppThemeColors(
      primary: Color(0xFF0E7C99),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFD3EDF5),
      onPrimaryContainer: Color(0xFF07434F),
      surface: Color(0xFFF6F7F8),
      surfaceContainer: Color(0xFFEFF1F3),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFE4E7EA),
      onSurface: Color(0xFF15201F),
      onSurfaceVariant: Color(0xFF64706D),
      outline: Color(0xFF8B9693),
      outlineVariant: Color(0xFFDDE2E0),
    ),
    dark: AppThemeColors(
      primary: Color(0xFF5CC8E4),
      onPrimary: Color(0xFF00303B),
      primaryContainer: Color(0xFF134350),
      onPrimaryContainer: Color(0xFFB6E8F7),
      surface: Color(0xFF101413),
      surfaceContainer: Color(0xFF181D1C),
      surfaceContainerLow: Color(0xFF1C2221),
      surfaceContainerHigh: Color(0xFF262D2B),
      onSurface: Color(0xFFE9EFED),
      onSurfaceVariant: Color(0xFF9BA6A3),
      outline: Color(0xFF7E8987),
      outlineVariant: Color(0xFF333B39),
    ),
  );

  /// Warm sand canvas with a deep amber accent. The liveliest of the set
  /// without tipping into the orange-on-orange look live apps overuse.
  static const AppThemePreset amber = AppThemePreset(
    id: 'amber',
    labelKey: 'theme_preset_amber',
    light: AppThemeColors(
      primary: Color(0xFFAE6319),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFFBEBD6),
      onPrimaryContainer: Color(0xFF5C3307),
      surface: Color(0xFFFAF8F4),
      surfaceContainer: Color(0xFFF3EFE7),
      surfaceContainerLow: Color(0xFFFFFDF9),
      surfaceContainerHigh: Color(0xFFEAE3D7),
      onSurface: Color(0xFF201A12),
      onSurfaceVariant: Color(0xFF756C5F),
      outline: Color(0xFF9C9184),
      outlineVariant: Color(0xFFE6DED1),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFF0A860),
      onPrimary: Color(0xFF3A1F00),
      primaryContainer: Color(0xFF523100),
      onPrimaryContainer: Color(0xFFFFDDB4),
      surface: Color(0xFF16130F),
      surfaceContainer: Color(0xFF1F1B16),
      surfaceContainerLow: Color(0xFF241F19),
      surfaceContainerHigh: Color(0xFF2E2822),
      onSurface: Color(0xFFF2EBE1),
      onSurfaceVariant: Color(0xFFAAA094),
      outline: Color(0xFF8A8074),
      outlineVariant: Color(0xFF3B342C),
    ),
  );

  /// Deep indigo accent on a cool near-white. The closest thing to a
  /// "night mode even in daylight" preset.
  static const AppThemePreset indigo = AppThemePreset(
    id: 'indigo',
    labelKey: 'theme_preset_indigo',
    light: AppThemeColors(
      primary: Color(0xFF4A54C4),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFE2E3FB),
      onPrimaryContainer: Color(0xFF1A1F63),
      surface: Color(0xFFF7F7FB),
      surfaceContainer: Color(0xFFEFEFF7),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFE3E3EE),
      onSurface: Color(0xFF17182A),
      onSurfaceVariant: Color(0xFF6A6B84),
      outline: Color(0xFF8E8FA6),
      outlineVariant: Color(0xFFDFDFEB),
    ),
    dark: AppThemeColors(
      primary: Color(0xFF9EA6FF),
      onPrimary: Color(0xFF0B1050),
      primaryContainer: Color(0xFF242A7A),
      onPrimaryContainer: Color(0xFFCBD0FF),
      surface: Color(0xFF0F1019),
      surfaceContainer: Color(0xFF171825),
      surfaceContainerLow: Color(0xFF1C1D2B),
      surfaceContainerHigh: Color(0xFF262838),
      onSurface: Color(0xFFE8E9F5),
      onSurfaceVariant: Color(0xFF9B9DB6),
      outline: Color(0xFF7F819A),
      outlineVariant: Color(0xFF313244),
    ),
  );

  /// Forest green with an ivory canvas - reads calm and a little more
  /// "content-first" than the blue-ish sets.
  static const AppThemePreset forest = AppThemePreset(
    id: 'forest',
    labelKey: 'theme_preset_forest',
    light: AppThemeColors(
      primary: Color(0xFF2C6E49),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFD9EFDF),
      onPrimaryContainer: Color(0xFF0E3B22),
      surface: Color(0xFFF8FAF7),
      surfaceContainer: Color(0xFFF0F4EE),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFE4EAE1),
      onSurface: Color(0xFF16211A),
      onSurfaceVariant: Color(0xFF657169),
      outline: Color(0xFF8D998F),
      outlineVariant: Color(0xFFDFE5DC),
    ),
    dark: AppThemeColors(
      primary: Color(0xFF7FD89E),
      onPrimary: Color(0xFF00391C),
      primaryContainer: Color(0xFF12492B),
      onPrimaryContainer: Color(0xFFBDF4CD),
      surface: Color(0xFF0F1511),
      surfaceContainer: Color(0xFF171E19),
      surfaceContainerLow: Color(0xFF1B231D),
      surfaceContainerHigh: Color(0xFF252E27),
      onSurface: Color(0xFFE8F1EA),
      onSurfaceVariant: Color(0xFF98A69C),
      outline: Color(0xFF7B897F),
      outlineVariant: Color(0xFF323B34),
    ),
  );

  /// Rose accent on a warm porcelain canvas. The only preset that leans pink,
  /// included so the picker is not four shades of blue-green.
  static const AppThemePreset rose = AppThemePreset(
    id: 'rose',
    labelKey: 'theme_preset_rose',
    light: AppThemeColors(
      primary: Color(0xFFB03A62),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFFCE4EC),
      onPrimaryContainer: Color(0xFF5C1029),
      surface: Color(0xFFFCF8F9),
      surfaceContainer: Color(0xFFF6EEF0),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFEEE0E4),
      onSurface: Color(0xFF22161A),
      onSurfaceVariant: Color(0xFF7A696F),
      outline: Color(0xFF9E8A91),
      outlineVariant: Color(0xFFEBDCE0),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFFF9FB6),
      onPrimary: Color(0xFF4C0520),
      primaryContainer: Color(0xFF71152F),
      onPrimaryContainer: Color(0xFFFFD9E2),
      surface: Color(0xFF171012),
      surfaceContainer: Color(0xFF201719),
      surfaceContainerLow: Color(0xFF251A1D),
      surfaceContainerHigh: Color(0xFF312327),
      onSurface: Color(0xFFF6E7EA),
      onSurfaceVariant: Color(0xFFB19AA0),
      outline: Color(0xFF937D83),
      outlineVariant: Color(0xFF3D2E32),
    ),
  );

  /// Monochrome: pure neutral greys with a near-black accent. For users who
  /// want the covers to be the only colour on screen.
  static const AppThemePreset mono = AppThemePreset(
    id: 'mono',
    labelKey: 'theme_preset_mono',
    light: AppThemeColors(
      primary: Color(0xFF2B2F33),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFE6E8EA),
      onPrimaryContainer: Color(0xFF14171A),
      surface: Color(0xFFF8F9FA),
      surfaceContainer: Color(0xFFF0F2F4),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFE2E5E8),
      onSurface: Color(0xFF17191B),
      onSurfaceVariant: Color(0xFF6B6F73),
      outline: Color(0xFF8E9296),
      outlineVariant: Color(0xFFDCDFE2),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFDDE1E5),
      onPrimary: Color(0xFF15181A),
      primaryContainer: Color(0xFF34393D),
      onPrimaryContainer: Color(0xFFE9EDF0),
      surface: Color(0xFF101213),
      surfaceContainer: Color(0xFF181B1D),
      surfaceContainerLow: Color(0xFF1D2022),
      surfaceContainerHigh: Color(0xFF272A2D),
      onSurface: Color(0xFFECEEF0),
      onSurfaceVariant: Color(0xFFA0A5A9),
      outline: Color(0xFF83888C),
      outlineVariant: Color(0xFF32363A),
    ),
  );

  /// True crimson - Material 3's own error/red family, pushed until it reads
  /// as an accent rather than an alert. Warmer and louder than [rose].
  static const AppThemePreset crimson = AppThemePreset(
    id: 'crimson',
    labelKey: 'theme_preset_crimson',
    light: AppThemeColors(
      primary: Color(0xFFB3261E),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFFBDAD7),
      onPrimaryContainer: Color(0xFF5C0E08),
      surface: Color(0xFFFBF7F6),
      surfaceContainer: Color(0xFFF4EDEC),
      surfaceContainerLow: Color(0xFFFFFDFC),
      surfaceContainerHigh: Color(0xFFECE2E0),
      onSurface: Color(0xFF211413),
      onSurfaceVariant: Color(0xFF7A6866),
      outline: Color(0xFF9D8A88),
      outlineVariant: Color(0xFFE7D9D6),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFFFB4AB),
      onPrimary: Color(0xFF3A0906),
      primaryContainer: Color(0xFF6E1A14),
      onPrimaryContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF160F0E),
      surfaceContainer: Color(0xFF1F1716),
      surfaceContainerLow: Color(0xFF241B1A),
      surfaceContainerHigh: Color(0xFF2E2423),
      onSurface: Color(0xFFF3E5E3),
      onSurfaceVariant: Color(0xFFAF9E9B),
      outline: Color(0xFF8A7976),
      outlineVariant: Color(0xFF3C302E),
    ),
  );

  /// Violets and wisteria. Sits between [indigo] (blue-leaning) and [rose]
  /// (pink-leaning) so the three can coexist in one grid.
  static const AppThemePreset violet = AppThemePreset(
    id: 'violet',
    labelKey: 'theme_preset_violet',
    light: AppThemeColors(
      primary: Color(0xFF7048B6),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFEDE0FA),
      onPrimaryContainer: Color(0xFF3B1A6B),
      surface: Color(0xFFFAF7FC),
      surfaceContainer: Color(0xFFF2EDF7),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFE8E0F0),
      onSurface: Color(0xFF1B1424),
      onSurfaceVariant: Color(0xFF6E6280),
      outline: Color(0xFF9184A3),
      outlineVariant: Color(0xFFE3D9EE),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFCFAEFF),
      onPrimary: Color(0xFF2A0A5C),
      primaryContainer: Color(0xFF4A2485),
      onPrimaryContainer: Color(0xFFEADDFF),
      surface: Color(0xFF120F18),
      surfaceContainer: Color(0xFF1A1722),
      surfaceContainerLow: Color(0xFF1F1B27),
      surfaceContainerHigh: Color(0xFF292431),
      onSurface: Color(0xFFEAE3F2),
      onSurfaceVariant: Color(0xFFA69BB5),
      outline: Color(0xFF857A93),
      outlineVariant: Color(0xFF383043),
    ),
  );

  /// Straight cobalt blue. The "safe" default for a video app - closest to
  /// the platform branding of Douyu/Huya without copying their exact hue.
  static const AppThemePreset cobalt = AppThemePreset(
    id: 'cobalt',
    labelKey: 'theme_preset_cobalt',
    light: AppThemeColors(
      primary: Color(0xFF155FCF),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFD8E6FC),
      onPrimaryContainer: Color(0xFF0A3A7A),
      surface: Color(0xFFF7F9FD),
      surfaceContainer: Color(0xFFEFF3FA),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFE1E8F4),
      onSurface: Color(0xFF121A26),
      onSurfaceVariant: Color(0xFF5F6B7C),
      outline: Color(0xFF8492A5),
      outlineVariant: Color(0xFFD9E1EC),
    ),
    dark: AppThemeColors(
      primary: Color(0xFF9ECAFF),
      onPrimary: Color(0xFF00295E),
      primaryContainer: Color(0xFF0E3C82),
      onPrimaryContainer: Color(0xFFD6E3FF),
      surface: Color(0xFF0E1116),
      surfaceContainer: Color(0xFF161B21),
      surfaceContainerLow: Color(0xFF1B202A),
      surfaceContainerHigh: Color(0xFF242B36),
      onSurface: Color(0xFFE3E8F0),
      onSurfaceVariant: Color(0xFF93A0B2),
      outline: Color(0xFF7A8798),
      outlineVariant: Color(0xFF303845),
    ),
  );

  /// Mint: teal-green where [forest] is deep woodland green. Brighter, cooler,
  /// reads "live/fresh" rather than "organic".
  static const AppThemePreset mint = AppThemePreset(
    id: 'mint',
    labelKey: 'theme_preset_mint',
    light: AppThemeColors(
      primary: Color(0xFF0E8168),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFD0F0E5),
      onPrimaryContainer: Color(0xFF00473A),
      surface: Color(0xFFF6FBF9),
      surfaceContainer: Color(0xFFEEF6F3),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainerHigh: Color(0xFFDFEBE6),
      onSurface: Color(0xFF0E1D19),
      onSurfaceVariant: Color(0xFF5C6E68),
      outline: Color(0xFF82958E),
      outlineVariant: Color(0xFFD6E4DE),
    ),
    dark: AppThemeColors(
      primary: Color(0xFF6EDBBE),
      onPrimary: Color(0xFF003829),
      primaryContainer: Color(0xFF0E5141),
      onPrimaryContainer: Color(0xFFA8F2DA),
      surface: Color(0xFF0C1311),
      surfaceContainer: Color(0xFF141B19),
      surfaceContainerLow: Color(0xFF19201E),
      surfaceContainerHigh: Color(0xFF222B28),
      onSurface: Color(0xFFDFEAE6),
      onSurfaceVariant: Color(0xFF91A29C),
      outline: Color(0xFF788A83),
      outlineVariant: Color(0xFF2E3936),
    ),
  );

  /// Mocha: coffee brown where [amber] is bright orange. Low-chroma, no
  /// glare, good for long evening sessions.
  static const AppThemePreset mocha = AppThemePreset(
    id: 'mocha',
    labelKey: 'theme_preset_mocha',
    light: AppThemeColors(
      primary: Color(0xFF7A5533),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFF2E3D5),
      onPrimaryContainer: Color(0xFF42270F),
      surface: Color(0xFFFBF8F4),
      surfaceContainer: Color(0xFFF4EEE7),
      surfaceContainerLow: Color(0xFFFFFDFA),
      surfaceContainerHigh: Color(0xFFEAE1D6),
      onSurface: Color(0xFF1F1812),
      onSurfaceVariant: Color(0xFF73675B),
      outline: Color(0xFF97897B),
      outlineVariant: Color(0xFFE5D9CC),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFE3BE94),
      onPrimary: Color(0xFF44280A),
      primaryContainer: Color(0xFF5E3F1F),
      onPrimaryContainer: Color(0xFFFFDDBB),
      surface: Color(0xFF14110E),
      surfaceContainer: Color(0xFF1D1915),
      surfaceContainerLow: Color(0xFF221D19),
      surfaceContainerHigh: Color(0xFF2C2621),
      onSurface: Color(0xFFEFE5DA),
      onSurfaceVariant: Color(0xFFA99C8E),
      outline: Color(0xFF887B6E),
      outlineVariant: Color(0xFF3A332C),
    ),
  );

  /// Olive: yellow-green. The one preset with a genuinely "wrong-looking but
  /// pleasant" hue - breaks up a grid of blues, reds and browns.
  static const AppThemePreset olive = AppThemePreset(
    id: 'olive',
    labelKey: 'theme_preset_olive',
    light: AppThemeColors(
      primary: Color(0xFF676B1E),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFEAEBC9),
      onPrimaryContainer: Color(0xFF353700),
      surface: Color(0xFFFAFAF4),
      surfaceContainer: Color(0xFFF2F2E9),
      surfaceContainerLow: Color(0xFFFFFFFA),
      surfaceContainerHigh: Color(0xFFE7E7DA),
      onSurface: Color(0xFF1C1C12),
      onSurfaceVariant: Color(0xFF6A6B58),
      outline: Color(0xFF8E8F7B),
      outlineVariant: Color(0xFFE0E0D0),
    ),
    dark: AppThemeColors(
      primary: Color(0xFFCBCF7E),
      onPrimary: Color(0xFF323500),
      primaryContainer: Color(0xFF4A4D0E),
      onPrimaryContainer: Color(0xFFE7EBA9),
      surface: Color(0xFF121309),
      surfaceContainer: Color(0xFF1A1B11),
      surfaceContainerLow: Color(0xFF1F2015),
      surfaceContainerHigh: Color(0xFF282A1D),
      onSurface: Color(0xFFE7E8DB),
      onSurfaceVariant: Color(0xFF9A9C89),
      outline: Color(0xFF828472),
      outlineVariant: Color(0xFF313324),
    ),
  );

  /// Picker order. The first entry is the default.
  static const List<AppThemePreset> all = <AppThemePreset>[
    aurora,
    amber,
    indigo,
    forest,
    rose,
    mono,
    crimson,
    violet,
    cobalt,
    mint,
    mocha,
    olive,
  ];

  static const AppThemePreset fallback = aurora;

  static AppThemePreset byId(String id) {
    final String normalized = id.trim().toLowerCase();
    for (final AppThemePreset preset in all) {
      if (preset.id == normalized) return preset;
    }
    return fallback;
  }

  static bool exists(String id) {
    final String normalized = id.trim().toLowerCase();
    return all.any((AppThemePreset preset) => preset.id == normalized);
  }

  /// The palette in effect for [id], or a palette-shaped view of [fallback]
  /// when no preset is active.
  ///
  /// The "custom accent" path and the dynamic-colour path both produce real
  /// [ColorScheme]s with no [AppThemeColors] behind them. Callers that need to
  /// paint with a palette - the appearance screen's previews, for instance -
  /// would otherwise each re-implement this conversion.
  static AppThemeColors resolve(String id, Brightness brightness, {required ColorScheme fallback}) {
    if (exists(id)) return byId(id).of(brightness);
    return AppThemeColors.fromScheme(fallback);
  }
}

const PageTransitionsTheme appPageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    // Keep Android's system back dispatch, but let an unclaimed gesture commit
    // through Navigator's regular pop path. Flutter's gesture-owned shared
    // element transition can retain input after its visual commit on some
    // Android/ColorOS versions (LivePool #852; Flutter #153577).
    TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
    TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
  },
);

/// Resolves the app-wide font without overriding a platform's native default.
///
/// Downloaded fonts are registered under their persisted IDs and therefore
/// take precedence. The bundled MI Sans is the app-wide default on every
/// platform: it ships with CJK coverage, so no platform needs to fall back
/// to a system font (Microsoft YaHei on Windows, device defaults elsewhere).
String? resolveAppFontFamily({
  required String selectedName,
  required Iterable<String> customFonts,
  required bool isWindows,
}) {
  if (customFonts.contains(selectedName)) {
    return selectedName;
  }
  return 'MI_Sans_Regular';
}

class MyTheme {
  final Color? primaryColor;
  final ColorScheme? colorScheme;

  /// When set, every surface / text / border role comes from the preset instead
  /// of from [primaryColor] plus the hard-coded grey-blue canvas.
  final AppThemePreset? preset;

  /// 「夜场放映厅」页面设计：强制使用 [NightHallPalette] 且始终按深色渲染，
  /// 不改动用户原先保存的深浅模式与主题预设。
  final bool nightHall;

  MyTheme({this.primaryColor, this.colorScheme, this.preset, this.nightHall = false})
    : assert(colorScheme == null || primaryColor == null);

  static const FontWeight regular = FontWeight.w400;
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight semiBold = FontWeight.w600;
  static const FontWeight bold = FontWeight.w700;

  ThemeData get lightThemeData => _buildTheme(Brightness.light);
  ThemeData get darkThemeData => _buildTheme(Brightness.dark);

  String? _resolveFontFamily(String selectedName, List<String> customFonts) {
    return resolveAppFontFamily(
      selectedName: selectedName,
      customFonts: customFonts,
      isWindows: PlatformUtils.isWindows,
    );
  }

  TextTheme _buildTextTheme({required TextTheme base, required String? fontFamily}) {
    final localized = fontFamily != null ? base.apply(fontFamily: fontFamily) : base;

    TextStyle scale(TextStyle? style, double target) {
      return (style ?? const TextStyle()).copyWith(fontSize: target);
    }

    final font = SettingsService.to.font;

    return localized.copyWith(
      displayLarge: scale(localized.displayLarge, font.fontSizeBodySmall.v * 4.75),
      displayMedium: scale(localized.displayMedium, font.fontSizeBodySmall.v * 3.75),
      displaySmall: scale(localized.displaySmall, font.fontSizeBodySmall.v * 3.0),

      headlineLarge: scale(localized.headlineLarge, font.fontSizeTitleLarge.v * 1.6),
      headlineMedium: scale(localized.headlineMedium, font.fontSizeTitleLarge.v * 1.4),
      headlineSmall: scale(localized.headlineSmall, font.fontSizeTitleLarge.v * 1.2),

      titleLarge: scale(localized.titleLarge, font.fontSizeTitleLarge.v).copyWith(fontWeight: semiBold),
      titleMedium: scale(localized.titleMedium, font.fontSizeTitleMedium.v).copyWith(fontWeight: medium),
      titleSmall: scale(localized.titleSmall, font.fontSizeBodyLarge.v).copyWith(fontWeight: medium),

      bodyLarge: scale(localized.bodyLarge, font.fontSizeBodyLarge.v),
      bodyMedium: scale(localized.bodyMedium, font.fontSizeBodyMedium.v),
      bodySmall: scale(localized.bodySmall, font.fontSizeBodySmall.v),

      labelLarge: scale(localized.labelLarge, font.fontSizeBodyMedium.v).copyWith(fontWeight: medium),
      labelMedium: scale(localized.labelMedium, font.fontSizeBodySmall.v),
      labelSmall: scale(localized.labelSmall, font.fontSizeBodySmall.v - 1),
    );
  }

  ThemeData _buildTheme(Brightness requestedBrightness) {
    final Brightness brightness = nightHall ? Brightness.dark : requestedBrightness;
    final bool isDark = brightness == Brightness.dark;

    final customFonts = SettingsService.to.font.fontList.map((e) => e.id).toList();
    final fontFamily = _resolveFontFamily(SettingsService.to.font.fontFamilyName.v, customFonts);

    ColorScheme? scheme = colorScheme;
    if (isDark && scheme != null) {
      scheme = scheme.copyWith(error: const Color(0xFFFF6347));
    }

    // Three paths, in priority order:
    //  1. a preset  - the app's own curated palettes, every role explicit;
    //  2. colorScheme - Material You / dynamic colour handed in by the caller;
    //  3. primaryColor - a user-picked accent, surfaces derived from it.
    //
    // Path 1 exists because the old code always stamped the same grey-blue
    // surfaces over whatever accent was chosen, so every theme looked alike.
    final AppThemeColors? presetColors = nightHall ? NightHallPalette.colors : preset?.of(brightness);
    final bool usesPreset = presetColors != null;

    // Seed from the preset's own accent, not the bundled default. Secondary and
    // tertiary - plus every role left unlisted above - are derived from the
    // seed, so a teal seed on a warm-sand theme would leave stray teal chips
    // and badges scattered across an otherwise warm palette.
    final ColorScheme generatedScheme =
        scheme ??
        ColorScheme.fromSeed(
          seedColor: presetColors?.primary ?? primaryColor ?? defaultThemeAccent,
          brightness: brightness,
        );

    ColorScheme tunedScheme = usesPreset
        ? generatedScheme.copyWith(
            primary: presetColors.primary,
            onPrimary: presetColors.onPrimary,
            primaryContainer: presetColors.primaryContainer,
            onPrimaryContainer: presetColors.onPrimaryContainer,
            surface: presetColors.surface,
            surfaceDim: presetColors.surfaceContainer,
            surfaceBright: presetColors.surfaceContainerLow,
            surfaceContainerLowest: presetColors.surface,
            surfaceContainerLow: presetColors.surfaceContainerLow,
            surfaceContainer: presetColors.surfaceContainer,
            surfaceContainerHigh: presetColors.surfaceContainerHigh,
            surfaceContainerHighest: presetColors.surfaceContainerHigh,
            onSurface: presetColors.onSurface,
            onSurfaceVariant: presetColors.onSurfaceVariant,
            outline: presetColors.outline,
            outlineVariant: presetColors.outlineVariant,
          )
        : generatedScheme.copyWith(
            // Design baseline: the light page canvas is the lighter #F7F9FB while
            // cards, chips and inputs sit on the slightly deeper #EAF0F3/#E8EEF3
            // surface; dark mode keeps #111820 canvas with #202A35 cards.
            surface: isDark ? const Color(0xFF111820) : const Color(0xFFF7F9FB),
            surfaceDim: isDark ? const Color(0xFF10151C) : const Color(0xFFEAF0F3),
            surfaceBright: isDark ? const Color(0xFF343C45) : const Color(0xFFFFFFFF),
            surfaceContainerLowest: isDark ? const Color(0xFF0E141A) : const Color(0xFFFFFFFF),
            surfaceContainerLow: isDark ? const Color(0xFF202A35) : const Color(0xFFEAF0F3),
            surfaceContainer: isDark ? const Color(0xFF202A35) : const Color(0xFFE8EEF3),
            surfaceContainerHigh: isDark ? const Color(0xFF273139) : const Color(0xFFDCE5EA),
            surfaceContainerHighest: isDark ? const Color(0xFF303943) : const Color(0xFFD4DEE4),
            onSurface: isDark ? const Color(0xFFF4F7FA) : const Color(0xFF192A34),
            onSurfaceVariant: isDark ? const Color(0xFF94A5B0) : const Color(0xFF71838F),
            outline: isDark ? const Color(0xFF91A2AE) : const Color(0xFF70828E),
            outlineVariant: isDark ? const Color(0xFF3A444E) : const Color(0xFFD4DEE3),
          );

    final bool usesDesignAccent =
        !usesPreset && scheme == null && (primaryColor == null || primaryColor == defaultThemeAccent);
    if (usesDesignAccent) {
      // The bundled default theme follows the design reference's brighter
      // teal-blue accent. Custom theme colours and dynamic colour keep their
      // own generated roles so user choices are never overwritten.
      tunedScheme = tunedScheme.copyWith(
        primary: isDark ? const Color(0xFF5DC6F2) : const Color(0xFF138FBD),
        onPrimary: isDark ? const Color(0xFF04212E) : const Color(0xFFFFFFFF),
        primaryContainer: isDark ? const Color(0xFF1B3A48) : const Color(0xFFD6EEF7),
        onPrimaryContainer: isDark ? const Color(0xFF9BDDF7) : const Color(0xFF0A4A63),
      );
    }
    final textTheme = _buildTextTheme(
      base: isDark ? ThemeData.dark().textTheme : ThemeData.light().textTheme,
      fontFamily: fontFamily,
    );

    final baseTheme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: tunedScheme,
      // The canvas must follow the active palette: with a preset it is the
      // preset's own surface, otherwise the historical grey-blue stays put.
      scaffoldBackgroundColor: usesPreset
          ? presetColors.surface
          : (isDark ? const Color(0xFF10151C) : const Color(0xFFF7F9FB)),
      textTheme: textTheme,
      primaryTextTheme: textTheme,
    );

    return baseTheme.copyWith(
      splashFactory: NoSplash.splashFactory,
      appBarTheme: AppBarTheme(
        backgroundColor: tunedScheme.surface,
        elevation: 0.0,
        scrolledUnderElevation: 0.0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        // 返回按钮与标题之间保持紧凑：默认 56 + 16 的留白在手机上明显过宽。
        leadingWidth: kCompactAppBarLeadingWidth,
        titleSpacing: kCompactAppBarTitleSpacing,
        titleTextStyle: textTheme.titleLarge?.copyWith(fontWeight: bold),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(color: tunedScheme.primaryContainer, borderRadius: BorderRadius.circular(14)),
        tabAlignment: TabAlignment.center,
        labelStyle: textTheme.titleMedium?.copyWith(fontWeight: semiBold),
        unselectedLabelStyle: textTheme.titleMedium?.copyWith(fontWeight: regular),
        labelColor: tunedScheme.onPrimaryContainer,
        unselectedLabelColor: tunedScheme.onSurfaceVariant,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: tunedScheme.surface,
        indicatorColor: tunedScheme.primaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => textTheme.labelSmall?.copyWith(
            fontWeight: states.contains(WidgetState.selected) ? semiBold : regular,
            color: states.contains(WidgetState.selected) ? tunedScheme.primary : tunedScheme.onSurfaceVariant,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: tunedScheme.surfaceContainerLow,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          textStyle: textTheme.labelLarge?.copyWith(fontWeight: semiBold),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: textTheme.labelLarge?.copyWith(fontWeight: medium),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        titleTextStyle: textTheme.bodyLarge?.copyWith(fontWeight: medium),
        subtitleTextStyle: textTheme.bodyMedium?.copyWith(color: baseTheme.colorScheme.onSurfaceVariant),
        leadingAndTrailingTextStyle: textTheme.labelMedium,
        selectedColor: baseTheme.colorScheme.primary,
        selectedTileColor: baseTheme.colorScheme.primary.withValues(alpha: 0.06),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: baseTheme.colorScheme.surfaceContainerLow,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        labelStyle: textTheme.bodyMedium,
        hintStyle: textTheme.bodyMedium?.copyWith(color: baseTheme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6)),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: baseTheme.colorScheme.primary, width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        elevation: 0,
        showDragHandle: true,
        backgroundColor: baseTheme.colorScheme.surfaceContainer,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),
      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: baseTheme.colorScheme.surfaceContainerHigh,
        titleTextStyle: textTheme.titleLarge?.copyWith(fontWeight: semiBold),
        contentTextStyle: textTheme.bodyMedium,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
    );
  }
}

/// 把紧凑标题栏间距直接注入页面树，不依赖根 ThemeData 的创建时机。
///
/// GetX 只在根组件初始化时读取一次 `theme:`，热重载或根主题未刷新时
/// 仅改 `ThemeData.appBarTheme` 不会生效；这里在 Navigator 之上再包一层
/// Theme，所有带返回按钮和标题的页面都会立即使用同一组间距。
class CompactAppBarSpacing extends StatelessWidget {
  const CompactAppBarSpacing({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        appBarTheme: theme.appBarTheme.copyWith(
          leadingWidth: kCompactAppBarLeadingWidth,
          titleSpacing: kCompactAppBarTitleSpacing,
        ),
      ),
      child: child,
    );
  }
}
