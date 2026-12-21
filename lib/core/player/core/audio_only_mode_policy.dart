bool audioOnlyStopsVideoDecoding({required bool entering, required bool stopVideoDecoding}) {
  return !entering || stopVideoDecoding;
}

/// 开新流前是否需要把纯音频状态显式提交给内核。
///
/// 不能只看本次请求值：用户手动切过纯音频、后台省电直接关过视频轨，都会让
/// 门面标记和内核标记不同步。只要有一个还是 true，就必须按本次请求值写一次，
/// 避免新房间继承上一房间的「有声音无画面」状态。
bool audioOnlyNeedsCommitForNewStream({
  required bool requestedAudioOnly,
  required bool facadeAudioOnly,
  required bool kernelAudioOnly,
}) {
  return requestedAudioOnly || facadeAudioOnly || kernelAudioOnly;
}
