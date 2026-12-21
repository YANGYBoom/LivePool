import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_credentials.dart';

/// 导入的浏览器账密，保存在本机 Hive 中。
class BrowserCredentialController extends GetxController {
  final Rx<List<BrowserCredential>> credentials = hiveObject(
    'browserCredentialsV1',
    <BrowserCredential>[],
    fromJson: (json) => (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => BrowserCredential.fromJson(Map<String, dynamic>.from(item)))
        .where((item) => item.url.isNotEmpty && item.password.isNotEmpty)
        .toList(),
    toJson: (items) => {'list': items.map((item) => item.toJson()).toList()},
  );

  /// 返回解析到的条数；重复导入会覆盖同站点同用户名的记录。
  int importText(String raw) {
    final parsed = parseCredentialImport(raw);
    if (parsed.isEmpty) return 0;
    credentials.v = mergeCredentials(credentials.v, parsed);
    return parsed.length;
  }

  void remove(BrowserCredential credential) {
    credentials.v = credentials.v.where((item) => item.id != credential.id).toList();
  }

  void clear() => credentials.v = <BrowserCredential>[];
}
