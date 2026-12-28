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
    this.hardCutSpan = 0.62,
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

  /// 硬切边的「贯穿率」下限：一条边界上有多少比例的采样点，其两侧色差
  /// 超过 [hardCutStep] 才算「整条边都在跳」。
  ///
  /// 这是识别**无缝拼接**用的第二套判据。原判据找的是「整列都安静」的窄带，
  /// 而无边框拼接根本没有那条带 —— 两路画面直接硬切。实测同一张 1v1 连麦
  /// 截图：接缝处贯穿率 0.898、色差 56.6，而单人房里最强的竖边（门框、立柱、
  /// 墙角）贯穿率最高只到 0.577，色差最高 29.2。
  ///
  /// ## 为什么是 0.62，而不是 0.75
  ///
  /// 0.75 是按「干净的合成画面」标定的，没有把平台叠加层算进去。虎牙 PK
  /// 顶部有比分条、底部有礼物横幅、中间还有 VS 徽标遮住接缝，真正落在接缝
  /// 上的采样点只剩六七成 —— 画面确实是 1v1 分屏，却因为贯穿率 0.62~0.7
  /// 被直接挡掉，这正是「虎牙 PK 分屏识别不准」的主要来源。
  ///
  /// 另外，贯穿率的分母包含画幅黑边：4:3 内容放进 16:9 画布的上下黑条会把
  /// 真接缝稀释到 0.74 左右。
  ///
  /// 放宽到 0.62 的假阳性风险由三道闸兜底：
  /// - [hardCutContinuity] 要求跳变点连成一段（允许被叠层短暂打断）；
  /// - 色差按**跳变点**平均，不要求整条边每一行都跳；
  /// - 网格必须满足行列均衡（见 [_isRegularGrid]），「左 76% 游戏画面 +
  ///   右 24% UI 面板」这种非对等的边缘不会再被当成两位主播。
  final double hardCutSpan;

  /// 一条边界上的跳变点必须基本连成一段，不能是散点。
  ///
  /// 这是 [hardCutSpan] 之外的形态闸，挡的是「散点式高对比纹理」：书架、
  /// 格栅、密集的滚动字幕这类结构在整条边上一会儿跳一会儿不跳，贯穿率能
  /// 凑够 [hardCutSpan]，但它们显然不是两位主播的分界。
  ///
  /// ## 允许短暂断档
  ///
  /// 合成器会把比分、VS 徽标、礼物横幅直接压在接缝上，这些位置两侧色差
  /// 变小，跳变序列被切成两段。虎牙 1v1 PK 的 VS 徽标正好落在画面中间，
  /// 旧规则要求「最长连续段占跳变点 90%」会把整条真接缝判掉。
  ///
  /// 现在允许相邻跳变点之间最多断 [hardCutMaxGapShare]（默认 22% 采样点），
  /// 断档不超过它就仍然算同一段。真散点纹理的断档密集且长，聚不成一段。
  ///
  /// 取 0.85 而不是 1.0：真接缝的上下边缘可能各有一两个采样点落在渐变的
  /// 过渡上，那是抗锯齿，不是结构。
  static const double hardCutContinuity = 0.85;

  /// 计算连续性时允许桥接的最大断档（占采样点总数的比例）。
  ///
  /// 0.22 × 135 个采样点 ≈ 30 个采样点，在 480×270 的分析帧上约 60px：
  /// 竖屏 PK 的居中徽标横跨接缝时占比接近两成，留到 0.22 才能桥接；再大
  /// 会把两段互不相关的边缘拼成一条。
  static const double hardCutMaxGapShare = 0.22;

  /// 硬切边的色差下限（0-255）。和 [hardCutSpan] 必须同时满足：只看贯穿率
  /// 会把高对比的竖向纹理（例如舞台灯柱）认成边界，加上色差这道闸能挡掉。
  final double hardCutContrast;

  /// 单个采样点上「算一跳」的色差门槛。低于它的差异是画面内的渐变，不是
  /// 两块不同画面的分界。
  static const double hardCutStep = 25;

  /// 硬切边置信度的起点：贯穿率刚好等于 [hardCutSpan] 时给出这个值。
  ///
  /// 故意压在 `SplitLayout.isTrustworthy` 的 0.7 之下，留出一段拒绝区间：
  /// 刚擦过贯穿率闸的边界只用于让「PK 分屏」入口出现（用户可以自己在面板里
  /// 选通用预设），不足以直接拿矩形去裁剪。叠加 countBonus 后，单条接缝需要
  /// 贯穿率约 0.65 才够 0.7，对应「顶部计分条 + 底部礼物条 + 居中 VS 徽标」
  /// 这类真实叠层画面。
  ///
  /// 0.75 时代的假阳性（单人游戏画面贴 UI 面板）现在由网格均衡闸
  /// ([[_isRegularGrid]]) 直接拒绝，不再依赖把置信度起点压得很低来兜底。
  static const double hardCutTrustFloor = 0.64;

  /// 画幅黑边的亮度上限（0-255）。整块落在它以下、且一路贴到画面边缘的
  /// 区域是 letterbox 条，不是一格画面。
  static const double letterboxLuma = 16;

  /// 识别结果。`cells` 按「先上后下、先左后右」排列，且**不含**分隔带像素。
  SplitLayout? detect(Uint8List rgba, {required int width, required int height}) {
    if (width < 48 || height < 48) return null;
    if (rgba.lengthInBytes < width * height * 4) return null;

    final columnSeams = _findSeams(rgba, width: width, height: height, alongX: true, mainExtent: width);
    final rowSeams = _findSeams(rgba, width: width, height: height, alongX: false, mainExtent: height);

    // 先走「有分隔带」这条路。走得通就留着，但不再直接返回 —— 带子被打断
    // 或只认得出一道边缘时，硬切路径往往能找到更完整的分割。
    final layout = _layoutFrom(columnSeams, rowSeams, width: width, height: height);

    // 再试「无缝拼接」：两路画面直接硬切，中间连 1px 的带子都没有。原判据
    // 只找「整列都安静」的窄带，对这种布局必然返回 null —— 这是它的结构性
    // 盲区，也是「虎牙连麦房没有分屏入口」的真正原因。
    //
    // 两条路都跑：安静带可能只抓到一个无关的暗带，而真正的分屏边界是硬切。
    // 谁认出的格子多、更可信就用谁。硬切路径在黑边处理上另有修剪（见下面），
    // 不受安静带路径的排除规则影响。
    final hardCuts = _findHardCuts(rgba, width: width, height: height);
    // 硬切判据有个副作用：画幅黑边（4:3 内容放进 16:9 画布的上下黑条）本身
    // 就是「贯穿全宽 + 色差极大」的边界，不加处理会被切成「上黑条 / 画面 /
    // 下黑条」三格。有分隔带那条路径不受影响 —— 它对贴边的安静带另有排除，
    // 但这里的切点离边缘一个格子宽，排不到。所以只在硬切这条路上修剪。
    final columns = _trimLetterbox(
      rgba,
      hardCuts.columns,
      width: width,
      height: height,
      alongX: true,
      mainExtent: width,
    );
    final rows = _trimLetterbox(rgba, hardCuts.rows, width: width, height: height, alongX: false, mainExtent: height);
    final hardCutLayout = _layoutFrom(columns, rows, width: width, height: height);
    SplitLayout? gridLayout = layout;
    if (hardCutLayout != null &&
        (gridLayout == null ||
            hardCutLayout.cellCount > gridLayout.cellCount ||
            (hardCutLayout.cellCount == gridLayout.cellCount && hardCutLayout.confidence > gridLayout.confidence))) {
      gridLayout = hardCutLayout;
    }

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
  ///    （0.6 / 40 / 连续性 0.2），因为区域小、噪声占比高。同一侧里还会找
  ///    平行于主切分的边：它们覆盖「上方大格 + 下方两小格并排」以及
  ///    「一大格 + 右侧田字四格」这类布局（斗鱼 5 人 / 7 人连麦、抖音多人
  ///    PK 都会用到）。两种方向的子切线同时存在时，按行列交叉切成小网格。
  /// 3. **只落在一侧**：两侧都有子切线时整条放弃。那种形状说明这条「子切线」
  ///    其实是横贯整幅的内容边缘（桌沿、字幕条、地板线），不是合成器的格子
  ///    边界。单人房实测：把画面竖切一半后，左右两半各自都会切出同一道横线。
  /// 4. **格子均衡**：被切分那一侧的所有格子，宽高各自都要接近（最大/最小
  ///    不超过 [asymCellRatio]）。合成器按等分排版，参差的尺寸是画面内容边。
  /// 5. 结果至少 3 格才认 —— 两条切线只切出 2 格的话，那是硬切路径已经覆盖
  ///    过的情形，这里不重复下注，也顺手挡掉「一条竖边 + 无子切分」的误判。
  /// 6. 先裁掉画幅黑边再扫 —— 否则上下黑条会被当成一条横向主切分，把
  ///    「黑边 / 画面」认成两格（实测会破坏硬切路径已有的黑边用例）。
  SplitLayout? _detectAsymmetric(Uint8List rgba, {required int width, required int height}) {
    final List<int>? content = _contentRect(rgba, width: width, height: height);
    if (content == null) return null;
    final int cx0 = content[0], cy0 = content[1], cx1 = content[2], cy1 = content[3];
    final candidates = <_Cut>[
      ..._collectCuts(
        rgba,
        cx0,
        cy0,
        cx1,
        cy1,
        width: width,
        alongX: true,
        spanMin: _asymSpan,
        contrastMin: _asymContrast,
        continuityMin: _asymContinuity,
      ),
      ..._collectCuts(
        rgba,
        cx0,
        cy0,
        cx1,
        cy1,
        width: width,
        alongX: false,
        spanMin: _asymSpan,
        contrastMin: _asymContrast,
        continuityMin: _asymContinuity,
      ),
    ]..sort((a, b) => b.score.compareTo(a.score));
    if (candidates.isEmpty) return null;

    // 不直接返回第一条通过的候选：1+4 里「右侧两列之间的竖线」也贯穿全高，
    // 可能先被当成主切分，给出「左大格 + 右两列」的 3 格近似结果。把所有
    // 候选都走完，优先取格数更多的那个，和 detect() 里网格/非对称的取舍一致。
    SplitLayout? best;
    for (final cut in candidates) {
      final bool alongX = cut.alongX;
      // 主切分把内容区分成两块：沿 X 切是左右，沿 Y 切是上下。
      final List<int> a = alongX ? <int>[cx0, cy0, cut.at, cy1] : <int>[cx0, cy0, cx1, cut.at];
      final List<int> b = alongX ? <int>[cut.at, cy0, cx1, cy1] : <int>[cx0, cut.at, cx1, cy1];
      final List<_Cut> cutsAPerp = _collectCuts(
        rgba,
        a[0],
        a[1],
        a[2],
        a[3],
        width: width,
        alongX: !alongX,
        spanMin: _asymChildSpan,
        contrastMin: _asymChildContrast,
        continuityMin: _asymChildContinuity,
      );
      final List<_Cut> cutsBPerp = _collectCuts(
        rgba,
        b[0],
        b[1],
        b[2],
        b[3],
        width: width,
        alongX: !alongX,
        spanMin: _asymChildSpan,
        contrastMin: _asymChildContrast,
        continuityMin: _asymChildContinuity,
      );
      // 平行于主切分的子切线（只在一侧内部）：支持 1 大格 + 一侧并排小格，
      // 以及 1 大格 + 一侧田字小网格（斗鱼/抖音多人 PK 常见）。
      final List<_Cut> cutsAPar = _collectCuts(
        rgba,
        a[0],
        a[1],
        a[2],
        a[3],
        width: width,
        alongX: alongX,
        spanMin: _asymChildSpan,
        contrastMin: _asymChildContrast,
        continuityMin: _asymChildContinuity,
      );
      final List<_Cut> cutsBPar = _collectCuts(
        rgba,
        b[0],
        b[1],
        b[2],
        b[3],
        width: width,
        alongX: alongX,
        spanMin: _asymChildSpan,
        contrastMin: _asymChildContrast,
        continuityMin: _asymChildContinuity,
      );

      final List<List<int>> rectsA = _subdivideSide(a, mainAlongX: alongX, perpCuts: cutsAPerp, parCuts: cutsAPar);
      final List<List<int>> rectsB = _subdivideSide(b, mainAlongX: alongX, perpCuts: cutsBPerp, parCuts: cutsBPar);
      // 哪一侧切出来的东西真的像一格格画面，而不是大格内部的杂物。
      //
      // 以前这里有一条更粗的闸：「两侧都有垂直子切线 → 这道主切分贯穿整幅，
      // 是内容边缘」。它在 B 站 1+8 连麦上直接失效：大格那边有字幕条、监视器
      // 边框、话筒这些横向边，右列那边是四条真格子边，两侧都有切线，于是真
      // 边界被整条丢掉，整幅退回「单人」——设备实测 B 站多人连麦房因此只剩
      // 通用预设可选。
      //
      // 现在按**均匀性**分：格子由合成器等分排出来，宽高各自接近；大格内部
      // 的字幕条、横幅切出来的行高参差不齐。只有一侧成规整网格才认，两侧都
      // 成网格说明这是整幅的规则排版，交给网格路径去认（那边还有行列均衡闸）。
      final bool aGrid = _looksLikeCellGrid(rectsA);
      final bool bGrid = _looksLikeCellGrid(rectsB);
      if (!aGrid && !bGrid) continue;
      if (aGrid && bGrid) continue;
      final bool aSplit = aGrid;

      // 只取「成网格那一侧」的细分结果，另一侧整块保留。
      //
      // 不能把两侧的细分结果直接拼起来：大格那边虽然没被认成网格（格子不
      // 均匀），它的 `_subdivideSide` 仍然会按那些噪切分切出几块，拼进去就
      // 会把一格大画面拆成两条 —— B 站 1+8 实测就是这么多出「顶部 15% 一条」。
      final List<List<int>> rects = aSplit ? <List<int>>[...rectsA, b] : <List<int>>[a, ...rectsB];
      if (rects.length < 3) continue;
      if (rects.length > maxCells * maxCells) continue;

      // 结构闸一：切出多个格子的那一侧，本身必须占内容区足够大。
      // 单人房底部那条礼物/弹幕横幅（高 0.167）会被横切出 5 个「格子」——
      // 它是一条叠在画面上的 UI 带，不是一格连麦画面。
      final int sideExtent = alongX ? (aSplit ? a[2] - a[0] : b[2] - b[0]) : (aSplit ? a[3] - a[1] : b[3] - b[1]);
      final int mainAxisExtent = alongX ? (cx1 - cx0) : (cy1 - cy0);
      if (sideExtent < mainAxisExtent * _asymMinSideShare) continue;

      // 「同一侧的格子必须尺寸相近」这道闸已经并进 [_looksLikeCellGrid]：
      // 合成器是按等分排版的（1+3 实测三格高度 0.331 / 0.333 / 0.336），
      // 而画面里的零碎内容边切出来大小参差（单人房实测 0.152 ~ 0.265）。

      final SplitLayout layout = _layoutFromRects(
        rects,
        width: width,
        height: height,
        cuts: <_Cut>[cut, ...cutsAPerp, ...cutsBPerp, ...cutsAPar, ...cutsBPar],
      );
      if (best == null ||
          layout.cellCount > best.cellCount ||
          (layout.cellCount == best.cellCount && layout.confidence > best.confidence)) {
        best = layout;
      }
    }
    return best;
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

  /// 把主切分的一侧按子切线切成格子。
  ///
  /// 垂直于主切分的子切线把一侧切成多行（主切分竖直）或多列（主切分水平），
  /// 和以前一致；平行于主切分的子切线则把这一侧并排切开。两种同时存在时
  /// 按交叉位置组成小网格：比如「左大格 + 右侧田字四格」的右侧是 2 列 × 2 行，
  /// 单看任一方向都只能切出两格，合起来才是四个独立小窗。
  List<List<int>> _subdivideSide(
    List<int> rect, {
    required bool mainAlongX,
    required List<_Cut> perpCuts,
    required List<_Cut> parCuts,
  }) {
    // _partition 的 alongX 参数描述「切线方向」：true 是竖切线（切列），
    // false 是横切线（切行）。垂直于主切分的方向 = !mainAlongX。
    final List<List<int>> perp = _partition(rect, alongX: !mainAlongX, cuts: perpCuts);
    final List<List<int>> par = _partition(rect, alongX: mainAlongX, cuts: parCuts);
    if (perp.length == 1 && par.length == 1) return <List<int>>[rect];
    if (perp.length == 1) return par;
    if (par.length == 1) return perp;

    final List<List<int>> out = <List<int>>[];
    for (final row in perp) {
      for (final col in par) {
        final int x0 = math.max(row[0], col[0]);
        final int y0 = math.max(row[1], col[1]);
        final int x1 = math.min(row[2], col[2]);
        final int y1 = math.min(row[3], col[3]);
        if (x1 > x0 && y1 > y0) {
          out.add(<int>[x0, y0, x1, y1]);
        }
      }
    }
    return out.isEmpty ? <List<int>>[rect] : out;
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
  SplitLayout _layoutFromRects(
    List<List<int>> rects, {
    required int width,
    required int height,
    required List<_Cut> cuts,
  }) {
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
      final diffs = <double>[];
      final strongIndices = <int>[];
      final int lo = alongX ? x0 : y0;
      final int hi = alongX ? x1 : y1;
      for (var position = 2; position < extent - 2; position += step) {
        final int cross = (alongX ? y0 : x0) + position;
        final double d = _rectWindowColorDiff(
          rgba,
          width: width,
          alongX: alongX,
          fromA: at - window + 1,
          toA: at + 1,
          fromB: at + 1,
          toB: at + 1 + window,
          cross: cross,
          lo: lo,
          hi: hi,
        );
        if (d.isNaN) continue;
        samples++;
        diffs.add(d);
        if (d > hardCutStep) {
          strong++;
          strongIndices.add(samples - 1);
        }
      }
      if (samples == 0) continue;
      final double span = strong / samples;
      final double contrast = _meanOf(diffs);
      if (span < spanMin || contrast < contrastMin) continue;
      final double continuity = _clusteredContinuity(strongIndices, samples);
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

  /// 两个窗口在 [cross] 这一行/列上的平均颜色差（R/G/B 通道绝对差均值）。
  ///
  /// 灰度输入时与旧版的「平均亮度差」完全相等（三通道相同，权重和为 1），
  /// 所以所有按亮度标定的阈值都原样成立；但等亮不同色的两块画面（例如
  /// 深蓝 vs 深红的两路主播）现在也能分出来，旧版只看 luma 会当成同一画面。
  ///
  /// 窗口限制在 `[lo, hi)` 内。
  double _rectWindowColorDiff(
    Uint8List rgba, {
    required int width,
    required bool alongX,
    required int fromA,
    required int toA,
    required int fromB,
    required int toB,
    required int cross,
    required int lo,
    required int hi,
  }) {
    final int startA = math.max(lo, fromA);
    final int endA = math.min(hi, toA);
    final int startB = math.max(lo, fromB);
    final int endB = math.min(hi, toB);
    if (startA >= endA || startB >= endB) return double.nan;
    final a = _meanRgb(rgba, width: width, alongX: alongX, start: startA, end: endA, cross: cross);
    final b = _meanRgb(rgba, width: width, alongX: alongX, start: startB, end: endB, cross: cross);
    return ((a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs()) / 3;
  }

  _Rgb _meanRgb(
    Uint8List rgba, {
    required int width,
    required bool alongX,
    required int start,
    required int end,
    required int cross,
  }) {
    var r = 0.0, g = 0.0, b = 0.0;
    final int count = end - start;
    for (var cursor = start; cursor < end; cursor++) {
      final int offset = alongX ? (cross * width + cursor) : (cursor * width + cross);
      final int index = offset * 4;
      r += rgba[index];
      g += rgba[index + 1];
      b += rgba[index + 2];
    }
    return _Rgb(r / count, g / count, b / count);
  }

  double _meanOf(List<double> values) {
    if (values.isEmpty) return 0;
    var sum = 0.0;
    for (final value in values) {
      sum += value;
    }
    return sum / values.length;
  }

  /// 跳变点聚成一段的程度：允许相邻跳变点之间断开不超过
  /// [hardCutMaxGapShare] 的采样点，返回最大连续簇占全部跳变点的比例。
  double _clusteredContinuity(List<int> strongIndices, int samples) {
    if (strongIndices.isEmpty) return 0;
    final int maxGap = math.max(2, (samples * hardCutMaxGapShare).round());
    var best = 0;
    var clusterSize = 1;
    var previous = strongIndices.first;
    for (var i = 1; i < strongIndices.length; i++) {
      final int current = strongIndices[i];
      if (current - previous <= maxGap) {
        clusterSize++;
      } else {
        if (clusterSize > best) best = clusterSize;
        clusterSize = 1;
      }
      previous = current;
    }
    if (clusterSize > best) best = clusterSize;
    return best / strongIndices.length;
  }

  /// 一组矩形是不是「一格格画面」。
  ///
  /// 只要「切出多格 + 宽高各自接近」两条。和 [_subCellsUniform] 组合起来用，
  /// 是为了把「合成器等分排版出来的小格」和「大格内部的字幕条、监视器边框、
  /// 话筒杆切出来的零碎边」分开：前者均匀，后者参差。
  bool _looksLikeCellGrid(List<List<int>> rects) {
    if (rects.length < 2) return false;
    return _subCellsUniform(rects, alongX: true) && _subCellsUniform(rects, alongX: false);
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
  SplitLayout? _layoutFrom(List<_Seam> columnSeams, List<_Seam> rowSeams, {required int width, required int height}) {
    final xSpans = _spansFrom(columnSeams, mainExtent: width);
    final ySpans = _spansFrom(rowSeams, mainExtent: height);
    if (xSpans == null && ySpans == null) return null;

    final columns = xSpans ?? <_Span>[_Span(0, width)];
    final rows = ySpans ?? <_Span>[_Span(0, height)];
    final int columnCount = columns.length;
    final int rowCount = rows.length;
    if (columnCount * rowCount <= 1) return null;
    if (columnCount > maxCells || rowCount > maxCells) return null;
    if (!_isRegularGrid(columns, rows)) return null;
    return _buildLayout(columns, rows, width: width, height: height, seams: <_Seam>[...columnSeams, ...rowSeams]);
  }

  /// 网格是否「对等」：真实 PK / 连麦排版是按等分或对称队长位排的，
  /// 而单人画面里被当成边界的物件（游戏窗口贴着 UI 面板、门框偏在一侧）
  /// 切出来的格子大小参差不齐。
  ///
  /// - 两格（1v1 左右 / 上下）：两格尺寸比不超过 [gridBalanceRatio]。虎牙
  ///   1v1、斗鱼 1v1、抖音上下 PK 都是对半，擦边的门框几乎不可能刚好在 0.45~0.55。
  /// - 三格（虎牙队长居中 / 三人横排）：两侧必须等宽、中间不小于任一侧
  ///   （居中队长可以更宽，三人均分也放行）。
  /// - 四格及以上：同一轴上的格子尺寸比不超过 [gridBalanceRatio]。
  ///
  /// 非对称 1+3（大格 + 小格）不走这里，由 [_detectAsymmetric] 自己的结构闸
  /// 把关，不会因为这条规则被误杀。
  bool _isRegularGrid(List<_Span> columns, List<_Span> rows) {
    if (columns.length > 1 && !_isRegularAxis(columns)) return false;
    if (rows.length > 1 && !_isRegularAxis(rows)) return false;
    return true;
  }

  bool _isRegularAxis(List<_Span> spans) {
    final lengths = [for (final span in spans) span.end - span.start];
    if (lengths.length <= 1) return true;
    if (lengths.any((length) => length <= 0)) return false;
    if (lengths.length == 2) {
      return _ratio(lengths[0], lengths[1]) <= gridBalanceRatio;
    }
    if (lengths.length == 3) {
      // 对称三列：两侧尺寸相近，中间不能比两侧小（队长居中可以更大）。
      final double outerRatio = _ratio(lengths[0], lengths[2]);
      if (outerRatio > 1.35) return false;
      final int maxOuter = math.max(lengths[0], lengths[2]);
      return lengths[1] >= maxOuter * 0.85;
    }
    final int minLength = lengths.reduce(math.min);
    final int maxLength = lengths.reduce(math.max);
    return maxLength / minLength <= gridBalanceRatio;
  }

  static double _ratio(int a, int b) => a >= b ? a / b : b / a;

  /// 同一轴上最大 / 最小格子的允许比例。对半分的 1v1 两格比值是 1；留出
  /// 1.5 的余量给分隔带厚度与轻微不对称的排版。
  static const double gridBalanceRatio = 1.5;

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
  /// 竖边（门框、立柱、墙角）贯穿率最高 0.580、色差 25.4。贯穿率闸取 0.62
  /// （为平台计分条/徽标等叠层留余量）、色差闸取 34，普通单人画面两侧仍有
  /// 余量；擦边的「游戏画面贴 UI 面板」则由网格均衡闸拒绝。
  ///
  /// ## 它仍然可能假阳性
  ///
  /// 单人画面里如果有一条正好居中、对半分且贯穿全高的高对比建筑边缘，会被
  /// 认成接缝。这是单帧统计判据的固有代价，靠调用方的多帧投票与面板里的
  /// 「恢复整幅画面」兜底。
  ({List<_Seam> columns, List<_Seam> rows}) _findHardCuts(Uint8List rgba, {required int width, required int height}) {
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
      final diffs = <double>[];
      // 跳变采样点的位置列表，用于「允许短暂断档」的连续性判定。
      final strongIndices = <int>[];
      for (var position = 2; position < extent - 2; position += step) {
        final double d = _windowColorDiff(
          rgba,
          width: width,
          height: height,
          alongX: alongX,
          fromA: at - window + 1,
          toA: at + 1,
          fromB: at + 1,
          toB: at + 1 + window,
          cross: position,
        );
        if (d.isNaN) continue;
        samples++;
        diffs.add(d);
        if (d > hardCutStep) {
          strong++;
          strongIndices.add(samples - 1);
        }
      }
      if (samples == 0) continue;

      final double span = strong / samples;
      if (span < hardCutSpan) continue;
      // 色差用「最高的 60% 采样点的均值」：叠在接缝上的计分板/VS 徽标只占
      // 少数采样点，不会把真接缝拖到阈值以下；同时不像「只平均跳变点」那样
      // 受到阈值选择偏差影响（噪声台阶不会因为尾部样本凑过阈值就被认成边界）。
      final double contrast = _meanOf(diffs);
      if (contrast < hardCutContrast) continue;

      // 连续性闸：跳变要基本连成一段，允许被叠层短暂打断（见常量说明）。
      final double continuity = _clusteredContinuity(strongIndices, samples);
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

  /// 两个窗口的平均颜色差。窗口沿扫描轴分别延伸 `[fromA, toA)` 与
  /// `[fromB, toB)`，`cross` 是另一条轴上的采样位置。越界部分被裁掉；
  /// 任一窗口为空时返回 NaN。
  double _windowColorDiff(
    Uint8List rgba, {
    required int width,
    required int height,
    required bool alongX,
    required int fromA,
    required int toA,
    required int fromB,
    required int toB,
    required int cross,
  }) {
    final int limit = alongX ? width : height;
    final int startA = math.max(0, fromA);
    final int endA = math.min(limit, toA);
    final int startB = math.max(0, fromB);
    final int endB = math.min(limit, toB);
    if (startA >= endA || startB >= endB) return double.nan;
    final a = _meanRgb(rgba, width: width, alongX: alongX, start: startA, end: endA, cross: cross);
    final b = _meanRgb(rgba, width: width, alongX: alongX, start: startB, end: endB, cross: cross);
    return ((a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs()) / 3;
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
  double _quietScore(Uint8List rgba, {required int width, required int height, required bool alongX, required int at}) {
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

  _Rgb _neighborMean(Uint8List rgba, {required int width, required int height, required bool alongX, required int at}) {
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
    // 换算，刚好压在阈值上的硬切会低于 `SplitLayout.isTrustworthy` 的 0.7 ——
    // 明明认出来了，面板却退回通用预设，用户看到的是「识别没生效」。
    //
    // 这里把贯穿率线性映射到 [hardCutTrustFloor, ...]：过闸（hardCutSpan）
    // 的硬切从 0.64 起步，越接近 1 越可信。
    //
    // 门槛分工：贯穿率 + 色差 + 网格均衡负责**召回与形态**（对等排版才认），
    // 置信度负责**裁切质量**（被叠层遮掉太多、只剩一条擦线接缝时，入口可以
    // 出现，但面板给通用预设而不是切歪的矩形）。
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
