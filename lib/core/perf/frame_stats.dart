import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 帧耗时采样器：定位「滑动卡顿」到底是 build 慢还是 raster 慢。
///
/// 只在 `--dart-define=PL_FRAME_STATS=true` 时才会编译进来。开关是 const，
/// 关掉时整个类体在 AOT 里被裁掉，正式包没有任何运行时开销。
///
/// 用法：
/// ```bat
/// flutter build hap --profile --dart-define=PL_FRAME_STATS=true
/// hdc shell "hilog -r" ; 滑动列表 ; hdc shell "hilog | findstr PLFRAME"
/// ```
///
/// 判读：
/// * `build` 高 → widget 层问题（重建太多、布局边界过多）；
/// * `raster` 高 → 绘制层问题（模糊、裁剪、阴影、大图缩放、纹理合成）。
class FrameStats {
  FrameStats._();

  /// 编译期开关，默认关闭。
  static const bool enabled = bool.fromEnvironment('PL_FRAME_STATS');

  /// 每窗口统计的帧数。60Hz 下约 1.5 秒，120Hz 下约 0.75 秒。
  static const int _window = 90;

  /// 一帧超过这个时长视为掉帧（略宽于 60Hz 的 16.67ms）。
  static const double _jankBudgetMs = 18.0;

  static final List<FrameTiming> _buffer = <FrameTiming>[];
  static bool _started = false;

  static void start() {
    if (!enabled || _started) return;
    _started = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    debugPrint('[PLFRAME] sampling started (window=$_window frames)');
  }

  static void _onTimings(List<FrameTiming> timings) {
    _buffer.addAll(timings);
    if (_buffer.length < _window) return;
    final List<FrameTiming> window = List<FrameTiming>.of(_buffer);
    _buffer.clear();
    debugPrint(_report(window));
  }

  static String _report(List<FrameTiming> frames) {
    final List<double> build = <double>[];
    final List<double> raster = <double>[];
    final List<double> span = <double>[];
    int jank = 0;
    for (final FrameTiming frame in frames) {
      final double b = frame.buildDuration.inMicroseconds / 1000.0;
      final double r = frame.rasterDuration.inMicroseconds / 1000.0;
      final double s = frame.totalSpan.inMicroseconds / 1000.0;
      build.add(b);
      raster.add(r);
      span.add(s);
      if (b + r > _jankBudgetMs) jank++;
    }
    String fmt(double v) => v.toStringAsFixed(1);
    return '[PLFRAME] frames=${frames.length} '
        'build avg=${fmt(_mean(build))} p90=${fmt(_p90(build))} max=${fmt(_max(build))} | '
        'raster avg=${fmt(_mean(raster))} p90=${fmt(_p90(raster))} max=${fmt(_max(raster))} | '
        'span avg=${fmt(_mean(span))} | '
        'jank=$jank (${(jank * 100 / frames.length).toStringAsFixed(1)}%)';
  }

  static double _mean(List<double> values) =>
      values.isEmpty ? 0 : values.reduce((double a, double b) => a + b) / values.length;

  static double _max(List<double> values) => values.isEmpty ? 0 : values.reduce(math.max);

  static double _p90(List<double> values) {
    if (values.isEmpty) return 0;
    final List<double> sorted = List<double>.of(values)..sort();
    final int index = ((sorted.length - 1) * 0.9).round();
    return sorted[index];
  }
}
