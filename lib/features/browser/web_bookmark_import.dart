import 'dart:convert';

import 'package:livepool/features/browser/web_bookmark.dart';

class BookmarkImportResult {
  const BookmarkImportResult({required this.entries, required this.skipped});

  static const empty = BookmarkImportResult(entries: [], skipped: 0);

  final List<WebBookmark> entries;
  final int skipped;
}

typedef _Draft = ({String title, String url, String group});

/// 解析浏览器导出的书签内容：Netscape HTML、Chrome/Edge 的 JSON 书签文件，
/// 或每行一条的「标题 地址」纯文本。HTML/JSON 里的文件夹层级会保留为分组路径。
BookmarkImportResult parseBookmarkImport(String raw, {DateTime? now}) {
  final text = raw.trim();
  if (text.isEmpty) return BookmarkImportResult.empty;

  final drafts = <_Draft>[];
  if (text.startsWith('{') || text.startsWith('[')) {
    try {
      _collectJson(jsonDecode(text), drafts, const []);
    } catch (_) {
      // JSON 解析失败时继续尝试 HTML/纯文本。
    }
  }
  if (drafts.isEmpty && RegExp(r'<a\s', caseSensitive: false).hasMatch(text)) {
    _collectHtml(text, drafts);
  }
  if (drafts.isEmpty) _collectLines(text, drafts);
  if (drafts.isEmpty) return BookmarkImportResult.empty;

  final visited = <String>{};
  final entries = <WebBookmark>[];
  var skipped = 0;
  final timestamp = now ?? DateTime.now();
  for (final draft in drafts) {
    final url = _normalizeWebUrl(draft.url);
    if (url == null) {
      skipped++;
      continue;
    }
    final key = normalizeBookmarkUrl(url);
    if (!visited.add(key)) {
      skipped++;
      continue;
    }
    final title = draft.title.trim();
    entries.add(
      WebBookmark(
        id: key,
        title: title.isEmpty ? (Uri.tryParse(url)?.host ?? url) : title,
        url: key,
        group: _normalizeGroupPath(draft.group),
        createdAt: timestamp,
      ),
    );
  }
  return BookmarkImportResult(entries: entries, skipped: skipped);
}

/// 已收藏的地址保持原位置，导入项追加在后面并按地址去重。
List<WebBookmark> mergeImportedBookmarks(List<WebBookmark> existing, List<WebBookmark> imported) {
  final merged = List<WebBookmark>.of(existing);
  final visited = existing.map((item) => normalizeBookmarkUrl(item.url)).toSet();
  for (final entry in imported) {
    if (visited.add(normalizeBookmarkUrl(entry.url))) merged.add(entry);
  }
  return merged;
}

String? _normalizeWebUrl(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return null;
  return value;
}

String _normalizeGroupPath(String path) =>
    path.split('/').map((part) => part.trim()).where((part) => part.isNotEmpty).join('/');

void _collectJson(Object? node, List<_Draft> out, List<String> folders) {
  if (node is List) {
    for (final item in node) {
      _collectJson(item, out, folders);
    }
    return;
  }
  if (node is! Map) return;

  final url = node['url'] ?? node['uri'] ?? node['href'];
  if (url is String && url.trim().isNotEmpty) {
    final title = node['title'] ?? node['name'] ?? node['label'];
    out.add((title: title is String ? title : '', url: url, group: folders.join('/')));
    return;
  }

  final children = node['children'];
  if (children is List) {
    final name = node['name'] ?? node['title'];
    final next = (name is String && name.trim().isNotEmpty) ? [...folders, name.trim()] : folders;
    for (final child in children) {
      _collectJson(child, out, next);
    }
    return;
  }

  for (final value in node.values) {
    if (value is Map || value is List) _collectJson(value, out, folders);
  }
}

void _collectHtml(String text, List<_Draft> out) {
  // 按顺序扫描文件夹标题、链接和 </DL>，用栈维护当前所在的文件夹路径。
  final token = RegExp(
    r'''<h3\b[^>]*>(.*?)</h3>|<a\b[^>]*\bhref\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>|</dl\s*>''',
    caseSensitive: false,
    dotAll: true,
  );
  final folders = <String>[];
  for (final match in token.allMatches(text)) {
    if (match.group(1) != null) {
      final name = _cleanHtmlText(match.group(1)!);
      if (name.isNotEmpty) folders.add(name);
      continue;
    }
    if (match.group(2) != null) {
      final url = _unescapeHtml(match.group(2)!);
      if (url.isNotEmpty) {
        out.add((title: _cleanHtmlText(match.group(3) ?? ''), url: url, group: folders.join('/')));
      }
      continue;
    }
    if (folders.isNotEmpty) folders.removeLast();
  }
}

void _collectLines(String text, List<_Draft> out) {
  final urlPattern = RegExp(r'''https?://[^\s"',<>]+''');
  for (final line in const LineSplitter().convert(text)) {
    final match = urlPattern.firstMatch(line);
    if (match == null) continue;
    final url = match.group(0)!;
    final title = line.replaceRange(match.start, match.end, ' ').replaceAll(RegExp(r'[\s,;\t]+'), ' ').trim();
    out.add((title: title, url: url, group: ''));
  }
}

String _cleanHtmlText(String value) =>
    _unescapeHtml(value.replaceAll(RegExp(r'<[^>]+>'), ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();

String _unescapeHtml(String value) {
  return value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ');
}
