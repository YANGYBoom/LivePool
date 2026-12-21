import 'package:livepool/core/index.dart';

double searchEntryHeightFor(BuildContext context) {
  final style = Theme.of(context).textTheme.bodyMedium;
  return (MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) * (style?.height ?? 1.4) + 28).clamp(
    kMinInteractiveDimension,
    double.infinity,
  );
}

class SearchEntryButton extends StatelessWidget {
  const SearchEntryButton({super.key, required this.label, required this.onPressed, this.height});

  final String label;
  final VoidCallback onPressed;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: const ValueKey('search-entry-button'),
        borderRadius: BorderRadius.circular(14),
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height ?? searchEntryHeightFor(context)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: colors.onSurfaceVariant, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SearchButton extends StatelessWidget {
  const SearchButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(onPressed: () => Get.toNamed(RoutePath.kSearch), icon: const Icon(CustomIcons.search));
  }
}

class LinkButton extends StatelessWidget {
  const LinkButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(onPressed: () => Get.toNamed(RoutePath.kToolbox), icon: const Icon(Icons.link));
  }
}
