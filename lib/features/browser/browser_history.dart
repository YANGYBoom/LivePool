/// 浏览历史条目：只保存标题、地址和访问时间，不保存页面内容。
class BrowserHistoryEntry {
  const BrowserHistoryEntry({required this.title, required this.url, required this.visitedAt});

  final String title;
  final String url;
  final DateTime visitedAt;

  factory BrowserHistoryEntry.fromJson(Map<String, dynamic> json) => BrowserHistoryEntry(
    title: json['title'] as String? ?? '',
    url: json['url'] as String? ?? '',
    visitedAt: DateTime.tryParse(json['visitedAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
  );

  Map<String, dynamic> toJson() => {'title': title, 'url': url, 'visitedAt': visitedAt.toIso8601String()};
}

/// 历史记录上限，避免长期浏览后无限增长。
const int browserHistoryLimit = 500;

/// 历史记录只收录 http(s) 页面；去掉片段，同一页面的锚点跳转不重复记录。
String? normalizeBrowserHistoryUrl(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
  // 用 replace(fragment: '') 会留下结尾的 '#'，这里直接按片段分隔符截断。
  final normalized = uri.toString();
  final hashIndex = normalized.indexOf('#');
  return hashIndex < 0 ? normalized : normalized.substring(0, hashIndex);
}

/// 把一次访问插入历史顶部；同一地址只保留最新一条，超出上限时丢弃最旧的。
List<BrowserHistoryEntry> recordBrowserHistory(
  List<BrowserHistoryEntry> current, {
  required String? title,
  required String? url,
  required DateTime visitedAt,
  int limit = browserHistoryLimit,
}) {
  final normalized = normalizeBrowserHistoryUrl(url);
  if (normalized == null) return List<BrowserHistoryEntry>.of(current);
  final fallbackTitle = Uri.tryParse(normalized)?.host ?? normalized;
  final entry = BrowserHistoryEntry(
    title: (title ?? '').trim().isEmpty ? fallbackTitle : title!.trim(),
    url: normalized,
    visitedAt: visitedAt,
  );
  final next = List<BrowserHistoryEntry>.of(current)..removeWhere((item) => item.url == normalized);
  next.insert(0, entry);
  final maxLength = limit <= 0 ? browserHistoryLimit : limit;
  if (next.length > maxLength) next.removeRange(maxLength, next.length);
  return next;
}

/// 历史列表里的时间：当天也带日期，跨天查找时不会混淆。
String formatBrowserHistoryTime(DateTime time, {DateTime? now}) {
  String two(int value) => value.toString().padLeft(2, '0');
  final clock = '${two(time.hour)}:${two(time.minute)}';
  final current = now ?? DateTime.now();
  return time.year == current.year
      ? '${two(time.month)}-${two(time.day)} $clock'
      : '${time.year}-${two(time.month)}-${two(time.day)} $clock';
}
