/// 从其他浏览器导入的登录账密，按站点主机名保存。
class BrowserCredential {
  const BrowserCredential({
    required this.name,
    required this.url,
    required this.username,
    required this.password,
    this.note = '',
  });

  final String name;
  final String url;
  final String username;
  final String password;
  final String note;

  String get host => Uri.tryParse(url)?.host ?? '';

  String get id => '${host.toLowerCase()}|$username';

  factory BrowserCredential.fromJson(Map<String, dynamic> json) => BrowserCredential(
    name: json['name'] as String? ?? '',
    url: json['url'] as String? ?? '',
    username: json['username'] as String? ?? '',
    password: json['password'] as String? ?? '',
    note: json['note'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'username': username, 'password': password, 'note': note};
}

/// 解析 Chrome/Edge 导出的密码 CSV（name,url,username,password,note），
/// 同时兼容三列的「网址,用户名,密码」纯文本。
List<BrowserCredential> parseCredentialImport(String raw) {
  final rows = _parseCsvRows(raw);
  if (rows.isEmpty) return const [];

  var columns = const ['name', 'url', 'username', 'password', 'note'];
  var start = 0;
  final first = rows.first.map((cell) => cell.trim().toLowerCase()).toList();
  if (first.any((cell) => cell == 'url' || cell == 'origin')) {
    columns = first;
    start = 1;
  } else if (rows.first.length >= 3 && _looksLikeUrl(rows.first[0])) {
    columns = const ['url', 'username', 'password', 'name', 'note'];
  }

  String cell(List<String> row, String key) {
    final index = columns.indexOf(key);
    return index >= 0 && index < row.length ? row[index].trim() : '';
  }

  final visited = <String>{};
  final entries = <BrowserCredential>[];
  for (final row in rows.skip(start)) {
    var url = cell(row, 'url');
    var username = cell(row, 'username');
    final password = cell(row, 'password');
    if (username.isEmpty) username = cell(row, 'login');
    if (url.isEmpty || password.isEmpty) continue;
    final normalized = _normalizeCredentialUrl(url);
    if (normalized == null) continue;
    url = normalized;
    final entry = BrowserCredential(
      name: cell(row, 'name').isEmpty ? (Uri.tryParse(url)?.host ?? url) : cell(row, 'name'),
      url: url,
      username: username,
      password: password,
      note: cell(row, 'note'),
    );
    if (visited.add(entry.id)) entries.add(entry);
  }
  return entries;
}

/// 新导入的账密覆盖同站点同用户名的旧记录，其余旧记录保留。
List<BrowserCredential> mergeCredentials(List<BrowserCredential> existing, List<BrowserCredential> imported) {
  if (imported.isEmpty) return List<BrowserCredential>.of(existing);
  final importedIds = imported.map((item) => item.id).toSet();
  return [...imported, ...existing.where((item) => !importedIds.contains(item.id))];
}

String? _normalizeCredentialUrl(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final candidate = value.contains('://') ? value : 'https://$value';
  final uri = Uri.tryParse(candidate);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
  return candidate;
}

bool _looksLikeUrl(String value) {
  final trimmed = value.trim();
  return trimmed.contains('://') || RegExp(r'^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+').hasMatch(trimmed);
}

/// RFC 4180 风格的 CSV 解析：支持引号包裹、字段内逗号与换行。
List<List<String>> _parseCsvRows(String input) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  for (var index = 0; index < input.length; index++) {
    final char = input[index];
    if (inQuotes) {
      if (char == '"') {
        if (index + 1 < input.length && input[index + 1] == '"') {
          field.write('"');
          index++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(char);
      }
      continue;
    }
    if (char == '"') {
      inQuotes = true;
    } else if (char == ',') {
      row.add(field.toString());
      field.clear();
    } else if (char == '\n' || char == '\r') {
      if (char == '\r' && index + 1 < input.length && input[index + 1] == '\n') index++;
      row.add(field.toString());
      field.clear();
      if (row.any((cell) => cell.trim().isNotEmpty)) rows.add(row);
      row = <String>[];
    } else {
      field.write(char);
    }
  }
  row.add(field.toString());
  if (row.any((cell) => cell.trim().isNotEmpty)) rows.add(row);
  return rows;
}
