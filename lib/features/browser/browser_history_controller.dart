import 'package:livepool/core/index.dart';
import 'package:livepool/features/browser/browser_history.dart';

/// 站点浏览历史，按访问时间倒序持久化在 Hive 里。
class BrowserHistoryController extends GetxController {
  final Rx<List<BrowserHistoryEntry>> entries = hiveObject(
    'browserHistoryV1',
    <BrowserHistoryEntry>[],
    fromJson: (json) => (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => BrowserHistoryEntry.fromJson(Map<String, dynamic>.from(item)))
        .where((entry) => entry.url.isNotEmpty)
        .toList(),
    toJson: (items) => {'list': items.map((entry) => entry.toJson()).toList()},
  );

  void record({String? title, String? url, DateTime? visitedAt}) {
    final next = recordBrowserHistory(entries.v, title: title, url: url, visitedAt: visitedAt ?? DateTime.now());
    if (next.isEmpty) return;
    entries.v = next;
  }

  void remove(BrowserHistoryEntry entry) {
    entries.v = entries.v.where((item) => item.url != entry.url).toList();
  }

  void clear() => entries.v = <BrowserHistoryEntry>[];

  List<BrowserHistoryEntry> filter(String query) {
    final term = query.trim().toLowerCase();
    if (term.isEmpty) return entries.v;
    return entries.v
        .where((entry) => entry.title.toLowerCase().contains(term) || entry.url.toLowerCase().contains(term))
        .toList();
  }

  /// 备份用：导出的字段名。
  static Map<String, dynamic> extractConfig(Map<String, dynamic>? data) => const {'list': <dynamic>[]};

  Map<String, dynamic> toJson() => {'list': entries.v.map((entry) => entry.toJson()).toList()};

  void fromJson(Map<String, dynamic> json) {
    entries.v = (json['list'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => BrowserHistoryEntry.fromJson(Map<String, dynamic>.from(item)))
        .where((entry) => entry.url.isNotEmpty)
        .toList();
  }
}
