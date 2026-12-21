import 'dart:math' as math;
import 'dart:typed_data';

/// 从解码帧里认出「画面被切成几块」。
///
/// ## 为什么要这么做
///
/// 多人 PK / 连麦平台（虎牙、斗鱼）不会在接口里告诉前端「这一间正在 PK、
/// 有几个人、谁在第几格」。详情响应里连一个相关字段都没有，解码器拿到的也
/// 只是服务端拼好的一路混合画面 —— 一位主播和三路 PK 在解码层完全一样。
///
/// 但画面本身是诚实的：多人布局在合成时必然留下分隔带（虎牙队长居中是
/// 中间一块大画面 + 两侧小画面，斗鱼是田字格，格子之间都有边），这些带子
/// 在像素上是「整行/整列都很安静」的窄条 —— 要么接近纯黑，要么接近纯色，
/// 和两侧正常画面有明显落差。找到它们，格数和每格的矩形就都有了。
///
/// ## 它不做什么
///
/// 不做人脸/人体检测。那需要模型推理，开销不该出现在进房路径上，而且在
/// 直播画质、弹幕遮挡、美颜滤镜下准确率并不可靠。分隔带是布局结构的必然
/// 产物，比识别人体稳得多。
///
/// 代价说明：「无边框无缝拼接」的布局会被认成单人房。主流平台的多人布局
/// 都带边，但这确实是个已知盲区，所以调用方要允许用户手动覆盖。
///
/// ## 判据
///
/// 候选分隔带必须同时满足：
/// - **安静**：整条带的像素方差极低（纯色），或平均亮度极低（黑边）；
/// - **窄**：沿扫描轴的厚度不超过 [maxSeamShare]，否则那是整块黑边而不
///   是分隔线（4:3 内容放在 16:9 画布里的左右立柱就是这条挡掉的）；
/// - **两侧不同**：带子左右（或上下）的平均色差要够大，否则只是画面里
///   一片平坦区域（比如天空、白墙），不是格子边界；
/// - **不贴边**：贴着画面边缘的安静带是画幅黑边，交给画幅逻辑处理。
class SplitLayoutDetector {
  const SplitLayoutDetector({
    this.maxCells = 4,
    this.maxSeamShare = 0.06,
    this.minCellShare = 0.14,
    this.seamFlatness = 0.86,
    this.seamContrast = 26,
    this.minSeamPixels = 2,
    this.hardCutSpan = 0.75,
    this.hardCutContrast = 34,
  });

  /// 单边最多认几格。超过 4 格（16 人）的布局极端罕见，认错代价也大，
  /// 所以到 4 就停。
  final int maxCells;

  /// 一条分隔带沿扫描轴最宽占该轴多少。超过就当成整块黑边（画幅问题）。
  final double maxSeamShare;

  /// 一格最小占该轴多少。太小的格子更像装饰边而不是真格子。
  final double minCellShare;

  /// 判定「安静」的阈值：平坦度（1 - 归一化标准差）要达到这个值。
  final double seamFlatness;

  /// 分隔带两侧的最小平均色差（0-255）。低于这个值说明只是画面里一片
  /// 平坦区域，不是格子边界。
  final double seamContrast;

  /// 一条带子至少要有几个像素厚才认。1px 的线可能是画面里的细线。
  final int minSeamPixels;

  /// 硬切边的「贯穿率」下限：一条边界上有多大比例的采样点，其两侧色差
  /// 超过 [hardCutStep] 才算「整条边都在跳」。
  ///
  /// 这是识别**无缝拼接**用的第二套判据。原判据找的是「整列都安静」的窄带，
  /// 而无边框拼接根本没有那条带 —— 两路画面直接硬切。实测同一张 1v1 连麦
  /// 截图：接缝处贯穿率 0.898、色差 56.6，而单人房里最强的竖边（门框、立柱、
  /// 墙角）贯穿率最高只到 0.577，色差最高 29.2。
  ///
  /// ## 为什么是 0.75，而不是更高
  ///
  /// 曾经试过把它提到 0.85 来挡单人房的假阳性（游戏画面贴着 UI 面板，覆盖
  /// 画面 76%）。挡住了，但代价是**把真分屏也挡掉了** —— 带画幅黑边的双人
  /// 连麦（4:3 内容放进 16:9，上下各 24px 黑条）里，真接缝的贯穿率只有
  /// 0.74 左右，因为黑边那几行也进了分母。
  ///
  /// 所以 0.75 保留，假阳性交给 [hardCutContinuity]：那个量才真正区分
  /// 「一条连续的边」和「几段拼起来的边」，而对黑边造成的分母稀释不敏感。
  final double hardCutSpan;

  /// 一条边界上的跳变点必须基本连成一段，不能是散点。
  ///
  /// 这是 [hardCutSpan] 之外的形态闸，挡的是「散点式高对比纹理」：书架、
  /// 格栅、密集的滚动字幕这类结构在整条边上一会儿跳一会儿不跳，贯穿率能
  /// 凑够 [hardCutSpan]，但它们显然不是两位主播的分界。
  ///
  /// 它挡不住「一端同色、中间一段跳」的布局 —— 那类结构的跳变本身就是一整
  /// 段（连续性 1.00）。2026-12 设备实测到的单人游戏房误判就是那一类，最终
  /// 是在探测时机上用 `waitForStableFrame` 解决的，不是靠这条阈值。
  ///
  /// 取 0.9 而不是 1.0：真接缝的上下边缘可能各有一两个采样点落在渐变的
  /// 过渡上，那是抗锯齿，不是结构。
  static const double hardCutContinuity = 0.9;

  /// 硬切边的色差下限（0-255）。和 [hardCutSpan] 必须同时满足：只看贯穿率
  /// 会把高对比的竖向纹理（例如舞台灯柱）认成边界，加上色差这道闸能挡掉。
  final double hardCutContrast;

  /// 单个采样点上「算一跳」的色差门槛。低于它的差异是画面内的渐变，不是
  /// 两块不同画面的分界。
  static const double hardCutStep = 25;

  /// 硬切边置信度的起点：贯穿率刚好等于 [hardCutSpan] 时给出这个值。
  ///
  /// 故意压在 `SplitLayout.isTrustworthy` 的 0.7 之下，且留出一段明确的
  /// 拒绝区间 —— 见 [_confidence] 里关于「两道闸负责召回、置信度负责精确」
  /// 的说明。改这个数会直接改变「单人房会不会误挂 PK 分屏按钮」。
  ///
  /// 取 0.62 是拿实测样本夹出来的（countBonus 已计入）：
  /// - span=0.75（擦线，单人游戏 UI 边界落在这里）→ 0.67，拒
  /// - span=0.77 → 0.697，拒（和门槛差 0.003，是刻意留的余量）
  /// - span=0.80 → 0.738，过
  /// - span=0.898（实测真分屏）→ 0.873，稳过
  static const double hardCutTrustFloor = 0.62;

  /// 画幅黑边的亮度上限（0-255）。整块落在它以下、且一路贴到画面边缘的
  /// 区域是 letterbox 条，不是一格画面。
  static const double letterboxLuma = 16;

  /// 识别结果。`cells` 按「先上后下、先左后右」排列，且**不含**分隔带像素。
  SplitLayout? detect(Uint8List rgba, {required int width, required int height}) {
    if (width < 48 || height < 48) return null;
    if (rgba.lengthInBytes < width * height * 4) return null;

    final columnSeams = _findSeams(rgba, width: width, height: height, alongX: true, mainExtent: width);
    final rowSeams = _findSeams(rgba, width: width, height: height, alongX: false, mainExtent: height);

    // 先走「有分隔带」这条路。走得通就用它，结果更准（能给出带子的精确边界）。
    final layout = _layoutFrom(columnSeams, rowSeams, width: width, height: height);

    // 没找到分隔带时再试「无缝拼接」：两路画面直接硬切，中间连 1px 的带子
    // 都没有。原判据只找「整列都安静」的窄带，对这种布局必然返回 null ——
    // 这是它的结构性盲区，也是「虎牙连麦房没有分屏入口」的真正原因。
    //
    // 这条路径只在原判据失败**之后**才跑：有带子的布局本来就认得出来，再拿
    // 硬切判据去猜只会多一种出错方式。
    SplitLayout? hardCutLayout;
    if (layout == null) {
      final hardCuts = _findHardCuts(rgba, width: width, height: height);
      // 硬切判据有个副作用：画幅黑边（4:3 内容放进 16:9 画布的上下黑条）本身
      // 就是「贯穿全宽 + 色差极大」的边界，不加处理会被切成「上黑条 / 画面 /
      // 下黑条」三格。有分隔带那条路径不受影响 —— 它对贴边的安静带另有排除，
      // 但这里的切点离边缘一个格子宽，排不到。所以只在硬切这条路上修剪。
      final columns = _trimLetterbox(rgba, hardCuts.columns, width: width, height: height, alongX: true, mainExtent: width);
      final rows = _trimLetterbox(rgba, hardCuts.rows, width: width, height: height, alongX: false, mainExtent: height);
      hardCutLayout = _layoutFrom(columns, rows, width: width, height: height);
    }
    final gridLayout = layout ?? hardCutLayout;

    // 前两条路都只认「整行/整列贯穿」的规则网格。真实直播间里很常见的是
    // 非对称排版：一大格 + 一侧叠着 N 个小格（B 站连麦的 1+3 就是这样）。
    // 它的主切分贯穿全幅，但子切分只存在于一侧，网格模型套不上。
    //
    // 网格路也可能给出一个「不完整」的结果：主切分够强时，它把 1+3 认成
    // 「左大格 + 右整列」两格，右列三个主播被当成一个人。所以两条路都跑，
    // 谁认出的格子多就用谁 —— 非对称路多出来的那几格正是被网格丢掉的小窗。
    final asymmetric = _detectAsymmetric(rgba, width: width, height: height);
    if (asymmetric != null && (gridLayout == null || asymmetric.cellCount > gridLayout.cellCount)) {
      return asymmetric;
    }
    return gridLayout;
  }

  /// 非对称布局（一大格 + 一侧 N 小格）的识别路径。
  ///
  /// ## 为什么单独开一条路
  ///
  /// 前两条路（安静带 / 硬切）都把画面当成 `columns × rows` 的规则网格：
  /// 横向切线必须贯穿整幅宽度，纵向切线必须贯穿整幅高度。而 1+3 布局里
  /// 「右侧三格」之间那两条横向切线只存在于右列 —— 左列是同一格大画面，
  /// 那里没有切线。整幅扫描因此找不到它们，网格模型直接返回 null。
  ///
  /// ## 判据
  ///
  /// 1. **主切分**：整幅一条贯穿的边，门槛比 [hardCutSpan] 放宽（0.45 / 28）。
  ///    放宽是因为真实合成画面里相邻两格的亮度经常接近（两路都是室内人像），
  ///    只有部分行能看出落差 —— 设备实测 1+3 的主切分贯穿率只有 0.51。
  /// 2. **子切分**：在主切分某一侧区域内找垂直于它的边，门槛反而收紧
  ///    （0.6 / 40 / 连续性 0.2），因为区域小、噪声占比高。
  /// 3. **只落在一侧**：两侧都有子切线时整条放弃。那种形状说明这条「子切线」
  ///    其实是横贯整幅的内容边缘（桌沿、字幕条、地板线），不是合成器的格子
  ///    边界。单人房实测：把画面竖切一半后，左右两半各自都会切出同一道横线。
  /// 4. 结果至少 3 格才认 —— 两条切线只切出 2 格的话，那是硬切路径已经覆盖
  ///    过的情形，这里不重复下注，也顺手挡掉「一条竖边 + 无子切分」的误判。
  /// 5. 先裁掉画幅黑边再扫 —— 否则上下黑条会被当成一条横向主切分，把
  ///    「黑边 / 画面」认成两格（实测会破坏硬切路径已有的黑边用例）。
  SplitLayout? _detectAsymmetric(Uint8List rgba, {required int width, required int height}) {
    final List<int>? content = _contentRect(rgba, width: width, height: height);
    if (content == null) return null;
    final int cx0 = content[0], cy0 = content[1], cx1 = content[2], cy1 = content[3];
    final candidates = <_Cut>[
      ..._collectCuts(rgba, cx0, cy0, cx1, cy1, width: width, alongX: true, spanMin: _asymSpan, contrastMin: _asymContrast, continuityMin: _asymContinuity),
      ..._collectCuts(rgba, cx0, cy0, cx1, cy1, width: width, alongX: false, spanMin: _asymSpan, contrastMin: _asymContrast, continuityMin: _asymContinuity),
    ]..sort((a, b) => b.score.compareTo(a.score));
    if (candidates.isEmpty) return null;

    for (final cut in candidates) {
      final bool alongX = cut.alongX;
      // 主切分把内容区分成两块：沿 X 切是左右，沿 Y 切是上下。
      final List<int> a = alongX ? <int>[cx0, cy0, cut.at, cy1] : <int>[cx0, cy0, cx1, cut.at];
      final List<int> b = alongX ? <int>[cut.at, cy0, cx1, cy1] : <int>[cx0, cut.at, cx1, cy1];
      final List<_Cut> cutsA = _collectCuts(rgba, a[0], a[1], a[2], a[3], width: width, alongX: !alongX, spanMin: _asymChildSpan, contrastMin: _asymChildContrast, continuityMin: _asymChildContinuity);
      final List<_Cut> cutsB = _collectCuts(rgba, b[0], b[1], b[2], b[3], width: width, alongX: !alongX, spanMin: _asymChildSpan, contrastMin: _asymChildContrast, continuityMin: _asymChildContinuity);
      if (cutsA.isEmpty && cutsB.isEmpty) continue;
      // 两侧都切得动 → 那道「子切线」贯穿整幅，是内容边缘而不是格子边界。
      if (cutsA.isNotEmpty && cutsB.isNotEmpty) continue;

      final List<List<int>> rectsA = _partition(a, alongX: !alongX, cuts: cutsA);
      final List<List<int>> rectsB = _partition(b, alongX: !alongX, cuts: cutsB);
      final List<List<int>> rects = <List<int>>[...rectsA, ...rectsB];
      if (rects.length < 3) continue;
      if (rects.length > maxCells * maxCells) continue;

      // 结构闸一：切出多个格子的那一侧，本身必须占内容区足够大。
      // 单人房底部那条礼物/弹幕横幅（高 0.167）会被横切出 5 个「格子」——
      // 它是一条叠在画面上的 UI 带，不是一格连麦画面。
      final int sideExtent = alongX ? (cutsA.isEmpty ? cx1 - cut.at : cut.at - cx0) : (cutsA.isEmpty ? cy1 - cut.at : cut.at - cy0);
      final int mainAxisExtent = alongX ? (cx1 - cx0) : (cy1 - cy0);
      if (sideExtent < mainAxisExtent * _asymMinSideShare) continue;

      // 结构闸二：同一侧里切出来的格子必须尺寸相近。合成器是按等分排版的
      // （1+3 实测三格高度 0.331 / 0.333 / 0.336），而画面里的零碎内容边
      // 切出来大小参差（单人房实测 0.152 ~ 0.265）。
      if (!_subCellsUniform(cutsA.isEmpty ? rectsB : rectsA, alongX: !alongX)) continue;

      return _layoutFromRects(rects, width: width, height: height, cuts: <_Cut>[cut, ...cutsA, ...cutsB]);
    }
    return null;
  }

  /// 画面里真正有内容的矩形（裁掉四边贴边、整条近黑的画幅黑边）。
  ///
  /// 返回 `[x0, y0, x1, y1]`；整幅都是黑边或尺寸退化时返回 null。
  List<int>? _contentRect(Uint8List rgba, {required int width, required int height}) {
    double rowMean(int y) {
      final step = math.max(1, width ~/ 120);
      var sum = 0.0;
      var count = 0;
      for (var x = 2; x < width - 2; x += step) {
        final index = (y * width + x) * 4;
        sum += 0.2126 * rgba[index] + 0.7152 * rgba[index + 1] + 0.0722 * rgba[index + 2];
        count++;
      }
      return count == 0 ? 0 : sum / count;
    }

    double colMean(int x) {
      final step = math.max(1, height ~/ 120);
      var sum = 0.0;
      var count = 0;
      for (var y = 2; y < height - 2; y += step) {
        final index = (y * width + x) * 4;
        sum += 0.2126 * rgba[index] + 0.7152 * rgba[index + 1] + 0.0722 * rgba[index + 2];
        count++;
      }
      return count == 0 ? 0 : sum / count;
    }

    var top = 0;
    while (top < height && rowMean(top) < letterboxLuma) {
      top++;
    }
    var bottom = height;
    while (bottom > top && rowMean(bottom - 1) < letterboxLuma) {
      bottom--;
    }
    var left = 0;
    while (left < width && colMean(left) < letterboxLuma) {
      left++;
    }
    var right = width;
    while (right > left && colMean(right - 1) < letterboxLuma) {
      right--;
    }
    if (bottom - top < 48 || right - left < 48) return null;
    return <int>[left, top, right, bottom];
  }

  /// 把一条子切线列表变成矩形列表（区域本身 + 每个切线切出的格子）。
  ///
  /// 和 [_spansFrom] 同一套「太窄就并掉」的逻辑，只是作用在子区域上。
  List<List<int>> _partition(List<int> rect, {required bool alongX, required List<_Cut> cuts}) {
    final int x0 = rect[0], y0 = rect[1], x1 = rect[2], y1 = rect[3];
    final int mainExtent = alongX ? (x1 - x0) : (y1 - y0);
    final int base = alongX ? x0 : y0;
    if (cuts.isEmpty) return <List<int>>[rect];
    final double minCell = mainExtent * minCellShare;
    final List<List<int>> out = <List<int>>[];
    var cursor = base;
    for (final cut in cuts) {
      if (cut.at - cursor < minCell) continue;
      out.add(alongX ? <int>[cursor, y0, cut.at, y1] : <int>[x0, cursor, x1, cut.at]);
      cursor = cut.at;
    }
    if (mainExtent - (cursor - base) < minCell) {
      // 最后一格太窄：把最后一条切线吞回去，保持整块。
      if (out.isEmpty) return <List<int>>[rect];
      out.removeLast();
      cursor = out.isEmpty ? base : (alongX ? out.last[2] : out.last[3]);
    }
    out.add(alongX ? <int>[cursor, y0, x1, y1] : <int>[x0, cursor, x1, y1]);
    return out;
  }

  /// 由任意矩形列表构造 [SplitLayout]。排序先按上边、再按左边，和网格版一致。
  SplitLayout _layoutFromRects(List<List<int>> rects, {required int width, required int height, required List<_Cut> cuts}) {
    final sorted = List<List<int>>.from(rects)
      ..sort((p, q) {
        final int byTop = p[1].compareTo(q[1]);
        return byTop != 0 ? byTop : p[0].compareTo(q[0]);
      });
    final cells = <SplitCell>[];
    for (final r in sorted) {
      cells.add(
        SplitCell(
          index: cells.length,
          row: 0,
          column: 0,
          left: r[0] / width,
          top: r[1] / height,
          width: (r[2] - r[0]) / width,
          height: (r[3] - r[1]) / height,
        ),
      );
    }
    final seams = cuts.map((c) => _Seam(start: c.at, end: c.at, strength: c.span)).toList();
    return SplitLayout(
      columns: 2,
      rows: (cells.length - 1).clamp(1, cells.length),
      cells: List<SplitCell>.unmodifiable(cells),
      confidence: _confidence(seams),
    );
  }

  /// 在给定矩形里收集满足门槛的切线（硬切判据 + 可调阈值）。
  ///
  /// 与 [_hardCutsAlong] 的差别只有两处：只在矩形范围内扫描、阈值从参数传入。
  /// 阈值分两档：主切分放宽（真实合成画面的贯穿率会低到 0.5 左右），子切分
  /// 收紧（区域小，噪声更容易凑出高贯穿率）。
  List<_Cut> _collectCuts(
    Uint8List rgba,
    int x0,
    int y0,
    int x1,
    int y1, {
    required int width,
    required bool alongX,
    required double spanMin,
    required double contrastMin,
    required double continuityMin,
  }) {
    final int mainExtent = alongX ? (x1 - x0) : (y1 - y0);
    if (mainExtent < 8) return const <_Cut>[];
    final int base = alongX ? x0 : y0;
    final double minCell = mainExtent * minCellShare;
    final int extent = alongX ? (y1 - y0) : (x1 - x0);
    final int step = math.max(1, extent ~/ 120);
    const int window = 3;
    final cuts = <_Cut>[];

    for (var at = base + 1; at < base + mainExtent - 1; at++) {
      final int rel = at - base;
      if (rel < minCell || mainExtent - rel < minCell) continue;
      var strong = 0;
      var samples = 0;
      var diffSum = 0.0;
      var longestRun = 0;
      var currentRun = 0;
      for (var position = 2; position < extent - 2; position += step) {
        final int cross = (alongX ? y0 : x0) + position;
        final double before = _rectWindowMeanLuma(rgba, width: width, alongX: alongX, from: at - window + 1, to: at + 1, cross: cross, lo: alongX ? x0 : y0, hi: alongX ? x1 : y1);
        final double after = _rectWindowMeanLuma(rgba, width: width, alongX: alongX, from: at + 1, to: at + 1 + window, cross: cross, lo: alongX ? x0 : y0, hi: alongX ? x1 : y1);
        if (before.isNaN || after.isNaN) continue;
        final double d = (before - after).abs();
        diffSum += d;
        samples++;
        if (d > hardCutStep) {
          strong++;
          currentRun++;
          if (currentRun > longestRun) longestRun = currentRun;
        } else {
          currentRun = 0;
        }
      }
      if (samples == 0) continue;
      final double span = strong / samples;
      final double contrast = diffSum / samples;
      if (span < spanMin || contrast < contrastMin) continue;
      final double continuity = strong == 0 ? 0 : longestRun / strong;
      if (continuity < continuityMin) continue;

      if (cuts.isNotEmpty && at - cuts.last.at <= 2) {
        if (span * contrast > cuts.last.score) {
          cuts[cuts.length - 1] = _Cut(alongX: alongX, at: at, span: span, contrast: contrast);
        }
        continue;
      }
      cuts.add(_Cut(alongX: alongX, at: at, span: span, contrast: contrast));
    }
    return cuts;
  }

  /// 取一段窗口的平均亮度，窗口限制在 `[lo, hi)` 内。
  double _rectWindowMeanLuma(
    Uint8List rgba, {
    required int width,
    required bool alongX,
    required int from,
    required int to,
    required int cross,
    required int lo,
    required int hi,
  }) {
    final int start = math.max(lo, from);
    final int end = math.min(hi, to);
    if (start >= end) return double.nan;
    var sum = 0.0;
    var count = 0;
    for (var cursor = start; cursor < end; cursor++) {
      final int offset = alongX ? (cross * width + cursor) : (cursor * width + cross);
      final int index = offset * 4;
      sum += 0.2126 * rgba[index] + 0.7152 * rgba[index + 1] + 0.0722 * rgba[index + 2];
      count++;
    }
    return count == 0 ? double.nan : sum / count;
  }

  /// 同一侧切出来的格子尺寸是否相近（最大 / 最小 <= [asymCellRatio]）。
  ///
  /// [alongX] 传子切线的方向：子切线是竖切时比宽度，横切时比高度。
  bool _subCellsUniform(List<List<int>> rects, {required bool alongX}) {
    if (rects.length < 2) return true;
    var minExtent = 1 << 30;
    var maxExtent = 0;
    for (final r in rects) {
      final int extent = alongX ? (r[2] - r[0]) : (r[3] - r[1]);
      if (extent < minExtent) minExtent = extent;
      if (extent > maxExtent) maxExtent = extent;
    }
    if (minExtent <= 0) return false;
    return maxExtent / minExtent <= asymCellRatio;
  }

  /// 切出多个格子的那一侧至少要占画面多大。见 [_detectAsymmetric] 的结构闸一。
  static const double _asymMinSideShare = 0.2;

  /// 同侧格子允许的最大 / 最小尺寸比。见 [_detectAsymmetric] 的结构闸二。
  static const double asymCellRatio = 1.25;

  /// 主切分门槛：放宽到能覆盖「相邻两格亮度接近」的合成画面。
  ///
  /// 设备实测（B 站 1+3 连麦，480×384 分析帧）：主切分贯穿率 0.51、色差 35.2、
  /// 连续性 0.20。放宽的代价是单人房也会冒出若干弱候选（实测贯穿率 0.46~0.61），
  /// 由「子切分只落在一侧」和「至少 3 格」两道结构闸挡回去。
  static const double _asymSpan = 0.45;
  static const double _asymContrast = 28;
  static const double _asymContinuity = 0.15;

  /// 子切分门槛：区域小、噪声占比高，所以比主切分更严。
  /// 实测右列两条子切线：贯穿率 0.71 / 0.80，色差 58.5 / 49.5，连续性 0.36 / 0.35。
  static const double _asymChildSpan = 0.6;
  static const double _asymChildContrast = 40;
  static const double _asymChildContinuity = 0.2;

  /// 砍掉两端贴着画面边缘、且整块接近纯黑的条带。
  ///
  /// 判据只有「够黑」这一条：真的有一格画面黑到平均亮度 16 以下，和画幅黑条
  /// 在像素上本来就没有区别，那种情况下宁可当成黑边 —— 少给一个入口比把整块
  /// 黑条当成「一位主播」更安全。
  ///
  /// 从两端往中间收缩，每一步都重新判断，因为砍掉第一条黑边以后，露出来的
  /// 下一格可能也是黑的（上下都加黑边的画面）。
  List<_Seam> _trimLetterbox(
    Uint8List rgba,
    List<_Seam> seams, {
    required int width,
    required int height,
    required bool alongX,
    required int mainExtent,
  }) {
    var start = 0;
    var end = seams.length;
    while (start < end) {
      final band = _Span(0, seams[start].start);
      if (!_isLetterboxBand(rgba, width: width, height: height, alongX: alongX, band: band)) break;
      start++;
    }
    while (start < end) {
      final band = _Span(seams[end - 1].end, mainExtent);
      if (!_isLetterboxBand(rgba, width: width, height: height, alongX: alongX, band: band)) break;
      end--;
    }
    // 两端都被砍光：整幅都是黑条（或黑条 + 黑条中间夹着一道切点），没有格子
    // 可言。`sublist(1, 0)` 会抛 RangeError，必须提前返回。
    if (start >= end) return const <_Seam>[];
    if (start == 0 && end == seams.length) return seams;
    return seams.sublist(start, end);
  }

  /// 一段区间里的平均亮度是不是落在画幅黑边的范围内。
  bool _isLetterboxBand(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required _Span band,
  }) {
    final int extent = alongX ? height : width;
    final int step = math.max(1, extent ~/ 60);
    var samples = 0;
    var sum = 0.0;
    final int spanLength = band.end - band.start;
    if (spanLength <= 0) return false;
    // 条带内部也要采样，不能只看边界 —— 黑边里偶尔有台标、字幕残留。
    final int alongStep = math.max(1, spanLength ~/ 8);
    for (var at = band.start + alongStep ~/ 2; at < band.end; at += alongStep) {
      for (var position = 2; position < extent - 2; position += step) {
        final int offset = alongX ? (position * width + at) : (at * width + position);
        final int index = offset * 4;
        sum += 0.2126 * rgba[index] + 0.7152 * rgba[index + 1] + 0.0722 * rgba[index + 2];
        samples++;
      }
    }
    if (samples == 0) return false;
    return sum / samples < letterboxLuma;
  }

  /// 把两条扫描轴的「切分点」变成格子布局。两条轴都没切出东西就返回 null。
  SplitLayout? _layoutFrom(
    List<_Seam> columnSeams,
    List<_Seam> rowSeams, {
    required int width,
    required int height,
  }) {
    final xSpans = _spansFrom(columnSeams, mainExtent: width);
    final ySpans = _spansFrom(rowSeams, mainExtent: height);
    if (xSpans == null && ySpans == null) return null;

    final columns = xSpans ?? <_Span>[_Span(0, width)];
    final rows = ySpans ?? <_Span>[_Span(0, height)];
    final int columnCount = columns.length;
    final int rowCount = rows.length;
    if (columnCount * rowCount <= 1) return null;
    if (columnCount > maxCells || rowCount > maxCells) return null;
    return _buildLayout(
      columns,
      rows,
      width: width,
      height: height,
      seams: <_Seam>[...columnSeams, ...rowSeams],
    );
  }

  /// 由行列区间构造 [SplitLayout]。
  SplitLayout _buildLayout(
    List<_Span> columns,
    List<_Span> rows, {
    required int width,
    required int height,
    required List<_Seam> seams,
  }) {
    final int columnCount = columns.length;
    final int rowCount = rows.length;

    final cells = <SplitCell>[];
    // 排序规则：先按行，再按列。面板里从左到右、从上到下，用户点第几个就是
    // 第几个，不需要再换算。
    for (var row = 0; row < rowCount; row++) {
      for (var column = 0; column < columnCount; column++) {
        final col = columns[column];
        final line = rows[row];
        cells.add(
          SplitCell(
            index: cells.length,
            row: row,
            column: column,
            left: col.start / width,
            top: line.start / height,
            width: (col.end - col.start) / width,
            height: (line.end - line.start) / height,
          ),
        );
      }
    }

    return SplitLayout(
      columns: columnCount,
      rows: rowCount,
      cells: List<SplitCell>.unmodifiable(cells),
      confidence: _confidence(seams),
    );
  }

  /// 找「无缝拼接」的硬切边：两路画面直接相邻，中间没有任何带子。
  ///
  /// ## 判据的两道闸
  ///
  /// 逐条候选边（列边界 / 行边界）统计两个量：
  /// - **贯穿率**：这条边上有多大比例的采样点，其**左右相邻窗口的均值差**
  ///   超过 [hardCutStep]。两块独立画面之间的边界是「整条都在跳」；画面内的
  ///   物件（人脸轮廓、衣服褶皱、灯柱）只在局部跳。
  /// - **平均色差**：整条边的平均落差。贯穿率高但落差小的，是同一场景里的
  ///   纹理分界，不是两块画面。
  ///
  /// 两个都要过 [hardCutSpan] / [hardCutContrast] 才算数。只靠贯穿率会被
  /// 高对比竖向纹理骗；只靠色差会被镜头里一个高对比的小物件骗。
  ///
  /// ## 为什么比较的是窗口均值，不是相邻两像素
  ///
  /// 直播画面有码率噪声、颗粒、抖动，相邻两列的像素差本身就很大，单像素
  /// 比较会把噪声当成边界。取窗口均值能压掉零均值的噪声、留下两侧真正的
  /// 分布差异 —— 这一点在合成图上量得很清楚：同样一条接缝，单像素法在噪声
  /// 图里贯穿率只有 0.09（噪声压过了真实台阶），窗口均值法是 1.00。
  ///
  /// ## 实测依据
  ///
  /// 真实截图上：1v1 无缝连麦的接缝贯穿率 0.967、色差 79.9；单人房里最强的
  /// 竖边（门框、立柱、墙角）贯穿率最高 0.580、色差 25.4。阈值 0.75 / 34
  /// 落在两者中间，两侧都有余量。
  ///
  /// ## 它仍然会假阳性
  ///
  /// 单人画面里如果有一条贯穿全高、且左右色差极大的建筑边缘（比如正对镜头
  /// 的墙角），会被认成接缝。这是统计判据的固有代价，只能靠调用方兜底：
  /// 面板里永远留「恢复整幅画面」，用户一眼看出裁错了可以立刻退回来。
  ({List<_Seam> columns, List<_Seam> rows}) _findHardCuts(
    Uint8List rgba, {
    required int width,
    required int height,
  }) {
    return (
      columns: _hardCutsAlong(rgba, width: width, height: height, alongX: true, mainExtent: width),
      rows: _hardCutsAlong(rgba, width: width, height: height, alongX: false, mainExtent: height),
    );
  }

  /// 沿一条轴找硬切边。返回的 [_Seam] 厚度恒为 1（硬切没有带子厚度），
  /// 这样 `_spansFrom` 里「格子止于隔带边界」的逻辑原样适用：左边那格到
  /// 切点结束，右边那格从切点开始，两格之间不留空隙也不重叠。
  List<_Seam> _hardCutsAlong(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required int mainExtent,
  }) {
    final seams = <_Seam>[];
    final double minCell = mainExtent * minCellShare;
    final int extent = alongX ? height : width;
    final int step = math.max(1, extent ~/ 120);
    // 窗口半径。3 列 ≈ 在全宽 480 的分析帧上占 0.6%，小到不会跨过一格
    // （最窄的格子也占 14%），大到足以压掉码率噪声。
    const int window = 3;

    for (var at = 1; at < mainExtent - 1; at++) {
      // 贴着画面边缘的是画幅黑边/裁切，不是格子分界。这条同时挡掉了
      // 「截图顶部那一行状态栏残留」被当成上下分屏的情况。
      if (at < minCell || mainExtent - at < minCell) continue;

      var strong = 0;
      var samples = 0;
      var diffSum = 0.0;
      // 最长连续跳变段。真分屏是一条连续的边，被画面里的物件打断的地方很少；
      // 而「一条边时断时续地跳」意味着它穿过了一堆东西（人的轮廓、字、光斑），
      // 那更像画面内部的纹理分界。
      //
      // 注意它**挡不住**「边界只覆盖画面中间一段、两端同色」这一类结构 ——
      // 那种结构的跳变本身就是一整段，连续性满分。那类假阳性由「等画面稳定」
      // 在探测时机上解决（见 `waitForStableFrame`），不在这里。
      var longestRun = 0;
      var currentRun = 0;
      for (var position = 2; position < extent - 2; position += step) {
        final double leftMean = _windowMeanLuma(
          rgba,
          width: width,
          height: height,
          alongX: alongX,
          from: at - window + 1,
          to: at + 1,
          cross: position,
        );
        final double rightMean = _windowMeanLuma(
          rgba,
          width: width,
          height: height,
          alongX: alongX,
          from: at + 1,
          to: at + 1 + window,
          cross: position,
        );
        if (leftMean.isNaN || rightMean.isNaN) continue;
        final double d = (leftMean - rightMean).abs();
        diffSum += d;
        samples++;
        final bool jumping = d > hardCutStep;
        if (jumping) {
          strong++;
          currentRun++;
          if (currentRun > longestRun) longestRun = currentRun;
        } else {
          currentRun = 0;
        }
      }
      if (samples == 0) continue;

      final double span = strong / samples;
      final double meanDiff = diffSum / samples;
      if (span < hardCutSpan || meanDiff < hardCutContrast) continue;

      // 连续性闸：跳变要基本连成一段，不能是散点。用「最长连续段占跳变点
      // 总数的比例」来量，真分屏接近 1.0，散点式的高对比纹理（书架、格栅、
      // 密集的字幕）明显更低。阈值取 0.9 是给真接缝上下边缘的抗锯齿留余量。
      final double continuity = strong == 0 ? 0 : longestRun / strong;
      if (continuity < hardCutContinuity) continue;

      // 相邻几条边都会被判中（真实接缝常常是 1-2px 的抗锯齿过渡）。只留
      // 最强的那条，否则一条接缝会被切成两道，中间多出一格 1px 的碎片。
      if (seams.isNotEmpty && at - seams.last.end <= 2) {
        if (span > seams.last.strength) {
          seams[seams.length - 1] = _Seam(start: at, end: at, strength: span);
        }
        continue;
      }
      seams.add(_Seam(start: at, end: at, strength: span));
    }
    return seams;
  }

  /// 取一段窗口的平均亮度。窗口沿扫描轴延伸 `[from, to)`，`cross` 是另一
  /// 条轴上的采样位置。越界部分被裁掉；整段都在图外时返回 NaN。
  double _windowMeanLuma(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required int from,
    required int to,
    required int cross,
  }) {
    final int limit = alongX ? width : height;
    final int start = math.max(0, from);
    final int end = math.min(limit, to);
    if (start >= end) return double.nan;
    var sum = 0.0;
    var count = 0;
    for (var cursor = start; cursor < end; cursor++) {
      final int offset = alongX ? (cross * width + cursor) : (cursor * width + cross);
      final int index = offset * 4;
      sum += 0.2126 * rgba[index] + 0.7152 * rgba[index + 1] + 0.0722 * rgba[index + 2];
      count++;
    }
    return count == 0 ? double.nan : sum / count;
  }

  /// 在一张图里找所有贯穿分隔带。
  ///
  /// `alongX == true` 时逐列扫描（找竖直的分隔线），否则逐行扫描。
  /// `mainExtent` 是扫描轴的长度，也就是带子厚度所在的那个轴。
  List<_Seam> _findSeams(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required int mainExtent,
  }) {
    final seams = <_Seam>[];
    final double maxThickness = mainExtent * maxSeamShare;
    var index = 0;
    while (index < mainExtent) {
      final score = _quietScore(rgba, width: width, height: height, alongX: alongX, at: index);
      if (score < seamFlatness) {
        index++;
        continue;
      }
      // 连续安静的一段：候选分隔带。
      var start = index;
      var end = index;
      var weakest = score;
      while (index + 1 < mainExtent) {
        final next = _quietScore(rgba, width: width, height: height, alongX: alongX, at: index + 1);
        if (next < seamFlatness) break;
        index++;
        end = index;
        weakest = math.min(weakest, next);
      }
      final int thickness = end - start + 1;
      index = end + 2;

      if (thickness < minSeamPixels) continue;
      // 太厚 = 整块黑边（画幅问题），不是格子边界。
      if (thickness > maxThickness) continue;
      // 贴边的安静带同样是画幅黑边。
      if (start <= 1 || end >= mainExtent - 2) continue;

      // 两侧色差必须够大，否则只是一片平坦画面。
      final before = _neighborMean(rgba, width: width, height: height, alongX: alongX, at: start - 1);
      final after = _neighborMean(rgba, width: width, height: height, alongX: alongX, at: end + 1);
      if (_colorDistance(before, after) < seamContrast) continue;

      seams.add(_Seam(start: start, end: end, strength: weakest));
    }
    return seams;
  }

  /// 把分隔带序列转成「一格一格的区间」。
  ///
  /// 格子严格止于隔带边界，不把隔带劈成两半塞进裁剪矩形 —— 否则裁出来的
  /// 每一格边缘都会挂一条黑线。
  List<_Span>? _spansFrom(List<_Seam> seams, {required int mainExtent}) {
    if (seams.isEmpty) return null;
    final double minCell = mainExtent * minCellShare;
    final spans = <_Span>[];
    var cursor = 0;
    for (final seam in seams) {
      // 相邻隔带离得太近，留出来的不是格子而是碎片，直接把这条并掉。
      if (seam.start - cursor < minCell) continue;
      spans.add(_Span(cursor, seam.start));
      cursor = seam.end;
    }
    if (spans.isEmpty) return null;
    if (mainExtent - cursor < minCell) return null;
    spans.add(_Span(cursor, mainExtent));
    return spans.length > 1 ? spans : null;
  }

  /// 一条线（列或行）有多「安静」：0 是热闹，1 是纯色。
  ///
  /// 只采样不遍历全部像素：进房路径上一次分析要快，全画布逐像素在现代手机上
  /// 大概几十毫秒，采样到 1/8 就够判断，视觉上等价。
  double _quietScore(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required int at,
  }) {
    final int extent = alongX ? height : width;
    final int step = math.max(1, extent ~/ 120);
    var samples = 0;
    var sum = 0.0;
    var sumSquares = 0.0;
    for (var position = 2; position < extent - 2; position += step) {
      final int offset = alongX ? (position * width + at) : (at * width + position);
      final int index = offset * 4;
      final double luma = 0.2126 * rgba[index] + 0.7152 * rgba[index + 1] + 0.0722 * rgba[index + 2];
      sum += luma;
      sumSquares += luma * luma;
      samples++;
    }
    if (samples == 0) return 0;
    final mean = sum / samples;
    final variance = math.max(0.0, sumSquares / samples - mean * mean);
    // 纯色（无论黑白）方差接近 0；正常画面方差通常远超 40。
    final flat = (1 - math.sqrt(variance) / 34).clamp(0.0, 1.0).toDouble();
    // 黑边额外加分：分隔线常常是纯黑，那种情况方差本来就极低，但亮度也低。
    final darkness = mean < 24 ? 0.12 : 0.0;
    return (flat + darkness).clamp(0.0, 1.0).toDouble();
  }

  _Rgb _neighborMean(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required int at,
  }) {
    final int extent = alongX ? height : width;
    final int step = math.max(1, extent ~/ 60);
    var samples = 0;
    var r = 0.0, g = 0.0, b = 0.0;
    for (var position = 2; position < extent - 2; position += step) {
      final int offset = alongX ? (position * width + at) : (at * width + position);
      final int index = offset * 4;
      r += rgba[index];
      g += rgba[index + 1];
      b += rgba[index + 2];
      samples++;
    }
    if (samples == 0) return const _Rgb(0, 0, 0);
    return _Rgb(r / samples, g / samples, b / samples);
  }

  static double _colorDistance(_Rgb a, _Rgb b) {
    final dr = a.r - b.r;
    final dg = a.g - b.g;
    final db = a.b - b.b;
    // 近似欧氏距离：够用，且比真的 Lab 换算便宜。
    return math.sqrt(dr * dr + dg * dg + db * db) / math.sqrt(3);
  }

  double _confidence(List<_Seam> seams) {
    if (seams.isEmpty) return 0;
    final mean = seams.map((s) => s.strength).reduce((a, b) => a + b) / seams.length;
    // 分隔越多越确定，但不要因为格数多就给满分 —— 4 格和 2 格的可信度没差别。
    final countBonus = math.min(seams.length, 3) * 0.05;
    // 硬切边的 strength 是「贯穿率」，和「安静带」的平坦度不是同一个量纲：
    // 平坦度天然接近 1（纯色带），贯穿率顶到 0.9 就算极强。直接套同一个
    // 换算，刚好压在阈值上（span=0.75）的硬切只会得到 0.69，低于
    // `SplitLayout.isTrustworthy` 的 0.7 —— 明明认出来了，面板却退回通用
    // 预设，用户看到的是「识别没生效」。
    //
    // 这里把贯穿率线性映射到 [hardCutTrustFloor, ...]：过闸（hardCutSpan）
    // 的硬切从 0.62 起步，越接近 1 越可信。
    //
    // ## 为什么起点在 0.7 之下，而不是「过闸就算 0.7」
    //
    // 因为过闸本身是很宽松的事。`hardCutSpan = 0.75` 意味着「这条边界上
    // 有四分之三的点在跳」，而单人直播里「游戏窗口贴着 UI 面板」这种结构
    // 正好能擦到 0.75 —— 设备实测：虎牙《王者荣耀》单人对局房间，游戏画面
    // 在左、阵容面板在右，贯穿率刚好压在闸门上，置信度 0.73，于是单人房
    // 挂出了「PK 分屏」按钮。这正是要避免的情况。
    //
    // 所以两道闸和置信度分工：贯穿率 + 色差负责**召回**（宁可多认），
    // 置信度负责**精确**（擦线的不算数）。0.62 这个起点让擦线的 0.75~0.77
    // 落在 0.7 之下被拒，而实测真分屏（span≈0.898）稳得 0.87。
    final bool hardCut = seams.every((s) => s.end == s.start);
    if (hardCut) {
      final normalized = ((mean - hardCutSpan) / (1 - hardCutSpan)).clamp(0.0, 1.0);
      return (hardCutTrustFloor + normalized * (1 - hardCutTrustFloor) * 0.9 + countBonus).clamp(0.0, 1.0).toDouble();
    }
    return (mean * 0.85 + countBonus).clamp(0.0, 1.0).toDouble();
  }
}

/// 识别出的一格。坐标全部归一化到 0-1，直接能当裁剪矩形用。
class SplitCell {
  const SplitCell({
    required this.index,
    required this.row,
    required this.column,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  /// 从 0 开始的顺序索引，和 [SplitLayout.cells] 的下标一致。
  final int index;
  final int row;
  final int column;
  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;

  /// 格子的中心点，归一化。给「高亮当前格」这类用途。
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  /// 某一格比另一格明显大（虎牙队长位就是这种）。宽、高都至少是对方的
  /// [ratio] 倍才算。
  bool isLargerThan(SplitCell other, {double ratio = 1.3}) =>
      width >= other.width * ratio && height >= other.height * ratio;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SplitCell &&
          other.index == index &&
          other.row == row &&
          other.column == column &&
          other.left == left &&
          other.top == top &&
          other.width == width &&
          other.height == height;

  @override
  int get hashCode => Object.hash(index, row, column, left, top, width, height);

  @override
  String toString() =>
      'SplitCell(#$index r$row c$column '
      '${left.toStringAsFixed(3)},${top.toStringAsFixed(3)} '
      '${width.toStringAsFixed(3)}x${height.toStringAsFixed(3)})';
}

/// 一次识别的完整结果。
class SplitLayout {
  const SplitLayout({required this.columns, required this.rows, required this.cells, required this.confidence});

  final int columns;
  final int rows;
  final List<SplitCell> cells;

  /// 0-1。低置信度的结果调用方可以选择不用（回退到手动选分区）。
  final double confidence;

  /// 是不是多主播画面。这是「要不要按 PK 房处理」的唯一依据。
  bool get isSplit => cells.length > 1;

  int get cellCount => cells.length;

  /// 置信度够不够高到可以直接拿来当裁剪矩形。
  bool get isTrustworthy => isSplit && confidence >= 0.7;

  /// 画面里最大的那一格。虎牙队长布局里就是主位。
  SplitCell get largest => cells.reduce((a, b) => (b.width * b.height > a.width * a.height) ? b : a);

  /// 归一化坐标落在哪一格。返回 null 表示落在某个分隔带上。
  SplitCell? cellAt(double normalizedX, double normalizedY) {
    for (final cell in cells) {
      if (normalizedX >= cell.left &&
          normalizedX < cell.right &&
          normalizedY >= cell.top &&
          normalizedY < cell.bottom) {
        return cell;
      }
    }
    return null;
  }

  @override
  String toString() => 'SplitLayout(${columns}x$rows, ${cells.length} cells, ${confidence.toStringAsFixed(2)})';
}

/// 一条分隔带在扫描轴上的位置。
class _Seam {
  const _Seam({required this.start, required this.end, required this.strength});

  final int start;
  final int end;
  final double strength;
}

/// 一条候选切线（硬切判据），带打分用的两个量。
class _Cut {
  const _Cut({required this.alongX, required this.at, required this.span, required this.contrast});

  /// true = 竖切（沿 X 扫），false = 横切（沿 Y 扫）。
  final bool alongX;

  /// 切线在扫描轴上的像素位置。
  final int at;

  /// 贯穿率：整条边上有多大比例的点在跳。
  final double span;

  /// 平均色差。
  final double contrast;

  /// 主切分候选排序用。贯穿率和色差都高才算好边。
  double get score => span * contrast;
}

/// 一格在扫描轴上的区间 `[start, end)`。
///
/// 单轴区间表示就够了，因为竖格和横格都只用自己那条轴说话：列区间给宽度，
/// 行区间给高度，交叉以后才是矩形。
class _Span {
  const _Span(this.start, this.end);

  final int start;
  final int end;
}

class _Rgb {
  const _Rgb(this.r, this.g, this.b);
  final double r;
  final double g;
  final double b;
}