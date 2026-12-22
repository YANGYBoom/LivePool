import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';

/// 分屏音频的可控程度。
///
/// 小心心的多人画面是服务端混流，前端拿到的音频也只有一路混音，所以
/// `isolated` 在实践中几乎不会出现；保留这个枚举是为了让脚本能把「真的分轨了」
/// 和「分不开」两种情况都如实上报，而不是替页面猜。
enum SplitAudioMode {
  /// 没进全屏，不做任何音量干预。
  idle,

  /// 每路各有独立音轨，可以按格子单独静音。
  isolated,

  /// 所有主播混成一路，只能整体静音——切单人视角时无法只留一个人的声音。
  merged,

  /// 音轨还没抛出来，等下一次上报。
  pending,
}

/// 页面一次上报的分屏快照。抽成顶层类型是为了让解析规则能被单元测试盯住 ——
/// 这段逻辑最容易出的错是「页码越界后仍渲染出一个选中态」和「非法 JSON 把整页
/// 打空」，两者都只在真实 PK 房里才暴露，必须靠测试兜。
@visibleForTesting
class SplitSnapshot {
  const SplitSnapshot({
    required this.names,
    required this.focused,
    required this.audio,
    this.aspectRatio = 0,
    this.layout = '',
    this.cells = const <SplitRegion>[],
  });

  /// 各格子里的主播名，顺序即格子顺序（左→右 / 上→下）。
  final List<String> names;

  /// 当前全屏的格子索引，-1 表示未全屏。**已按格子数量收敛**，不会越界。
  final int focused;

  final SplitAudioMode audio;

  /// 网页画面自己的宽高比（宽 ÷ 高）。0 表示页面还没报或报了个不可用的值。
  ///
  /// 存在的理由：小心心的主播分竖屏（9:16）和横屏两种。播放页原来给网页播放
  /// 一律套 16:9 的框，竖屏主播的网页被塞进一个扁框里，注入的
  /// `object-fit: cover` 只能把画面放大到铺满——结果是一张裁掉上下、只剩
  /// 中间一段的巨大人脸。有了这个值，视频区就能按画面自己的比例给高度。
  final double aspectRatio;

  /// 网页当前识别出的分屏布局：grid（规则网格，如 2x2 四分屏）、onePlusN
  /// （左边 1 格 + 右边 N 格）、other、overlay（主画面上的小窗叠层，格子不对应
  /// 混流里的真实分区，不能按格裁剪）或空串（还没上报/旧页面）。
  final String layout;

  /// 各格子在整幅画面里的归一化矩形，顺序与 [names] 一一对应。空表示页面
  /// 还没量出来或上报不可用，界面退回按名字平铺，不拿猜出来的位置画缩略图。
  final List<SplitRegion> cells;

  /// 页面确实处在可切换的多人分屏（两格以上）时才值得给用户一个切换入口。
  /// 小窗叠层（overlay）不是可裁剪的分区，给了入口也只会点了没反应。
  bool get hasSplit => names.length > 1 && layout != 'overlay';

  static const SplitSnapshot empty = SplitSnapshot(names: <String>[], focused: -1, audio: SplitAudioMode.idle);
}

/// 解析页面报来的格子矩形。
///
/// 每格是 `{x, y, w, h}` 归一化坐标（相对整幅混流画面）。任何一条不合法或
/// 数量与主播名对不上，就整份不用——拿半份坐标画出来的缩略图会把用户指向
/// 错误的位置，比退回按名字平铺更糟。
@visibleForTesting
List<SplitRegion> parseSplitCells(Object? rawCells, int nameCount) {
  if (rawCells is! List || rawCells.length != nameCount || nameCount < 2) {
    return const <SplitRegion>[];
  }
  final List<SplitRegion> cells = <SplitRegion>[];
  for (final Object? item in rawCells) {
    if (item is! Map) return const <SplitRegion>[];
    final Object? rawX = item['x'];
    final Object? rawY = item['y'];
    final Object? rawW = item['w'];
    final Object? rawH = item['h'];
    if (rawX is! num || rawY is! num || rawW is! num || rawH is! num) {
      return const <SplitRegion>[];
    }
    final double x = rawX.toDouble();
    final double y = rawY.toDouble();
    final double w = rawW.toDouble();
    final double h = rawH.toDouble();
    if (!x.isFinite || !y.isFinite || !w.isFinite || !h.isFinite) {
      return const <SplitRegion>[];
    }
    if (w <= 0.02 || h <= 0.02) return const <SplitRegion>[];
    if (x < -0.05 || y < -0.05 || x + w > 1.05 || y + h > 1.05) {
      return const <SplitRegion>[];
    }
    final double left = x < 0 ? 0 : x;
    final double top = y < 0 ? 0 : y;
    final double right = x + w > 1 ? 1 : x + w;
    final double bottom = y + h > 1 ? 1 : y + h;
    final SplitRegion region = SplitRegion(left: left, top: top, width: right - left, height: bottom - top);
    if (!region.isValid) return const <SplitRegion>[];
    cells.add(region);
  }
  return cells;
}

/// 解析页面 `plSplitState` 的 payload。
///
/// 返回 null 表示这条消息不可用（坏 JSON / 不是对象），调用方应当**保持现状**
/// 而不是清空界面：PK 房里什么抖动都可能发生，一次坏消息就把用户的播放视角
/// 打回未全屏，是很糟的体验。
@visibleForTesting
SplitSnapshot? parseSplitSnapshot(String raw) {
  Map<String, dynamic> parsed;
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    parsed = decoded.cast<String, dynamic>();
  } on Object {
    return null;
  }
  final Object? rawNames = parsed['names'];
  final List<String> names = <String>[
    if (rawNames is List)
      for (final Object? name in rawNames) '${name ?? ''}'.trim(),
  ];
  /* focused 同样不做强转：网页那边是 JS 拼的 JSON，`focused` 可能是
     "1"、null 或干脆缺席。强转失败等于整条消息作废，代价太大。 */
  final Object? rawFocused = parsed['focused'];
  final int focused = rawFocused is num && rawFocused.isFinite ? rawFocused.toInt() : -1;
  /* 不用 `as num?` 直转：那是强转，页面送来 "0.5625" 这种字符串会当场抛
     TypeError 把整个 payload 打回 null —— 一条脏字段就让这个房间永远收不到
     分屏状态，连带分屏入口消失。这里只认真正的数字，其余一律当「不知道」。 */
  final Object? rawAspectValue = parsed['aspect'];
  final double rawAspect = rawAspectValue is num && rawAspectValue.isFinite ? rawAspectValue.toDouble() : 0;
  return SplitSnapshot(
    names: names,
    // 人数会变（PK 从 2 人变 3 人、或反过来），越界的索引必须收敛成「未全屏」，
    // 否则界面会显示一个高亮却没有任何一格被选中的按钮组。
    // 注意不能用 clamp：clamp(-1, n-1) 会把 5 压成 n-1，反而「选中最右边一格」，
    // 这不是收敛而是猜。
    focused: focused >= 0 && focused < names.length ? focused : -1,
    audio: switch ('${parsed['audio'] ?? ''}') {
      'isolated' => SplitAudioMode.isolated,
      'merged' => SplitAudioMode.merged,
      'pending' => SplitAudioMode.pending,
      _ => SplitAudioMode.idle,
    },
    // 荒谬的值（0、负数、NaN、极端长宽）一律当「不知道」，交给调用方用默认值——
    // 拿一个 1000:1 的比例去算布局，只会把整页撑成一列像素。
    aspectRatio: rawAspect.isFinite && rawAspect >= 0.2 && rawAspect <= 5 ? rawAspect : 0,
    layout: '${parsed['layout'] ?? ''}',
    cells: parseSplitCells(parsed['cells'], names.length),
  );
}

/// 网页里「切到某一格」/「退出单人视角」的执行入口。
///
/// 页面自己维护 `window.__plSplit`，这里只把意图翻译成对它的调用。抽成接口是
/// 为了让控制行（播放器控制条）和网页视图（内嵌页面）共用同一条状态与同一条
/// 执行路径 —— 分屏入口之前只活在内嵌网页底部的一条浮条里，被网页自身控件和
/// 系统底栏盖住就等于不存在。
abstract interface class SplitFocusDelegate {
  /// 点同一格退出全屏，点另一格直接换人。
  void toggleSplitFocus(int index);
}

/// 网页分屏的共享状态源。
///
/// 一个播放页对应一个实例。网页视图负责**写**（页面通过 `plSplitState`
/// 上报格子数量、当前全屏的是哪一格、声音能否单独控制），控制行负责**读**并
/// 下发切换意图。状态提升到播放页级别的意义：内嵌网页底部那条浮条不再是唯一
/// 入口，控制行能拿到同一份状态画出一个不会被遮挡的「PK 分屏」按钮。
class WebSplitController extends ChangeNotifier implements SplitFocusDelegate {
  SplitSnapshot _snapshot = SplitSnapshot.empty;

  SplitSnapshot get snapshot => _snapshot;

  /// 页面确认有两格以上时才为真 —— 单主播房间硬给按钮会造出一个点了什么都
  /// 不会发生的控件。
  bool get hasSplit => _snapshot.hasSplit;

  int get focused => _snapshot.focused;

  bool get isFocused => _snapshot.focused >= 0;

  SplitAudioMode get audio => _snapshot.audio;

  List<String> get names => _snapshot.names;

  /// 网页画面自己的宽高比（宽 ÷ 高）。0 表示页面还没报，调用方用默认值。
  double get aspectRatio => _snapshot.aspectRatio;

  /// 各格子的归一化位置，供「只看一个主播」面板按画面排布画缩略图。
  List<SplitRegion> get cells => _snapshot.cells;

  /// 网页视图在页面加载后注册自己，作为下发切换意图的出口。
  SplitFocusDelegate? delegate;

  /// 解析页面送来的分屏状态。
  ///
  /// 页面会因为 PK 开始/结束反复推送，这里只在真正变化时通知，避免每帧刷新。
  void applyRawState(String raw) {
    final SplitSnapshot? snapshot = parseSplitSnapshot(raw);
    if (snapshot == null) return;
    if (snapshot.names.length == _snapshot.names.length &&
        snapshot.focused == _snapshot.focused &&
        snapshot.audio == _snapshot.audio &&
        // 比例也要参与比较：PK 从横屏主播切到竖屏主播时人数一样，只有比例变了，
        // 漏掉它视频区就不会重新按新比例算高度。
        snapshot.aspectRatio == _snapshot.aspectRatio &&
        snapshot.layout == _snapshot.layout &&
        listEquals(snapshot.names, _snapshot.names) &&
        listEquals(snapshot.cells, _snapshot.cells)) {
      return;
    }
    _snapshot = snapshot;
    notifyListeners();
  }

  /// 清空到「没有分屏」。离开房间或网页重建时调用，避免上一间 PK 房留下的
  /// 按钮挂在新房间上。
  void reset() {
    if (_snapshot.names.isEmpty &&
        _snapshot.focused < 0 &&
        _snapshot.audio == SplitAudioMode.idle &&
        _snapshot.aspectRatio == 0 &&
        _snapshot.layout.isEmpty &&
        _snapshot.cells.isEmpty) {
      return;
    }
    _snapshot = SplitSnapshot.empty;
    notifyListeners();
  }

  @override
  void toggleSplitFocus(int index) => delegate?.toggleSplitFocus(index);
}
