/// 多画面格子播放失败的原因归类。
///
/// 播放/解析抛出的异常消息是给开发者看的（`Bad state: …`、`Stalled; …`、内部
/// platform/roomId 等），直接展示给用户既看不懂又暴露内部实现。这里把原始消息
/// 归类成有限的几类原因，UI 只展示归类后的文案，原始消息交给日志。
String multiviewErrorReasonKey(String? rawDetail) {
  final raw = (rawDetail ?? '').trim().toLowerCase();
  if (raw.isEmpty) return 'multiview_reason_unknown';
  if (raw.contains('no play qualities') ||
      raw.contains('no qualities') ||
      raw.contains('no available') ||
      raw.contains('没有可用线路')) {
    return 'multiview_reason_no_source';
  }
  if (raw.contains('offline') || raw.contains('not live') || raw.contains('已下播') || raw.contains('未开播')) {
    return 'multiview_reason_offline';
  }
  if (raw.contains('no progress') ||
      raw.contains('stalled') ||
      raw.contains('timeout') ||
      raw.contains('timed out') ||
      raw.contains('超时')) {
    return 'multiview_reason_timeout';
  }
  if (raw.contains('avplayer') ||
      raw.contains('player') ||
      raw.contains('decoder') ||
      raw.contains('codec') ||
      raw.contains('prepare failed')) {
    return 'multiview_reason_player';
  }
  return 'multiview_reason_unknown';
}