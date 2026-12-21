import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:livepool/core/platform/glass_nav_bar.dart';

/// 底部提示需要抬多高。
///
/// 鸿蒙的原生胶囊底栏由 ArkTS 绘制、浮在 Flutter 画面之上，Flutter 的
/// overlay 里贴着底边画的内容一定会被它挡住 —— 这一点在 Dart 侧无法通过
/// z-order 解决，只能把提示本身抬上去。
///
/// 这里刻意**不**判断底栏当前是否显示：弹窗关闭和 toast 弹出几乎同帧发生，
/// 读「此刻是否显示」会撞上竞态，偶尔漏让位。二级页即使没有底栏，抬上去
/// 几十 vp 也只是略微上移，不会变成缺陷；被挡住才是。
@visibleForTesting
double resolveNoticeBottomInset({bool supported = true}) {
  if (!supported) return 0;
  return GlassNavBar.noticeInset;
}

/// 提示语气。默认 [neutral] 沿用原来的反色气泡；失败提示用 [error]
/// 换成错误容器色，让「操作没成功」和「操作成功」在扫一眼时就能分开。
enum ToastTone { neutral, error }

/// 一次性提示的气泡。与 SmartDialog 默认 toast 一致的圆角深色底，
/// 但跟随主题取色，深色主题下不会变成一块突兀的纯黑。
class ToastBubble extends StatelessWidget {
  const ToastBubble({
    super.key,
    required this.msg,
    this.alignment = Alignment.bottomCenter,
    this.bottomInset = 0,
    this.tone = ToastTone.neutral,
  });

  final String msg;
  final Alignment alignment;
  final ToastTone tone;

  /// 需要让出的底部高度（原生底栏）。由调用方算好传进来，
  /// 组件本身不读平台常量，测试里才注得进去。
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 只有贴底对齐时才需要给原生底栏让位，顶部提示照旧。
    final bool alignedBottom = alignment.y > 0;
    final double padding = alignedBottom && bottomInset > 0 ? bottomInset : 12;
    final bool isError = tone == ToastTone.error;
    final Color background = isError ? colors.errorContainer : colors.inverseSurface;
    final Color foreground = isError ? colors.onErrorContainer : colors.onInverseSurface;
    return Padding(
      padding: EdgeInsets.only(left: 24, right: 24, bottom: padding),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            child: Text(
              msg,
              textAlign: TextAlign.center,
              style: TextStyle(color: foreground, height: 1.35),
            ),
          ),
        ),
      ),
    );
  }
}

class ToastUtil {
  static DateTime? _lastShowTime;

  static String? _lastMsg;

  /// [alignment] 默认在底部，会被鸿蒙的悬浮胶囊底栏压住；
  /// 底部提示会自动抬到底栏上沿之上（见 [resolveNoticeBottomInset]）。
  /// 需要保证可见的提示（如「正在检查更新」）传 topCenter。
  ///
  /// [tone] 用 [ToastTone.error] 时换错误容器色，区分「没成功」。
  static void show(String? msg, {Alignment? alignment, ToastTone tone = ToastTone.neutral}) {
    if (msg == null || msg.isEmpty) return;
    final now = DateTime.now();
    // 去重键里带上语气：同一条文字先失败再成功（或反过来）必须都显示，
    // 否则会被 3 秒窗口当成重复而吞掉，用户看到的是过期的那条。
    final String dedupeKey = '${tone.name}\u0000$msg';
    if (dedupeKey == _lastMsg &&
        _lastShowTime != null &&
        now.difference(_lastShowTime!) < const Duration(milliseconds: 3000)) {
      return;
    }
    _lastShowTime = now;
    _lastMsg = dedupeKey;
    final effectiveAlignment = alignment ?? Alignment.bottomCenter;
    try {
      unawaited(
        SmartDialog.showToast(
          msg,
          alignment: effectiveAlignment,
          // 用自定义气泡替换包内默认 Widget：默认那版写死贴底，
          // 没有给原生底栏留任何余量的余地。
          builder: (context) => ToastBubble(
            msg: msg,
            alignment: effectiveAlignment,
            tone: tone,
            bottomInset: resolveNoticeBottomInset(supported: GlassNavBar.isSupported),
          ),
        ).catchError((Object error, StackTrace stackTrace) {
          developer.log('Toast skipped because no dialog host is active', error: error, stackTrace: stackTrace);
        }),
      );
    } catch (error, stackTrace) {
      // Async playback/network callbacks can finish while the root overlay is
      // being replaced or already disposed. A missing toast host must never
      // turn a handled stream failure into an uncaught UI exception.
      developer.log('Toast skipped because no dialog host is active', error: error, stackTrace: stackTrace);
    }
  }
}