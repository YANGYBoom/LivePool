import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/widgets.dart' show BoxFit;
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/split_region.dart';

/// 视口 1000×1000、画面 1000×1000（正方形）时的显示区域。
Rect squareViewport() =>
    videoDisplayRect(viewportWidth: 1000, viewportHeight: 1000, videoWidth: 1000, videoHeight: 1000);

void main() {
  group('videoDisplayRect', () {
    test('画面比例与视口一致时整块铺满，没有黑边', () {
      final Rect rect = squareViewport();
      expect(rect.left, 0);
      expect(rect.top, 0);
      expect(rect.width, 1000);
      expect(rect.height, 1000);
    });

    test('画面比视口更宽时宽度贴满、上下留边，且垂直居中', () {
      // 16:9 画面塞进 1:1 视口。
      final Rect rect = videoDisplayRect(viewportWidth: 1000, viewportHeight: 1000, videoWidth: 1600, videoHeight: 900);
      expect(rect.width, 1000);
      expect(rect.height, closeTo(562.5, 0.001));
      expect(rect.left, 0);
      // 上下各留 (1000-562.5)/2 = 218.75，描点必须居中而不是顶到上边。
      expect(rect.top, closeTo(218.75, 0.001));
    });

    test('画面比视口更高时高度贴满、左右留边，且水平居中', () {
      final Rect rect = videoDisplayRect(viewportWidth: 1000, viewportHeight: 1000, videoWidth: 900, videoHeight: 1600);
      expect(rect.height, 1000);
      expect(rect.width, closeTo(562.5, 0.001));
      expect(rect.top, 0);
      expect(rect.left, closeTo(218.75, 0.001));
    });

    test('任何一边尺寸缺失/为零都返回空矩形，不猜', () {
      expect(
        videoDisplayRect(viewportWidth: 0, viewportHeight: 100, videoWidth: 100, videoHeight: 100).isEmpty,
        isTrue,
      );
      expect(
        videoDisplayRect(viewportWidth: 100, viewportHeight: 100, videoWidth: 0, videoHeight: 100).isEmpty,
        isTrue,
      );
      expect(
        videoDisplayRect(viewportWidth: 100, viewportHeight: -1, videoWidth: 100, videoHeight: 100).isEmpty,
        isTrue,
      );
    });
  });

  group('videoDisplayRectForFit', () {
    // 裁剪几何跟着播放器的适配档位走。用户把画面切到 cover 之后视口已经全是
    // 画面，这时再按 contain 减黑边会把位移整体算偏，所以这条必须钉住。
    test('铺满类档位返回的是整幅画面在屏幕上的矩形，可以超出视口', () {
      // 裁剪区域是相对**整幅画面**的归一化坐标，所以要的是「整幅画面铺在
      // 屏幕上的哪块矩形」。cover / fitHeight 会把画面放大到铺满视口、左右
      // 各裁掉一截，整幅画面因此比视口宽、left 为负 —— 按视口算的话，右半幅
      // 会取到画面 0.6~0.9 那段，位置偏半格、倍数也多算，用户看到的就是
      // 「切过去以后被放大拉伸、还糊」。
      final Rect cover = videoDisplayRectForFit(
        fit: BoxFit.cover,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(cover.height, closeTo(1000, 0.001));
      expect(cover.width, closeTo(1777.78, 0.01));
      expect(cover.left, closeTo(-388.89, 0.01));

      final Rect fitHeight = videoDisplayRectForFit(
        fit: BoxFit.fitHeight,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(fitHeight, cover);

      // fitWidth 在这个比例下刚好是宽度贴满：上下留黑边，整幅画面不高过视口。
      final Rect fitWidth = videoDisplayRectForFit(
        fit: BoxFit.fitWidth,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(fitWidth.width, closeTo(1000, 0.001));
      expect(fitWidth.top, closeTo(218.75, 0.001));

      // fill 是非等比拉伸：整幅画面正好等于视口，归一化坐标线性落位。
      final Rect fill = videoDisplayRectForFit(
        fit: BoxFit.fill,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(fill, const Rect.fromLTWH(0, 0, 1000, 1000));
    });

    test('contain 留黑边，和旧行为一致', () {
      final Rect rect = videoDisplayRectForFit(
        fit: BoxFit.contain,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(rect.top, closeTo(218.75, 0.001));
      expect(rect.height, closeTo(562.5, 0.001));
    });

    // scaleDown 在两块屏幕上的表现不同，这条区分开：
    // 画面比视口大 → 和 contain 一样缩小；画面比视口小 → 保持原尺寸。
    test('scaleDown 画面比视口大时与 contain 一致', () {
      final Rect rect = videoDisplayRectForFit(
        fit: BoxFit.scaleDown,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(rect.width, closeTo(1000, 0.001));
      expect(rect.height, closeTo(562.5, 0.001));
    });

    test('scaleDown 画面比视口小时不放大，保持原始尺寸居中', () {
      // 320×180 的小画面塞进 1000×1000：contain 会放大到 1000×562.5，
      // scaleDown 则保持 320×180 —— 裁剪按 contain 算会把放大倍数抬高 3 倍多。
      final Rect rect = videoDisplayRectForFit(
        fit: BoxFit.scaleDown,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 320,
        videoHeight: 180,
      );
      expect(rect.width, closeTo(320, 0.001));
      expect(rect.height, closeTo(180, 0.001));
      expect(rect.left, closeTo(340, 0.001));
      expect(rect.top, closeTo(410, 0.001));
    });

    test('none 保持原始像素尺寸居中', () {
      final Rect rect = videoDisplayRectForFit(
        fit: BoxFit.none,
        viewportWidth: 500,
        viewportHeight: 500,
        videoWidth: 1600,
        videoHeight: 900,
      );
      expect(rect.width, 1600);
      expect(rect.height, 900);
      // 画面比视口大，居中之后左上角是负的，超出部分由适配层裁掉。
      expect(rect.left, closeTo(-550, 0.001));
      expect(rect.top, closeTo(-200, 0.001));
    });

    test('cover 下切右半区：只放大 2 倍、不额外上移', () {
      // 视口已是满画面（1000×1000），右半区中心 x=750，放大 2 倍后 1500，
      // 拉回视口中心 500 → dx=-1000。纵向本来铺满，放大后溢出居中 → dy=-500。
      final Rect display = videoDisplayRectForFit(
        fit: BoxFit.cover,
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      final SplitTransform? t = computeSplitTransform(
        displayRect: display,
        region: const SplitRegion(left: 0.5, top: 0, width: 0.5, height: 1),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      expect(t!.scale, 2);
      expect(t.dx, closeTo(-1000, 0.001));
      expect(t.dy, closeTo(-500, 0.001));
    });
  });

  group('computeSplitTransform', () {
    test('左半区域：横向放大 2 倍；横向正好居中，纵向因等比放大要上移一半', () {
      final SplitTransform? t = computeSplitTransform(
        displayRect: squareViewport(),
        region: const SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      expect(t, isNotNull);
      expect(t!.scale, 2);
      // 区域中心在显示区域 x=250，放大 2 倍后落到 500 = 视口中心，横向不用推。
      expect(t.dx, closeTo(0, 0.001));
      // 纵向虽然区域本来就占满全高，但 scale 是等比的，放大 2 倍后画面高 2000，
      // 区域中心从 500 变成 1000，必须上移 500 才能回到视口中心。
      // 这不是 bug：cover 必然溢出，溢出靠 ClipRect 裁掉。
      expect(t.dy, closeTo(-500, 0.001));
    });

    test('右半区域：同样放大 2 倍，往左推一个视口宽度', () {
      final SplitTransform? t = computeSplitTransform(
        displayRect: squareViewport(),
        region: const SplitRegion(left: 0.5, top: 0, width: 0.5, height: 1),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      expect(t, isNotNull);
      expect(t!.scale, 2);
      // 区域中心 x=750，放大后 1500，要拉回 500 → dx = -1000。
      expect(t.dx, closeTo(-1000, 0.001));
      expect(t.dy, closeTo(-500, 0.001));
    });

    test('上半区域：纵向放大 2 倍；纵向居中，横向因等比放大要左移一半', () {
      final SplitTransform? t = computeSplitTransform(
        displayRect: squareViewport(),
        region: const SplitRegion(left: 0, top: 0, width: 1, height: 0.5),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      expect(t, isNotNull);
      expect(t!.scale, 2);
      // 区域中心 y=250，放大后 500 = 视口中心，纵向不用推。
      expect(t.dy, closeTo(0, 0.001));
      // 横向等比放大后溢出，需左移 500。
      expect(t.dx, closeTo(-500, 0.001));
    });

    test('下半区域：纵向往上推一个视口高度', () {
      final SplitTransform? t = computeSplitTransform(
        displayRect: squareViewport(),
        region: const SplitRegion(left: 0, top: 0.5, width: 1, height: 0.5),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      expect(t!.scale, 2);
      // 区域中心 y=750，放大后 1500，拉回 500 → -1000。
      expect(t.dy, closeTo(-1000, 0.001));
      expect(t.dx, closeTo(-500, 0.001));
    });

    test('整幅画面：scale=1、位移 0，等价于不裁剪', () {
      final SplitTransform? t = computeSplitTransform(
        displayRect: squareViewport(),
        region: const SplitRegion(left: 0, top: 0, width: 1, height: 1),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      expect(t!.scale, 1);
      expect(t.dx, closeTo(0, 0.001));
      expect(t.dy, closeTo(0, 0.001));
    });

    test('cover 而不是 contain：非方形区域取两个方向里更大的缩放比', () {
      // 区域是 0.5×0.5 的方格子（像素 500×500），视口是 1000×500 的宽条。
      // 铺满宽要 1000/500=2，铺满高要 500/500=1；cover 取更大的 2。
      // 用 min 会得到 1，画面只占视口一半宽度，邻区从两侧漏出来。
      final SplitTransform? t = computeSplitTransform(
        displayRect: squareViewport(),
        region: const SplitRegion(left: 0, top: 0, width: 0.5, height: 0.5),
        viewportWidth: 1000,
        viewportHeight: 500,
      );
      expect(t!.scale, 2);
    });

    test('显示区域带黑边时，位移要把黑边偏移算进去', () {
      // 16:9 画面塞进 1:1 视口 → 显示区域 1000×562.5，top=218.75。
      final Rect display = videoDisplayRect(
        viewportWidth: 1000,
        viewportHeight: 1000,
        videoWidth: 1600,
        videoHeight: 900,
      );
      final SplitTransform? t = computeSplitTransform(
        displayRect: display,
        region: const SplitRegion(left: 0, top: 0, width: 1, height: 1),
        viewportWidth: 1000,
        viewportHeight: 1000,
      );
      // 整幅画面要填满 1:1 视口，宽度必须从 1000 放大到 1000 不够高，
      // 高度从 562.5 放大到 1000 需要 1.7778 倍 —— cover 取 1.7778。
      final double scale = 1000 / 562.5;
      expect(t!.scale, closeTo(scale, 0.0001));
      // 关键：黑边距离本身也要乘 scale。显示区顶部在 218.75，放大后落到
      // 218.75*1.7778 = 388.9，要把它拉到 0 得位移 -388.9。
      // 旧代码写成 `500 - 218.75 - scale*500`（黑边不乘 scale）得到 -218.75，
      // 画面会整体向下偏 170 像素 —— 左右留黑边时 left=0 恰好掩盖了这个错，
      // 只有上下留黑边才暴露。
      expect(t.dy, closeTo(-(218.75 * scale), 0.001));
      // 横向同理：显示区 left=0，放大后区域中心在 500，要拉回视口中心 500。
      expect(t.dx, closeTo(500 - scale * 500, 0.001));
    });

    test('尺寸缺失时返回 null，让调用方保持现状', () {
      expect(
        computeSplitTransform(
          displayRect: Rect.zero,
          region: const SplitRegion(left: 0, top: 0, width: 0.5, height: 1),
          viewportWidth: 1000,
          viewportHeight: 1000,
        ),
        isNull,
      );
    });

    test('非法区域（越界 / 零面积）返回 null，不裁出空白', () {
      expect(
        computeSplitTransform(
          displayRect: squareViewport(),
          region: const SplitRegion(left: 0.8, top: 0, width: 0.5, height: 1),
          viewportWidth: 1000,
          viewportHeight: 1000,
        ),
        isNull,
      );
      expect(
        computeSplitTransform(
          displayRect: squareViewport(),
          region: const SplitRegion(left: 0, top: 0, width: 0, height: 1),
          viewportWidth: 1000,
          viewportHeight: 1000,
        ),
        isNull,
      );
    });
  });

  // 用「反推」而不是手工算期望值：把位移和缩放套回公式，区域中心必须正好
  // 落在视口正中。这条不依赖任何人手算的中间量，任何一项漏乘都会让它失败。
  test('不变量：任何区域、任何视口、任何适配档位，区域里可见的那块中心落在视口正中', () {
    const List<BoxFit> fits = <BoxFit>[
      BoxFit.contain,
      BoxFit.cover,
      BoxFit.fill,
      BoxFit.fitHeight,
      BoxFit.fitWidth,
      BoxFit.scaleDown,
      BoxFit.none,
    ];
    // 覆盖三种关系：视口比画面宽、窄、正好一致。
    const List<List<double>> viewports = <List<double>>[
      <double>[1000, 500],
      <double>[500, 1000],
      <double>[1000, 1000],
      <double>[1920, 1080],
    ];
    for (final BoxFit fit in fits) {
      for (final List<double> viewport in viewports) {
        final double vw = viewport[0];
        final double vh = viewport[1];
        final Rect display = videoDisplayRectForFit(
          fit: fit,
          viewportWidth: vw,
          viewportHeight: vh,
          videoWidth: 1600,
          videoHeight: 900,
        );
        for (final SplitRegionPreset preset in splitRegionPresets) {
          final SplitTransform? t = computeSplitTransform(
            displayRect: display,
            region: preset.region,
            viewportWidth: vw,
            viewportHeight: vh,
          );
          if (t == null) continue;
          // 铺满类档位会把整幅画面裁到视口里，被裁掉的部分没有像素，所以
          // 对齐的是「区域裁到视口以后剩下的那块」的中心，不是整块区域的
          // 中心 —— 否则边缘那几格会把画面推到视口外，屏幕上一片黑。
          final Rect regionOnScreen = Rect.fromLTWH(
            display.left + preset.region.left * display.width,
            display.top + preset.region.top * display.height,
            preset.region.width * display.width,
            preset.region.height * display.height,
          );
          final Rect visible = regionOnScreen.intersect(Rect.fromLTWH(0, 0, vw, vh));
          expect(visible.width, greaterThan(0), reason: '${fit.name} ${preset.labelKey} ${vw}x$vh 全被裁掉');
          expect(visible.height, greaterThan(0), reason: '${fit.name} ${preset.labelKey} ${vw}x$vh 全被裁掉');
          final double centerX = t.dx + t.scale * visible.center.dx;
          final double centerY = t.dy + t.scale * visible.center.dy;
          expect(centerX, closeTo(vw / 2, 0.01), reason: '${fit.name} ${preset.labelKey} ${vw}x$vh');
          expect(centerY, closeTo(vh / 2, 0.01), reason: '${fit.name} ${preset.labelKey} ${vw}x$vh');
        }
      }
    }
  });

  test('不变量：放大后的区域必须盖满视口，不能留空', () {
    for (final BoxFit fit in <BoxFit>[BoxFit.contain, BoxFit.cover, BoxFit.none]) {
      final Rect display = videoDisplayRectForFit(
        fit: fit,
        viewportWidth: 1000,
        viewportHeight: 700,
        videoWidth: 1600,
        videoHeight: 900,
      );
      for (final SplitRegionPreset preset in splitRegionPresets) {
        final SplitTransform? t = computeSplitTransform(
          displayRect: display,
          region: preset.region,
          viewportWidth: 1000,
          viewportHeight: 700,
        );
        if (t == null) continue;
        // 区域放大后的像素尺寸不能小于视口，否则边上会漏出邻区。
        final double w = t.scale * preset.region.width * display.width;
        final double h = t.scale * preset.region.height * display.height;
        expect(w, greaterThanOrEqualTo(1000 - 0.01), reason: '${fit.name} ${preset.labelKey} 宽');
        expect(h, greaterThanOrEqualTo(700 - 0.01), reason: '${fit.name} ${preset.labelKey} 高');
      }
    }
  });

  group('SplitRegion 校验', () {
    test('四个角正好铺满整幅画面，不重叠也不留缝', () {
      const List<SplitRegion> quadrants = <SplitRegion>[
        SplitRegion(left: 0, top: 0, width: 0.5, height: 0.5),
        SplitRegion(left: 0.5, top: 0, width: 0.5, height: 0.5),
        SplitRegion(left: 0, top: 0.5, width: 0.5, height: 0.5),
        SplitRegion(left: 0.5, top: 0.5, width: 0.5, height: 0.5),
      ];
      double total = 0;
      for (final SplitRegion region in quadrants) {
        expect(region.isValid, isTrue);
        total += region.width * region.height;
      }
      expect(total, closeTo(1, 0.0001));
    });

    test('浮点误差下的边界仍然合法（right 可能算成 1.0000000001）', () {
      const SplitRegion region = SplitRegion(left: 0.4999999, top: 0, width: 0.5, height: 1);
      expect(region.isValid, isTrue);
    });
  });

  group('预设表', () {
    test('每个预设都合法，且文案键不重复', () {
      final Set<String> keys = <String>{};
      for (final SplitRegionPreset preset in splitRegionPresets) {
        expect(preset.region.isValid, isTrue, reason: preset.labelKey);
        expect(keys.add(preset.labelKey), isTrue, reason: '重复文案键 ${preset.labelKey}');
      }
    });

    test('左右半区合起来正好是整幅画面', () {
      final SplitRegion left = splitRegionPresets.firstWhere((p) => p.labelKey == 'split_region_left').region;
      final SplitRegion right = splitRegionPresets.firstWhere((p) => p.labelKey == 'split_region_right').region;
      expect(left.right, right.left);
      expect(left.height, right.height);
    });
  });

  group('翻译键', () {
    // 预设表的 labelKey 直接喂给 i18n()，键名打错不会报编译错误，只会让界面
    // 显示一串内部键。这条测试把「代码里的键」和「语言文件里的键」钉在一起。
    test('每个预设的文案键在 zh/en 里都存在', () {
      for (final String lang in <String>['zh', 'en']) {
        final Map<String, dynamic> dict =
            json.decode(File('assets/translations/$lang.json').readAsStringSync()) as Map<String, dynamic>;
        for (final SplitRegionPreset preset in splitRegionPresets) {
          expect(dict.containsKey(preset.labelKey), isTrue, reason: '$lang 缺少 ${preset.labelKey}');
        }
        for (final String key in <String>[
          'split_pick_title',
          'split_pick_hint',
          'split_region_full',
          'split_region_action',
        ]) {
          expect(dict.containsKey(key), isTrue, reason: '$lang 缺少 $key');
        }
      }
    });
  });
}
