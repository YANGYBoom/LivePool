import 'package:remixicon/remixicon.dart';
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

  /// 返回键的触控区宽度。
  ///
  /// 原来交给 `AppBar` 自动生成的 leading：它的宽度是 `kToolbarHeight`=56dp，
  /// 24dp 的图标居中后，图标右侧留了 16dp 空白，再加上 `titleSpacing` 与头像
  /// 外圈的描边，返回箭头到头像实测有 **21dp** 的空档，看着像两块没关系的
  /// 东西。这里把触控区收到 40dp（箭头在 40×56 里仍然好点，水波纹半径 22），
  /// 并且 `titleSpacing` 归零，空档降到 **11dp 左右** —— 箭头和头像才像一组。
  static const double _leadingWidth = 40;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AppBar(
      backgroundColor: colors.surface,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      leadingWidth: _leadingWidth,
      leading: _buildBackButton(context),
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

  /// 显式画返回键，不依赖平台默认图标 —— 鸿蒙 / 安卓 / 桌面三端要长得一样。
  Widget _buildBackButton(BuildContext context) {
    return SizedBox(
      width: _leadingWidth,
      height: kToolbarHeight,
      child: Semantics(
        button: true,
        label: i18n('back'),
        child: InkResponse(
          onTap: () {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.maybePop();
            }
          },
          radius: 22,
          containedInkWell: false,
          child: Center(
            child: Icon(Remix.arrow_left_line, size: 26, color: Theme.of(context).colorScheme.onSurface),
          ),
        ),
      ),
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
          child: Center(
            child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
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