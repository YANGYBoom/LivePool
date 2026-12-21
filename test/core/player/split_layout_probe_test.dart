import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/screenshot/player_screenshot.dart';
import 'package:media_core/screenshot/screenshot_format.dart';
import 'package:livepool/core/player/presentation/split_layout_detector.dart';
import 'package:livepool/core/player/presentation/split_layout_probe.dart';

/// 取帧探测的失败路径。
///
/// 这里测的不是「识别得准不准」（那是 split_layout_detector_test.dart 的活），
/// 而是「取不到帧的时候会不会炸」。这条链路要跨三个平台、两种取帧路由，
/// 每一种失败都必须落成一个状态值，而不是一个未捕获异常 —— 它跑在进房后的
/// `onPlaying` 回调里，抛出去会跟着播放状态机一起抖。
///
/// ## 箭头闭包的坑（写这些用例时踩到的真问题）
///
/// 直接写 `capture: () async => throw StateError(...)` 或
/// `capture: () async => PlayerScreenshot(...)` 都会失败，报
/// `detail == 'capture: _TypeError'`，真实的 `StateError` 被吞掉。
///
/// 原因是推断：这两种箭头体推断出来的运行时函数类型分别是
/// `Future<Never>` 和 `Future<PlayerScreenshot>` —— **非可空**，
/// 与字段声明的 `Future<PlayerScreenshot?>` 不是同一个类型。Dart 在**调用**处
/// 插的类型检查于是抛 `_TypeError`，业务异常根本没机会被 catch 拿到。
///
/// 所以下面每条用例都用局部函数显式标注返回类型。生产代码不受影响：它里面有
/// `return null` 那条分支，推断出来本来就是可空类型。
void main() {
  const SplitLayoutDetector detector = SplitLayoutDetector();

  group('取帧失败 → 状态化，不抛异常', () {
    test('取帧返回 null：undecodable', () async {
      Future<PlayerScreenshot?> capture() async => null;
      final result = await SplitLayoutProbe(capture: capture).run();
      expect(result.status, SplitProbeStatus.undecodable);
      expect(result.layout, isNull);
      expect(result.isSplit, isFalse);
      expect(result.detail, 'no bytes');
    });

    test('取帧返回空字节：同样是 undecodable', () async {
      Future<PlayerScreenshot?> capture() async =>
          PlayerScreenshot(bytes: Uint8List(0), format: ScreenshotFormat.png);
      final result = await SplitLayoutProbe(capture: capture).run();
      expect(result.status, SplitProbeStatus.undecodable);
    });

    test('取帧抛异常：failed，且异常不外泄', () async {
      Future<PlayerScreenshot?> capture() async => throw StateError('engine gone');
      final result = await SplitLayoutProbe(capture: capture).run();
      // 关键：这里没有 expect(throws...)。run() 的契约是不抛。
      expect(result.status, SplitProbeStatus.failed);
      expect(
        result.detail,
        contains('StateError'),
        reason: '真实异常类型必须活下来，不能被类型转换盖成 _TypeError',
      );
    });

    test('字节不是图片：解码失败 → failed，不是崩溃', () async {
      Future<PlayerScreenshot?> capture() async =>
          PlayerScreenshot(bytes: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]), format: ScreenshotFormat.png);
      final result = await SplitLayoutProbe(capture: capture).run();
      // 引擎报的格式和实际字节不一致是真会发生的（有的后端把裸帧当 png 报）。
      expect(result.status, SplitProbeStatus.failed);
      expect(result.detail, contains('decode'));
    });

    test('取帧超时：当成 null 处理，不挂住进房流程', () async {
      Future<PlayerScreenshot?> capture() => Future<PlayerScreenshot?>.delayed(
        const Duration(seconds: 30),
        () => null,
      );
      // 内部超时是 4 秒，所以这条要跑 4 秒左右。重点是「会返回」，
      // 不是「多快返回」。
      final result = await SplitLayoutProbe(capture: capture).run();
      expect(result.status, SplitProbeStatus.undecodable);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('探测结果的状态语义', () {
    test('idle 是「还没跑」：不算多人也不算失败', () {
      const result = SplitProbeResult.idle();
      expect(result.status, SplitProbeStatus.idle);
      expect(result.isPending, isTrue);
      expect(result.isSplit, isFalse);
    });

    test('single 是「确认单人」：和 idle 必须能分开', () {
      // 这两个状态在界面上看起来一样（都不显示按钮），但语义完全不同：
      // idle 是「还不知道」，single 是「数过了，就一个人」。
      const idle = SplitProbeResult.idle();
      const single = SplitProbeResult.single(width: 480, height: 270);
      expect(idle.isPending, isTrue);
      expect(single.isPending, isFalse);
      expect(single.status, SplitProbeStatus.single);
    });

    test('split 携带的 layout 可直接用，尺寸一并记下', () {
      final layout = detector.detect(_twoCellFrame(), width: 320, height: 180);
      expect(layout, isNotNull);
      final result = SplitProbeResult.split(layout!, width: 320, height: 180);
      expect(result.isSplit, isTrue);
      expect(result.layout!.cellCount, 2);
      expect(result.width, 320);
      expect(result.height, 180);
      // 默认路由是引擎帧：没有黑边，坐标就是画面坐标。
      expect(result.source?.isEngine, isTrue);
    });

    test('failed 与 undecodable 都带原因，便于日志定位', () {
      expect(const SplitProbeResult.failed('capture: TimeoutException').detail, contains('TimeoutException'));
      expect(const SplitProbeResult.undecodable('codec returned no pixels').detail, isNotNull);
    });
  });

  group('探测器的可调参数', () {
    test('maxAnalysisWidth 只影响分析分辨率，不改变判据', () {
      // 同一个布局、不同分析分辨率都该认出 2 格。分隔带按比例缩放，判据里
      // 全部是比例（maxSeamShare / minCellShare）而不是像素数，所以缩放安全。
      final layout = detector.detect(_twoCellFrame(), width: 320, height: 180);
      expect(layout!.cellCount, 2);

      final half = detector.detect(_twoCellFrame(width: 160, height: 90), width: 160, height: 90);
      // 160×90 时 8px 隔带只剩 4px，仍在 minSeamPixels 之上。
      expect(half?.cellCount, 2);
    });
  });

  group('坐标重映射：表面帧的黑边不能带进裁剪矩形', () {
    test('引擎帧原样使用：坐标就是画面坐标', () {
      final layout = detector.detect(_twoCellFrame(), width: 320, height: 180)!;
      final result = SplitProbeResult.split(layout, width: 320, height: 180);
      expect(result.source?.isEngine, isTrue);
      expect(result.layout!.cells.first.left, layout.cells.first.left);
      expect(result.layout!.cells.last.right, closeTo(1.0, 0.01));
    });

    test('表面帧的格子被搬进画面本体坐标', () {
      // 模拟一块 16:9 截图里放了 4:3 的画面：左右各 12.5% 黑边。
      final layout = detector.detect(_twoCellFrame(), width: 320, height: 180)!;
      final rebased = rebaseSplitLayout(layout, left: 0.125, right: 0.125);
      expect(rebased.cells.first.left, closeTo(0, 1e-9));
      expect(rebased.cells.first.left + rebased.cells.first.width, lessThan(0.5));
      expect(rebased.cells.last.left + rebased.cells.last.width, closeTo(1, 1e-9));
      // 上下没有黑边，纵向坐标不该被动。
      expect(rebased.cells.first.top, layout.cells.first.top);
      expect(rebased.cells.first.height, layout.cells.first.height);
    });

    test('重映射后每格都仍是合法裁剪矩形', () {
      // 这是「先算两条边、再由边推宽度」的原因：各自独立换算会让贴边的右格
      // 变成 right=1.0031，SplitRegion.isValid 判假，裁剪静默失效。
      final layout = detector.detect(_twoCellFrame(), width: 320, height: 180)!;
      for (final insets in <List<double>>[
        <double>[0.125, 0.125, 0, 0],
        <double>[0, 0, 0.2, 0.2],
        <double>[0.1, 0.1, 0.1, 0.1],
      ]) {
        final rebased = rebaseSplitLayout(
          layout,
          left: insets[0],
          top: insets[2],
          right: insets[1],
          bottom: insets[3],
        );
        for (final cell in rebased.cells) {
          expect(cell.left, greaterThanOrEqualTo(0));
          expect(cell.top, greaterThanOrEqualTo(0));
          expect(cell.left + cell.width, lessThanOrEqualTo(1.0001), reason: 'insets=$insets cell=$cell');
          expect(cell.top + cell.height, lessThanOrEqualTo(1.0001), reason: 'insets=$insets cell=$cell');
          expect(cell.width, greaterThan(0));
          expect(cell.height, greaterThan(0));
        }
      }
    });

    test('无黑边时返回原对象，不引入浮点抖动', () {
      // 恒等重映射里每格都过一遍 (x-0)/1，会产生 1e-17 级误差，
      // 让 SplitRegion 的 == 在应该相等的时候判不等。所以必须返回原对象。
      final layout = detector.detect(_twoCellFrame(), width: 320, height: 180)!;
      final same = rebaseSplitLayout(layout);
      expect(identical(same, layout), isTrue);
    });
  });

  group('问得太早 → 重试（设备实测的时序缺陷）', () {
    // 真实日志里三行落在同一毫秒：
    //   [room] onPlaying=true probeStatus=idle
    //   [room] splitProbe start
    //   [room] capture: shot=null
    // 画面刚下第一帧时 RepaintBoundary 可能还没完成第一次布局，取不到帧不是
    // 「设备截不了图」，是「问得太早」。这组用例把重试的边界钉住。
    //
    // 这一组注入 `_fakeDecode` 而不是真的走 `decodeRgba`：要看的是「什么时候
    // 再问一次」，不是「引擎 codec 能不能解 PNG」。真解码会让时序用例依赖
    // flutter_tester 的图片管线，又慢又脆，而且遮蔽掉真正想盯的边界。
    // 取帧返回 null 的那几步仍然走完整链路（null 在解码之前就返回了）。

    test('前两次拿不到帧，第三次拿到 → 用后者的结论', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        // 前两次返回 null（widget 还没挂好），第三次给出两格画面。
        if (calls < 3) return null;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      final result = await probeSplitWithRetry(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: true)),
        backoff: Duration.zero,
      );

      expect(calls, 3, reason: '拿到帧就该停，不该继续试');
      expect(result.status, SplitProbeStatus.split);
      expect(result.isSplit, isTrue);
    });

    test('一直拿不到帧 → 试满次数后返回最后一次结果', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return null;
      }

      final result = await probeSplitWithRetry(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: true)),
        maxAttempts: 4,
        backoff: Duration.zero,
      );

      expect(calls, 4);
      expect(result.status, SplitProbeStatus.undecodable);
    });

    test('第一次就认出单人画面 → 不重试', () async {
      // single 是确定性结论，再试一次只会白花 400ms。
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      final result = await probeSplitWithRetry(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: false)),
        backoff: Duration.zero,
      );

      expect(calls, 1, reason: '单人画面是确定答案，不该重试');
      expect(result.status, SplitProbeStatus.single);
    });

    test('拿到帧但解不出像素 → 也算没准备好，继续重试', () async {
      // 「拿到帧」和「拿到像素」是两件事：codec 刚初始化时可能吐出它自己都
      // 还认不出的字节。这种情况和设备不支持截图一样，都值得再问一次。
      var captures = 0;
      var decodes = 0;
      Future<PlayerScreenshot?> capture() async {
        captures++;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      Future<DecodedFrame?> decode(Uint8List bytes, {required int maxWidth}) async {
        decodes++;
        // 前两次 codec 还没就绪，给不出像素。
        if (decodes < 3) return null;
        return _fakeFrame(split: true);
      }

      final result = await probeSplitWithRetry(
        probe: SplitLayoutProbe(capture: capture, decode: decode),
        backoff: Duration.zero,
      );

      expect(captures, 3);
      expect(decodes, 3);
      expect(result.status, SplitProbeStatus.split);
    });

    test('取消后不再继续', () async {
      var calls = 0;
      var cancelled = false;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        cancelled = true; // 第一次之后就被取消（模拟房间已经关掉）
        return null;
      }

      final result = await probeSplitWithRetry(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: true)),
        isCancelled: () => cancelled,
        backoff: Duration.zero,
      );

      expect(calls, 1, reason: '取消之后不该再进第二次');
      expect(result.status, SplitProbeStatus.undecodable);
    });

    test('抛异常也算确定性结论，不重试', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        throw StateError('engine gone');
      }

      final result = await probeSplitWithRetry(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: true)),
        backoff: Duration.zero,
      );

      expect(calls, 1);
      expect(result.status, SplitProbeStatus.failed);
    });
  });

  group('等画面稳定（设备实测的过渡帧误判）', () {
    // 真实日志：onPlaying=true 之后 0.7 秒就出了 split 结论，而那个房间只有
    // 一位主播。刚起播的几百毫秒里游戏窗口还没铺满，左右明暗差极大，判据
    // 忠实地把「深色桌面 / 亮色窗口」当成两位主播的分界。
    //
    // 这组用例钉的是「连取两帧、差别够大就继续等」这条规则。

    test('两帧几乎一样 → 立刻认为稳定', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      var checks = 0;
      await waitForStableFrame(
        capture: capture,
        decode: _fakeDecode(split: false),
        interval: Duration.zero,
        onCheck: (_) => checks++,
      );

      // 第一次只建立基线，第二次比较后判定「没变」。
      expect(calls, 2);
      expect(checks, 2);
    });

    test('画面一直在变 → 试满次数后放手，不卡住进房流程', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: Uint8List.fromList(<int>[calls]), format: ScreenshotFormat.png);
      }

      // 每次解码都返回内容完全不同的帧，模拟布局持续重排。
      Future<DecodedFrame?> decode(Uint8List bytes, {required int maxWidth}) async {
        final Uint8List rgba = Uint8List(160 * 90 * 4);
        final int seed = bytes.isEmpty ? 0 : bytes.first;
        for (var i = 0; i < rgba.length; i += 4) {
          final int v = (seed * 37 + i) % 256;
          rgba[i] = v;
          rgba[i + 1] = v;
          rgba[i + 2] = v;
          rgba[i + 3] = 255;
        }
        return DecodedFrame(rgba: rgba, width: 160, height: 90);
      }

      await waitForStableFrame(
        capture: capture,
        decode: decode,
        maxChecks: 3,
        interval: Duration.zero,
      );

      expect(calls, 3, reason: '试满次数就该放手，不能无限等');
    });

    test('取不到帧时不误判成稳定', () async {
      // 拿不到帧意味着「还没画出来」，绝不能当成「画面没变所以稳定」——
      // 那会把探测直接放行到「认不出」的分支，等于白等。
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return null;
      }

      await waitForStableFrame(
        capture: capture,
        decode: _fakeDecode(split: false),
        maxChecks: 3,
        interval: Duration.zero,
      );

      expect(calls, 3, reason: '一直拿不到帧就该试满次数');
    });

    test('取消后立刻返回', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      await waitForStableFrame(
        capture: capture,
        decode: _fakeDecode(split: false),
        interval: Duration.zero,
        isCancelled: () => true,
      );

      expect(calls, 0, reason: '已经取消就不该再去取帧');
    });
  });

  group('帧差量', () {
    test('同一帧的差是 0', () {
      final frame = _fakeFrame(split: true);
      expect(meanAbsoluteLumaDelta(frame, frame), 0);
    });

    test('尺寸不同时直接判最大差，不做逐像素比较', () {
      final a = DecodedFrame(rgba: Uint8List(4 * 4 * 4), width: 4, height: 4);
      final b = DecodedFrame(rgba: Uint8List(5 * 5 * 4), width: 5, height: 5);
      expect(meanAbsoluteLumaDelta(a, b), 255);
    });

    test('整体亮度平移能被量出来', () {
      // 起播过渡最典型的变化就是「整块区域从暗变亮」，这条盯的是量级。
      const int w = 8;
      const int h = 8;
      final dark = Uint8List(w * h * 4);
      final bright = Uint8List(w * h * 4);
      for (var i = 0; i < dark.length; i += 4) {
        dark[i] = 40;
        dark[i + 1] = 40;
        dark[i + 2] = 40;
        dark[i + 3] = 255;
        bright[i] = 90;
        bright[i + 1] = 90;
        bright[i + 2] = 90;
        bright[i + 3] = 255;
      }
      final delta = meanAbsoluteLumaDelta(
        DecodedFrame(rgba: dark, width: w, height: h),
        DecodedFrame(rgba: bright, width: w, height: h),
      );
      expect(delta, closeTo(50, 1), reason: '亮度整体 +50 就该量到 50');
    });
  });

  group('多帧投票（设备实测：门框被当成主播分界）', () {
    // 真实场景：单人游戏直播间里有一道贯穿大半画面的白门框，左边暖墙、
    // 右边深色书架。贯穿率、色差、连续性三条硬指标全过，单帧判出来是
    // 2x1 分屏、置信度 0.89 —— 而房间里只有一位主播。
    //
    // 判据从像素上分不出「主播分界」和「门框」，但时间上分得出：真分屏的
    // 几何是排版固定的，帧间不动；门框会随镜头推拉平移。

    test('几何在多帧上一致 → 确认分屏', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      final result = await probeSplitByVote(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: true)),
        interval: Duration.zero,
      );

      expect(result.status, SplitProbeStatus.split);
      expect(result.isSplit, isTrue);
      expect(calls, 3, reason: '默认采三帧');
    });

    test('几何每帧都在漂 → 那是画面内部的门框，退回单人', () async {
      // 这是本次修的核心：三帧都认出了分屏，但边界位置各不相同。
      // 真分屏不会这样 —— 它的边界由播放器排版决定。
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: Uint8List.fromList(<int>[calls]), format: ScreenshotFormat.png);
      }

      // 每帧给一个边界位置不同的两格画面。
      Future<DecodedFrame?> decode(Uint8List bytes, {required int maxWidth}) async {
        final int shift = bytes.isEmpty ? 0 : bytes.first;
        const int w = 320;
        const int h = 180;
        final Uint8List rgba = Uint8List(w * h * 4);
        final int seam = (w * 0.5).round() + shift * 8;
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final int v = x < seam ? 30 : 210;
            final int o = (y * w + x) * 4;
            rgba[o] = v;
            rgba[o + 1] = v;
            rgba[o + 2] = v;
            rgba[o + 3] = 255;
          }
        }
        return DecodedFrame(rgba: rgba, width: w, height: h);
      }

      final result = await probeSplitByVote(
        probe: SplitLayoutProbe(capture: capture, decode: decode),
        interval: Duration.zero,
      );

      expect(calls, 3);
      expect(
        result.isSplit,
        isFalse,
        reason: '三帧的格子几何互不相同，说明是随镜头漂移的画面结构，不该当成排版分屏',
      );
      expect(result.status, SplitProbeStatus.single);
    });

    test('三帧里两帧一致 → 确认分屏（不要求全票）', () async {
      // 某个主播刚好低头、或者遇到一次闪白，单帧判断会失手。
      // 要求全票会把这种正常情况误杀。
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: Uint8List.fromList(<int>[calls]), format: ScreenshotFormat.png);
      }

      Future<DecodedFrame?> decode(Uint8List bytes, {required int maxWidth}) async {
        final int index = bytes.isEmpty ? 0 : bytes.first;
        const int w = 320;
        const int h = 180;
        final Uint8List rgba = Uint8List(w * h * 4);
        // 第 2 帧给一个完全不同的布局（模拟主播低头/切场景）。
        final int seam = index == 2 ? (w * 0.7).round() : (w * 0.5).round();
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final int v = x < seam ? 30 : 210;
            final int o = (y * w + x) * 4;
            rgba[o] = v;
            rgba[o + 1] = v;
            rgba[o + 2] = v;
            rgba[o + 3] = 255;
          }
        }
        return DecodedFrame(rgba: rgba, width: w, height: h);
      }

      final result = await probeSplitByVote(
        probe: SplitLayoutProbe(capture: capture, decode: decode),
        interval: Duration.zero,
      );

      expect(result.isSplit, isTrue, reason: '两帧一致就该认，不必等全票');
    });

    test('全部判成单人 → 直接回单人，不做投票', () async {
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return PlayerScreenshot(bytes: _marker, format: ScreenshotFormat.png);
      }

      final result = await probeSplitByVote(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: false)),
        interval: Duration.zero,
      );

      expect(calls, 3);
      expect(result.status, SplitProbeStatus.single);
      expect(result.layout, isNull);
    });

    test('取不到帧时保留 undecodable，不冒充「看见了单人」', () async {
      // 这两件事对调用方意义不同：undecodable 是「没看见」，single 是
      // 「看见了，只有一个人」。混淆会让「这台机器截不了图」伪装成
      // 「单人房」，从此再没人去修截图。
      var calls = 0;
      Future<PlayerScreenshot?> capture() async {
        calls++;
        return null;
      }

      final result = await probeSplitByVote(
        probe: SplitLayoutProbe(capture: capture, decode: _fakeDecode(split: true)),
        interval: Duration.zero,
      );

      expect(result.status, SplitProbeStatus.undecodable);
      expect(calls, 3);
    });
  });
}

/// 重试用例用的「有内容」标记字节。
///
/// 这一组注入了假解码器，`bytes` 只用来区分「没拿到帧」和「拿到了帧」，
/// 内容本身不参与解码，所以给一个有长度的标记就够。
final Uint8List _marker = Uint8List.fromList(List<int>.filled(64, 0x5A));

/// 造一个固定返回同一帧的假解码器，替掉引擎 codec。
///
/// [split] 为 true 时给出左右两格画面，false 时给出整幅纯色（单人画面）。
FrameDecoder _fakeDecode({required bool split}) {
  return (Uint8List bytes, {required int maxWidth}) async => _fakeFrame(split: split);
}

/// 直接构出 [DecodedFrame]，绕开 PNG 解析。
DecodedFrame _fakeFrame({required bool split}) {
  const int width = 320;
  const int height = 180;
  final Uint8List rgba = split ? _twoCellFrame(width: width, height: height) : _solidFrame(width: width, height: height);
  return DecodedFrame(rgba: rgba, width: width, height: height);
}
  /// 一张没有任何分隔带、也没有硬切边的整幅画面（会被判成单人）。
Uint8List _solidFrame({int width = 320, int height = 180}) {
  final data = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final int value = (100 + _grain(x, y)).clamp(0, 255).toInt();
      final int offset = (y * width + x) * 4;
      data[offset] = value;
      data[offset + 1] = value;
      data[offset + 2] = value;
      data[offset + 3] = 255;
    }
  }
  return data;
}

/// 320×180（或按比例缩小的）左右两格画面，中间是一道黑隔带。
Uint8List _twoCellFrame({int width = 320, int height = 180}) {
  final data = Uint8List(width * height * 4);
  final int seamStart = (width * 0.4875).round();
  final int seamEnd = (width * 0.5125).round();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final int value = (x >= seamStart && x < seamEnd)
          ? 0
          : ((x < seamStart ? 60 : 150) + _grain(x, y)).clamp(0, 255).toInt();
      final int offset = (y * width + x) * 4;
      data[offset] = value;
      data[offset + 1] = value;
      data[offset + 2] = value;
      data[offset + 3] = 255;
    }
  }
  return data;
}

int _grain(int x, int y) => (x * 7 + y * 11) % 80 - 40;