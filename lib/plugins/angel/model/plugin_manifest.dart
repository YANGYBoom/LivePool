import 'dart:convert';
import 'dart:io';

/// Angel Live（LiveParse）插件清单 `manifest.json` 的 Dart 模型。
///
/// 这份模型只负责「读懂」插件声明，不负责安装、升级和执行。字段命名与上游
/// 保持一致，方便直接拿真实插件包对照。所有字段都按「宽松解析」处理：上游会
/// 把数字、布尔写成字符串，缺字段也不应该让整包失效，兼容性判定交给
/// [validate]。
class AngelPluginManifest {
  AngelPluginManifest({
    required this.pluginId,
    required this.version,
    required this.apiVersion,
    required this.liveTypes,
    required this.entry,
    this.displayName,
    this.platformDescription,
    this.changelog = const <String>[],
    this.minHostVersion,
    this.preloadScripts = const <String>[],
    this.auth,
    this.loginFlow,
    this.loginChallenge,
    this.raw = const <String, dynamic>{},
  });

  /// 宿主当前实现的插件协议版本。插件声明的 `apiVersion` 大于它时不加载。
  static const int hostApiVersion = 1;

  /// 平台唯一标识，例如 `bilibili`、`huya`。宿主注册表里的站点 id 会被改写成
  /// `angel_<pluginId>`，避免和内置适配器同名。
  final String pluginId;

  /// 插件自身版本，安装和升级时用于比较。
  final String version;

  /// 插件协议版本，见 [hostApiVersion]。
  final int apiVersion;

  /// 平台类型编号，上游用它区分平台在列表里的归类。
  final List<String> liveTypes;

  /// 入口脚本文件名，通常为 `index.js`。
  final String entry;

  final String? displayName;
  final String? platformDescription;
  final List<String> changelog;

  /// 需要的最低宿主版本。缺省表示不限制。
  final String? minHostVersion;

  /// 入口执行前需要预加载的脚本，例如 `fflate_0.8.2_umd.js`。
  ///
  /// 插件在运行时不会自己加载这些文件（JS 引擎没有同步读取能力），必须在
  /// 进入入口脚本之前由宿主逐个执行。
  final List<String> preloadScripts;

  final AngelPluginAuth? auth;
  final AngelPluginLoginFlow? loginFlow;
  final AngelPluginLoginChallenge? loginChallenge;

  /// 原始 JSON，便于日志和诊断时原样回显。
  final Map<String, dynamic> raw;

  String get displayTitle => displayName == null || displayName!.isEmpty ? pluginId : displayName!;

  factory AngelPluginManifest.fromJson(Map<String, dynamic> json) {
    return AngelPluginManifest(
      pluginId: _asString(json['pluginId']) ?? '',
      version: _asString(json['version']) ?? '',
      apiVersion: _asInt(json['apiVersion']) ?? 0,
      liveTypes: _asStringList(json['liveTypes']),
      entry: _asString(json['entry']) ?? 'index.js',
      displayName: _asString(json['displayName']),
      platformDescription: _asString(json['platformDescription']),
      changelog: _asStringList(json['changelog']),
      minHostVersion: _asString(json['minHostVersion']),
      preloadScripts: _asStringList(json['preloadScripts']),
      auth: AngelPluginAuth.tryParse(json['auth']),
      loginFlow: AngelPluginLoginFlow.tryParse(json['loginFlow']),
      loginChallenge: AngelPluginLoginChallenge.tryParse(json['loginChallenge']),
      raw: json,
    );
  }

  static Future<AngelPluginManifest> load(File file) async {
    final Object? decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('manifest.json 顶层必须是对象');
    }
    return AngelPluginManifest.fromJson(decoded);
  }

  /// 返回阻塞加载的原因；空列表表示可以加载。
  ///
  /// 这里只做「能不能跑」的判定，不做业务能力判定：某个插件没有声明
  /// `loginFlow` 仍然可以加载，只是没有登录入口。
  List<String> validate() {
    final List<String> issues = <String>[];
    if (pluginId.isEmpty) {
      issues.add('缺少 pluginId');
    }
    if (version.isEmpty) {
      issues.add('缺少 version');
    }
    if (apiVersion <= 0) {
      issues.add('缺少 apiVersion');
    } else if (apiVersion > hostApiVersion) {
      issues.add('插件协议 apiVersion=$apiVersion 高于宿主支持的 $hostApiVersion');
    }
    if (entry.isEmpty) {
      issues.add('缺少 entry');
    }
    final String? hostVersion = minHostVersion;
    if (hostVersion != null && hostVersion.isNotEmpty) {
      // 只比对主版本号，宿主没有义务做完整的语义化版本求解。
      final int? requiredMajor = int.tryParse(hostVersion.split('.').first);
      if (requiredMajor != null && requiredMajor > hostApiVersion) {
        issues.add('插件要求宿主版本 $hostVersion');
      }
    }
    return issues;
  }

  @override
  String toString() => 'AngelPluginManifest($pluginId $version api=$apiVersion entry=$entry)';
}

/// 凭证声明。`cookie` 表示插件依赖浏览器 Cookie 登录。
class AngelPluginAuth {
  const AngelPluginAuth({
    this.required = false,
    this.credentialKinds = const <String>[],
    this.supportsStatusCheck = false,
    this.supportsValidation = false,
  });

  final bool required;
  final List<String> credentialKinds;
  final bool supportsStatusCheck;
  final bool supportsValidation;

  static AngelPluginAuth? tryParse(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    return AngelPluginAuth(
      required: _asBool(value['required']),
      credentialKinds: _asStringList(value['credentialKinds']),
      supportsStatusCheck: _asBool(value['supportsStatusCheck']),
      supportsValidation: _asBool(value['supportsValidation']),
    );
  }
}

/// 内嵌网页登录声明。宿主据此打开 WebView 并在成功后收割 Cookie。
class AngelPluginLoginFlow {
  const AngelPluginLoginFlow({
    required this.kind,
    required this.loginURL,
    this.cookieDomains = const <String>[],
    this.authSignalCookies = const <String>[],
    this.uidCookieNames = const <String>[],
    this.successURLKeyword,
    this.successTitleKeyword,
    this.postRedirectDelay = 0,
    this.requiredCookieHint,
    this.websiteHost,
  });

  final String kind;
  final String loginURL;
  final List<String> cookieDomains;

  /// 出现这些 Cookie 才算登录成功，例如 bilibili 的 `SESSDATA`。
  final List<String> authSignalCookies;
  final List<String> uidCookieNames;
  final String? successURLKeyword;
  final String? successTitleKeyword;
  final int postRedirectDelay;
  final String? requiredCookieHint;
  final String? websiteHost;

  bool get isWebView => kind.toLowerCase() == 'webview';

  static AngelPluginLoginFlow? tryParse(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    final String? url = _asString(value['loginURL']);
    if (url == null || url.isEmpty) {
      return null;
    }
    return AngelPluginLoginFlow(
      kind: _asString(value['kind']) ?? 'webview',
      loginURL: url,
      cookieDomains: _asStringList(value['cookieDomains']),
      authSignalCookies: _asStringList(value['authSignalCookies']),
      uidCookieNames: _asStringList(value['uidCookieNames']),
      successURLKeyword: _asString(value['successURLKeyword']),
      successTitleKeyword: _asString(value['successTitleKeyword']),
      postRedirectDelay: _asInt(value['postRedirectDelay']) ?? 0,
      requiredCookieHint: _asString(value['requiredCookieHint']),
      websiteHost: _asString(value['websiteHost']),
    );
  }
}

/// 扫码登录声明。函数名由插件给出，宿主只负责调度和轮询。
class AngelPluginLoginChallenge {
  const AngelPluginLoginChallenge({
    required this.kind,
    this.minProtocol = 1,
    this.createFunction = 'createLoginChallenge',
    this.pollFunction = 'pollLoginChallenge',
    this.cancelFunction = 'cancelLoginChallenge',
    this.pollIntervalMs = 2000,
    this.timeoutSeconds = 180,
    this.maxRefreshes = 3,
    this.hint,
    this.preferOn = const <String>[],
  });

  final String kind;
  final int minProtocol;
  final String createFunction;
  final String pollFunction;
  final String cancelFunction;
  final int pollIntervalMs;
  final int timeoutSeconds;
  final int maxRefreshes;
  final String? hint;

  /// 声明在哪些端优先展示，例如 `tvos`。Android 端统一按可用处理。
  final List<String> preferOn;

  bool get isQrCode => kind.toLowerCase() == 'qrcode';

  static AngelPluginLoginChallenge? tryParse(Object? value) {
    if (value is! Map<String, dynamic>) {
      return null;
    }
    final Object? functions = value['functions'];
    String create = 'createLoginChallenge';
    String poll = 'pollLoginChallenge';
    String cancel = 'cancelLoginChallenge';
    if (functions is Map<String, dynamic>) {
      create = _asString(functions['create']) ?? create;
      poll = _asString(functions['poll']) ?? poll;
      cancel = _asString(functions['cancel']) ?? cancel;
    }
    return AngelPluginLoginChallenge(
      kind: _asString(value['kind']) ?? '',
      minProtocol: _asInt(value['minLoginChallengeProtocol']) ?? 1,
      createFunction: create,
      pollFunction: poll,
      cancelFunction: cancel,
      pollIntervalMs: _asInt(value['pollIntervalMs']) ?? 2000,
      timeoutSeconds: _asInt(value['timeoutSeconds']) ?? 180,
      maxRefreshes: _asInt(value['maxRefreshes']) ?? 3,
      hint: _asString(value['hint']),
      preferOn: _asStringList(value['preferOn']),
    );
  }
}

String? _asString(Object? value) {
  if (value is String) {
    return value;
  }
  if (value is num || value is bool) {
    return value.toString();
  }
  return null;
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

bool _asBool(Object? value) {
  if (value is bool) {
    return value;
  }
  if (value is String) {
    return value.toLowerCase() == 'true' || value == '1';
  }
  if (value is num) {
    return value != 0;
  }
  return false;
}

List<String> _asStringList(Object? value) {
  if (value is String) {
    return value.isEmpty ? const <String>[] : <String>[value];
  }
  if (value is! List) {
    return const <String>[];
  }
  return <String>[
    for (final Object? item in value)
      if (_asString(item) != null && _asString(item)!.isNotEmpty) _asString(item)!,
  ];
}
