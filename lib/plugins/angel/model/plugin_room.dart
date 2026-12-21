/// 插件返回数据的宽松解码模型。
///
/// 上游允许把数字、布尔、空值混进字符串字段（历史插件这么写了很多年），所以
/// 这里统一按字符串收，缺字段给空串，不抛异常。真正的「有没有可导航身份」由
/// 站点适配层判断。
class PluginRoomDto {
  const PluginRoomDto({
    required this.userName,
    required this.roomTitle,
    required this.roomCover,
    required this.userHeadImg,
    required this.userId,
    required this.roomId,
    this.liveState,
    this.liveWatchedCount,
  });

  final String userName;
  final String roomTitle;
  final String roomCover;
  final String userHeadImg;
  final String userId;
  final String roomId;

  /// `0` 关播、`2` 直播中之类，取值由平台自定。
  final String? liveState;

  /// 观看人数的展示串，部分平台是热度而不是在线人数。
  final String? liveWatchedCount;

  factory PluginRoomDto.fromJson(Object? value) {
    final Map<String, dynamic> json = _asMap(value);
    return PluginRoomDto(
      userName: _stringOf(json['userName']),
      roomTitle: _stringOf(json['roomTitle']),
      roomCover: _stringOf(json['roomCover']),
      userHeadImg: _stringOf(json['userHeadImg']),
      userId: _stringOf(json['userId']),
      roomId: _stringOf(json['roomId']),
      liveState: _nullableStringOf(json['liveState']),
      liveWatchedCount: _nullableStringOf(json['liveWatchedCount']),
    );
  }

  bool get hasIdentity => roomId.isNotEmpty;
}

/// 插件 `getPlayback` 的返回项：一个 CDN 下的一组清晰度线路。
class PluginPlaybackDto {
  const PluginPlaybackDto({required this.cdn, required this.qualitys, this.displayName, this.requestContext});

  final String cdn;
  final List<PluginPlaybackLineDto> qualitys;
  final String? displayName;
  final Map<String, String>? requestContext;

  factory PluginPlaybackDto.fromJson(Object? value) {
    final Map<String, dynamic> json = _asMap(value);
    return PluginPlaybackDto(
      cdn: _stringOf(json['cdn']),
      displayName: _nullableStringOf(json['displayName']),
      requestContext: _stringMapOf(json['requestContext']),
      qualitys: <PluginPlaybackLineDto>[
        for (final Object? item in _asList(json['qualitys'])) PluginPlaybackLineDto.fromJson(item),
      ],
    );
  }
}

/// 单条播放线路。
class PluginPlaybackLineDto {
  const PluginPlaybackLineDto({
    required this.roomId,
    required this.title,
    required this.qn,
    required this.url,
    required this.liveCodeType,
    required this.liveType,
    this.userAgent,
    this.headers,
    this.requestContext,
    this.width,
    this.height,
    this.resolution,
  });

  final String roomId;
  final String title;

  /// 平台侧的清晰度标识，切换清晰度时可能要回传给插件。
  final int qn;

  final String url;

  /// 容器/编码标识，例如 `flv`、`hls_live`。
  final String liveCodeType;

  /// 平台类型编号，和 manifest 的 `liveTypes` 同源。
  final String liveType;

  /// 播放这条线路时应使用的 UA。缺省时由宿主按平台兜底。
  final String? userAgent;

  /// 播放这条线路时应附带的请求头，例如 Referer、Origin。
  final Map<String, String>? headers;

  /// 切线路或重新取流时要透传给插件的上下文。
  final Map<String, String>? requestContext;

  final int? width;
  final int? height;
  final String? resolution;

  factory PluginPlaybackLineDto.fromJson(Object? value) {
    final Map<String, dynamic> json = _asMap(value);
    return PluginPlaybackLineDto(
      roomId: _stringOf(json['roomId']),
      title: _stringOf(json['title']),
      qn: _intOf(json['qn']),
      url: _stringOf(json['url']),
      liveCodeType: _stringOf(json['liveCodeType']),
      liveType: _stringOf(json['liveType']),
      userAgent: _nullableStringOf(json['userAgent']),
      headers: _stringMapOf(json['headers']),
      requestContext: _stringMapOf(json['requestContext']),
      width: json['width'] == null ? null : _intOf(json['width']),
      height: json['height'] == null ? null : _intOf(json['height']),
      resolution: _nullableStringOf(json['resolution']),
    );
  }

  bool get hasPlayableUrl => url.isNotEmpty;
}

/// 插件 `getCategories` 的返回项。
class PluginCategoryDto {
  const PluginCategoryDto({
    required this.id,
    required this.parentId,
    required this.title,
    required this.icon,
    this.biz,
    this.children = const <PluginCategoryDto>[],
  });

  final String id;
  final String parentId;
  final String title;
  final String icon;
  final String? biz;
  final List<PluginCategoryDto> children;

  factory PluginCategoryDto.fromJson(Object? value) {
    final Map<String, dynamic> json = _asMap(value);
    return PluginCategoryDto(
      id: _stringOf(json['id']),
      parentId: _stringOf(json['parentId']),
      title: _stringOf(json['title']),
      icon: _stringOf(json['icon']),
      biz: _nullableStringOf(json['biz']),
      children: <PluginCategoryDto>[
        for (final Object? item in _asList(json['subList'])) PluginCategoryDto.fromJson(item),
      ],
    );
  }
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return value.map<String, dynamic>((Object? key, Object? item) => MapEntry<String, dynamic>(key.toString(), item));
  }
  return const <String, dynamic>{};
}

List<Object?> _asList(Object? value) => value is List ? value : const <Object?>[];

String _stringOf(Object? value) => _nullableStringOf(value) ?? '';

String? _nullableStringOf(Object? value) {
  if (value is String) {
    return value;
  }
  if (value is num || value is bool) {
    return value.toString();
  }
  return null;
}

int _intOf(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim()) ?? 0;
  }
  return 0;
}

Map<String, String>? _stringMapOf(Object? value) {
  if (value is! Map) {
    return null;
  }
  final Map<String, String> result = <String, String>{};
  value.forEach((Object? key, Object? item) {
    final String? text = _nullableStringOf(item);
    if (text != null) {
      result[key.toString()] = text;
    }
  });
  return result.isEmpty ? null : result;
}
