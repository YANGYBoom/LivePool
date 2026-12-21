import 'package:livepool/core/index.dart';

/// 页内查找栏，固定在 AppBar 下方，和网页内容互不遮挡。
class BrowserFindBar extends StatelessWidget {
  const BrowserFindBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.activeMatch,
    required this.totalMatches,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final int activeMatch;
  final int totalMatches;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Row(
          children: [
            Expanded(
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(Icons.search_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('browser-find-field'),
                        controller: controller,
                        focusNode: focusNode,
                        textInputAction: TextInputAction.search,
                        autocorrect: false,
                        enableSuggestions: false,
                        maxLines: 1,
                        style: theme.textTheme.bodyMedium,
                        decoration: InputDecoration(
                          hintText: i18n('browser_find_hint'),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: onChanged,
                        onSubmitted: (_) => onNext(),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '$activeMatch/$totalMatches',
                        style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('browser-find-previous'),
              visualDensity: VisualDensity.compact,
              tooltip: i18n('browser_find_previous'),
              onPressed: onPrevious,
              icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 22),
            ),
            IconButton(
              key: const ValueKey('browser-find-next'),
              visualDensity: VisualDensity.compact,
              tooltip: i18n('browser_find_next'),
              onPressed: onNext,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
            ),
            IconButton(
              key: const ValueKey('browser-find-close'),
              visualDensity: VisualDensity.compact,
              tooltip: i18n('browser_find_close'),
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
