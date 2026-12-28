import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/multiview/models/multiview_models.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

/// 多画面格子左上角的房间名标签。
///
/// 3×3 布局下单格可用宽度只有 ~130dp，标签订宽度必须允许被挤压：标题文字用
/// [Flexible] + 省略号收敛，避免 `RenderFlex overflowed` 的黄黑条出现在真机上。
class MultiviewRoomNameChip extends StatelessWidget {
  const MultiviewRoomNameChip({super.key, required this.state, this.maxWidth = 120});

  final MultiviewCellState state;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final nick = state.room?.nick ?? '';
    final platform = state.room?.platform?.trim().toLowerCase() ?? '';
    final hasLogo = Sites.isSupported(platform);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasLogo) ...[PlatformLogoAsset(asset: Sites.logoForId(platform), size: 13), const SizedBox(width: 5)],
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Text(
                nick,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.t11.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「声音来源」标记，与房间名同排时同样需要可收缩。
class MultiviewAudioFocusBadge extends StatelessWidget {
  const MultiviewAudioFocusBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Remix.volume_up_line, size: 13, color: Colors.white),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              i18n('multiview_audio_focus_badge'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.t11.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}