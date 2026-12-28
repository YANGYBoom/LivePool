import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/presentation/split_layout_detector.dart';

/// 分屏识别器的像素级验证。
///
/// 这里不用真截图 —— 真的是「解码帧里到底有没有分隔带」这个判据本身。
/// 合成的每一张图都对应一种真实的多人布局：
///
/// - 左右两格：最常见的 1v1 PK；
/// - 田字四格：斗鱼多方连麦；
/// - 三格横排：队长居中，两侧小画面；
/// - 整幅单人：必须返回 null，否则普通直播间会被误判成 PK 房；
/// - 纯色整幅：全黑/全白画面不能因为「整张都安静」就被切碎成格子；
/// - 无边框无缝拼接：已知盲区，写成测试固定住，避免以后误以为是回归。
///
/// ## 合成画面的规则
///
/// 每个格子里填的是确定性噪声 `((x*7 + y*11) % 80) - 40`。这个公式保证：
/// 固定 `x` 时 `y` 每步 +11（mod 80），固定 `y` 时 `x` 每步 +7，
/// 所以任意一行、任意一列都覆盖满 80 的周期，标准差约 23。
///
/// 这个标准差很关键：分隔判据要求 `1 - std/34 >= 0.86`，也就是 `std < 4.8`
/// 才算「安静」。23 远超阈值，所以格子内部任何一条线都不会被误认成隔带。
/// 换句话说，如果测试通过，那一定是黑带被认出来了，而不是噪声太温柔。
void main() {
  const detector = SplitLayoutDetector();

  group('多人布局能被识别出来', () {
    test('左右两格（1v1 PK）→ 2 格，横排', () {
      // 320×180，中间 8px 纯黑隔带。
      final frame = _paint(320, 180, (x, y) {
        if (x >= 156 && x < 164) return 0;
        return (x < 156 ? 60 : 150) + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 180);

      expect(layout, isNotNull);
      expect(layout!.columns, 2);
      expect(layout.rows, 1);
      expect(layout.cellCount, 2);
      expect(layout.isSplit, isTrue);
      expect(layout.isTrustworthy, isTrue);
      // 左格起于 0，右格结束后就是画面右边。
      expect(layout.cells[0].left, 0);
      expect(layout.cells[0].top, 0);
      expect(layout.cells[0].bottom, 1);
      expect(layout.cells[1].right, 1);
      // 两格宽度加起来约等于整宽（隔带被削掉，所以略小于 1）。
      final coverage = layout.cells.fold<double>(0, (sum, cell) => sum + cell.width);
      expect(coverage, closeTo(1, 0.05));
    });

    test('田字四格 → 4 格，行优先排序', () {
      final frame = _paint(320, 240, (x, y) {
        final vertical = x >= 156 && x < 164;
        final horizontal = y >= 116 && y < 124;
        if (vertical || horizontal) return 0;
        final leftSide = x < 156;
        final topSide = y < 116;
        final base = leftSide ? (topSide ? 40 : 90) : (topSide ? 150 : 200);
        return base + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 240);

      expect(layout, isNotNull);
      expect(layout!.columns, 2);
      expect(layout.rows, 2);
      expect(layout.cellCount, 4);
      expect(layout.isSplit, isTrue);
      expect(layout.isTrustworthy, isTrue);

      // 排序必须先按行再按列：左上、右上、左下、右下。
      expect(layout.cells.map((cell) => '${cell.row}${cell.column}').toList(), <String>['00', '01', '10', '11']);
      // index 和列表下标一致，面板可以直接拿 index 用。
      for (var i = 0; i < layout.cells.length; i++) {
        expect(layout.cells[i].index, i);
      }
    });

    test('三格横排（队长居中）→ 3 格，中间那格宽一倍', () {
      final frame = _paint(320, 180, (x, y) {
        if ((x >= 77 && x < 83) || (x >= 237 && x < 243)) return 0;
        final base = x < 77 ? 40 : (x < 243 ? 150 : 210);
        return base + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 180);

      expect(layout, isNotNull);
      expect(layout!.columns, 3);
      expect(layout.rows, 1);
      expect(layout.cellCount, 3);
      // 中间格（index 1）明显比两侧宽，这是队长布局的特征。
      expect(layout.cells[1].width, greaterThan(layout.cells[0].width));
      expect(layout.cells[1].width, greaterThan(layout.cells[2].width));
      expect(layout.cells[1].width, closeTo(0.5, 0.05));
    });

    test('分隔带纯白也算安静，不只是纯黑', () {
      // 白色分隔带：虎牙部分布局用白边 + 浅色描边，不是黑。
      final frame = _paint(320, 180, (x, y) {
        if (x >= 156 && x < 164) return 255;
        return (x < 156 ? 60 : 150) + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 180);

      expect(layout, isNotNull);
      expect(layout!.cellCount, 2);
    });

    test('无缝拼接（无边框）也能被认出来', () {
      // 左右两格确实不同（40 和 200），中间没有任何隔带，直接相邻。
      //
      // 这条以前写成「已知盲区 → null」，因为原判据只找「整列都安静」的窄带，
      // 而硬切根本没有那条带。代价很实在：无缝拼接恰恰是最常见的双人连麦
      // 形态（虎牙连麦、斗鱼双人），入口在那些房间里等于不存在。
      //
      // 现在由硬切边判据兜底：贯穿率 + 色差两道闸。这里合成画面的接缝贯穿
      // 全高、两侧色差 160，远高于阈值。
      final frame = _paint(320, 180, (x, y) => (x < 160 ? 40 : 200) + _grain(x, y));

      final layout = detector.detect(frame, width: 320, height: 180);

      expect(layout, isNotNull, reason: '无缝拼接不该再被认成单人房');
      expect(layout!.isSplit, isTrue);
      expect(layout.cellCount, 2);
      expect(layout.columns, 2);
      expect(layout.rows, 1);
      // 两格分界必须落在中间附近，偏太多说明认到了画面里的别处。
      expect(layout.cells[0].width, closeTo(0.5, 0.06));
      final coverage = layout.cells.fold<double>(0, (sum, cell) => sum + cell.width);
      expect(coverage, closeTo(1, 0.02), reason: '硬切不该在中间留下空隙');
    });

    test('无缝拼接的上下两格也能认出来', () {
      final frame = _paint(320, 240, (x, y) => (y < 120 ? 50 : 190) + _grain(x, y));

      final layout = detector.detect(frame, width: 320, height: 240);

      expect(layout, isNotNull);
      expect(layout!.rows, 2);
      expect(layout.cellCount, 2);
    });
  });

  group('单人画面不能被误判成多人', () {
    test('整幅有内容的单人画面 → null', () {
      // 没有任何隔带，但满屏都是内容。这种情况下如果识别出了格子，
      // 普通直播间就会凭空长出「只看一位」按钮。
      final frame = _paint(320, 180, (x, y) => 100 + _grain(x, y));

      expect(detector.detect(frame, width: 320, height: 180), isNull);
    });

    test('整幅纯色（全黑画面）→ null', () {
      // 全黑意味着每一列每一行都「安静」。判据必须靠厚度上限和边缘规则
      // 把整幅拒绝掉，而不是把它切成 4 个黑格子。
      final frame = _paint(320, 180, (x, y) => 0);

      expect(detector.detect(frame, width: 320, height: 180), isNull);
    });

    test('整幅纯白画面 → null', () {
      final frame = _paint(320, 180, (x, y) => 255);

      expect(detector.detect(frame, width: 320, height: 180), isNull);
    });

    test('贯穿全高但两侧色差不够的竖线不算硬切', () {
      // 同一个人在纯色背景前，背景有一道从左到右的亮度台阶：贯穿率很高，
      // 但两侧只差 12 级，属于同一个场景里的光影，不是两块画面。
      // 只靠贯穿率会在这里误判，所以色差是第二道闸。
      final frame = _paint(320, 180, (x, y) {
        final base = x < 160 ? 100 : 112; // 只差 12 级
        return base + _grain(x, y);
      });

      expect(detector.detect(frame, width: 320, height: 180), isNull);
    });

    test('画幅黑边不算分隔带', () {
      // 上下各 40px 黑边（4:3 内容放在 16:9 画布里），画面本体是单人。
      // 这两条黑边必须被当成画幅问题，不能被切出「上中下三格」。
      final frame = _paint(320, 180, (x, y) {
        if (y < 40 || y >= 140) return 0;
        return 100 + _grain(x, y);
      });

      expect(detector.detect(frame, width: 320, height: 180), isNull);
    });

    test('黑边里夹着真分屏时，只砍黑边不砍格子', () {
      // 上下各 24px 黑边，中间 132px 里是左右两块真画面（浅灰 60 / 深灰 200）。
      // 硬切判据会同时看到三条边界：黑边→画面、画面→画面、画面→黑边。
      // 前两条必须被修剪掉，中间那条必须留着 —— 否则这个房间会被判成
      // 「上黑条 / 左格 / 右格 / 下黑条」四格，裁出来的两格都带着黑边。
      final frame = _paint(320, 180, (x, y) {
        if (y < 24 || y >= 156) return 0;
        return (x < 160 ? 60 : 200) + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 180);
      expect(layout, isNotNull, reason: '黑边不该把真分屏一起吞掉');
      expect(layout!.rows, 1, reason: '黑边被砍掉以后只剩一行');
      expect(layout.columns, 2);
      expect(layout.cellCount, 2);
    });
  });

  group('退化输入', () {
    test('尺寸太小直接放弃', () {
      // 48 以下不分析：进房缩略图、占位图都在这条线以下。
      final tiny = _paint(32, 32, (x, y) => x * 8 % 255);
      expect(detector.detect(tiny, width: 32, height: 32), isNull);
    });

    test('缓冲长度不足直接放弃', () {
      final frame = _paint(320, 180, (x, y) => 100);
      // 少一个像素都要拒，宁可不认也不能越界读。
      final short = Uint8List(frame.lengthInBytes - 4);
      short.setRange(0, short.lengthInBytes, frame);
      expect(detector.detect(short, width: 320, height: 180), isNull);
    });

    test('宽度和高度为 0 不崩', () {
      expect(detector.detect(Uint8List(0), width: 0, height: 0), isNull);
    });
  });

  group('置信度', () {
    test('清晰的分隔带 → 可信任，能直接当裁剪矩形用', () {
      final frame = _paint(320, 240, (x, y) {
        final vertical = x >= 156 && x < 164;
        final horizontal = y >= 116 && y < 124;
        if (vertical || horizontal) return 0;
        final leftSide = x < 156;
        final topSide = y < 116;
        final base = leftSide ? (topSide ? 50 : 90) : (topSide ? 160 : 210);
        return base + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 240);

      expect(layout, isNotNull);
      expect(layout!.confidence, greaterThanOrEqualTo(0.7));
      expect(layout.isTrustworthy, isTrue);
    });

    test('模糊边界（弱对比）→ 要么不认，要么置信度偏低', () {
      // 隔带两侧只差 26 左右，刚好卡在 seamContrast 上。真实直播里的
      // 半透明分隔、渐隐边框就是这种。结果可以两边倒，但不能「高置信度地错」。
      final frame = _paint(320, 180, (x, y) {
        if (x >= 156 && x < 164) return 0;
        return (x < 156 ? 90 : 116) + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 180);
      if (layout != null) {
        expect(layout.isSplit, isTrue);
        expect(layout.cellCount, 2);
      }
    });
  });

  group('SplitCell 几何', () {
    test('四个角相加等于整幅', () {
      final frame = _paint(320, 240, (x, y) {
        if ((x >= 156 && x < 164) || (y >= 116 && y < 124)) return 0;
        final leftSide = x < 156;
        final topSide = y < 116;
        return (leftSide ? (topSide ? 40 : 90) : (topSide ? 150 : 200)) + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 240)!;

      double area(SplitCell cell) => cell.width * cell.height;
      final total = layout.cells.fold<double>(0, (sum, cell) => sum + area(cell));
      // 隔带被扣掉，所以总面积小于 1，但不该小于 0.85（隔带只占几个百分点）。
      expect(total, greaterThan(0.85));
      expect(total, lessThanOrEqualTo(1.0));

      // right / bottom 是算出来的，要和 left+width 严格一致。
      for (final cell in layout.cells) {
        expect(cell.right, closeTo(cell.left + cell.width, 1e-9));
        expect(cell.bottom, closeTo(cell.top + cell.height, 1e-9));
        expect(cell.centerX, closeTo(cell.left + cell.width / 2, 1e-9));
        expect(cell.centerY, closeTo(cell.top + cell.height / 2, 1e-9));
      }
    });

    test('归一化坐标全部落在 0-1 内', () {
      final frame = _paint(320, 180, (x, y) {
        if (x >= 156 && x < 164) return 0;
        return (x < 156 ? 60 : 150) + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 180)!;
      for (final cell in layout.cells) {
        expect(cell.left, inInclusiveRange(0, 1));
        expect(cell.top, inInclusiveRange(0, 1));
        expect(cell.right, inInclusiveRange(0, 1.0001));
        expect(cell.bottom, inInclusiveRange(0, 1.0001));
      }
    });

    test('格子相等性可比较，能当选中态用', () {
      const a = SplitCell(index: 0, row: 0, column: 0, left: 0, top: 0, width: 0.5, height: 1);
      const b = SplitCell(index: 0, row: 0, column: 0, left: 0, top: 0, width: 0.5, height: 1);
      const c = SplitCell(index: 1, row: 0, column: 1, left: 0.5, top: 0, width: 0.5, height: 1);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
    });
  });

  group('非对称布局：1 大格 + 一侧 N 小格', () {
    // 设备实测来源：B 站「陈姜姜」4 人连麦房，480×384 分析帧。
    // 左大格占宽 0.665，右侧叠 3 格（高 0.331 / 0.333 / 0.336）。
    // 网格模型认不出它 —— 右侧两条横向切线只存在于右列，整幅扫描找不到。
    test('1 大格 + 右侧 3 小格 → 4 格，右列三等分', () {
      final frame = _paint(320, 240, (x, y) {
        if (x < 200) return 40 + _grain(x, y);
        final band = y < 80 ? 220 : (y < 160 ? 130 : 60);
        return band + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 240);

      expect(layout, isNotNull, reason: '1+3 连麦必须能认出来，否则入口消失');
      expect(layout!.cellCount, 4);
      // 排序先上后下、先左后右：第 0 格是左边那一大格。
      expect(layout.cells[0].left, 0);
      expect(layout.cells[0].width, closeTo(0.625, 0.05));
      expect(layout.cells[0].height, 1);
      // 右列三格：宽度一致、高度各占三分之一。
      for (var i = 1; i < 4; i++) {
        expect(layout.cells[i].left, closeTo(0.625, 0.05));
        expect(layout.cells[i].width, closeTo(0.375, 0.05));
        expect(layout.cells[i].height, closeTo(1 / 3, 0.05));
      }
      expect(layout.cells[1].top, 0);
      expect(layout.cells[3].bottom, 1);
    });

    test('主切分贯穿率偏弱（相邻两格亮度接近）时仍认得出', () {
      // 真实画面里相邻两格常常都是室内人像，亮度差只有 20~30，主切分
      // 覆盖不到整条边（设备实测贯穿率 0.51）。硬切路径的门槛是 0.75，
      // 这类布局会被它放过，靠非对称路径兜住。
      // 这里让「左格 / 右上格」亮度接近，主切分只有下面三分之二在跳。
      final frame = _paint(320, 240, (x, y) {
        if (x < 200) return 100 + _grain(x, y);
        final band = y < 80 ? 110 : (y < 160 ? 210 : 60);
        return band + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 240);

      expect(layout, isNotNull, reason: '主切分弱不代表不是分屏');
      expect(layout!.cellCount, 4);
    });

    test('同侧格子大小参差不齐 → 不按非对称布局认', () {
      // 画面里的零碎内容边（桌沿、横幅）切出来的格子大小不一。
      // 合成器排版是等分的，所以这种形状不算分屏 —— 只剩网格路径的
      // 「左 / 右」两格结果，而不是凭空多出几格。
      final frame = _paint(320, 240, (x, y) {
        if (x < 200) return 40 + _grain(x, y);
        final band = y < 40 ? 220 : (y < 120 ? 130 : 60);
        return band + _grain(x, y);
      });

      final layout = detector.detect(frame, width: 320, height: 240);

      expect(layout?.cellCount ?? 0, lessThan(4), reason: '不等分的切分不能当成连麦格子');
    });
  });
  group('平台叠层与颜色差异（虎牙/斗鱼/抖音 PK 实测形态）', () {
    test('虎牙 1v1 PK：顶部计分条 + 居中 VS 徽标 + 底部礼物条仍认成两格', () {
      // 480×270 的 16:9 合成画面，无分隔带硬切。顶部 24px 计分条、底部 24px
      // 礼物条横贯全宽，中间 30px 高的 VS 徽标把接缝打断。旧判据要求整条边
      // 连续跳变且贯穿率 >= 0.75，这种直播间会被判成单人房 —— 入口不出现。
      final frame = _paintRgb(480, 270, (x, y) {
        if (y < 24 || y >= 246) return const _Rgb3(22, 22, 30);
        if (x >= 220 && x < 260 && y >= 120 && y < 150) return const _Rgb3(245, 200, 50);
        final base = x < 240 ? const _Rgb3(50, 120, 190) : const _Rgb3(190, 90, 60);
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 480, height: 270);

      expect(layout, isNotNull, reason: '带平台叠层的虎牙 1v1 PK 不该被认成单人房');
      expect(layout!.isSplit, isTrue);
      expect(layout.cellCount, 2);
      expect(layout.cells[0].width, closeTo(0.5, 0.05));
      expect(layout.cells[1].width, closeTo(0.5, 0.05));
      expect(layout.isTrustworthy, isTrue, reason: '置信度要够裁切，否则面板退回通用预设');
    });

    test('等亮但不同色的两路画面也能认出（旧版只看亮度会漏）', () {
      // 左深蓝、右深红：亮度只差约 8 级，但颜色差 66。旧判据只看 luma，
      // 会把这种 PK 房当成整幅同一画面。
      final frame = _paintRgb(320, 180, (x, y) {
        final base = x < 160 ? const _Rgb3(40, 42, 140) : const _Rgb3(140, 42, 40);
        return _shift(base, _grain(x, y) ~/ 2);
      });

      final layout = detector.detect(frame, width: 320, height: 180);

      expect(layout, isNotNull);
      expect(layout!.cellCount, 2);
    });

    test('上下 PK（竖屏抖音/快手形态）+ 居中横条 → 2 行', () {
      final frame = _paintRgb(270, 480, (x, y) {
        if (x >= 110 && x < 160 && y >= 220 && y < 260) return const _Rgb3(245, 200, 50);
        final base = y < 240 ? const _Rgb3(70, 110, 150) : const _Rgb3(180, 130, 90);
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 270, height: 480);

      expect(layout, isNotNull);
      expect(layout!.rows, 2);
      expect(layout.cellCount, 2);
    });

    test('田字四格带顶部计分条与中央连接徽标仍认成 4 格', () {
      final frame = _paintRgb(480, 270, (x, y) {
        if (y < 20) return const _Rgb3(24, 24, 30);
        if (x >= 226 && x < 254 && y >= 122 && y < 148) return const _Rgb3(240, 200, 60);
        final left = x < 240;
        final top = y < 135;
        final base = left
            ? (top ? const _Rgb3(50, 100, 170) : const _Rgb3(170, 80, 50))
            : (top ? const _Rgb3(190, 70, 90) : const _Rgb3(90, 140, 90));
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 480, height: 270);

      expect(layout, isNotNull);
      expect(layout!.cellCount, 4);
      expect(layout.columns, 2);
      expect(layout.rows, 2);
    });

    test('虎牙队长居中三列（1+1+1）+ 顶部计分条 + 居中徽标 → 3 格', () {
      // 左小格 0..120、中间队长 120..360、右小格 360..480；顶部计分条遮住
      // 三列上部，中间的 PK 徽标同时压住两条接缝。
      final frame = _paintRgb(480, 270, (x, y) {
        if (y < 22) return const _Rgb3(22, 22, 30);
        if (x >= 228 && x < 252 && y >= 122 && y < 148) return const _Rgb3(245, 200, 50);
        final base = x < 120
            ? const _Rgb3(70, 110, 180)
            : x < 360
            ? const _Rgb3(180, 110, 70)
            : const _Rgb3(80, 160, 110);
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 480, height: 270);

      expect(layout, isNotNull);
      expect(layout!.cellCount, 3);
      expect(layout.columns, 3);
      expect(layout.isTrustworthy, isTrue);
      expect(layout.cells[1].width, closeTo(0.5, 0.08));
    });

    test('1 大格 + 右侧田字四格（斗鱼 5 人连麦）→ 5 格', () {
      // 左半是主画面，右半按 2 列 × 2 行排四个小窗。只看垂直或水平方向
      // 都只能把右侧分成两格，合起来才是五个独立格位。
      final frame = _paintRgb(480, 270, (x, y) {
        if (x < 240) {
          return _shift(const _Rgb3(50, 90, 150), _grain(x, y));
        }
        final right = x < 360;
        final top = y < 135;
        final base = right
            ? (top ? const _Rgb3(220, 90, 70) : const _Rgb3(160, 70, 180))
            : (top ? const _Rgb3(80, 180, 100) : const _Rgb3(200, 170, 60));
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 480, height: 270);

      expect(layout, isNotNull, reason: '5 人连麦的田字侧栏不该被漏掉');
      expect(layout!.cellCount, 5);
      expect(layout.isTrustworthy, isTrue);
      // 第一格是左侧大格，右边四格各占宽 1/4、高 1/2。
      expect(layout.cells[0].width, closeTo(0.5, 0.05));
      expect(layout.cells[0].height, 1);
      for (var i = 1; i < 5; i++) {
        expect(layout.cells[i].width, closeTo(0.25, 0.06));
        expect(layout.cells[i].height, closeTo(0.5, 0.06));
      }
    });

    test('1 大格 + 右侧 2 列 × 4 行（B 站多人连麦）→ 9 格', () {
      // 设备实测来源：B 站多人连麦房，480×341 分析帧。左大格占宽 0.5，右侧
      // 排了 2 列 × 4 行共八个小窗，格子之间是细细的亮线而不是黑带。
      //
      // 这张图专门固定住旧实现的两个失效点：
      // 1. 大格自带一条字幕带（高 8%，离上边缘 19%，这个位置才会真的被扫成
      //    一条子切线：太贴边的话属于画幅黑边，扫描直接跳过）。
      //    旧规则「两侧都有垂直子切线就放弃」于是把这条真边界整条丢掉，
      //    整个房间退回单人，用户只能对着九个通用预设猜。
      // 2. 大格那侧的噪切分不能拼进结果 —— 否则一格大画面会被拆成
      //    「顶部一条 + 剩下大半条」两格。
      final frame = _paintRgb(480, 360, (x, y) {
        if (x < 240) {
          final base = y >= 70 && y < 100 ? const _Rgb3(225, 120, 135) : const _Rgb3(45, 70, 120);
          return _shift(base, _grain(x, y));
        }
        final column = x < 360 ? 0 : 1;
        final row = y < 90
            ? 0
            : y < 180
            ? 1
            : y < 270
            ? 2
            : 3;
        const colors = <_Rgb3>[
          _Rgb3(220, 90, 70),
          _Rgb3(80, 180, 100),
          _Rgb3(160, 70, 180),
          _Rgb3(200, 170, 60),
          _Rgb3(70, 150, 210),
          _Rgb3(230, 200, 90),
          _Rgb3(120, 120, 220),
          _Rgb3(90, 200, 170),
        ];
        return _shift(colors[row * 2 + column], _grain(x, y));
      });

      final layout = detector.detect(frame, width: 480, height: 360);

      expect(layout, isNotNull, reason: 'B 站 1+8 连麦必须能认出来，否则分屏里没有真格子可选');
      expect(layout!.cellCount, 9, reason: '一格大画面 + 八个小窗，不能被拆成 10 格');
      expect(layout.isTrustworthy, isTrue);
      // 第 0 格是左侧大格：整幅高、半幅宽，字幕带不该把它切成两条。
      expect(layout.cells[0].left, 0);
      expect(layout.cells[0].top, 0);
      expect(layout.cells[0].width, closeTo(0.5, 0.05));
      expect(layout.cells[0].height, 1);
      // 右侧八格：宽四分之一、高四分之一。
      for (var i = 1; i < 9; i++) {
        expect(layout.cells[i].left, greaterThanOrEqualTo(0.45));
        expect(layout.cells[i].width, closeTo(0.25, 0.05));
        expect(layout.cells[i].height, closeTo(0.25, 0.05));
      }
    });

    test('上方大格 + 下方两小格并排（反向 1+2）→ 3 格', () {
      // 抖音/快手三人 PK 常见构图：主画面占上半幅，下半幅左右并排两位。
      // 主切分是横向的，下方那条竖切线平行于主切分 —— 旧实现只找垂直
      // 子切线，会把下半幅当成一整格。
      final frame = _paintRgb(320, 480, (x, y) {
        // 用棋盘噪声：默认 grain 的 x 相位差会在上半幅凭空造出一条
        // 「竖直硬切」，把这张图变成 2×2 而不是 1+2。
        final n = (x + y).isEven ? 18 : -18;
        if (y < 240) {
          return _shift(const _Rgb3(60, 110, 170), n);
        }
        final base = x < 160 ? const _Rgb3(200, 110, 70) : const _Rgb3(90, 160, 100);
        return _shift(base, n);
      });

      final layout = detector.detect(frame, width: 320, height: 480);

      expect(layout, isNotNull);
      expect(layout!.cellCount, 3);
      expect(layout.cells[0].height, closeTo(0.5, 0.06));
      expect(layout.cells[0].width, 1);
      expect(layout.cells[1].width, closeTo(0.5, 0.06));
      expect(layout.cells[2].width, closeTo(0.5, 0.06));
    });

    test('2×4 八人页面（斗鱼 8 人连麦）→ 8 格', () {
      final frame = _paintRgb(480, 270, (x, y) {
        final col = x < 120
            ? 0
            : x < 240
            ? 1
            : x < 360
            ? 2
            : 3;
        final row = y < 135 ? 0 : 1;
        final base = (col + row).isEven ? const _Rgb3(60, 80, 150) : const _Rgb3(210, 140, 70);
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 480, height: 270);

      expect(layout, isNotNull, reason: '8 人宫格连麦不能因为格数多就漏检');
      expect(layout!.cellCount, 8);
      expect(layout.columns, 4);
      expect(layout.rows, 2);
    });

    test('非对等的竖边（单人游戏画面贴着 UI 面板）不再认成两格', () {
      // 设备实测的单人游戏房误判：游戏画面占左 76%，右侧是阵容面板。
      // 旧判据把它当成 1v1 分屏；网格均衡闸要求两格尺寸相近，必须拒绝。
      final frame = _paintRgb(320, 180, (x, y) {
        final base = x < 243 ? const _Rgb3(60, 90, 140) : const _Rgb3(200, 190, 170);
        return _shift(base, _grain(x, y));
      });

      final layout = detector.detect(frame, width: 320, height: 180);

      expect(layout, isNull, reason: '76%/24% 的单人房边缘不是对等的两格 PK');
    });
  });
}

/// 把 `(x, y) -> 灰度` 画成 RGBA 缓冲。
///
/// 灰度三通道填同一个值：判别只看 luma，三通道一致意味着结果是确定的，
/// 不会被某个通道的抖动干扰。
Uint8List _paint(int width, int height, int Function(int x, int y) luma) {
  final data = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final value = luma(x, y).clamp(0, 255).toInt();
      final offset = (y * width + x) * 4;
      data[offset] = value;
      data[offset + 1] = value;
      data[offset + 2] = value;
      data[offset + 3] = 255;
    }
  }
  return data;
}

/// 确定性噪声，范围 -40..39，标准差约 23。
///
/// 用确定性公式而不是 `math.Random`：测试失败时能复现同一张图，
/// 不需要靠种子碰运气。
int _grain(int x, int y) => (x * 7 + y * 11) % 80 - 40;

/// 把 `(x, y) -> RGB` 画成 RGBA 缓冲（颜色判据用）。
Uint8List _paintRgb(int width, int height, _Rgb3 Function(int x, int y) rgb) {
  final data = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final value = rgb(x, y);
      final offset = (y * width + x) * 4;
      data[offset] = value.r.clamp(0, 255).toInt();
      data[offset + 1] = value.g.clamp(0, 255).toInt();
      data[offset + 2] = value.b.clamp(0, 255).toInt();
      data[offset + 3] = 255;
    }
  }
  return data;
}

_Rgb3 _shift(_Rgb3 base, int delta) => _Rgb3(base.r + delta, base.g + delta, base.b + delta);

class _Rgb3 {
  const _Rgb3(this.r, this.g, this.b);
  final int r;
  final int g;
  final int b;
}
