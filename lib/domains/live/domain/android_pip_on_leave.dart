import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/core/player/presentation/windows_pip_driver.dart';
import 'package:livepool/domains/live/domain/live_player_facade.dart';

/// Android「退到后台自动进系统小窗」。
///
/// 和鸿蒙那条道（`OhosPipOnBackground`）的分工不同，原因在平台能力上：鸿蒙的
/// PiP 只画原生 `XComponent`，所以那边要在前台预备一条独立渲染道，小窗自己
/// 出声音；Android 的系统小窗是把整个 Activity 缩成一个小窗，画面跟着窗口走，
/// 本端不需要重建任何画面。这里只做两件事：
///
/// 1. 在播时向系统登记「用户离开应用时自动缩窗」（`setAutoEnterEnabled`，
///    Android 12 / API 31 起才有），停播时撤销 —— 不登记的话，用户按 Home 就是
///    普通退后台，不会出小窗；
/// 2. 把系统起窗 / 收窗的结果镜像到 [LivePlayerFacade.isInPip]，房间 UI 才会切
///    到小窗布局。手动点小窗按钮那条路自己会镜像，自动起窗只有这一个来源。
///
/// 网页播放（小心心这类只有 RTC 网页的房间）没有内核句柄，也没有可交给原生
/// 播放器的流地址，判定「在播」只能读 [LivePlayerFacade.isWebPlaybackActive]，
/// 由内嵌网页视图上报。缩进去的是整个窗口，WebView 会跟着进小窗 —— 这是这类
/// 房间唯一能出画面小窗的方式。
///
/// Android 12 以下没有这条系统 API：登记会被平台拒绝，`armAutoEnterOnLeave`
/// 返回 false，这里静默放弃，退后台行为与之前一致（手动小窗按钮仍可用）。
class AndroidPipOnLeave {
  AndroidPipOnLeave({required this.facade, required this.enabled});

  final LivePlayerFacade facade;

  /// 懒读设置：构造时设置服务可能还没起来。
  final bool Function() enabled;

  bool _started = false;
  bool _disposed = false;
  bool _armed = false;
  Future<void> _queue = Future<void>.value();
  StreamSubscription<bool>? _transportSub;
  StreamSubscription<bool>? _webSub;
  StreamSubscription<bool>? _pipSub;
  StreamSubscription<bool>? _audioOnlySub;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    if (!PlatformUtils.isAndroid) return;
    _transportSub ??= facade.onTransportPlaying.listen((_) => unawaited(_sync()));
    _webSub ??= facade.isWebPlaybackActive.stream.listen((_) => unawaited(_sync()));
    _audioOnlySub ??= facade.onAudioOnlyChanged.listen((_) => unawaited(_sync()));
    // 系统起窗 / 收窗都会替换掉「离开自动缩窗」的参数：收窗后要重新登记，
    // 否则用户第二次按 Home 就不再有自动小窗。
    _pipSub ??= windowsPipDriver.onPipChanged.listen((bool inPip) {
      if (facade.isInPip.value != inPip) facade.isInPip.value = inPip;
      _armed = false;
      unawaited(_sync());
    });
  }

  bool _readEnabled() {
    try {
      return enabled();
    } catch (_) {
      // 设置服务没就绪时按关闭处理，避免启动过程中抛错。
      return false;
    }
  }

  bool get _playing => facade.isTransportPlaying || facade.isWebPlaybackActive.value;

  /// 串行化：播放事件和系统小窗状态会同时催这一条同步，并发登记只在平台上
  /// 互相覆盖参数。
  Future<void> _sync() {
    final operation = _queue.then((_) => _apply());
    _queue = operation.catchError((Object _, StackTrace _) {});
    return operation;
  }

  Future<void> _apply() async {
    if (_disposed) return;
    final bool shouldArm = shouldArmAutoEnterOnLeave(
      isAndroid: PlatformUtils.isAndroid,
      enabled: _readEnabled(),
      playing: _playing,
      inPip: facade.isInPip.value,
      audioOnly: facade.isAudioOnlyMode,
    );
    if (!shouldArm) {
      if (!_armed) return;
      _armed = false;
      await windowsPipDriver.disarmAutoEnterOnLeave();
      plTrace('[pip] android auto enter on leave disarmed');
      return;
    }
    if (_armed) return;
    // 自动起窗没有点按钮那一拍：状态监听必须在这里就绪，否则系统起窗后
    // isInPip 不会翻转，房间仍按全屏布局画在小窗里。
    await windowsPipDriver.initialize();
    final size = pipAspectSize(facade.currentPresentationAspectRatio);
    final bool armed = await windowsPipDriver.armAutoEnterOnLeave(width: size.width, height: size.height);
    _armed = armed;
    plTrace('[pip] android auto enter on leave arm=$armed room=${facade.currentFloatRoom?.roomId}');
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_transportSub?.cancel());
    unawaited(_webSub?.cancel());
    unawaited(_pipSub?.cancel());
    unawaited(_audioOnlySub?.cancel());
    _transportSub = null;
    _webSub = null;
    _pipSub = null;
    _audioOnlySub = null;
    if (_armed) {
      _armed = false;
      unawaited(windowsPipDriver.disarmAutoEnterOnLeave());
    }
  }
}

/// 当前该不该向系统登记「离开应用时自动缩窗」。
///
/// 小窗里再登记一次没有意义（参数已经被起窗替换），所以 [inPip] 直接短路；
/// 收窗后由调用方重新登记。[audioOnly] 也算在内：只听声音时缩成一个停帧的
/// 小窗既没有画面也没有意义，那种场景交给后台播放策略。
@visibleForTesting
bool shouldArmAutoEnterOnLeave({
  required bool isAndroid,
  required bool enabled,
  required bool playing,
  required bool inPip,
  required bool audioOnly,
}) {
  if (!isAndroid) return false;
  if (!enabled) return false;
  if (inPip) return false;
  if (audioOnly) return false;
  return playing;
}

/// 交给平台的画面比例。网页房间没有解码帧，比例取自网页上报或方向兜底，
/// 拿不到就按 16:9 —— 平台只拿它当小窗初始形状。
@visibleForTesting
({int width, int height}) pipAspectSize(double ratio) {
  const int height = 1000;
  final double safe = ratio.isFinite && ratio > 0 ? ratio : 16 / 9;
  final int rawWidth = (height * safe).round();
  return (width: rawWidth.clamp(1, 4096).toInt(), height: height);
}