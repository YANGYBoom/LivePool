import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/core/network/network_image_url.dart';
import 'package:livepool/core/network/plugin_proxy_url.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/shared/platforms/live_danmaku.dart';
import 'package:livepool/shared/platforms/live_site.dart';

// 模块内部相对导入。
import '../model/plugin_room.dart';
import '../runtime/plugin_session.dart' show AngelPluginException;
import 'plugin_danmaku.dart';

/// 调用插件导出函数的入口。生产环境是 [AngelPluginSession.callRaw]，
/// 测试和离线工具可以注入假实现。
typedef AngelPluginInvoker = Future<String> Function(String function, Map<String, Object?> payload);

/// 把 Angel Live 插件包装成 livepool 的 [LiveSite]。
///
/// 只做四件事：翻译入参、翻译返回值、缓存一次播放信息、把播放头挂到房间上。
/// 所有平台差异都留在插件里——这里不写任何平台分支，否则插件体系就失去意义。
class AngelPluginLiveSite extends LiveSite implements LiveSiteRoomRefresher, LivePlayRecoveryResolver {
  AngelPluginLiveSite({
    required String siteId,
    required String displayName,
    required this.invoker,
    this.supportsHomeFeed = false,
    this.verifyStateFromRoomList = false,
    this.hiddenAreaGroupIds = const <String>{},
    this.hiddenAreaIds = const <String>{},
    this.playbackCacheTtl = const Duration(seconds: 20),
    this.statusCallTimeout = const Duration(seconds: 8),
  }) {
    id = siteId;
    name = displayName;
  }

  final AngelPluginInvoker invoker;
  final bool supportsHomeFeed;

  /// 插件自报的开播状态不可信时（例如「直播聚合」liveall 的 `getLiveState`
  /// 固定返回在播），关注刷新改为核对该房间是否还出现在插件对应子平台的
  /// 直播列表里：列表里没有就是未开播。见 [kRoomListVerifiedAngelPlugins]。
  final bool verifyStateFromRoomList;

  /// 不展示的分区组 id（聚合类插件里用来砍掉不需要的子平台/分组）。
  final Set<String> hiddenAreaGroupIds;

  /// 不展示的单个分区：既认分区 id，也认 `父分组|分区` 组合，
  /// 用来删掉某个平台下的单个二级分区（例如来秀的「男主播」）。
  final Set<String> hiddenAreaIds;

  /// 房间详情和清晰度列表都会要播放信息。插件一次取流可能带签名和风控，
  /// 短期内重复调用既慢又容易触发限流，所以缓存一小段时间。
  final Duration playbackCacheTtl;

  /// 关注页刷新只需要「在播 / 未开播」，走插件的轻量 `getLiveState`。
  /// 这个调用必须比关注页自己的单房间超时（10s）短，否则一次慢请求直接把
  /// 房间打成 unknown（界面显示未开播），还会触发 5 分钟失败冷却。
  final Duration statusCallTimeout;

  final Map<String, _PlaybackCacheEntry> _playbackCache = <String, _PlaybackCacheEntry>{};

  /// 插件搜索补全过的房间资料与失败记录。聚合插件的一次搜索会并发查询
  /// 多个子平台，可能很慢；补全结果在会话内缓存，失败记录短暂退避，
  /// 避免每次刷新关注列表都重复等待同一次搜索。
  final Map<String, ({PluginRoomDto dto, DateTime at})> _recoveredMetadataCache =
      <String, ({PluginRoomDto dto, DateTime at})>{};
  final Map<String, DateTime> _recoveryMissCache = <String, DateTime>{};
  static const Duration _metadataRecoveryTtl = Duration(minutes: 30);
  static const Duration _metadataRecoveryMissTtl = Duration(minutes: 5);

  /// 最近一次见过的真实房间资料（标题/昵称/封面/头像），按 roomId 存在本地。
  /// 插件在未开播时经常只回占位资料，甚至详情接口直接报错；关注记录一旦已经
  /// 退化成占位值，就靠这里之前见过的真实资料兜底。列表、搜索、播放页和
  /// 关注刷新拿到的真实资料都会顺手写入。
  final Map<String, Map<String, String>> _roomMetadataCache = <String, Map<String, String>>{};
  bool _roomMetadataCacheLoaded = false;
  bool _roomMetadataPersistScheduled = false;

  String get _roomMetadataPrefKey => 'angelRoomMeta_$id';

  List<LiveArea>? _categoryAreas;

  /// 聚合插件子平台（roomId 第一个 `@` 前的前缀）→ 该子平台当前直播列表。
  /// 一轮关注刷新里同子平台的多个房间共享一次列表请求；过期的缓存见
  /// [_roomListTtl]。
  final Map<String, _RoomListSnapshot> _roomListCache = <String, _RoomListSnapshot>{};
  final Map<String, Future<_RoomListSnapshot?>> _roomListInflight = <String, Future<_RoomListSnapshot?>>{};
  static const Duration _roomListTtl = Duration(seconds: 30);

  /// 首次目录装配后是否已经做过一次静默复查（每个进程一次）。
  bool _catalogueRevalidated = false;

  /// 单次插件调用的最长等待时间，超时按失败处理，避免界面无限转圈。
  /// 聚合类/官方插件一次调用内部可能串行或并发请求多个接口，15 秒容易把
  /// 正常但偏慢的加载直接判成失败。
  static const Duration _callTimeout = Duration(seconds: 30);

  /// 轻量状态查询失败后，只有在还剩刷新预算时才回退到完整详情请求。
  /// 否则一次慢调用会把总耗时推过关注页的单房间超时，等于白跑一趟。
  static const Duration _statusFallbackBudget = Duration(seconds: 6);

  /// 空分区的记忆时间。分区动辄上百个（Stripchat 每个性别分组下都有几十个标签），
  /// 逐个探测会让分区页慢上好几秒，所以只做「打开时发现是空就记一笔」：
  /// 记过的分区在 [emptyAreaTtl] 内不再出现在分区页。
  static const Duration emptyAreaTtl = Duration(hours: 6);

  String get _emptyAreaPrefKey => 'angelEmptyAreas_$id';

  Map<String, Object?> _readEmptyAreas() {
    final String? raw = HivePrefUtil.getString(_emptyAreaPrefKey);
    if (raw == null || raw.isEmpty) {
      return <String, Object?>{};
    }
    try {
      final Object? decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : <String, Object?>{};
    } on FormatException {
      return <String, Object?>{};
    }
  }

  Set<String> _activeEmptyAreas() {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final Set<String> active = <String>{};
    _readEmptyAreas().forEach((String key, Object? value) {
      final int at = value is int ? value : int.tryParse('$value') ?? 0;
      if (now - at < emptyAreaTtl.inMilliseconds) {
        active.add(key);
      }
    });
    return active;
  }

  /// 打开分区发现一条房间都没有时记一笔，下次分区页就不再展示它。
  void _rememberEmptyArea(String areaType, String areaId) {
    if (areaId.isEmpty) {
      return;
    }
    final Map<String, Object?> known = _readEmptyAreas();
    known['$areaType|$areaId'] = DateTime.now().millisecondsSinceEpoch;
    unawaited(HivePrefUtil.setString(_emptyAreaPrefKey, jsonEncode(known)));
    _categoryAreas = null;
    // 分区页可能正停在后台：通知它立刻重新拉取，返回时就不用再看一眼空分区。
    AngelAreaInvalidation.notify(id);
  }

  /// 房间号 → 主播 user id。插件弹幕要用它拿鉴权/入组参数，而 `start()` 只拿得到
  /// `danmakuData`（房间号），所以在这里留一份最近一次列表/详情的结果。
  final Map<String, String> _userIds = <String, String>{};

  /// 热门页（没有 `getHomeFeed` 的老插件走分区回退）实际选中的分区 id。
  /// 记住它，翻页时不会因为封面判定再挑一次。
  String? _recommendAreaId;

  @override
  Future<List<LiveCategory>> getCategores(int page, int pageSize) async {
    final List<LiveArea> areas = await _loadCategoryAreas();
    // Angel 的目录通常是「栏目 -> 全部」两层结构。宿主只显示一个栏目标签
    // 时会自动把子项展开成网格，因此所有栏目都放进这个合成根节点。
    return <LiveCategory>[LiveCategory(id: '${id}_all_categories', name: name, children: areas)];
  }

  Future<List<LiveArea>> _loadCategoryAreas() async {
    final List<LiveArea>? cached = _categoryAreas;
    if (cached != null) {
      return cached;
    }

    final List<LiveArea> areas = await _fetchAreas();
    _categoryAreas = areas;
    // 冷启动时插件引擎/插件目录可能还没最终就绪，第一次 getCategories 拿到的
    // 目录会偏薄（Stripchat 只剩每个分组的一条「全部」，标签要等下一次调用才
    // 回来），页面就会一直显示不完整，直到用户手动刷新。这里在首次装配后补一次
    // 静默复查：结果有变化才替换并通知分区页，用户不需要自己刷。
    if (!_catalogueRevalidated) {
      _catalogueRevalidated = true;
      unawaited(_revalidateCatalogue(areas));
    }
    return areas;
  }

  /// 首次装好目录后的静默复查，防止冷启动时的半成品目录被缓存住。
  ///
  /// 冷启动时插件引擎、插件目录都可能还在就位过程中，第一次 `getCategories`
  /// 回来的目录会偏薄（Stripchat 只剩每个分组的一条「全部」，标签要等下一次
  /// 调用才回来），缓存住之后分区页就一直显示不全，用户只能手动下拉刷新。
  /// 这里最多复查 3 次、每次间隔 2 秒：一旦和上一次一致就停，有变化就替换缓存
  /// 并通知分区页重绘，所以既不会漏掉稍后才就位的目录，也不会无限调用插件。
  Future<void> _revalidateCatalogue(List<LiveArea> first) async {
    List<LiveArea> current = first;
    for (int attempt = 0; attempt < 3; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_categoryAreas == null) {
        return;
      }
      final List<LiveArea> again;
      try {
        again = await _fetchAreas();
      } on Object catch (error) {
        debugPrint('catalogue revalidate failed for $id: $error');
        return;
      }
      if (_categoryAreas == null) {
        return;
      }
      if (listEquals(_areaKeys(current), _areaKeys(again))) {
        return;
      }
      _categoryAreas = again;
      current = again;
      AngelAreaInvalidation.notify(id);
    }
  }

  static List<String> _areaKeys(List<LiveArea> areas) =>
      areas.map((LiveArea area) => area.identityKey ?? '').toList(growable: false);

  Future<List<LiveArea>> _fetchAreas() async {
    final List<PluginCategoryDto> groups = await _call<List<PluginCategoryDto>>(
      'getCategories',
      const <String, Object?>{},
      (Object? json) => _asList(json).map(PluginCategoryDto.fromJson).toList(),
    );

    // 先算出「要展示哪些分区」，再统一决定名字：聚合类插件（例如直播聚合）
    // 会把同名标签挂在多个父分组下（女主播/情侣/男主播/跨性别 各有一份「新主播」），
    // 直接摊平会让分区页出现大量重名项。
    final List<({PluginCategoryDto group, PluginCategoryDto entry, String title})> planned =
        <({PluginCategoryDto group, PluginCategoryDto entry, String title})>[];
    final Set<String> seenKeys = <String>{};
    // 同一个分区被多个父分组重复挂载时只留第一份：Stripchat 这类插件把一整套
    // 标签（新主播/学生/…）同时挂在女主播、情侣、男主播、跨性别四个分组下，
    // 直接摊平就是四份一模一样的卡片。父分组内的去重交给 seenKeys。
    final Set<String> seenAreaIds = <String>{};
    final Set<String> emptyAreas = _activeEmptyAreas();
    for (final PluginCategoryDto group in groups) {
      if (hiddenAreaGroupIds.contains(group.id)) continue;
      final bool hasChildren = group.children.isNotEmpty;
      final List<PluginCategoryDto> entries = hasChildren ? group.children : <PluginCategoryDto>[group];
      final bool isSingleAllEntry =
          entries.length == 1 &&
          (entries.single.title.trim().toLowerCase() == '全部' || entries.single.title.trim().toLowerCase() == 'all');
      for (final PluginCategoryDto entry in entries) {
        final String areaId = entry.id.isNotEmpty ? entry.id : group.id;
        final String parent = group.id.isNotEmpty ? group.id : group.parentId;
        // 只有「父分组 + 子项」的组合才唯一：同名标签在不同性别分组下是不同内容。
        if (!seenKeys.add('$parent|$areaId')) continue;
        // 只对自带 id 的子项去重：没有 id 时 areaId 会退回父分组 id，
        // 那样会把同一分组里的其它分区一起吞掉。去重同时看标题：部分平台
        // 会给每个父分组补一个占位 id「0」的兜底分区，标题不同就是不同分区。
        final String dedupeTitle = isSingleAllEntry ? group.title : entry.title;
        if (entry.id.isNotEmpty && !seenAreaIds.add('$areaId|$dedupeTitle')) continue;
        // 打开过、确认没有内容的分区先不展示。
        if (emptyAreas.contains('$parent|$areaId')) continue;
        if (hiddenAreaIds.contains(areaId) || hiddenAreaIds.contains('$parent|$areaId')) continue;
        planned.add((group: group, entry: entry, title: isSingleAllEntry ? group.title : entry.title));
      }
    }

    final Map<String, int> nameCounts = <String, int>{};
    for (final ({PluginCategoryDto group, PluginCategoryDto entry, String title}) item in planned) {
      nameCounts[item.title] = (nameCounts[item.title] ?? 0) + 1;
    }

    final List<LiveArea> areas = <LiveArea>[];
    for (final ({PluginCategoryDto group, PluginCategoryDto entry, String title}) item in planned) {
      final PluginCategoryDto group = item.group;
      final PluginCategoryDto entry = item.entry;
      final String rawTitle = item.title;
      final String groupTitle = group.title.trim();
      // 重名时带上父分组名（「🌍女主播 · 新主播」），既保留区分度又不丢信息。
      final String displayTitle = (nameCounts[rawTitle] ?? 0) > 1 && groupTitle.isNotEmpty && groupTitle != rawTitle
          ? '$groupTitle · $rawTitle'
          : rawTitle;
      areas.add(
        LiveArea(
          platform: id,
          areaType: group.id.isNotEmpty ? group.id : group.parentId,
          typeName: name,
          areaId: entry.id.isNotEmpty ? entry.id : group.id,
          areaName: displayTitle,
          areaPic: entry.icon.isNotEmpty ? entry.icon : group.icon,
          shortName: displayTitle,
        ),
      );
    }
    return areas;
  }

  @override
  Future<List<LiveRoom>> getCategoryRooms(LiveArea category, {int page = 1, int pageSize = 30}) async {
    final List<PluginRoomDto> rooms = await _call<List<PluginRoomDto>>('getRooms', <String, Object?>{
      'id': category.areaId ?? '',
      'parentId': category.areaType ?? '',
      'page': page,
    }, (Object? json) => _asList(json).map(PluginRoomDto.fromJson).toList());
    // 第一页为空说明这个分区当前没有内容，记下来，下次分区页就不再展示。
    if (rooms.isEmpty && page <= 1) {
      _rememberEmptyArea(category.areaType ?? '', category.areaId ?? '');
    }
    final List<LiveRoom> list = rooms.map(_toRoom).toList(growable: false);
    // 记下「房间属于哪个分区」：只在内存里反查的插件（小雅 xiaoya）在详情/取流
    // 时报 NOT_FOUND 时，可以按这个分区把主播列表重新拉一遍再重试。
    final String areaId = (category.areaId ?? '').trim();
    if (areaId.isNotEmpty) {
      for (final LiveRoom room in list) {
        _rememberRoomCategory(room.roomId ?? '', areaId);
      }
    }
    return list;
  }

  @override
  Future<List<LiveRoom>> getRecommendRooms({int page = 1, int pageSize = 30}) async {
    if (page < 1 || pageSize < 1) {
      return const <LiveRoom>[];
    }

    if (supportsHomeFeed) {
      try {
        final Object? feed = await _call<Object?>('getHomeFeed', const <String, Object?>{}, (Object? json) => json);
        final List<PluginRoomDto> feedRooms = _homeFeedRooms(feed);
        if (feedRooms.isNotEmpty) {
          final int start = (page - 1) * pageSize;
          if (start >= feedRooms.length) {
            return const <LiveRoom>[];
          }
          return feedRooms.skip(start).take(pageSize).map(_toRoom).toList();
        }
      } on Object catch (error) {
        // 首页推荐失败（需要登录、接口改版、网络抖动）不能把整个平台卡死，
        // 回退到分区房间列表，用户仍能正常浏览。
        if (kDebugMode) {
          debugPrint('Angel $id 首页推荐加载失败，回退到分区：$error');
        }
      }
    }

    // 老插件未提供首页推荐能力时，回退到它的「热门」或「推荐」分区。
    final List<LiveArea> areas = await _loadCategoryAreas();
    if (areas.isEmpty) {
      return const <LiveRoom>[];
    }
    return _recommendRoomsFromAreas(areas, page: page, pageSize: pageSize);
  }

  /// 热门页回退到插件分区时，挑一个「真的看得见画面」的分区。
  ///
  /// 小雅直播这类聚合插件既没有 `getHomeFeed`，又把「TW直播」排在最前面：六个
  /// 电视频道，插件没给台标（`logo` 为空、统一套一张默认封面，而那张默认图
  /// 现在已经 404），于是整页热门只剩占位图，看起来像「预览图全挂了」。宿主
  /// 变不出台标，但可以在回退时跳过这种「整页同一张脸」的分区，让热门落在真正
  /// 有主播画面的列表上。
  ///
  /// 试探上限 [maxRecommendAreaProbes]：都是封面同款的平台最后仍用原来的第一个
  /// 分区，行为与改造前一致。选中的分区在实例内记住，翻页不会来回换。
  Future<List<LiveRoom>> _recommendRoomsFromAreas(
    List<LiveArea> areas, {
    required int page,
    required int pageSize,
  }) async {
    final String? pinnedId = _recommendAreaId;
    if (pinnedId != null && pinnedId.isNotEmpty) {
      for (final LiveArea area in areas) {
        if ((area.areaId ?? '').trim() == pinnedId) {
          return getCategoryRooms(area, page: page, pageSize: pageSize);
        }
      }
      // 目录刷新后原来选中的分区没了，重新挑一次。
      _recommendAreaId = null;
    }

    final List<LiveArea> candidates = <LiveArea>[
      for (final LiveArea area in areas)
        if (_isHotArea(area)) area,
      for (final LiveArea area in areas)
        if (!_isHotArea(area)) area,
    ];

    List<LiveRoom> firstRooms = const <LiveRoom>[];
    final int probes = candidates.length < maxRecommendAreaProbes ? candidates.length : maxRecommendAreaProbes;
    for (int i = 0; i < probes; i++) {
      final LiveArea area = candidates[i];
      final List<LiveRoom> rooms = await getCategoryRooms(area, page: page, pageSize: pageSize);
      if (i == 0) firstRooms = rooms;
      if (recommendRoomsWorthShowing(rooms.map((LiveRoom room) => room.cover))) {
        _recommendAreaId = (area.areaId ?? '').trim();
        return rooms;
      }
    }

    // 没有更合适的候选：保持老行为，热门用插件的第一个分区。
    final LiveArea fallback = candidates.first;
    _recommendAreaId = (fallback.areaId ?? '').trim();
    if (page == 1 && firstRooms.isNotEmpty) {
      return firstRooms;
    }
    return getCategoryRooms(fallback, page: page, pageSize: pageSize);
  }

  List<PluginRoomDto> _homeFeedRooms(Object? feed) {
    final Map<String, Object?> payload = _asMap(feed);
    final List<Map<String, Object?>> sections = _asList(payload['sections']).map(_asMap).toList();
    Map<String, Object?>? selected;
    for (final Map<String, Object?> section in sections) {
      if (_asList(section['items']).isEmpty) {
        continue;
      }
      final String sectionId = '${section['id'] ?? ''}'.toLowerCase();
      final String title = '${section['title'] ?? ''}'.toLowerCase();
      if (sectionId == 'hot' || RegExp(r'热门|推荐|hot|popular|featured', caseSensitive: false).hasMatch(title)) {
        selected = section;
        break;
      }
    }
    if (selected == null) {
      for (final Map<String, Object?> section in sections) {
        if (_asList(section['items']).isNotEmpty) {
          selected = section;
          break;
        }
      }
    }

    final List<Object?> items = selected == null
        ? _asList(payload['items'] ?? payload['rooms'])
        : _asList(selected['items']);
    final List<PluginRoomDto> rooms = <PluginRoomDto>[];
    final Set<String> seenRoomIds = <String>{};
    for (final Object? item in items) {
      final Map<String, Object?> itemMap = _asMap(item);
      final Object? roomValue = itemMap['room'] ?? itemMap['data'] ?? item;
      final PluginRoomDto room = PluginRoomDto.fromJson(roomValue);
      if (room.hasIdentity && seenRoomIds.add(room.roomId)) {
        rooms.add(room);
      }
    }
    return rooms;
  }

  bool _isHotArea(LiveArea area) {
    final String title = '${area.areaName ?? ''} ${area.shortName ?? ''}'.toLowerCase();
    return RegExp(r'热门|推荐|hot|popular|featured', caseSensitive: false).hasMatch(title);
  }

  @override
  Future<List<LiveRoom>> searchRooms(String keyword, {int page = 1, int pageSize = 30}) async {
    final List<PluginRoomDto> rooms = await _call<List<PluginRoomDto>>('search', <String, Object?>{
      'keyword': keyword,
      'page': page,
    }, (Object? json) => _asList(json).map(PluginRoomDto.fromJson).toList());
    return rooms.map(_toRoom).toList();
  }

  @override
  Future<LiveRoom> getRoomDetail(LiveRoom liveroom) async {
    final String roomId = liveroom.roomId ?? '';
    final String userId = _userIdFor(liveroom);
    PluginRoomDto detail = await _callRoomScoped<PluginRoomDto>(
      'getRoomDetail',
      <String, Object?>{'roomId': roomId, 'userId': userId},
      PluginRoomDto.fromJson,
      roomId,
    );
    detail = await _recoverMetadata(liveroom, detail, timeout: statusCallTimeout);
    // 播放头必须挂在房间上：插件的每条线路都可能要求独立的 UA / Referer，
    // 而纯播放层只从 LiveRoom.httpHeaders 取。这里走缓存（TTL 见
    // playbackCacheTtl）：进房时缓存本来就是空的，仍然会真实解析一次；
    // 但刷新/重进同一个房间不必再让插件把所有线路重新探测一遍。
    // 解析播放失败（未开播、需要登录/年龄验证、接口临时异常）不应该把整个
    // 房间详情也拖垮，否则未开播的插件房间连详情页都打不开。
    List<PluginPlaybackDto> playback = const <PluginPlaybackDto>[];
    try {
      playback = await _playbackFor(roomId, userId: userId);
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint('Angel $id 房间详情解析播放失败（$roomId）：$error');
      }
    }
    return _merge(liveroom, detail, _headersOf(playback));
  }

  @override
  Future<LiveRoom> getRoomDetailForRefresh(LiveRoom liveroom) async {
    final String roomId = liveroom.roomId ?? '';
    final String userId = _userIdFor(liveroom);
    if (verifyStateFromRoomList && roomId.isNotEmpty) {
      final String? subPlatform = _aggregateSubPlatformOf(roomId);
      if (subPlatform != null) {
        return _refreshFromLiveRoomList(liveroom, subPlatform);
      }
    }
    if (roomId.isNotEmpty) {
      final Stopwatch watch = Stopwatch()..start();
      try {
        // 关注页只关心直播状态。插件合约里 `getLiveState` 就是为这种高频
        // 状态检查准备的：它通常一次请求就能返回，而 `getRoomDetail` 还要
        // 解析主播资料、弹幕信息等，任一环节失败都会让整次刷新失败，房间
        // 随即被标成 unknown（关注页显示「未开播」），并进入失败冷却。
        final String stateRoomId = _stateQueryRoomId(liveroom, roomId);
        final Object? rawState = await _call<Object?>(
          'getLiveState',
          <String, Object?>{'roomId': stateRoomId, 'userId': userId},
          (Object? json) => json,
          timeout: statusCallTimeout,
        );
        // 合约要求返回 {liveState}，但社区插件有直接返回状态字符串/数字的。
        // 两种都接受，避免把已经拿到的状态再丢掉去走更慢的详情接口。
        final Map<String, Object?> state = rawState is Map
            ? _asMap(rawState)
            : <String, Object?>{'liveState': rawState};
        final String? liveState = _stateOf(state['liveState'] ?? state['state']);
        if (liveState != null && liveState.trim().isNotEmpty) {
          // 插件在状态回包里顺手带上主播资料时用它们把旧的占位信息换掉；
          // 只回 liveState 的老插件则由 _merge 保留原元数据。
          final Map<String, Object?> payload = <String, Object?>{
            'roomId': roomId,
            'liveState': liveState,
            for (final String key in const <String>[
              'userId',
              'userName',
              'roomTitle',
              'roomCover',
              'userHeadImg',
              'liveWatchedCount',
            ])
              if (state[key] != null) key: state[key],
          };
          PluginRoomDto dto = PluginRoomDto.fromJson(payload);

          // 多数插件的 getLiveState 只回状态。关注记录里如果是空封面/空标题，
          // 就用这次刷新剩下的预算补一次完整详情把主播资料找回来；状态已经
          // 拿到了，详情失败只影响封面，绝不再让房间掉进 unknown。
          // 「标题和昵称都等于平台名」是插件查不到资料时的占位回包，不能
          // 当成已经拿到新资料而跳过详情补全。
          final bool hasMetadata =
              !_isSyntheticMetadata(dto) &&
              dto.roomTitle.trim().isNotEmpty &&
              dto.userName.trim().isNotEmpty &&
              dto.roomCover.trim().isNotEmpty;
          if (!hasMetadata && _needsMetadataRefresh(liveroom)) {
            final Duration remaining = statusCallTimeout - watch.elapsed;
            if (remaining > Duration.zero) {
              try {
                final PluginRoomDto enriched = await _call<PluginRoomDto>(
                  'getRoomDetail',
                  <String, Object?>{'roomId': roomId, 'userId': userId},
                  PluginRoomDto.fromJson,
                  timeout: remaining,
                );
                dto = PluginRoomDto.fromJson(<String, Object?>{
                  'roomId': dto.roomId,
                  'userId': enriched.userId.isNotEmpty ? enriched.userId : dto.userId,
                  'userName': enriched.userName,
                  'roomTitle': enriched.roomTitle,
                  'roomCover': enriched.roomCover,
                  'userHeadImg': enriched.userHeadImg,
                  'liveWatchedCount': enriched.liveWatchedCount ?? dto.liveWatchedCount,
                  // 状态以轻量接口为准：插件的详情可能滞后一场直播。
                  'liveState': dto.liveState,
                });
              } on Object catch (error) {
                if (kDebugMode) {
                  debugPrint('Angel $id 补全关注资料失败（$roomId）：$error');
                }
              }
            }
          }
          final Duration recoveryBudget = statusCallTimeout - watch.elapsed;
          if (recoveryBudget > Duration.zero) {
            dto = await _recoverMetadata(liveroom, dto, timeout: recoveryBudget);
          }
          return _merge(liveroom, dto, null);
        }
      } on Object catch (error) {
        if (kDebugMode) {
          debugPrint('Angel $id 轻量状态查询失败（$roomId）：$error');
        }
        // 状态查询已经耗尽预算时，再发一次更慢的详情请求只会被上层超时掐掉。
        // 上限取「状态超时」与「固定预算」里更小的那个，测试把状态超时调短时
        // 也能立刻看出不会再走完整详情。
        final Duration budget = statusCallTimeout < _statusFallbackBudget ? statusCallTimeout : _statusFallbackBudget;
        if (watch.elapsed >= budget) rethrow;
      }
    }
    // 老插件没实现 getLiveState，或状态接口临时抽风时回退到完整详情。
    PluginRoomDto detail = await _call<PluginRoomDto>('getRoomDetail', <String, Object?>{
      'roomId': roomId,
      'userId': userId,
    }, PluginRoomDto.fromJson);
    final bool syntheticDetail = _isSyntheticMetadata(detail);
    detail = await _recoverMetadata(liveroom, detail, timeout: statusCallTimeout);
    final LiveRoom merged = _merge(liveroom, detail, null);
    // 详情只是占位资料（主播名/标题就是房间号）却自称「在播」时，这个状态
    // 不可信：来秀直播 laixiu 1.2.0 没有导出 getLiveState，getRoomDetail 固定
    // 回 liveState:"1"。占位详情的「在播」不是平台返回的真实状态，按状态
    // 待确认处理，别把关注页全刷成正在直播。
    if (syntheticDetail && merged.effectiveLiveStatus == LiveStatus.live) {
      return merged.copyWith(status: false, liveStatus: LiveStatus.unknown);
    }
    return merged;
  }

  /// 查询开播状态时传给 `getLiveState` 的房间号。
  ///
  /// Stripchat 插件（fengxue12579 的 `stripchat` 1.1.1）的 `getLiveState`/
  /// `getRoomDetail` 遇到纯数字房间号会直接回写死的 `liveState:"1"`，只有传
  /// 主播用户名才会去查真实状态；而列表/搜索收藏下来的房间号恰好是数字 ID。
  /// 关注记录里的主播名是插件拼过国旗的 `🇺🇸用户名`，去掉国旗还能还原出
  /// 用户名，用它查询就能拿到真实开播状态。
  String _stateQueryRoomId(LiveRoom liveroom, String roomId) {
    if (_pluginKey != 'stripchat' || !RegExp(r'^\d+$').hasMatch(roomId.trim())) {
      return roomId;
    }
    final String? username = _usernameFromNick(liveroom.nick);
    return username ?? roomId;
  }

  String? _usernameFromNick(String? nick) {
    String text = (nick ?? '').trim();
    if (text.isEmpty) {
      return null;
    }
    // 国旗是两个区域指示符（U+1F1E6..U+1F1FF），插件把它拼在用户名前面。
    final List<int> runes = text.runes.toList(growable: false);
    int start = 0;
    while (start < runes.length && runes[start] >= 0x1F1E6 && runes[start] <= 0x1F1FF) {
      start++;
    }
    text = String.fromCharCodes(runes.skip(start)).trim();
    return RegExp(r'^[A-Za-z0-9_.-]{2,64}$').hasMatch(text) ? text : null;
  }

  /// 聚合插件的房间号形如 `laixiu@123`、`vvxq@LP1@@https://...`，第一个 `@`
  /// 前就是子平台标识。不像聚合房间号时返回 null，交回普通的 `getLiveState` 流程。
  String? _aggregateSubPlatformOf(String roomId) {
    final String trimmed = roomId.trim();
    final int at = trimmed.indexOf('@');
    if (at <= 0) {
      return null;
    }
    final String key = trimmed.substring(0, at).trim().toLowerCase();
    return key.isEmpty ? null : key;
  }

  /// 用插件自己的直播列表判断关注房间的开播状态。
  ///
  /// 聚合插件的 `getLiveState` 只是占位实现（固定回在播），`getRoomDetail`
  /// 也只回占位资料；而 `getRooms` 返回的就是该子平台当前的直播列表，
  /// 房间还在列表里就是在播，不在就是未开播。列表里顺手带回的标题、主播名、
  /// 封面正是刷新想要的元数据，所以这里不需要再调 `getLiveState`/`getRoomDetail`。
  Future<LiveRoom> _refreshFromLiveRoomList(LiveRoom liveroom, String subPlatform) async {
    final _RoomListSnapshot? snapshot = await _liveRoomListFor(subPlatform);
    if (snapshot == null) {
      // 列表拿不到（接口失败/超时）时不能沿用插件固定返回的「在播」：
      // 让这次刷新失败，关注页按「状态待确认」处理，进入失败冷却。
      throw _LiveListUnavailableException('无法获取 $id/$subPlatform 的直播列表');
    }
    final PluginRoomDto? listed = snapshot.rooms[_roomListRoomKey(liveroom.roomId ?? '')];
    if (listed == null) {
      // 直播列表里已经没有这个房间：未开播。保留本地已存的资料与封面。
      return liveroom.copyWith(status: false, liveStatus: LiveStatus.offline);
    }
    // 聚合列表里的房间通常没写 liveState（列表本身就是在播房间）；个别
    // 子平台（Stripchat、体育直播）会带 0/2 状态，那就按状态字段翻译。
    final String? state = listed.liveState;
    final PluginRoomDto effective = state == null || state.trim().isEmpty
        ? PluginRoomDto(
            userName: listed.userName,
            roomTitle: listed.roomTitle,
            roomCover: listed.roomCover,
            userHeadImg: listed.userHeadImg,
            userId: listed.userId,
            roomId: listed.roomId,
            liveState: '1',
            liveWatchedCount: listed.liveWatchedCount,
          )
        : listed;
    return _merge(liveroom, effective, null);
  }

  /// 房间身份在聚合列表里的比对键。VV 星球的 roomId 带着播放地址
  /// （`vvxq@LP1@@https://...`），地址变了还是同一个房间，所以 `@@` 之后不参与
  /// 比对；大小写不同的编号视为同一间。
  String _roomListRoomKey(String roomId) {
    final String trimmed = roomId.trim().toLowerCase();
    final int at = trimmed.indexOf('@@');
    return at >= 0 ? trimmed.substring(0, at) : trimmed;
  }

  Future<_RoomListSnapshot?> _liveRoomListFor(String subPlatform) {
    final _RoomListSnapshot? cached = _roomListCache[subPlatform];
    if (cached != null && cached.isFresh(_roomListTtl)) {
      return Future<_RoomListSnapshot?>.value(cached);
    }
    final Future<_RoomListSnapshot?>? pending = _roomListInflight[subPlatform];
    if (pending != null) {
      return pending;
    }
    late final Future<_RoomListSnapshot?> tracked;
    tracked = _fetchLiveRoomList(subPlatform)
        .then((_RoomListSnapshot? snapshot) {
          if (snapshot != null) {
            _roomListCache[subPlatform] = snapshot;
          }
          return snapshot;
        })
        .timeout(statusCallTimeout, onTimeout: () => null)
        .whenComplete(() {
          if (identical(_roomListInflight[subPlatform], tracked)) {
            _roomListInflight.remove(subPlatform);
          }
        });
    _roomListInflight[subPlatform] = tracked;
    return tracked;
  }

  Future<_RoomListSnapshot?> _fetchLiveRoomList(String subPlatform) async {
    try {
      final List<PluginCategoryDto> groups = await _call<List<PluginCategoryDto>>(
        'getCategories',
        const <String, Object?>{},
        (Object? json) => _asList(json).map(PluginCategoryDto.fromJson).toList(),
      );
      final List<({String id, String parentId})> queries = _liveListQueriesFor(groups, subPlatform);
      if (queries.isEmpty) {
        return null;
      }
      final List<List<PluginRoomDto>> pages = await Future.wait(
        queries.map(
          (({String id, String parentId}) query) => _call<List<PluginRoomDto>>('getRooms', <String, Object?>{
            'id': query.id,
            'parentId': query.parentId,
            'page': 1,
          }, (Object? json) => _asList(json).map(PluginRoomDto.fromJson).toList()),
        ),
      );
      final Map<String, PluginRoomDto> rooms = <String, PluginRoomDto>{};
      for (final List<PluginRoomDto> page in pages) {
        for (final PluginRoomDto dto in page) {
          final String key = _roomListRoomKey(dto.roomId);
          if (key.isNotEmpty) {
            rooms.putIfAbsent(key, () => dto);
          }
        }
      }
      return _RoomListSnapshot(rooms: rooms, createdAt: DateTime.now());
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint('Angel $id 直播列表核验失败（$subPlatform）：$error');
      }
      return null;
    }
  }

  /// 子平台 → 要查的直播列表分区。普通平台是「平台」分组及其「全部/正在直播」
  /// 子项；Stripchat 是 4 个性别分组（每个分组本身就是一份完整列表）。
  List<({String id, String parentId})> _liveListQueriesFor(List<PluginCategoryDto> groups, String subPlatform) {
    final String key = subPlatform.trim().toLowerCase();
    final List<({String id, String parentId})> queries = <({String id, String parentId})>[];
    void add(String id, String parentId) {
      final String trimmed = id.trim();
      if (trimmed.isEmpty) {
        return;
      }
      if (queries.any((({String id, String parentId}) q) => q.id == trimmed && q.parentId == parentId)) {
        return;
      }
      queries.add((id: trimmed, parentId: parentId));
    }

    for (final PluginCategoryDto group in groups) {
      final String groupId = group.id.trim().toLowerCase();
      if (groupId != key && !groupId.startsWith('${key}_')) {
        continue;
      }
      final PluginCategoryDto? allEntry = _liveListAllEntry(group);
      if (allEntry != null) {
        add(allEntry.id, group.id);
      } else {
        // 没有「全部 / 正在直播」子项：扁平分组按插件自己的首个分区（对聚合
        // 插件就是全部直播）返回；Stripchat 性别分组则返回整组。
        add(group.id, group.parentId);
      }
    }
    return queries;
  }

  PluginCategoryDto? _liveListAllEntry(PluginCategoryDto group) {
    final String groupId = group.id.trim().toLowerCase();
    for (final PluginCategoryDto child in group.children) {
      final String title = child.title.trim().toLowerCase();
      final String childId = child.id.trim().toLowerCase();
      if (title.startsWith('全部') ||
          title.startsWith('所有') ||
          title.contains('正在直播') ||
          title.contains('直播中') ||
          title == 'all' ||
          title == 'live' ||
          title == 'online' ||
          (groupId.isNotEmpty && (childId == '${groupId}_all' || childId == '${groupId}_live'))) {
        return child;
      }
    }
    return null;
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({required LiveRoom liveroom}) async {
    final List<PluginPlaybackDto> playback = await _playbackFor(liveroom.roomId ?? '', userId: _userIdFor(liveroom));
    final List<LivePlayQuality> qualities = <LivePlayQuality>[];
    for (final PluginPlaybackDto group in playback) {
      for (final PluginPlaybackLineDto line in group.qualitys) {
        if (!line.hasPlayableUrl) {
          continue;
        }
        // 插件可能把真地址包在自己的 HLS 代理里（`https://<worker>/hls?url=…`）。
        // 代理下线时那条地址压根打不开，播放器只会报「播放已中断 / 解码失败」，
        // 所以这里先按已知的代理状态决定用包装还是直连。
        final String playUrl = PluginProxyUrl.playable(line.url);
        final String label = _qualityLabel(group, line, playback.length);
        qualities.add(
          LivePlayQuality(
            quality: label,
            id: '${group.cdn}|${line.qn}|${playUrl.hashCode}',
            sort: line.qn,
            data: <String, Object?>{
              'cdn': group.cdn,
              'qn': line.qn,
              'url': playUrl,
              'headers': line.headers,
              'userAgent': line.userAgent,
              'liveCodeType': line.liveCodeType,
            },
            declaredAspectRatio: line.width != null && line.height != null && line.height! > 0
                ? line.width! / line.height!
                : null,
          ),
        );
      }
    }
    return qualities;
  }

  @override
  Future<List<String>> getPlayUrls({required LiveRoom liveroom, required LivePlayQuality quality}) async {
    final Object? data = quality.data;
    if (data is! Map) {
      return const <String>[];
    }
    final Object? url = data['url'];
    if (url is! String || url.isEmpty) {
      return const <String>[];
    }
    return <String>[url];
  }

  /// 断流恢复 / 小窗回前台重开前重新取流。
  ///
  /// 插件下发的地址普遍带时效签名，[_playbackFor] 的 20 秒缓存只服务于打开
  /// 直播间时那几次连着的清晰度/线路请求；恢复重开必须绕过缓存重新调
  /// `getPlayback`，否则拿旧签名地址重开就是「解码失败」。
  ///
  /// 插件的 `LivePlayQuality.id` 里含播放地址哈希，地址一刷新 id 就变，所以
  /// 不能按 id 找线路：按 `cdn` + `qn` 匹配，再优先选路径相同的那条线路。
  @override
  Future<LivePlayUrlResolution> resolvePlayUrlsForRecoveryRaw({
    required LiveRoom liveroom,
    required LivePlayQuality quality,
  }) async {
    final String roomId = liveroom.roomId?.trim() ?? '';
    if (roomId.isEmpty) {
      return LivePlayUrlResolution(urls: const <String>[], appliedQualityData: quality.selectionId);
    }
    final List<PluginPlaybackDto> playback = await _playbackFor(
      roomId,
      userId: _userIdFor(liveroom),
      forceRefresh: true,
    );
    final ({PluginPlaybackLineDto line, String cdn})? picked = _pickRecoveryLine(playback, quality);
    if (picked == null) {
      return LivePlayUrlResolution(urls: const <String>[], appliedQualityData: quality.selectionId);
    }
    final String url = PluginProxyUrl.playable(picked.line.url);
    if (url.isEmpty) {
      return LivePlayUrlResolution(urls: const <String>[], appliedQualityData: quality.selectionId);
    }
    return LivePlayUrlResolution(urls: <String>[url], appliedQualityData: quality.selectionId);
  }

  /// 在重新取回的播放信息里找回当前在看的那条线路。
  ///
  /// 优先 `cdn` + `qn` + 路径都一致；其次只按 `cdn` + `qn`；再次同 `qn` 的
  /// 任意线路；都没有时退回第一条可播线路（和内置平台的恢复解析器一致）。
  ({PluginPlaybackLineDto line, String cdn})? _pickRecoveryLine(
    List<PluginPlaybackDto> playback,
    LivePlayQuality quality,
  ) {
    final Object? data = quality.data;
    final String wantedCdn = data is Map ? '${data['cdn'] ?? ''}'.trim() : '';
    final int? wantedQn = data is Map
        ? (data['qn'] is int ? data['qn'] as int : int.tryParse('${data['qn'] ?? ''}'))
        : null;
    final String wantedPath = data is Map ? _urlPath('${data['url'] ?? ''}') : '';
    ({PluginPlaybackLineDto line, String cdn})? sameQn;
    ({PluginPlaybackLineDto line, String cdn})? sameCdnQn;
    ({PluginPlaybackLineDto line, String cdn})? first;
    for (final PluginPlaybackDto group in playback) {
      for (final PluginPlaybackLineDto line in group.qualitys) {
        if (!line.hasPlayableUrl) {
          continue;
        }
        final ({PluginPlaybackLineDto line, String cdn}) candidate = (line: line, cdn: group.cdn);
        first ??= candidate;
        if (wantedQn == null || line.qn != wantedQn) {
          continue;
        }
        sameQn ??= candidate;
        if (wantedCdn.isNotEmpty && group.cdn != wantedCdn) {
          continue;
        }
        sameCdnQn ??= candidate;
        if (wantedPath.isNotEmpty && _urlPath(PluginProxyUrl.playable(line.url)) == wantedPath) {
          return candidate;
        }
      }
    }
    return sameCdnQn ?? sameQn ?? first;
  }

  String _urlPath(String url) {
    final String trimmed = url.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    return Uri.tryParse(trimmed)?.path ?? '';
  }

  /// 弹幕由插件驱动：宿主建连、插件解析帧，见 [PluginDanmaku]。
  /// `danmakuData` 里存的是房间号，`userId` 从最近一次列表/详情里取。
  @override
  LiveDanmaku getDanmaku() =>
      PluginDanmaku(invoker: invoker, userIdProvider: (String roomId) => _userIds[roomId] ?? '');

  /// 平台只用自建播放器（例如声网 RTC）时，接口不会给可直接播放的媒体地址。
  /// 插件可以额外导出一个网页直播间地址，宿主据此退回应用内浏览器。
  /// 插件没实现这个导出、或返回的东西不是 http(s) 地址，一律当作没有兜底入口。
  Future<String?> externalPlaybackUrl(LiveRoom liveroom) async {
    final String roomId = liveroom.roomId?.trim() ?? '';
    if (roomId.isEmpty) {
      return null;
    }
    try {
      final Map<String, Object?> payload = await _call<Map<String, Object?>>('getExternalPlayUrl', <String, Object?>{
        'roomId': roomId,
        'userId': _userIdFor(liveroom),
      }, _asMap);
      final String url = '${payload['url'] ?? ''}'.trim();
      return url.startsWith('https://') || url.startsWith('http://') ? url : null;
    } on Object {
      return null;
    }
  }

  Future<List<PluginPlaybackDto>> _playbackFor(String roomId, {String? userId, bool forceRefresh = false}) async {
    if (roomId.isEmpty) {
      return const <PluginPlaybackDto>[];
    }
    final _PlaybackCacheEntry? cached = _playbackCache[roomId];
    if (!forceRefresh && cached != null && cached.isFresh(playbackCacheTtl)) {
      return cached.playback;
    }
    final List<PluginPlaybackDto> playback = await _callRoomScoped<List<PluginPlaybackDto>>(
      'getPlayback',
      <String, Object?>{'roomId': roomId, 'userId': userId ?? _userIds[roomId] ?? ''},
      (Object? json) => _asList(json).map(PluginPlaybackDto.fromJson).toList(),
      roomId,
    );
    _playbackCache[roomId] = _PlaybackCacheEntry(playback: playback, createdAt: DateTime.now());
    return playback;
  }

  /// 插件的详情/播放/状态接口普遍同时接收 `roomId` 与 `userId`（SOOP 把
  /// userId 当 bjId，小红书/虎牙/熊猫用它反查主播）。房间号单独存在 roomId 里，
  /// 但 userId 在关注记录或会话里；这里统一补齐，避免只传 roomId 时这些平台
  /// 解析失败。
  String _userIdFor(LiveRoom room) {
    final String explicit = (room.userId ?? '').trim();
    if (explicit.isNotEmpty) {
      return explicit;
    }
    final String roomId = (room.roomId ?? '').trim();
    if (roomId.isEmpty) {
      return '';
    }
    return (_userIds[roomId] ?? '').trim();
  }

  Future<T> _call<T>(
    String function,
    Map<String, Object?> payload,
    T Function(Object? json) parse, {
    Duration? timeout,
  }) async {
    // 插件里的网络请求走宿主 HTTP，遇到平台限流/接口不响应时一次调用能拖到分钟级；
    // 播放页会一直在 loading 里出不来，所以这里限死单次调用的等待时间。
    final String raw = await invoker(function, payload).timeout(timeout ?? _callTimeout);
    return parse(raw.isEmpty ? null : jsonDecode(raw));
  }

  /// 插件报「房间不存在」时的错误码/文案。
  ///
  /// 部分插件（小雅 xiaoya 2.1.x）把主播列表缓存在 JS 内存里，
  /// `getRoomDetail`/`getPlayback` 只在这份缓存里按房间号反查。进程重启、插件
  /// 会话重建，或插件自己的 5 分钟缓存过期后，缓存是空的，任何房间都会报
  /// `NOT_FOUND` —— 表现就是「直播间详情打不开、点了也不播」。
  bool _isRoomNotFoundError(Object error) {
    final String text = error is AngelPluginException ? '${error.code} ${error.message}' : error.toString();
    final String lower = text.toLowerCase();
    return lower.contains('not_found') || lower.contains('not found') || lower.contains('room not exist');
  }

  bool _roomWarmInFlight = false;

  /// 上次列出房间时记下的「房间 → 分区」，供详情兜底按分区预热。
  String _roomCategoryOf(String roomId) => (_cachedMetadataFor(roomId)['cate'] ?? '').trim();

  /// 把房间所在分区的主播列表拉一遍，让「只在内存里反查」的插件能重新找到它。
  ///
  /// 只在这条链路上多花时间：正常插件一次就成功，根本走不到这里。
  Future<void> _warmPluginRoomCache(String roomId) async {
    if (roomId.isEmpty || _roomWarmInFlight) return;
    _roomWarmInFlight = true;
    try {
      final String known = _roomCategoryOf(roomId);
      final List<String> candidates = <String>[];
      if (known.isNotEmpty) {
        candidates.add(known);
      } else {
        try {
          final List<LiveArea> areas = await _loadCategoryAreas();
          candidates.addAll(
            areas
                .map((LiveArea area) => (area.areaId ?? '').trim())
                .where((String areaId) => areaId.isNotEmpty)
                .take(_warmCategoryLimit),
          );
        } on Object {
          return;
        }
      }
      Future<void> warmOne(String areaId) async {
        try {
          await _call<List<PluginRoomDto>>(
            'getRooms',
            <String, Object?>{'id': areaId, 'parentId': '', 'page': 1},
            (Object? json) => _asList(json).map(PluginRoomDto.fromJson).toList(),
            timeout: _warmCallTimeout,
          );
        } on Object {
          // 单个分区预热失败不影响其它分区。
        }
      }

      for (int start = 0; start < candidates.length; start += _warmConcurrency) {
        final List<String> batch = candidates.skip(start).take(_warmConcurrency).toList();
        await Future.wait(batch.map(warmOne));
      }
    } finally {
      _roomWarmInFlight = false;
    }
  }

  /// 调房间相关接口，遇到「房间不存在」时预热一次插件缓存再重试。
  Future<T> _callRoomScoped<T>(
    String function,
    Map<String, Object?> payload,
    T Function(Object? json) parse,
    String roomId, {
    Duration? timeout,
  }) async {
    try {
      return await _call<T>(function, payload, parse, timeout: timeout);
    } on Object catch (error) {
      if (!_isRoomNotFoundError(error)) rethrow;
      await _warmPluginRoomCache(roomId);
      return _call<T>(function, payload, parse, timeout: timeout);
    }
  }

  static const int _warmCategoryLimit = 16;
  static const int _warmConcurrency = 4;
  static const Duration _warmCallTimeout = Duration(seconds: 10);

  LiveRoom _toRoom(PluginRoomDto dto) {
    _rememberUserId(dto);
    final String roomId = dto.roomId.trim();
    final bool synthetic = _isSyntheticMetadata(dto);
    final Map<String, String> cached = _cachedMetadataFor(roomId);
    String title = dto.roomTitle.trim();
    String nick = dto.userName.trim();
    String cover = dto.roomCover.trim();
    String avatar = dto.userHeadImg.trim();
    if (!synthetic) {
      if (!_isUsableTitle(title, roomId) && _isUsableTitle(cached['title'] ?? '', roomId)) {
        title = cached['title']!.trim();
      }
      if (!_isUsableNick(nick, roomId) && _isUsableNick(cached['nick'] ?? '', roomId)) {
        nick = cached['nick']!.trim();
      }
    }
    if (!_isUsableNick(nick, roomId) && _isUsableTitle(title, roomId)) {
      // 不少插件只把主播名放在标题里，userName 留空；列表卡片不至于只剩一行空主播名。
      nick = title;
    }
    if (!_isUsableTitle(title, roomId) && _isUsableNick(nick, roomId)) {
      title = nick;
    }
    if (cover.isEmpty && avatar.isNotEmpty) {
      cover = avatar;
    }
    if (avatar.isEmpty && cover.isNotEmpty) {
      avatar = cover;
    }
    _rememberMetadata(roomId: roomId, title: title, nick: nick, cover: cover, avatar: avatar);
    final LiveStatus listStatus = _liveStatusOf(dto.liveState, assumeLiveWhenBlank: true);
    return LiveRoom(
      roomId: dto.roomId,
      userId: dto.userId,
      title: title,
      nick: nick,
      cover: cover,
      avatar: avatar,
      watching: dto.liveWatchedCount ?? '0',
      platform: id,
      danmakuData: dto.roomId,
      // 分类/搜索列表里的房间本来就是在播房间，插件常常留空状态；内置适配器
      // 也是这么处理的（列表先按在播渲染，真正的状态交给详情刷新）。
      liveStatus: listStatus,
      status: listStatus == LiveStatus.live,
      isRecord: listStatus == LiveStatus.replay,
    );
  }

  /// 标题/昵称占位值（平台名、房间编号、播放地址片段）都不算可用资料。
  bool _isUsableTitle(String? value, String roomId) {
    final String text = (value ?? '').trim();
    if (text.isEmpty) {
      return false;
    }
    final String platformName = name.trim();
    if (platformName.isNotEmpty && text == platformName) {
      return false;
    }
    return !_looksLikeRoomIdentifier(text, roomId);
  }

  bool _isUsableNick(String? value, String roomId) => _isUsableTitle(value, roomId);

  Map<String, Map<String, String>> _metadataCache() {
    if (_roomMetadataCacheLoaded) {
      return _roomMetadataCache;
    }
    _roomMetadataCacheLoaded = true;
    try {
      final String? raw = HivePrefUtil.getString(_roomMetadataPrefKey);
      if (raw != null && raw.isNotEmpty) {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((Object? key, Object? value) {
            if (key == null || value is! Map) return;
            final Map<String, String> fields = <String, String>{};
            value.forEach((Object? field, Object? fieldValue) {
              if (field is String && fieldValue is String && fieldValue.trim().isNotEmpty) {
                fields[field] = fieldValue;
              }
            });
            if (fields.isNotEmpty) {
              _roomMetadataCache[key.toString()] = fields;
            }
          });
        }
      }
    } on Object {
      // 本地缓存损坏时按空缓存处理，不影响插件功能。
    }
    return _roomMetadataCache;
  }

  Map<String, String> _cachedMetadataFor(String roomId) {
    final String key = roomId.trim();
    if (key.isEmpty) {
      return const <String, String>{};
    }
    return _metadataCache()[key] ?? const <String, String>{};
  }

  /// 记下房间所属分区（只为了让 `_warmPluginRoomCache` 能定向预热）。
  void _rememberRoomCategory(String roomId, String areaId) {
    final String key = roomId.trim();
    final String cate = areaId.trim();
    if (key.isEmpty || cate.isEmpty) {
      return;
    }
    final Map<String, Map<String, String>> cache = _metadataCache();
    final Map<String, String> current = cache[key] ?? const <String, String>{};
    if (current['cate'] == cate) {
      return;
    }
    cache[key] = <String, String>{...current, 'cate': cate};
    _scheduleMetadataPersist();
  }

  void _rememberMetadata({required String roomId, String? title, String? nick, String? cover, String? avatar}) {
    final String key = roomId.trim();
    if (key.isEmpty) {
      return;
    }
    final String cleanTitle = (title ?? '').trim();
    final String cleanNick = (nick ?? '').trim();
    final String cleanCover = (cover ?? '').trim();
    final String cleanAvatar = (avatar ?? '').trim();
    final bool titleUsable = _isUsableTitle(cleanTitle, key);
    final bool nickUsable = _isUsableNick(cleanNick, key);
    final bool identityUsable = titleUsable || nickUsable;
    if (!identityUsable) {
      return;
    }
    final Map<String, Map<String, String>> cache = _metadataCache();
    final Map<String, String> next = Map<String, String>.from(cache[key] ?? const <String, String>{});
    bool changed = false;
    void put(String field, String value, bool usable) {
      if (!usable || value.isEmpty || next[field] == value) {
        return;
      }
      next[field] = value;
      changed = true;
    }

    put('title', cleanTitle, titleUsable);
    put('nick', cleanNick, nickUsable);
    put('cover', cleanCover, identityUsable && cleanCover.isNotEmpty);
    put('avatar', cleanAvatar, identityUsable && cleanAvatar.isNotEmpty);
    if (!changed) {
      return;
    }
    cache[key] = next;
    _scheduleMetadataPersist();
  }

  void _scheduleMetadataPersist() {
    if (_roomMetadataPersistScheduled) {
      return;
    }
    _roomMetadataPersistScheduled = true;
    scheduleMicrotask(() {
      _roomMetadataPersistScheduled = false;
      unawaited(_persistMetadataCache());
    });
  }

  Future<void> _persistMetadataCache() async {
    try {
      await HivePrefUtil.setString(_roomMetadataPrefKey, jsonEncode(_roomMetadataCache));
    } on Object {
      // 缓存写入失败只影响下次启动的兜底，不打断当前页面。
    }
  }

  /// 有些插件的 `getRoomDetail` 是占位实现：把 `roomId` 里的内部编号或
  /// 播放地址直接塞进 `userName`，标题写成平台名，封面留空。把这类字段
  /// 当成主播名保存下来，关注列表和播放页就会一直显示一串编号/地址。
  bool _looksLikeRoomIdentifier(String value, String roomId) {
    final String candidate = value.trim().toLowerCase();
    final String id = roomId.trim().toLowerCase();
    if (candidate.isEmpty || id.isEmpty) {
      return false;
    }
    if (candidate == id) {
      return true;
    }
    if (candidate.contains('://') || candidate.contains('@@')) {
      return true;
    }
    final int at = id.indexOf('@');
    if (at >= 0 && at + 1 < id.length) {
      final String composite = id.substring(at + 1);
      if (candidate == composite) {
        return true;
      }
      final String streamPart = composite.split('@@').first;
      if (streamPart.isNotEmpty && candidate == streamPart) {
        return true;
      }
    }
    return false;
  }

  /// 关注记录里没有封面/标题/主播名、主播名其实是房间编号/地址，或标题和昵称
  /// 都等于平台名（插件找不到资料时留下的占位值）时，值得再拉一次完整详情
  /// 把元数据补回来。
  bool _needsMetadataRefresh(LiveRoom room) {
    final String title = (room.title ?? '').trim();
    final String nick = (room.nick ?? '').trim();
    final String cover = (room.cover ?? '').trim();
    final String platformName = name.trim();
    return cover.isEmpty ||
        title.isEmpty ||
        nick.isEmpty ||
        (platformName.isNotEmpty && title == platformName) ||
        _looksLikeRoomIdentifier(nick, room.roomId ?? '');
  }

  /// 插件查不到主播资料时常回一份「标题和昵称都等于平台名」的占位房间，
  /// 封面也是插件自带的默认图；另一些插件则把房间号或播放地址当昵称返回。
  /// 这些都不是平台给的真实主播资料。
  bool _isSyntheticMetadata(PluginRoomDto dto) {
    final String platformName = name.trim();
    final String title = dto.roomTitle.trim();
    final String nick = dto.userName.trim();
    if (platformName.isNotEmpty && title == platformName && nick == platformName) {
      return true;
    }
    return _looksLikeRoomIdentifier(nick, dto.roomId);
  }

  /// 插件回包里是否带有能当作主播名展示的昵称。
  bool _hasRecognizableMetadata(PluginRoomDto dto) {
    return !_isSyntheticMetadata(dto) && dto.userName.trim().isNotEmpty;
  }

  /// 存量关注记录里的主播名/标题是否已经退化成占位数据。
  bool _hasUnrecognizableMetadata(LiveRoom room) {
    final String title = (room.title ?? '').trim();
    final String nick = (room.nick ?? '').trim();
    final String platformName = name.trim();
    if (title.isEmpty || nick.isEmpty) {
      return true;
    }
    if (platformName.isNotEmpty && title == platformName) {
      return true;
    }
    return _looksLikeRoomIdentifier(nick, room.roomId ?? '');
  }

  List<String> _recoverySearchCandidates(LiveRoom room) {
    final String roomId = (room.roomId ?? '').trim();
    if (roomId.isEmpty) {
      return const <String>[];
    }
    final List<String> candidates = <String>[];
    void add(String value) {
      final String trimmed = value.trim();
      if (trimmed.length < 2 || trimmed.contains('://') || trimmed.contains('@@')) {
        return;
      }
      if (!RegExp(r'[A-Za-z0-9_]').hasMatch(trimmed)) {
        return;
      }
      if (!candidates.contains(trimmed)) {
        candidates.add(trimmed);
      }
    }

    final String storedNick = (room.nick ?? '').trim();
    if (storedNick.isNotEmpty && !_looksLikeRoomIdentifier(storedNick, roomId)) {
      add(storedNick);
    }
    String core = roomId;
    final int doubleAt = core.indexOf('@@');
    if (doubleAt >= 0) {
      core = core.substring(0, doubleAt);
    }
    final bool composite = core.contains('@');
    final List<String> parts = core
        .split(RegExp(r'[@|#:]'))
        .where((String part) => part.isNotEmpty)
        .toList(growable: false);
    for (final String part in parts.reversed) {
      // 纯数字的裸房间号（例如单个平台的流编号）没有可搜索的主播名；
      // 聚合插件的复合房间号（vvxq@LP...）才把各段当关键词。
      if (!composite && RegExp(r'^\d+$').hasMatch(part)) {
        continue;
      }
      add(part);
    }
    if (composite || !RegExp(r'^\d+$').hasMatch(core)) {
      add(core);
    }
    return candidates;
  }

  bool _samePluginRoomIdentity(String left, String right) {
    String normalize(String value) {
      final String trimmed = value.trim();
      final int at = trimmed.indexOf('@@');
      return at >= 0 ? trimmed.substring(0, at) : trimmed;
    }

    final String a = normalize(left);
    final String b = normalize(right);
    return a.isNotEmpty && a == b;
  }

  PluginRoomDto _combineRecoveredMetadata(PluginRoomDto current, PluginRoomDto recovered) {
    String pick(String incoming, String fallback) => incoming.trim().isNotEmpty ? incoming : fallback;
    final String? liveState = (current.liveState ?? '').trim().isNotEmpty ? current.liveState : recovered.liveState;
    return PluginRoomDto(
      roomId: pick(current.roomId, recovered.roomId),
      userId: pick(recovered.userId, current.userId),
      userName: pick(recovered.userName, current.userName),
      roomTitle: pick(recovered.roomTitle, current.roomTitle),
      roomCover: pick(recovered.roomCover, current.roomCover),
      userHeadImg: pick(recovered.userHeadImg, current.userHeadImg),
      liveState: liveState,
      liveWatchedCount: current.liveWatchedCount ?? recovered.liveWatchedCount,
    );
  }

  /// 插件的详情接口没有给出可识别的主播名，而本地存量记录又是编号/地址时，
  /// 用插件自己的搜索接口按房间号找回真实资料。只接受房间身份匹配的结果，
  /// 避免把同关键词的其它直播间资料贴到当前房间上。
  Future<PluginRoomDto> _recoverMetadata(LiveRoom liveroom, PluginRoomDto current, {Duration? timeout}) async {
    if (!_hasUnrecognizableMetadata(liveroom) || _hasRecognizableMetadata(current)) {
      return current;
    }
    final String roomId = (liveroom.roomId ?? '').trim();
    // 标题可用、只是缺主播名时，_merge 会用标题补上，不需要再走慢搜索；
    // 但昵称已经退化成编号/地址时仍要尝试找回真实主播名。
    final bool missingNick = (liveroom.nick ?? '').trim().isEmpty;
    final bool missingTitle = (liveroom.title ?? '').trim().isEmpty;
    if ((missingNick && _isUsableTitle(liveroom.title, roomId)) ||
        (missingTitle && _isUsableNick(liveroom.nick, roomId))) {
      return current;
    }
    if (roomId.isNotEmpty) {
      // 本地已经缓存过真实资料时，_merge 会直接用来回填，不需要再走慢搜索。
      final Map<String, String> cachedMeta = _cachedMetadataFor(roomId);
      if (_isUsableTitle(cachedMeta['title'] ?? '', roomId) || _isUsableNick(cachedMeta['nick'] ?? '', roomId)) {
        return current;
      }
      final DateTime now = DateTime.now();
      final ({PluginRoomDto dto, DateTime at})? cached = _recoveredMetadataCache[roomId];
      if (cached != null && now.difference(cached.at) < _metadataRecoveryTtl) {
        return _combineRecoveredMetadata(current, cached.dto);
      }
      final DateTime? missedAt = _recoveryMissCache[roomId];
      if (missedAt != null && now.difference(missedAt) < _metadataRecoveryMissTtl) {
        return current;
      }
    }
    final List<String> candidates = _recoverySearchCandidates(liveroom);
    if (candidates.isEmpty) {
      return current;
    }
    for (final String keyword in candidates) {
      final List<PluginRoomDto> results;
      try {
        results = await _call<List<PluginRoomDto>>(
          'search',
          <String, Object?>{'keyword': keyword, 'page': 1},
          (Object? json) => _asList(json).map(PluginRoomDto.fromJson).toList(),
          timeout: timeout,
        );
      } on Object catch (error) {
        if (kDebugMode) {
          debugPrint('Angel $id 搜索补全资料失败（$keyword）：$error');
        }
        // 单次搜索已经把预算耗尽，再换关键词也只是重复等待。
        if (error is TimeoutException) {
          break;
        }
        continue;
      }
      for (final PluginRoomDto candidate in results) {
        if (!_samePluginRoomIdentity(candidate.roomId, liveroom.roomId ?? '')) {
          continue;
        }
        if (!_hasRecognizableMetadata(candidate)) {
          continue;
        }
        if (roomId.isNotEmpty) {
          _recoveredMetadataCache[roomId] = (dto: candidate, at: DateTime.now());
          _recoveryMissCache.remove(roomId);
        }
        return _combineRecoveredMetadata(current, candidate);
      }
    }
    if (roomId.isNotEmpty) {
      _recoveryMissCache[roomId] = DateTime.now();
    }
    return current;
  }

  LiveRoom _merge(LiveRoom room, PluginRoomDto dto, Map<String, String>? headers) {
    _rememberUserId(dto);
    // 占位元数据不能覆盖已存的真实标题/昵称/封面（关注页会整片变成同一个
    // 默认封面）。离线时插件的详情接口尤其容易只回平台默认值/空值，甚至
    // 直接失败，所以还要用本地最近一次见到的真实资料兜底。
    final bool syntheticMetadata = _isSyntheticMetadata(dto);
    final String roomId = (dto.roomId.trim().isNotEmpty ? dto.roomId : room.roomId ?? '').trim();
    _rememberMetadata(
      roomId: room.roomId ?? roomId,
      title: room.title,
      nick: room.nick,
      cover: room.cover,
      avatar: room.avatar,
    );
    final Map<String, String> cached = _cachedMetadataFor(room.roomId ?? roomId);
    final bool storedPlaceholder = _hasUnrecognizableMetadata(room);

    String resolveText(String incoming, String previous, String? cachedValue, bool Function(String) usable) {
      final String inc = incoming.trim();
      if (!syntheticMetadata && usable(inc)) {
        return inc;
      }
      final String prev = previous.trim();
      if (usable(prev)) {
        return prev;
      }
      final String cachedText = (cachedValue ?? '').trim();
      if (usable(cachedText)) {
        return cachedText;
      }
      if (!syntheticMetadata && inc.isNotEmpty) {
        return inc;
      }
      if (prev.isNotEmpty) {
        return prev;
      }
      return cachedText;
    }

    String title = resolveText(
      dto.roomTitle,
      room.title ?? '',
      cached['title'],
      (String v) => _isUsableTitle(v, roomId),
    );
    String nick = resolveText(dto.userName, room.nick ?? '', cached['nick'], (String v) => _isUsableNick(v, roomId));
    if (!_isUsableNick(nick, roomId) && _isUsableTitle(title, roomId)) {
      nick = title;
    }
    if (!_isUsableTitle(title, roomId) && _isUsableNick(nick, roomId)) {
      title = nick;
    }

    String resolveImage(String incoming, String previous, String? cachedValue) {
      final String inc = incoming.trim();
      if (!syntheticMetadata && inc.isNotEmpty) {
        return inc;
      }
      final String cacheImage = (cachedValue ?? '').trim();
      final String prev = previous.trim();
      if (storedPlaceholder && cacheImage.isNotEmpty) {
        return cacheImage;
      }
      if (prev.isNotEmpty) {
        return prev;
      }
      if (cacheImage.isNotEmpty) {
        return cacheImage;
      }
      return inc;
    }

    String cover = resolveImage(dto.roomCover, room.cover ?? '', cached['cover']);
    String avatar = resolveImage(dto.userHeadImg, room.avatar ?? '', cached['avatar']);
    if (cover.isEmpty && avatar.isNotEmpty) {
      cover = avatar;
    }
    if (avatar.isEmpty && cover.isNotEmpty) {
      avatar = cover;
    }
    _rememberMetadata(roomId: room.roomId ?? roomId, title: title, nick: nick, cover: cover, avatar: avatar);

    final LiveStatus mergedStatus = _liveStatusOf(dto.liveState);
    return room.copyWith(
      roomId: dto.roomId.isEmpty ? room.roomId : dto.roomId,
      userId: dto.userId.isEmpty ? room.userId : dto.userId,
      title: title,
      nick: nick,
      cover: cover,
      avatar: avatar,
      watching: dto.liveWatchedCount ?? room.watching,
      platform: id,
      liveStatus: mergedStatus,
      // 录播绝不算开播：插件明确报 replay 时落成录播；明确在播时清掉旧录播
      // 标记；状态未知则保留上一次的录播标记，交给后续刷新确认。
      isRecord: mergedStatus == LiveStatus.replay ? true : (mergedStatus == LiveStatus.live ? false : room.isRecord),
      httpHeaders: headers ?? room.httpHeaders,
      danmakuData: dto.roomId.isEmpty ? room.danmakuData : dto.roomId,
    );
  }

  void _rememberUserId(PluginRoomDto dto) {
    if (dto.roomId.isEmpty || dto.userId.isEmpty) {
      return;
    }
    _userIds[dto.roomId] = dto.userId;
  }

  /// 插件把播放头放在每条线路上，但播放层只认房间级头。取第一条有头的线路；
  /// 线路之间 UA 不一致的情况目前只有少数平台（例如 B 站要求 libmpv UA），
  /// 后续需要按线路切换时再扩展 [LivePlayUrlResolution]。
  Map<String, String>? _headersOf(List<PluginPlaybackDto> playback) {
    for (final PluginPlaybackDto group in playback) {
      for (final PluginPlaybackLineDto line in group.qualitys) {
        final Map<String, String> headers = <String, String>{
          if (line.userAgent != null && line.userAgent!.isNotEmpty) 'User-Agent': line.userAgent!,
          ...?line.headers,
        };
        if (headers.isNotEmpty) {
          return headers;
        }
      }
    }
    return null;
  }

  String _qualityLabel(PluginPlaybackDto group, PluginPlaybackLineDto line, int groupCount) {
    final String base = line.title.isNotEmpty ? line.title : (line.qn > 0 ? '清晰度 ${line.qn}' : '默认');
    if (groupCount <= 1 || group.cdn.isEmpty) {
      return base;
    }
    return '$base · ${group.cdn}';
  }

  /// 插件自身 id（去掉站点 id 的 `angel_` 前缀）。
  String get _pluginKey {
    final String normalized = id.trim().toLowerCase();
    const String prefix = 'angel_';
    return normalized.startsWith(prefix) ? normalized.substring(prefix.length) : normalized;
  }

  /// 数字状态码 `3` 表示「未知/待确认」而不是「未开播」的插件。
  ///
  /// 这些插件事先核对过源码：查询失败 / 尚未开播的预约 / 平台返回状态缺失时
  /// 回 `3`，把它当未开播会把网络问题显示成主播没播。
  static const Set<String> _kUnknownStateThreePlugins = <String>{
    'binance',
    'okx',
    'youtube-tw',
    'twitch-live',
    'twitch-live-test',
    'stripchat',
  };

  /// 数字状态码 `2` 表示「门票房/购票房」的插件：既不是公开直播也不是回放，
  /// 只能算状态待确认（插件合约里也只有 `1` 是可播状态）。
  static const Set<String> _kGatedStateTwoPlugins = <String>{'stripchat'};

  /// 直播状态是平台私有的字符串，宿主只能按已确认的约定翻译：
  /// - `0` / `close` / `closed` / `off` / `offline` → 关播；
  /// - `3` → 默认关播（小心心等插件：1=直播中，3=未开播/已下播）；Binance/OKX/
  ///   YouTube-TW/Twitch-Live/Stripchat 的 `3` 是未知/预约，翻成 unknown；
  /// - `2` → 斗鱼是轮播、huajiao/Binance/OKX 是回放、Stripchat 是门票房
  ///   （unknown），其它站点按开播处理；
  /// - `video` → 斗鱼插件对 videoLoop 轮播房的取值，按回放处理；
  /// - `1` / `live` / `on` / `online` / `true` → 开播；
  /// - `unknow` / `unknown` 以及没见过的取值 → unknown，绝不猜成在播；
  /// - 空值：列表里当开播（插件只返回在播房间），详情/刷新时保持 unknown，
  ///   避免把「查不到」误判成「关播」。
  LiveStatus _liveStatusOf(String? state, {bool assumeLiveWhenBlank = false}) {
    final String value = (state ?? '').trim().toLowerCase();
    if (value.isEmpty) {
      return assumeLiveWhenBlank ? LiveStatus.live : LiveStatus.unknown;
    }
    final String plugin = _pluginKey;
    switch (value) {
      case '1':
      case 'live':
      case 'on':
      case 'online':
      case 'true':
        return LiveStatus.live;
      case '0':
      case 'close':
      case 'closed':
      case 'off':
      case 'offline':
      case 'false':
        return LiveStatus.offline;
      case '3':
        return _kUnknownStateThreePlugins.contains(plugin) ? LiveStatus.unknown : LiveStatus.offline;
      case '2':
        if (plugin.contains('douyu')) return LiveStatus.carousel;
        if (_kGatedStateTwoPlugins.contains(plugin)) return LiveStatus.unknown;
        // 插件合约只有 `1` 明确表示在播；`2` 在 huajiao/Binance/OKX 等
        // 插件里表示回放，其余插件没有「2=直播」的约定。按录播处理，
        // 绝不能把录播房间当成开播。
        return LiveStatus.replay;
      case 'video':
        // 斗鱼插件的 videoLoop 轮播房：内置斗鱼适配器同样按回放处理。
        return plugin.contains('douyu') ? LiveStatus.replay : LiveStatus.unknown;
      case 'replay':
        return LiveStatus.replay;
      case 'unknow': // B 站插件列表里的拼写
      case 'unknown':
      case 'none':
      default:
        return LiveStatus.unknown;
    }
  }
}

class _PlaybackCacheEntry {
  _PlaybackCacheEntry({required this.playback, required this.createdAt});

  final List<PluginPlaybackDto> playback;
  final DateTime createdAt;

  bool isFresh(Duration ttl) => DateTime.now().difference(createdAt) < ttl;
}

/// 聚合插件某个子平台当前的直播列表快照：比对键 → 列表里的房间。
class _RoomListSnapshot {
  _RoomListSnapshot({required this.rooms, required this.createdAt});

  final Map<String, PluginRoomDto> rooms;
  final DateTime createdAt;

  bool isFresh(Duration ttl) => DateTime.now().difference(createdAt) < ttl;
}

/// 聚合插件的直播列表拉不到时抛出：这次刷新按失败处理（房间保持「状态待确认」），
/// 不能退回插件固定返回的「在播」。实现 [Exception] 而不是 [Error]，避免被
/// 关注页刷新当成程序错误打完整堆栈。
class _LiveListUnavailableException implements Exception {
  _LiveListUnavailableException(this.message);

  final String message;

  @override
  String toString() => 'AngelLiveListUnavailable: $message';
}

/// 插件的 `getLiveState` 按合约回 `{ "liveState": "..." }`，老插件会把状态
/// 写成数字或布尔。统一成字符串后再交给 [_liveStatusOf] 翻译。
String? _stateOf(Object? value) {
  if (value is String) return value;
  if (value is num || value is bool) return value.toString();
  return null;
}

/// 热门页最多试探几个分区来找「有画面的列表」。
///
/// 每次试探是一次插件 `getRooms`，老插件里就是一次 HTTP；三次已经能覆盖
/// 「前面是电视频道列表、后面才是主播列表」这种常见排布，再往上就只是拖慢首屏。
const int maxRecommendAreaProbes = 3;

/// 这组封面能不能直接当「热门」展示。
///
/// 三种情况分开看：
/// - 没有房间：不值得展示，换个分区。
/// - 整页共用同一张非空封面（插件没给台标时的默认封面就是这种）：看着像「预览图
///   全挂了」，换个分区；小雅直播的「TW直播」就是六个频道共用一张默认图。
/// - 封面一个都没有：平台本身就不提供封面，换分区也是白探，直接用。
bool recommendRoomsWorthShowing(Iterable<String?> covers) {
  final Set<String> distinct = <String>{};
  int total = 0;
  for (final String? cover in covers) {
    total++;
    final String value = normalizeNetworkImageUrl(cover);
    if (value.isNotEmpty) distinct.add(value);
  }
  if (total == 0) return false;
  if (distinct.isEmpty) return true;
  return distinct.length > 1 || total == 1;
}

Map<String, Object?> _asMap(Object? json) {
  if (json is Map<String, Object?>) {
    return json;
  }
  if (json is Map) {
    return json.map<String, Object?>((Object? key, Object? value) => MapEntry<String, Object?>(key.toString(), value));
  }
  return const <String, Object?>{};
}

List<Object?> _asList(Object? json) => json is List ? json : const <Object?>[];

/// 分区列表失效通知。
///
/// 插件站点没有现成的「数据变了」信号：用户在分区房间页发现某个分区是空的，
/// 这个结论只有 [AngelPluginLiveSite] 知道，而分区页可能是后台存活的状态。
/// 用一个极轻量的监听器把「哪个平台的分区变了」传过去，分区页据此重新拉取，
/// 比等下一轮进页刷新更符合直觉。
abstract final class AngelAreaInvalidation {
  static final Set<void Function(String siteId)> _listeners = <void Function(String siteId)>{};

  static void addListener(void Function(String siteId) listener) => _listeners.add(listener);

  static void removeListener(void Function(String siteId) listener) => _listeners.remove(listener);

  static void notify(String siteId) {
    for (final void Function(String siteId) listener in _listeners.toList(growable: false)) {
      listener(siteId);
    }
  }
}
