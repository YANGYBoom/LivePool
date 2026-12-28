import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:media_core/screenshot/screenshot_options.dart';
import 'package:media_core/screenshot/screenshot_format.dart';
import 'package:media_core/screenshot/player_screenshot.dart' show PlayerScreenshot, ScreenshotSource;

import 'package:livepool/core/player/core/portrait_stream_support.dart'
    show ActiveVideoContentObservation, NormalizedVideoInsets;
import 'package:livepool/core/player/presentation/active_video_content_analyzer.dart';
import 'package:livepool/core/player/presentation/split_layout_detector.dart';

/// 一次「数一数画面里有几个主播」的结果。
enum SplitProbeStatus {
  /// 还没开始，或正在等首帧。
  idle,

  /// 拿到了帧，但解码不出像素（引擎只给了表面、或格式不认识）。
  undecodable,

  /// 帧拿到了、像素也解出来了，但识别不出分屏 —— 单人画面。
  single,

  /// 确认多人画面。
  split,

  /// 取帧或解码抛错。调用方应当回退到手动选分区。
  failed,
}

/// 探测结果。`layout` 只在 [SplitProbeStatus.split] 下非空。
class SplitProbeResult {
  const SplitProbeResult._(this.status, {this.layout, this.width = 0, this.height = 0, this.source, this.detail});

  const SplitProbeResult.idle() : this._(SplitProbeStatus.idle);

  const SplitProbeResult.single({int width = 0, int height = 0})
    : this._(SplitProbeStatus.single, width: width, height: height);

  const SplitProbeResult.undecodable(String detail) : this._(SplitProbeStatus.undecodable, detail: detail);

  const SplitProbeResult.failed(String detail) : this._(SplitProbeStatus.failed, detail: detail);

  const SplitProbeResult.split(
    SplitLayout layout, {
    required int width,
    required int height,
    ScreenshotSource source = ScreenshotSource.engine,
  }) : this._(SplitProbeStatus.split, layout: layout, width: width, height: height, source: source);

  final SplitProbeStatus status;
  final SplitLayout? layout;

  /// 被分析的那一帧的尺寸，调试用。
  final int width;
  final int height;

  /// 这一帧是从哪条路由来的。表面帧带黑边、坐标需要搬一次，这个信息留在
  /// 结果里便于排查「裁出来的位置偏了」这类问题。
  final ScreenshotSource? source;

  /// 失败原因，只用于日志。
  final String? detail;

  bool get isSplit => status == SplitProbeStatus.split && (layout?.isSplit ?? false);

  /// 是否还在等结果。等待期间界面既不该显示按钮，也不该报错。
  bool get isPending => status == SplitProbeStatus.idle;

  @override
  String toString() =>
      'SplitProbeResult(${status.name}, ${layout ?? 'no layout'}, ${width}x$height'
      '${detail == null ? '' : ', $detail'})';
}

/// 取一帧、解成 RGBA、认出分屏。
///
/// ## 为什么不放在 LiveRoom 字段上
///
/// 虎牙、斗鱼的详情响应里连一个 PK 字段都没有，解码器拿到的也只是服务端
/// 拼好的一路混合流 —— 一个主播和三路 PK 在解码层完全一样。所以判断只能
/// 落在画面上，而画面只有播放起来之后才有。
///
/// ## 为什么只探一次
///
/// 这是一个「进房时」的判断，不是持续监控。取帧要等解码器交出完整帧，解码
/// 成 RGBA 又是几十毫秒，放在播放路径上反复跑会掉帧。PK 结束或开始时画面
/// 本身会重排（重新初始化），那时候本来就会重建播放器，自然再探一次。
///
/// 唯一的例外是 [SplitLayoutDetector] 的已知盲区：无边框无缝拼接会被认成
/// 单人房。这种情况由用户在面板里手动选分区兜底，不需要再探。
/// 把编码后的图片字节解成 [DecodedFrame] 的函数形状。
///
/// 生产实现只有 [decodeRgba]；测试里会换成不动引擎 codec 的替身。
typedef FrameDecoder = Future<DecodedFrame?> Function(Uint8List bytes, {required int maxWidth});

class SplitLayoutProbe {
  const SplitLayoutProbe({
    required this.capture,
    this.detector = const SplitLayoutDetector(),
    this.decode = decodeRgba,
    this.maxAnalysisWidth = 480,
  });

  /// 取帧。调用方负责选路由（优先引擎帧，拿原始解码分辨率）。
  final Future<PlayerScreenshot?> Function() capture;

  final SplitLayoutDetector detector;

  /// 把图片字节解成 RGBA。
  ///
  /// 默认就是 [decodeRgba]，生产代码不需要传。留成可注入的，是因为「重试」
  /// 这条路要测的是**时机**（什么时候该再问一次、什么时候该停），而不是
  /// 能不能解码 —— 后者取决于 `flutter_tester` 里的引擎 codec，把它拉进来
  /// 只会让时序用例变得又慢又脆。测试里注入一个按标记返回固定帧的假解码器，
  /// 用例就能专注在自己那一件事上。
  final FrameDecoder decode;

  /// 分析前把长边缩到这个宽度以内。
  ///
  /// 判据全是「整行整列是否安静」这类统计量，缩到 480 宽之后 8px 的分隔带
  /// 还剩 2px，仍然能被 `minSeamPixels` 抓住，但计算量降到 1/16。
  final int maxAnalysisWidth;

  /// 跑一次探测。不抛异常 —— 每个失败都变成对应状态，调用方只管看结果。
  Future<SplitProbeResult> run() async {
    PlayerScreenshot? shot;
    try {
      // 先把待取的 Future 收进一个显式声明的变量。
      //
      // 别把 `capture().timeout(...)` 写成一行：`capture` 的返回类型是
      // `Future<PlayerScreenshot?>`，但**总是抛异常**的闭包会被推断成
      // `Future<Never>`。`Future<Never>.timeout` 返回的仍是 `Future<Never>`，
      // 赋给 `PlayerScreenshot?` 时就地抛 `_TypeError` —— 真正的业务异常被
      // 这层类型转换盖掉，日志里只剩一个看不出原因的 `_TypeError`。
      // 显式声明成 `Future<PlayerScreenshot?>` 是一次合法的向上转型，
      // 泛型参数落定，后面的 timeout 也就正常了。
      final Future<PlayerScreenshot?> pending = capture();
      shot = await pending.timeout(const Duration(seconds: 4), onTimeout: () => null);
    } on Object catch (error) {
      return SplitProbeResult.failed('capture: ${error.runtimeType}');
    }
    if (shot == null || shot.isEmpty) {
      return const SplitProbeResult.undecodable('no bytes');
    }

    final DecodedFrame? frame;
    try {
      frame = await decode(shot.bytes, maxWidth: maxAnalysisWidth);
    } on Object catch (error) {
      return SplitProbeResult.failed('decode: ${error.runtimeType}');
    }
    if (frame == null) return const SplitProbeResult.undecodable('codec returned no pixels');

    final layout = detector.detect(frame.rgba, width: frame.width, height: frame.height);
    if (layout == null || !layout.isSplit) {
      return SplitProbeResult.single(width: frame.width, height: frame.height);
    }

    // 表面帧（surface 路由）里带着播放器适配后留下的黑边，格子坐标是相对
    // 「这块截图」而不是相对「解码画面」。裁剪层要的是后者，所以把坐标从
    // 截图空间搬到画面空间。引擎帧本身就是解码画面，黑边为 0，这一步是
    // 恒等变换 —— 统一走同一条路，不按 source 分叉，免得两种路由算出两套结果。
    final NormalizedVideoInsets insets = shot.source.isSurface
        ? _contentInsets(frame.rgba, width: frame.width, height: frame.height)
        : NormalizedVideoInsets.none;
    return SplitProbeResult.split(
      rebaseSplitLayout(layout, left: insets.left, top: insets.top, right: insets.right, bottom: insets.bottom),
      width: frame.width,
      height: frame.height,
      source: shot.source,
    );
  }

  /// 用现成的黑边分析器找「画面本体」在截图里的位置。
  ///
  /// 拿不到可靠结论就返回 [NormalizedVideoInsets.none]：坐标原样保留。宁可
  /// 在裁表面帧时偏几条边，也不能因为一次误判把整块画面搬到视口外。
  NormalizedVideoInsets _contentInsets(Uint8List rgba, {required int width, required int height}) {
    final ActiveVideoContentObservation? observation = const ActiveVideoContentAnalyzer().analyzeRgba(
      rgba,
      width: width,
      height: height,
    );
    if (observation == null || !observation.isReliable || !observation.insets.isValid) {
      return NormalizedVideoInsets.none;
    }
    return observation.insets;
  }
}

/// 把归一化坐标从「截图空间」搬进「画面本体空间」。
///
/// 截图里画面本体只占 `[left, 1-right] × [top, 1-bottom]`，格子的坐标要按这个
/// 矩形重新归一化，否则裁剪层会按整块截图去放大，把画面往一边推。
///
/// 已经是画面本体（insets 全 0）时返回原对象，不做浮点运算 —— 恒等变换里
/// 叠一次 `(x - 0) / 1` 会引入 1e-17 级的抖动，让 `SplitRegion ==` 在应该相等
/// 的时候判不等。
///
/// 公开只为让坐标换算能被单测盯住：这里的错误不会抛异常，只表现为「裁出来
/// 偏了一点」，而偏差在真机上很难和别的原因区分开。
SplitLayout rebaseSplitLayout(
  SplitLayout layout, {
  double left = 0,
  double top = 0,
  double right = 0,
  double bottom = 0,
}) {
  final double widthFraction = (1 - left - right).clamp(0.0, 1.0);
  final double heightFraction = (1 - top - bottom).clamp(0.0, 1.0);
  if (left <= 0.001 && top <= 0.001 && right <= 0.001 && bottom <= 0.001) return layout;
  if (widthFraction <= 0 || heightFraction <= 0) return layout;
  // 先换算两条**边**，再由边推宽度。
  //
  // 不能各自独立换算 left 和 width：截图空间里最右那格的 right 正好是 1.0
  // （贴着截图边），而截图右边有 12.5% 是黑边，1.0 这个坐标本身就已经在画面
  // 本体之外。独立 clamp 之后 width 仍是旧的 0.4906，left 被压到 0.5125，
  // right 就变成 1.0031 —— 超出画面，SplitRegion.isValid 直接拒绝，裁剪静默
  // 失效。由边推宽度则天然自洽。
  final List<SplitCell> rebased = <SplitCell>[
    for (final SplitCell cell in layout.cells) _rebasedCell(cell, left, top, widthFraction, heightFraction),
  ];
  return SplitLayout(
    columns: layout.columns,
    rows: layout.rows,
    cells: List<SplitCell>.unmodifiable(rebased),
    confidence: layout.confidence,
  );
}

SplitCell _rebasedCell(SplitCell cell, double insetLeft, double insetTop, double widthFraction, double heightFraction) {
  final double left = ((cell.left - insetLeft) / widthFraction).clamp(0.0, 1.0);
  final double top = ((cell.top - insetTop) / heightFraction).clamp(0.0, 1.0);
  final double right = ((cell.right - insetLeft) / widthFraction).clamp(0.0, 1.0);
  final double bottom = ((cell.bottom - insetTop) / heightFraction).clamp(0.0, 1.0);
  return SplitCell(
    index: cell.index,
    row: cell.row,
    column: cell.column,
    left: left,
    top: top,
    // 边算完再相减，宽度自动落在剩余空间里，不可能越界。
    width: (right - left).clamp(0.0, 1.0),
    height: (bottom - top).clamp(0.0, 1.0),
  );
}

/// 解码后的原始像素。
class DecodedFrame {
  const DecodedFrame({required this.rgba, required this.width, required this.height});

  final Uint8List rgba;
  final int width;
  final int height;
}

/// 反复探测，直到拿到一帧为止。
///
/// ## 为什么需要它
///
/// 探测挂在 `onPlaying == true` 上，而那一刻画面刚下第一帧：渲染树的
/// `RepaintBoundary` 可能还没完成第一次布局，`ScreenshotSurface.isAttached`
/// 为 false，`capture()` 两条路由都拿不到东西，立刻返回 null。设备实测日志：

/// ```
/// [room] onPlaying=true probeStatus=idle
/// [room] splitProbe start
/// [room] capture: shot=null
/// [room] splitProbe SplitProbeResult(undecodable, no layout, 0x0, no bytes)
/// ```
///
/// 三行落在同一毫秒 —— 不是「这台设备截不了图」，是「问得太早」。鸿蒙的
/// avplayer 适配器没有实现引擎截图（`captureFrame` 不存在），只有 surface
/// 一条路，而那条路依赖 widget 已经挂载并在屏幕上画过一次。
///
/// ## 什么时候停
///
/// 只要结论从 [SplitProbeStatus.undecodable] 变成别的就立刻返回：单人 / 多人
/// / 抛异常都已经是确定性的答案，再试只是白花时间。只有「没拿到帧」和
/// 「拿到帧但解不出像素」值得重来 —— 前者等 widget 挂好，后者等 codec 就绪。
///
/// ## 开销
///
/// 一次失败的 `capture()` 是同步返回（几十微秒），间隔 [backoff]。最坏
/// [maxAttempts] × [backoff] 只发生在「这台设备根本截不了图」时，其余情况
/// 第二次就拿到。
Future<SplitProbeResult> probeSplitWithRetry({
  required SplitLayoutProbe probe,
  int maxAttempts = 6,
  Duration backoff = const Duration(milliseconds: 400),
  bool Function()? isCancelled,
  void Function(int attempt, SplitProbeResult result)? onAttempt,
}) async {
  var last = const SplitProbeResult.undecodable('not started');
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    if (attempt > 0) {
      await Future<void>.delayed(backoff);
      if (isCancelled?.call() ?? false) return last;
    }
    last = await probe.run();
    onAttempt?.call(attempt, last);
    if (last.status != SplitProbeStatus.undecodable) return last;
  }
  return last;
}

/// 等画面「稳定」下来再让调用方去认。
///
/// ## 为什么取到帧不等于可以认
///
/// 上面那个重试只解决了「拿不到帧」。设备实测暴露了更隐蔽的一层：**拿得到
/// 帧，但拿到的是过渡帧**。日志里那次误判的时间线是：
///
/// ```
/// 00:03:20.829 onPlaying=true probeStatus=idle
/// 00:03:21.535 splitProbe SplitProbeResult(split, SplitLayout(2x1, 2 cells, 0.73))
/// ```
///
/// 0.7 秒就出了结论，而这个房间其实只有一位主播（单人游戏直播，游戏窗口拖在
/// 画面左侧）。刚起播的那几百毫秒里，游戏窗口还没铺满、字幕还没出现、布局
/// 还在从「深色桌面 + 亮色窗口」这一种形态往正常画面过渡 —— 那条临时边界
/// 贯穿度够高、色差够大，判据认为找到了两位主播的分界。
///
/// ## 判「稳定」的方式
///
/// 隔 [interval] 连取两帧，如果两帧**几乎一样**就认为画面已经稳定：起播时
/// 的布局重排、分辨率切换、首屏广告都会让连续两帧明显不同，而正常直播画面
/// 每帧都有轻微变化（人物在动、码率噪声），差异集中在小幅度噪声上。
///
/// [sameFrameThreshold] 用「平均绝对亮度差」来量，取 6.0：设备实测下同一段
/// 静止画面的两帧差在 1-3 之间，而布局重排（窗口从半屏铺满）会到 30 以上。
///
/// 一直不稳定也不会卡住 —— 最多试 [maxChecks] 次就返回，调用方照常去认。
Future<void> waitForStableFrame({
  required Future<PlayerScreenshot?> Function() capture,
  required FrameDecoder decode,
  int maxChecks = 4,
  Duration interval = const Duration(milliseconds: 600),
  double sameFrameThreshold = 6.0,
  bool Function()? isCancelled,
  void Function(String message)? onCheck,
}) async {
  DecodedFrame? previous;
  for (var check = 0; check < maxChecks; check++) {
    if (isCancelled?.call() ?? false) return;
    await Future<void>.delayed(interval);
    if (isCancelled?.call() ?? false) return;

    DecodedFrame? current;
    try {
      final PlayerScreenshot? shot = await capture();
      if (shot == null || shot.isEmpty) {
        onCheck?.call('check #$check: no frame');
        previous = null;
        continue;
      }
      current = await decode(shot.bytes, maxWidth: 160);
    } on Object catch (error) {
      onCheck?.call('check #$check: ${error.runtimeType}');
      previous = null;
      continue;
    }
    if (current == null) {
      onCheck?.call('check #$check: undecodable');
      previous = null;
      continue;
    }

    final DecodedFrame? last = previous;
    if (last != null && last.width == current.width && last.height == current.height) {
      final double delta = meanAbsoluteLumaDelta(last, current);
      onCheck?.call('check #$check: delta=${delta.toStringAsFixed(2)}');
      if (delta <= sameFrameThreshold) return;
    } else {
      onCheck?.call('check #$check: first frame ${current.width}x${current.height}');
    }
    previous = current;
  }
}

/// 两帧之间的平均绝对亮度差（0-255）。
///
/// 只比亮度不比色度：色度在大片同色区域里抖得厉害，而「画面布局变了没有」
/// 主要体现为明暗结构的变化。
double meanAbsoluteLumaDelta(DecodedFrame a, DecodedFrame b) {
  if (a.width != b.width || a.height != b.height) return 255;
  final int pixels = a.width * a.height;
  if (pixels == 0) return 255;
  final int len = pixels * 4;
  if (a.rgba.lengthInBytes < len || b.rgba.lengthInBytes < len) return 255;
  var sum = 0;
  for (var i = 0; i < len; i += 4) {
    final double la = 0.299 * a.rgba[i] + 0.587 * a.rgba[i + 1] + 0.114 * a.rgba[i + 2];
    final double lb = 0.299 * b.rgba[i] + 0.587 * b.rgba[i + 1] + 0.114 * b.rgba[i + 2];
    sum += (la - lb).abs().toInt();
  }
  return sum / pixels;
}

/// 多次采样投票：只有**同一个分格几何在多帧上反复出现**才算真的分屏。
///
/// ## 为什么单帧判断不够
///
/// 2026-12 设备实测，单人游戏直播间（虎牙·狂魔哥解说）先后被判成三格分屏，
/// 置信度 0.73、0.89。抓下来的帧一看就明白：画面里有**一道贯穿大半画面的
/// 白色门框**，左侧暖色墙、右侧深色书架 —— 贯穿率高、色差大、边界连续，
/// 三条硬指标全部满足。它不是过渡帧（"等画面稳定"已经放行），而是这个
/// 镜头稳定地长着一条竖边。
///
/// 判据从像素上分不出「两位主播的分界」和「门框」。但**时间**上分得出：
///
/// - 真分屏的几何由播放器排版决定，两帧之间**一个像素都不动**；
/// - 单场景里的门框、墙角、立柱会随着镜头推拉、人物走动而整体平移。
///
/// 所以连续采几帧、各自独立判一次，只认「几何在多帧上一致」的结论。
/// 单帧误判进来的边界会在后续帧上漂走，票数凑不够，自然被否掉。
///
/// ## 参数
///
/// [samples] 帧数，默认 3。三帧里两帧一致即可 —— 要求全票会把某个主播
/// 刚好低头的瞬间浪费掉。
/// [geometryTolerance] 是「同一套格子」的容差：边界位置相差不超过这个
/// 归一化比例就算一致。真分屏恒为 0，这里留 0.02（480 宽上约 10px）是给
/// 截图尺寸因自适应而轻微变化的余量。
Future<SplitProbeResult> probeSplitByVote({
  required SplitLayoutProbe probe,
  int samples = 3,
  int minAgree = 2,
  Duration interval = const Duration(milliseconds: 500),
  double geometryTolerance = 0.02,
  bool Function()? isCancelled,
  void Function(int sample, SplitProbeResult result)? onSample,
}) async {
  final List<SplitProbeResult> results = <SplitProbeResult>[];
  for (var i = 0; i < samples; i++) {
    if (i > 0) {
      await Future<void>.delayed(interval);
      if (isCancelled?.call() ?? false) break;
    }
    final SplitProbeResult result = await probe.run();
    onSample?.call(i, result);
    results.add(result);
  }

  if (results.isEmpty) return const SplitProbeResult.undecodable('cancelled before first sample');

  // 没有一帧认出分屏 → 就是单人（或取不到帧，交给调用方按 undecodable 处理）。
  final List<SplitProbeResult> splits = results.where((r) => r.isSplit).toList();
  if (splits.isEmpty) {
    // 只要有一帧拿到了像素并判为单人，就可以确定是单人房；全部取不到帧时
    // 保留 undecodable，让调用方知道「没看见」，而不是「看见了单人」。
    final SplitProbeResult? single = results.where((r) => r.status == SplitProbeStatus.single).firstOrNull;
    if (single != null) return single;
    final SplitProbeResult? failed = results.where((r) => r.status == SplitProbeStatus.failed).firstOrNull;
    return failed ?? results.last;
  }

  // 按几何聚类，找票数最多的那一簇。
  var best = splits.first;
  var bestVotes = 0;
  for (final SplitProbeResult candidate in splits) {
    var votes = 0;
    for (final SplitProbeResult other in splits) {
      if (sameSplitGeometry(candidate.layout!, other.layout!, tolerance: geometryTolerance)) votes++;
    }
    if (votes > bestVotes) {
      bestVotes = votes;
      best = candidate;
    }
  }
  if (bestVotes >= minAgree) return best;
  // 认出的分屏各帧几何互不相同 —— 说明那是随镜头漂移的画面内部结构，
  // 不是排版决定的固定格子。退回单人。
  return const SplitProbeResult.single();
}

/// 两套格子几何是否「同一套」。
///
/// 只比每个格子的实际矩形，不比 `columns` / `rows` 这两个说明性字段。
/// 同一个 3 格画面可能这一帧走规则网格（columns=3, rows=1），下一帧走非对称
/// 路径（两条切线只在一侧，columns=2, rows=2）—— 矩形完全一样，若把行列数
/// 当身份会误判成几何不一致，投票直接退回单人。
bool sameSplitGeometry(SplitLayout a, SplitLayout b, {double tolerance = 0.02}) {
  if (a.cells.length != b.cells.length) return false;
  for (var i = 0; i < a.cells.length; i++) {
    final SplitCell ca = a.cells[i];
    final SplitCell cb = b.cells[i];
    if ((ca.left - cb.left).abs() > tolerance) return false;
    if ((ca.top - cb.top).abs() > tolerance) return false;
    if ((ca.width - cb.width).abs() > tolerance) return false;
    if ((ca.height - cb.height).abs() > tolerance) return false;
  }
  return true;
}

/// 把编码后的图片字节解成 RGBA8888。
///
/// 抽成顶层函数是为了能单独测：解码失败的真实原因是「引擎给的是 PNG 但
/// 平台 codec 不认」这种环境问题，它不该被埋在探测类的私有方法里。
///
/// 用 [ui.ImageDescriptor] 先读尺寸、再按目标宽度实例化解码器：这样既不会
/// 为了知道宽高先解一次全尺寸，也不会把本来只有 320 宽的帧**放大**到 480 ——
/// 直接给 `instantiateImageCodec` 传 `targetWidth` 是无条件缩放的，小于目标
/// 的图会被放大，白花一次全量解码的时间。
Future<DecodedFrame?> decodeRgba(Uint8List bytes, {required int maxWidth}) async {
  if (bytes.isEmpty) return null;
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final ui.ImageDescriptor descriptor = await ui.ImageDescriptor.encoded(buffer);
  try {
    final int sourceWidth = descriptor.width;
    final int sourceHeight = descriptor.height;
    if (sourceWidth <= 0 || sourceHeight <= 0) return null;
    final int targetWidth = (maxWidth > 0 && sourceWidth > maxWidth) ? maxWidth : sourceWidth;
    final ui.Codec codec = await descriptor.instantiateCodec(targetWidth: targetWidth);
    final ui.FrameInfo info = await codec.getNextFrame();
    final ui.Image image = info.image;
    try {
      final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return DecodedFrame(rgba: data.buffer.asUint8List(), width: image.width, height: image.height);
    } finally {
      image.dispose();
      codec.dispose();
    }
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}

/// 首选「引擎帧」还是「表面帧」。
///
/// 引擎帧是解码器交出的原始画面，不含任何应用图层，分辨率也是源的原始
/// 分辨率 —— 判据要的就是这个。但有的引擎不提供引擎帧（鸿蒙侧走的是纹理
/// 渲染），这时候只能退到表面帧：它带上了适配缩放，画面内容一样，只是分辨率
/// 变成屏幕分辨率，对「有没有分隔带」没有影响。
const ScreenshotOptions kSplitProbeCaptureOptions = ScreenshotOptions(
  format: ScreenshotFormat.png,
  route: ScreenshotRoute.auto,
  includeSubtitles: false,
  timeout: Duration(seconds: 3),
);
