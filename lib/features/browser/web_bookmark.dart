class WebBookmark {
  const WebBookmark({
    required this.id,
    required this.title,
    required this.url,
    this.favicon,
    this.group = '',
    this.pinned = false,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String url;
  final String? favicon;
  final String group;
  final bool pinned;
  final DateTime createdAt;

  factory WebBookmark.fromJson(Map<String, dynamic> json) => WebBookmark(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    url: json['url'] as String? ?? '',
    favicon: json['favicon'] as String?,
    group: json['group'] as String? ?? '',
    pinned: json['pinned'] as bool? ?? false,
    createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'favicon': favicon,
    'group': group,
    'pinned': pinned,
    'createdAt': createdAt.toIso8601String(),
  };

  WebBookmark copyWith({String? title, String? url, String? favicon, String? group, bool? pinned}) => WebBookmark(
    id: id,
    title: title ?? this.title,
    url: url ?? this.url,
    favicon: favicon ?? this.favicon,
    group: group ?? this.group,
    pinned: pinned ?? this.pinned,
    createdAt: createdAt,
  );
}

String normalizeBookmarkUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) return url.trim();
  final normalized = uri.replace(path: uri.path == '/' ? '' : uri.path).toString();
  // replace(fragment: '') 会留下结尾的 '#'，这里直接按片段分隔符截断。
  final hashIndex = normalized.indexOf('#');
  return hashIndex < 0 ? normalized : normalized.substring(0, hashIndex);
}
