import 'package:livepool/core/index.dart';
import 'package:livepool/core/consts/app_consts.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/platform/app_branding.dart';

class ThemeSettingsController extends GetxController {
  static const String defaultThemeModeName = 'System';
  static const String defaultLanguageName = '简体中文';
  static const double defaultSpacing = 6;
  static const double minSpacing = 0;
  static const double maxSpacing = 64;
  static final String defaultThemeColorHex = const Color(0xFF59C6F6).hex;
  static final Set<String> _loadingStyleKeys = AppConsts.loadingStyleKeys.toSet();

  final List<Worker> _workers = [];
  final RxString themeModeName = hiveString('themeMode', defaultThemeModeName);
  final RxBool enableDynamicTheme = hiveBool('enableDynamicTheme', false);
  final RxString themeColorSwitch = hiveString('themeColorSwitch', defaultThemeColorHex);

  /// Which bundled palette drives surfaces, text and borders.
  ///
  /// Separate from [themeColorSwitch]: that one is a single accent the user
  /// picks by hand, this one selects a designed palette where the canvas,
  /// cards and text are tuned together. An empty value means "no preset", so
  /// installations upgrading from before presets existed keep their old
  /// accent-only look instead of being silently moved to a new palette.
  final RxString themePresetName = hiveString('themePreset', '');
  final RxString languageName = hiveString('language', defaultLanguageName);
  final RxDouble crossAxisSpacing = hiveDouble('crossAxisSpacing', defaultSpacing);
  final RxDouble mainAxisSpacing = hiveDouble('mainAxisSpacing', defaultSpacing);
  final RxString loadingStyle = hiveString('loadingStyle', AppConsts.defaultLoadingStyleKey);
  final RxString bottomNavStyle = hiveString('bottomNavStyle', AppConsts.defaultBottomNavStyleKey);

  /// 页面设计：`classic` 经典 / `nightHall` 夜场放映厅。
  final RxString pageDesign = hiveString('pageDesign', AppConsts.pageDesignClassic);
  final RxString loadingStyleColorSwitch = hiveString('loadingStyleColorSwitch', '');

  String get resolvedThemeModeName => normalizeThemeMode(themeModeName.v);
  ThemeMode get themeMode => AppConsts.themeModes[resolvedThemeModeName]!;
  String get resolvedThemeColorHex => normalizeThemeColor(themeColorSwitch.v);
  Color get themeColor => HexColor(resolvedThemeColorHex);

  /// The active palette, or null when the user has not chosen one.
  AppThemePreset? get themePreset {
    final String id = resolvedThemePresetName;
    if (id.isEmpty) return null;
    return AppThemePresets.byId(id);
  }

  String get resolvedThemePresetName => normalizeThemePreset(themePresetName.v);
  String get resolvedLanguageName => normalizeLanguage(languageName.v);
  Locale get language => AppConsts.languages[resolvedLanguageName]!;
  double get resolvedCrossAxisSpacing => normalizeSpacing(crossAxisSpacing.v);
  double get resolvedMainAxisSpacing => normalizeSpacing(mainAxisSpacing.v);
  // Keep live-card grids as open as the redesigned Popular page while still
  // honoring any larger spacing the user configured in Theme settings.
  double get liveGridCrossAxisSpacing => resolvedCrossAxisSpacing < 12 ? 12 : resolvedCrossAxisSpacing;
  double get liveGridMainAxisSpacing => resolvedMainAxisSpacing < 16 ? 16 : resolvedMainAxisSpacing;
  String get resolvedLoadingStyle => normalizeLoadingStyle(loadingStyle.v);
  String get resolvedBottomNavStyle => normalizeBottomNavStyle(bottomNavStyle.v);
  String get resolvedPageDesign => normalizePageDesign(pageDesign.v);
  bool get isNightHall => resolvedPageDesign == AppConsts.pageDesignNightHall;

  /// 夜场设计固定按深色渲染，但不改写用户保存的深浅模式。
  ThemeMode get effectiveThemeMode => isNightHall ? ThemeMode.dark : themeMode;
  String get resolvedLoadingStyleColorHex => normalizeLoadingStyleColor(loadingStyleColorSwitch.v);
  Color? get loadingStyleColor {
    final hex = resolvedLoadingStyleColorHex;
    return hex.isEmpty ? null : HexColor(hex);
  }

  final Map<ColorSwatch<Object>, String> colorsNameMap = AppConsts.themeColors.map(
    (k, v) => MapEntry(ColorTools.createPrimarySwatch(v), k),
  );

  @override
  void onInit() {
    super.onInit();
    _normalizeStoredTheme();
    // 把当前页面设计同步给原生：下次冷启动按模式显示对应启动图，并在支持
    // alternateIcons 的鸿蒙版本上切换到对应桌面图标。
    AppBranding.syncPageDesignUnawaited(resolvedPageDesign);
    _workers.addAll([
      ever<String>(themeModeName, (value) => _repairString(themeModeName, value, normalizeThemeMode)),
      ever<String>(themeColorSwitch, (value) => _repairString(themeColorSwitch, value, normalizeThemeColor)),
      ever<String>(themePresetName, (value) => _repairString(themePresetName, value, normalizeThemePreset)),
      ever<String>(languageName, (value) => _repairString(languageName, value, normalizeLanguage)),
      ever<String>(loadingStyle, (value) => _repairString(loadingStyle, value, normalizeLoadingStyle)),
      ever<String>(bottomNavStyle, (value) => _repairString(bottomNavStyle, value, normalizeBottomNavStyle)),
      ever<String>(pageDesign, (value) {
        _repairString(pageDesign, value, normalizePageDesign);
        AppBranding.syncPageDesignUnawaited(resolvedPageDesign);
      }),
      ever<String>(
        loadingStyleColorSwitch,
        (value) => _repairString(loadingStyleColorSwitch, value, normalizeLoadingStyleColor),
      ),
      everAll([crossAxisSpacing, mainAxisSpacing], (_) => _repairSpacingAndRefreshTheme()),
    ]);
  }

  @override
  void onClose() {
    for (final worker in _workers) {
      worker.dispose();
    }
    _workers.clear();
    super.onClose();
  }

  static String normalizeThemeMode(String value) {
    final normalized = value.trim().toLowerCase();
    return AppConsts.themeModes.keys.firstWhere(
      (candidate) => candidate.toLowerCase() == normalized,
      orElse: () => defaultThemeModeName,
    );
  }

  static String normalizeLanguage(String value) {
    final normalized = value.trim().toLowerCase();
    return AppConsts.languages.keys.firstWhere(
      (candidate) => candidate.toLowerCase() == normalized,
      orElse: () => defaultLanguageName,
    );
  }

  static String? _canonicalHex(String value) {
    var normalized = value.trim().toUpperCase();
    if (normalized.startsWith('#')) {
      normalized = normalized.substring(1);
    } else if (normalized.startsWith('0X')) {
      normalized = normalized.substring(2);
    }
    return RegExp(r'^(?:[0-9A-F]{6}|[0-9A-F]{8})$').hasMatch(normalized) ? normalized : null;
  }

  static String normalizeThemeColor(String value) => _canonicalHex(value) ?? defaultThemeColorHex;

  /// An unknown or removed preset id falls back to "no preset" rather than to
  /// the first preset: a user who never picked one must not be moved onto a
  /// palette they never chose.
  static String normalizeThemePreset(String value) {
    final String normalized = value.trim().toLowerCase();
    return AppThemePresets.exists(normalized) ? normalized : '';
  }

  static String normalizeLoadingStyleColor(String value) {
    if (value.trim().isEmpty) return '';
    return _canonicalHex(value) ?? '';
  }

  static String normalizeLoadingStyle(String value) {
    final normalized = value.trim();
    return _loadingStyleKeys.contains(normalized) ? normalized : AppConsts.defaultLoadingStyleKey;
  }

  static String normalizeBottomNavStyle(String value) {
    final String normalized = value.trim().toLowerCase();
    return AppConsts.bottomNavStyleKeys.contains(normalized) ? normalized : AppConsts.defaultBottomNavStyleKey;
  }

  void changeBottomNavStyle(String style) {
    bottomNavStyle.v = normalizeBottomNavStyle(style);
  }

  static String normalizePageDesign(String value) {
    final String normalized = value.trim().toLowerCase();
    return AppConsts.pageDesignKeys.firstWhere(
      (String key) => key.toLowerCase() == normalized,
      orElse: () => AppConsts.pageDesignClassic,
    );
  }

  /// 切换到另一套页面设计：夜场强制深色，切回经典恢复用户原来的深浅模式。
  void changePageDesign(String design) {
    pageDesign.v = normalizePageDesign(design);
    Get.changeThemeMode(effectiveThemeMode);
    _pushTheme(_buildCurrentTheme());
  }

  /// Rebuilds the theme for the current palette / page-design settings.
  MyTheme _buildCurrentTheme() {
    if (isNightHall) return MyTheme(nightHall: true);
    final AppThemePreset? preset = themePreset;
    if (preset == null) return MyTheme(primaryColor: themeColor);
    return MyTheme(preset: preset);
  }

  static double normalizeSpacing(num value) {
    final converted = value.toDouble();
    if (!converted.isFinite) return defaultSpacing;
    return converted.clamp(minSpacing, maxSpacing).toDouble();
  }

  static double _parseSpacing(Object? value) {
    final parsed = ((value ?? defaultSpacing) as num).toDouble();
    if (!parsed.isFinite) throw const FormatException('Theme spacing must be finite');
    return normalizeSpacing(parsed);
  }

  void _normalizeStoredTheme() {
    themeModeName.v = resolvedThemeModeName;
    themeColorSwitch.v = resolvedThemeColorHex;
    themePresetName.v = resolvedThemePresetName;
    languageName.v = resolvedLanguageName;
    crossAxisSpacing.v = resolvedCrossAxisSpacing;
    mainAxisSpacing.v = resolvedMainAxisSpacing;
    loadingStyle.v = resolvedLoadingStyle;
    loadingStyleColorSwitch.v = resolvedLoadingStyleColorHex;
    bottomNavStyle.v = resolvedBottomNavStyle;
    pageDesign.v = resolvedPageDesign;
  }

  void _repairString(RxString setting, String value, String Function(String) normalize) {
    final normalized = normalize(value);
    if (normalized != value) setting.v = normalized;
  }

  void _repairSpacingAndRefreshTheme() {
    final cross = resolvedCrossAxisSpacing;
    final main = resolvedMainAxisSpacing;
    if (cross != crossAxisSpacing.v || main != mainAxisSpacing.v) {
      if (cross != crossAxisSpacing.v) crossAxisSpacing.v = cross;
      if (main != mainAxisSpacing.v) mainAxisSpacing.v = main;
      return;
    }
    Get.find<FontSettingsController>().refreshSystemTheme();
  }

  void changeThemeMode(String mode) {
    themeModeName.v = normalizeThemeMode(mode);
    Get.changeThemeMode(themeMode);
  }

  void changeThemeColorSwitch(String hex) {
    themeColorSwitch.v = normalizeThemeColor(hex);
    // A hand-picked accent and a designed palette both claim the same roles.
    // Choosing an accent means "I want this colour, derive the rest", so drop
    // the preset instead of letting whichever was written last win.
    themePresetName.v = '';
    _pushTheme(_buildCurrentTheme());
  }

  /// Switches to a bundled palette, or back to accent-only with an empty id.
  void changeThemePreset(String id) {
    themePresetName.v = normalizeThemePreset(id);
    _pushTheme(_buildCurrentTheme());
  }

  /// Hands the rebuilt light/dark pair to GetX.
  ///
  /// This has to go through `Get.changeTheme`: the vendored `GetRootState`
  /// assigns its config once in `initState`, its `didUpdateWidget` is commented
  /// out, and `GetMaterialApp` reads `controller.config.theme` rather than the
  /// `theme:` argument it is given. Rebuilding the app widget alone therefore
  /// leaves the old theme on screen.
  void _pushTheme(MyTheme theme) {
    // `Get.changeTheme` walks up to the root navigator's state and throws while
    // the app shell is not mounted yet. Restoring a saved palette during
    // startup, or a test that drives this controller before pumping, would
    // otherwise crash; the persisted value is what the shell reads on its first
    // build anyway, so skipping the push loses nothing.
    if (Get.context == null) return;
    Get.changeTheme(theme.lightThemeData);
    Get.changeTheme(theme.darkThemeData);
  }

  Future<void> changeLanguage(String v, BuildContext context) async {
    languageName.value = normalizeLanguage(v);
    final locale = language;
    await context.setLocale(locale);
    Get.updateLocale(locale);
  }

  Map<String, dynamic> toJson() {
    return {
      'themeMode': resolvedThemeModeName,
      'enableDynamicTheme': enableDynamicTheme.v,
      'themeColorSwitch': resolvedThemeColorHex,
      'themePreset': resolvedThemePresetName,
      'language': resolvedLanguageName,
      'crossAxisSpacing': resolvedCrossAxisSpacing,
      'mainAxisSpacing': resolvedMainAxisSpacing,
      'loadingStyle': resolvedLoadingStyle,
      'loadingStyleColorSwitch': resolvedLoadingStyleColorHex,
      'bottomNavStyle': resolvedBottomNavStyle,
      'pageDesign': resolvedPageDesign,
    };
  }

  /// Parse the complete section without notifying observers or persisting values.
  static Map<String, dynamic> parseConfig(Map<String, dynamic> json) {
    return {
      'themeModeName': normalizeThemeMode((json['themeMode'] ?? defaultThemeModeName) as String),
      'enableDynamicTheme': (json['enableDynamicTheme'] ?? false) as bool,
      'themeColorSwitch': normalizeThemeColor((json['themeColorSwitch'] ?? defaultThemeColorHex) as String),
      'themePreset': normalizeThemePreset((json['themePreset'] ?? '') as String),
      'languageName': normalizeLanguage((json['language'] ?? json['languageName'] ?? defaultLanguageName) as String),
      'crossAxisSpacing': _parseSpacing(json['crossAxisSpacing']),
      'mainAxisSpacing': _parseSpacing(json['mainAxisSpacing']),
      'loadingStyle': normalizeLoadingStyle((json['loadingStyle'] ?? AppConsts.defaultLoadingStyleKey) as String),
      'loadingStyleColorSwitch': normalizeLoadingStyleColor((json['loadingStyleColorSwitch'] ?? '') as String),
      'bottomNavStyle': normalizeBottomNavStyle(
        (json['bottomNavStyle'] ?? AppConsts.defaultBottomNavStyleKey) as String,
      ),
      'pageDesign': normalizePageDesign((json['pageDesign'] ?? AppConsts.pageDesignClassic) as String),
    };
  }

  void fromJson(Map<String, dynamic> json) {
    final parsed = parseConfig(json);
    themeModeName.v = parsed['themeModeName'];
    enableDynamicTheme.v = parsed['enableDynamicTheme'];
    themeColorSwitch.v = parsed['themeColorSwitch'];
    themePresetName.v = parsed['themePreset'];
    languageName.v = parsed['languageName'];
    crossAxisSpacing.v = parsed['crossAxisSpacing'];
    mainAxisSpacing.v = parsed['mainAxisSpacing'];
    loadingStyle.v = parsed['loadingStyle'];
    loadingStyleColorSwitch.v = parsed['loadingStyleColorSwitch'];
    bottomNavStyle.v = parsed['bottomNavStyle'];
    pageDesign.v = parsed['pageDesign'];
  }

  static Map<String, dynamic> extractConfig(Map<String, dynamic>? rootConfig) {
    final theme = rootConfig?['theme'] as Map<String, dynamic>? ?? {};
    final parsed = parseConfig(theme);
    return {
      'themeMode': parsed['themeModeName'],
      'enableDynamicTheme': parsed['enableDynamicTheme'],
      'themeColorSwitch': parsed['themeColorSwitch'],
      'themePreset': parsed['themePreset'],
      'language': parsed['languageName'],
      'crossAxisSpacing': parsed['crossAxisSpacing'],
      'mainAxisSpacing': parsed['mainAxisSpacing'],
      'loadingStyle': parsed['loadingStyle'],
      'loadingStyleColorSwitch': parsed['loadingStyleColorSwitch'],
      'bottomNavStyle': parsed['bottomNavStyle'],
      'pageDesign': parsed['pageDesign'],
    };
  }

  static Map<String, dynamic> mergeConfig(Map<String, dynamic> rootConfig, Map<String, dynamic> updateFields) {
    final theme = Map<String, dynamic>.from(rootConfig['theme'] ?? {});
    updateFields.forEach((k, v) => theme[k] = v);
    rootConfig['theme'] = theme;
    return rootConfig;
  }
}
