/// Generated file. Do not edit.
///
/// To regenerate, run: `dart run enven`
class AppConfig {
  /// Override this instance to mock the environment.
  /// Example: `AppConfig.instance = MockAppConfigData();`
  static AppConfigData instance = AppConfigData();

  static String get livepoolUpdateOwner => instance.livepoolUpdateOwner;
  static String get livepoolUpdateRepository => instance.livepoolUpdateRepository;
  static String get livepoolNativeOwner => instance.livepoolNativeOwner;
  static String get livepoolNativeRepository => instance.livepoolNativeRepository;
  static String get livepoolTvRepository => instance.livepoolTvRepository;
}

class AppConfigData {
  final String livepoolUpdateOwner = 'YANGYBoom';

  final String livepoolUpdateRepository = 'LivePool';

  final String livepoolNativeOwner = 'wzgrx';

  final String livepoolNativeRepository = 'pure_live';

  final String livepoolTvRepository = 'pure_live_TV';
}
