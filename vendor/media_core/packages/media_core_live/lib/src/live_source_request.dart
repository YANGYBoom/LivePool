
import 'package:media_core/media_core.dart';

/// One live playback request: the sources to try, in order.
///
/// Callers hand over wrapped [PlayerSource]s — the type the whole framework
/// scores and opens against. Protocol, format, headers and identity are
/// declared by the caller on each source, because those are exactly the
/// fields backend selection reads.
///
/// [LiveSourceRequest.fromUrls] is the exception, and it is labelled as one:
/// most live-site APIs hand over strings and nothing else, so it wraps them —
/// but it can only *infer* protocol and format from the scheme and extension.
/// A caller that knows better than inference should build [sources] directly.
///
/// Recovery scope is declared here as well. The number of sources decides
/// how much *line* fallback there is — and nothing else:
///
/// - Multiple sources: sweep every line on the current engine, then move
///   to the next engine and sweep again, until something plays.
/// - A single source: there is no other line, so the sweep is one engine,
///   one line — but the next engine still gets its turn on the same URL.
///
/// In both shapes the failure is reported to the caller only after every
/// allowed engine has been tried. Pass `allowEngineFallback: false` to
/// refuse engine escalation entirely and have the first failure surface.
final class LiveSourceRequest {
  LiveSourceRequest({
    required List<PlayerSource> sources,
    this.title,
    this.allowEngineFallback,
    this.requireVideoGeometry = false,
    this.openVolume,
  }) : sources = List<PlayerSource>.unmodifiable(sources);

  /// Wraps raw URLs into sources, applying [headers] to every line.
  ///
  /// Convenience for callers that only hold strings (most live-site APIs).
  /// Protocol and format are inferred from each URL's scheme and extension;
  /// pass [sources] instead when the caller knows better than inference.
  factory LiveSourceRequest.fromUrls(
    List<String> urls, {
    Map<String, String> headers = const <String, String>{},
    String? title,
    bool? allowEngineFallback,
    bool requireVideoGeometry = false,
  }) {
    return LiveSourceRequest(
      sources: urls.map((url) {
        final uri = Uri.parse(url);

        return PlayerSource(
          id: SourceId('live_${uri.host}${uri.path.hashCode}'),
          uri: uri,
          type: SourceType.live,
          protocol: SourceProtocol.fromScheme(uri.scheme),
          format: SourceFormat.fromUri(uri),
          headers: headers.isEmpty ? null : SourceHeaders(headers),
          title: title,
        );
      }).toList(growable: false),
      title: title,
      allowEngineFallback: allowEngineFallback,
      requireVideoGeometry: requireVideoGeometry,
    );
  }

  /// Candidate sources, best first. [sources].first is opened first.
  final List<PlayerSource> sources;

  /// Optional display title for events.
  final String? title;

  /// Whether recovery may attach another engine after every source failed.
  ///
  /// `null` — the default — means automatic: allowed for multi-source
  /// requests, refused for a single-source request, whose failure is
  /// reported to the caller instead.
  final bool? allowEngineFallback;

  /// Whether verification must observe video geometry before adopting a source.
  ///
  /// A live stream that only advances its audio clock is not a playable room
  /// for the caller: without this, an engine that decodes audio but never
  /// produces a picture is committed as a success and the UI spins forever.
  /// Audio-only rooms opt out; ordinary live rooms opt in.
  final bool requireVideoGeometry;

  /// The volume a freshly created engine must start at (0.0–1.0).
  ///
  /// Applied to a new handle *before* it opens the source, so the first
  /// second of sound never leaves the player. Without it the caller's own
  /// `setVolume` can only land after `play()` has returned — and with
  /// verification that is a full second of audio at the engine default.
  ///
  /// `null` — the default — leaves the engine default untouched. A handle
  /// that already exists (line switch on the same engine) is not re-seeded:
  /// its level belongs to the user, not to this request.
  final double? openVolume;

  /// The source recovery starts from.
  PlayerSource get primary => sources.first;

  /// Whether this request carries more than one candidate.
  bool get hasAlternatives => sources.length > 1;

  @override
  String toString() {
    return 'LiveSourceRequest(${sources.length} source(s), primary: ${primary.uri}, title: $title)';
  }
}
