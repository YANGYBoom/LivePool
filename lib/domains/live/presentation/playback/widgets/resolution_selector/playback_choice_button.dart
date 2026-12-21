import 'package:livepool/core/index.dart';

/// Compact, theme-aware action used to select the current stream quality or line.
///
/// The action paints a filled chip but keeps a taller touch target around it.
/// An earlier revision painted a card-white button inside a rounded grey strip
/// and set both radii to within 2dp of each other; the nested surfaces then read
/// as a detached block wedged between the room info and the tab bar. Painting a
/// single chip on the page surface leaves one legible layer.
class PlaybackChoiceButton extends StatelessWidget {
  const PlaybackChoiceButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.showProgress = false,
    this.maxWidth,
  });

  /// Height of the painted chip. Deliberately shorter than the touch target so
  /// the meta row stays visually thin without shrinking the tappable area.
  static const double chipHeight = 30;

  /// Height of the tappable region. Fills the row, so a tap near the chip edge
  /// still registers, and keeps the platform's minimum interactive dimension.
  static const double touchHeight = kMinInteractiveDimension;

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool showProgress;

  /// Optional ceiling for the painted chip. The label ellipsizes inside it, so
  /// an over-long quality name cannot push the sibling chip off the row.
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onPressed != null;
    final accent = enabled ? colors.primary : colors.onSurfaceVariant;
    final radius = BorderRadius.circular(chipHeight / 2);

    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      value: label,
      child: Tooltip(
        message: tooltip,
        child: ConstrainedBox(
          // A minimum, not a fixed height: the chip must be able to grow with
          // the text instead of clipping its label.
          constraints: const BoxConstraints(minHeight: touchHeight),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              excludeFromSemantics: true,
              onTap: onPressed,
              borderRadius: radius,
              child: ExcludeSemantics(
                child: Align(
                  // widthFactor keeps the chip at its natural width so a row of
                  // chips stays compact instead of each one filling half the
                  // row; grown text still shrinks it because the text inside
                  // is flexible.
                  alignment: Alignment.centerLeft,
                  widthFactor: 1,
                  child: Container(
                    // A minimum, not a fixed height: grown text must be able to
                    // make the chip taller instead of clipping its label.
                    constraints: BoxConstraints(minHeight: chipHeight, maxWidth: maxWidth ?? double.infinity),
                    padding: const EdgeInsets.only(left: 8, right: 4),
                    decoration: BoxDecoration(color: colors.surfaceContainer, borderRadius: radius),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 15, color: accent),
                        const SizedBox(width: 4),
                        if (showProgress) ...[
                          SizedBox.square(
                            dimension: 10,
                            child: CircularProgressIndicator(strokeWidth: 1.6, color: accent),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: enabled ? colors.onSurface : colors.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 1),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: colors.onSurfaceVariant),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}