/// Hook that lets another domain pause an active live playback without
/// importing the live domain.
///
/// The live player service registers [pauseIfPlaying] once its player manager
/// exists. Callers must treat it as optional: before live playback has been
/// initialized there is nothing to pause.
class LivePlaybackControl {
  LivePlaybackControl._();

  static Future<void> Function()? pauseIfPlaying;
}
