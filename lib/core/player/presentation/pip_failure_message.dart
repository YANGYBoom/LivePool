/// 把「进小窗失败」的真实原因翻译成用户能照着做的一句话。
///
/// 直播间和录像播放器原先都把失败收成同一个「打开画中画失败，请重试」，
/// 但这三类原因需要的处理完全不同：系统根本不允许小窗、系统这次拒绝了、
/// 或者画面还没出帧所以拿不到窗口比例。驱动抛出的异常消息是唯一可用的
/// 信号，只能按它归类；原始异常仍由调用方写进日志，方便继续排查。
String pipFailureMessageKey(Object error) {
  final String text = '$error'.toLowerCase();
  if (text.contains('no playback source') || text.contains('empty-url')) {
    return 'pip_no_source';
  }
  if (text.contains('video size')) {
    return 'pip_wait_frame';
  }
  if (text.contains('busy')) {
    return 'pip_busy';
  }
  if (text.contains('unsupported') ||
      text.contains('not supported') ||
      text.contains('not available') ||
      text.contains('refused') ||
      text.contains('no system picture-in-picture')) {
    return 'pip_unavailable';
  }
  return 'pip_enter_failed';
}