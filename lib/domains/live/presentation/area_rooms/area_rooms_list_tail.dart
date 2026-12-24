import 'package:livepool/core/index.dart';

/// 分区直播间列表的收尾提示。
///
/// 分成三种可见状态：加载中给一个小转圈；源已经没有下一页时给一行浅色文案；
/// 其余情况只留出底部留白，别在还有下一页时提前说「没有更多」。
class AreaRoomsListTail extends StatelessWidget {
  const AreaRoomsListTail({super.key, required this.hasRooms, required this.loading, required this.hasMore});

  final bool hasRooms;
  final bool loading;
  final bool hasMore;

  /// 到底提示与加载中各自的稳定标识，测试与无障碍都靠它定位。
  static const Key endHintKey = ValueKey('area-rooms-list-tail-end');
  static const Key loadingKey = ValueKey('area-rooms-list-tail-loading');

  /// 与原来网格的底部 padding 对齐：留白要够，否则「回到顶部」按钮会压住这行字。
  static const EdgeInsets contentPadding = EdgeInsets.fromLTRB(12, 10, 12, 80);
  static const EdgeInsets spacerPadding = EdgeInsets.fromLTRB(12, 12, 12, 80);

  @override
  Widget build(BuildContext context) {
    // 空列表由空态/筛选空态承接，这里只负责有房间时的收尾。
    if (!hasRooms) return const SizedBox(height: 80);
    final theme = Theme.of(context);
    if (!hasMore && !loading) {
      return Padding(
        padding: contentPadding,
        child: Center(
          child: Text(
            i18n('areas_rooms_no_more'),
            key: endHintKey,
            style: AppTextStyles.t12.copyWith(color: theme.hintColor),
          ),
        ),
      );
    }
    return Padding(
      padding: spacerPadding,
      child: Center(
        child: loading
            ? SizedBox(
                key: loadingKey,
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
              )
            : const SizedBox(height: 18),
      ),
    );
  }
}
