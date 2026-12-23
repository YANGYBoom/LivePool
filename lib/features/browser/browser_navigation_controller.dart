/// Where a long-pressed link or address input should navigate.
class BrowserNavigationTarget {
  const BrowserNavigationTarget({required this.url, required this.externalOnly});

  final String url;
  final bool externalOnly;
}

/// Pure URL normalization for browser navigation actions.
///
/// Relative links from long-press hit tests are resolved against the current
/// page; mailto/tel links are marked for the system handler instead of being
/// submitted to the WebView as a search query.
class BrowserNavigationController {
  const BrowserNavigationController();

  BrowserNavigationTarget resolveTarget(String rawUrl, {required String currentAddress}) {
    var target = rawUrl.trim();
    final parsed = Uri.tryParse(target);
    if (parsed != null && !parsed.hasScheme) {
      final base = Uri.tryParse(currentAddress);
      if (base != null && base.hasScheme) target = base.resolveUri(parsed).toString();
    }
    final uri = Uri.tryParse(target);
    final externalOnly = uri != null && (uri.scheme == 'mailto' || uri.scheme == 'tel');
    return BrowserNavigationTarget(url: target, externalOnly: externalOnly);
  }
}
