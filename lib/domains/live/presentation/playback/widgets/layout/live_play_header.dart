import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/common_avatar.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/recorder/presentation/widgets/record_action_button.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/button/live_play_menu_button.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/button/favorite_floating_button.dart';

class LivePlayHeader extends StatelessWidget implements PreferredSizeWidget {
  const LivePlayHeader({
    super.key,
    required this.controller,
    this.compactHeader = false,
    this.showRoomIdentity = true,
  });
  final LivePlayController controller;
  final bool compactHeader;

  /// 视频下方显示房间信息块时，标题栏改用设计图的「直播间」单标题，
  /// 关注按钮随主播信息一起移入信息块；自适应竖屏面板等未提供信息块的布局
  /// 仍保留原标题栏身份与关注入口。
  final bool showRoomIdentity;

  /// 返回键的触控区宽度与标题间距统一走紧凑配置，见 [LivePoolBackButton]。
  /// 原交给 `AppBar` 自动生成 leading 时，宽度是 `kToolbarHeight`=56dp，箭头到
  /// 标题之间留白过宽；这里与全站子页面共用 40dp 触控区 + `titleSpacing: 0`。
  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AppBar(
      backgroundColor: colors.surface,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      leadingWidth: kCompactAppBarLeadingWidth,
      leading: const LivePoolBackButton(),
      titleSpacing: 0,
      title: showRoomIdentity
          ? _buildTitle(context)
          : Padding(
              padding: const EdgeInsets.only(left: 7, right: 12),
              child: Text(
                i18n('live_room_title'),
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface),
              ),
            ),
      actions: [
        if (showRoomIdentity) _buildFavoriteButton(),
        // 三个按钮的触控区都是 44dp，视觉圆是 36dp —— 圆心之间因此相距
        // 44dp，视觉上的间隙是 8dp，不需要再手工插 SizedBox 去调。
        _buildRecordButton(),
        LivePlayMenuButton(controller: controller),
        const SizedBox(width: 6),
      ],
    );
  }

  Widget _buildTitle(BuildContext context) {
    return Row(
      children: [
        Obx(() {
          final detail = controller.state.value.room.detail;
          final colors = Theme.of(context).colorScheme;
          return Container(
            padding: const EdgeInsets.all(1.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: colors.primary.withValues(alpha: 0.45), width: 1),
            ),
            child: CommonAvatar(avatarUrl: detail?.avatar, radius: 15, fallbackName: detail?.nick),
          );
        }),
        const SizedBox(width: 9),
        Expanded(
          child: Obx(() {
            final detail = controller.state.value.room.detail;
            if (detail == null) {
              return const SizedBox.shrink();
            }
            final platform = detail.platform ?? '';
            final area = detail.area;
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail.nick ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  area == null || area.isEmpty
                      ? platformDisplayName(platform)
                      : '${platformDisplayName(platform)} / $area',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildFavoriteButton() {
    return Obx(() {
      final roomState = controller.state.value.room;
      final detail = roomState.detail;
      if (detail == null) {
        return const SizedBox.shrink();
      }
      final awaitingCanonicalIdentity =
          roomState.isLoading && (detail.nick?.trim().isEmpty ?? true) && (detail.title?.trim().isEmpty ?? true);
      if (awaitingCanonicalIdentity) {
        return SizedBox(
          width: AppHeaderActionButton.hitDiameter,
          child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
        );
      }
      return FavoriteFloatingButton(
        key: ValueKey('${detail.platform}:${detail.roomId}'),
        room: detail,
        compact: compactHeader,
      );
    });
  }

  Widget _buildRecordButton() {
    return Obx(() {
      final room = controller.state.value.room.detail;
      return RecordActionButton(
        room: room,
        recorderController: controller.recorderController,
        onOpenRecordCenter: controller.openRecordCenter,
        compactHeader: compactHeader,
      );
    });
  }
}
