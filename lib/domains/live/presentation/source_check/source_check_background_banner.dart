import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_auto_runner.dart';

/// 后台静默检测的状态条。
///
/// 只在启动后的静默检测进行时显示，检测完成自动消失；点右侧「取消」可以立即停止，
/// 让出网络给用户当前的操作。
class SourceCheckBackgroundBanner extends StatelessWidget {
  const SourceCheckBackgroundBanner({super.key});

  /// 检测进行时占用的高度，调用方据此给 AppBar 预留空间。
  static const double height = 34;

  @override
  Widget build(BuildContext context) {
    final SourceCheckAutoRunner runner = SourceCheckAutoRunner.instance;
    return Obx(() {
      if (!runner.running.value) return const SizedBox.shrink();
      final int total = runner.total.value;
      final int done = runner.done.value;
      final String text = total <= 0
          ? i18n('source_check_background_collecting')
          : '${i18n('source_check_background_checking')} $done/$total';
      final ColorScheme colors = Theme.of(context).colorScheme;
      return SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 10, right: 4),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.t12.copyWith(color: colors.onPrimaryContainer, fontWeight: FontWeight.w500),
                    ),
                  ),
                  GestureDetector(
                    onTap: runner.cancel,
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Text(
                        i18n('source_check_cancel'),
                        style: AppTextStyles.t12.copyWith(
                          color: colors.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}
