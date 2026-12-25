import 'package:livepool/core/index.dart';

/// Icon-only refresh indicators.
///
/// The indicators used to render two lines of copy inside the pull area
/// ("上拉刷新" plus "上次加载时间 10:10"). A short pull covered the first rows
/// with text nobody asked for. An arrow plus a spinner already communicates
/// the state, so the text and message slots stay disabled and the pull area
/// only has to fit the 24 px icon.
const double _refreshIndicatorExtent = 56;

void initRefresh() {
  EasyRefresh.defaultHeaderBuilder = () => _buildHeader();
  EasyRefresh.defaultFooterBuilder = () => _buildFooter();
}

// Pages keep passing their local constraints so the signature stays stable;
// icon-only indicators no longer depend on translated text metrics.
({ClassicHeader header, ClassicFooter footer}) appRefreshIndicators(BuildContext context, {double? maxWidth}) {
  return (header: _buildHeader(), footer: _buildFooter());
}

ClassicHeader _buildHeader() => ClassicHeader(
  triggerOffset: _refreshIndicatorExtent,
  showText: false,
  showMessage: false,
  spacing: 0,
  // Status strings stay supplied so a future re-enable never falls back to the
  // package's English defaults.
  armedText: i18n("refresh_release_to_load"),
  dragText: i18n("refresh_pull_up_to_refresh"),
  readyText: i18n("refresh_loading"),
  processingText: i18n("refresh_refreshing"),
  noMoreText: i18n("refresh_no_more_data"),
  failedText: i18n("refresh_load_failed"),
  messageText: i18n("refresh_last_updated_at"),
  processedText: i18n("refresh_load_success"),
  pullIconBuilder: (context, state, animation) {
    if (state.mode == IndicatorMode.processing || state.mode == IndicatorMode.ready) {
      return const AppStatusView(type: AppStatusType.loading, isMini: true);
    }
    return RotationTransition(
      turns: AlwaysStoppedAnimation(animation / 2),
      child: Icon(Icons.arrow_downward_rounded, color: Theme.of(context).colorScheme.outline, size: 24),
    );
  },
);

ClassicFooter _buildFooter() => ClassicFooter(
  triggerOffset: _refreshIndicatorExtent,
  showText: false,
  showMessage: false,
  spacing: 0,
  armedText: i18n("refresh_release_to_load"),
  dragText: i18n("refresh_pull_down_to_load"),
  readyText: i18n("refresh_loading"),
  processingText: i18n("refresh_refreshing"),
  noMoreText: i18n("refresh_no_more_data"),
  failedText: i18n("refresh_load_failed"),
  messageText: i18n("refresh_last_updated_at"),
  processedText: i18n("refresh_load_success"),
  pullIconBuilder: (context, state, animation) {
    // 源没有下一页时，EasyRefresh 会把页脚按 triggerOffset 常驻展开（noMore
    // 结果走的是 locator 定位，不需要用户再拉一次）。这时若照旧画上拉箭头，
    // 列表底部就会多出一支没有文字的箭头，看着像一个多余的按钮；到底提示已经
    // 由列表尾部（如 AreaRoomsListTail）或页脚文字负责，这里直接留空。
    if (state.result == IndicatorResult.noMore) {
      return const SizedBox.shrink();
    }
    if (state.mode == IndicatorMode.processing || state.mode == IndicatorMode.ready) {
      return const AppStatusView(type: AppStatusType.loading, isMini: true);
    }
    return RotationTransition(
      turns: AlwaysStoppedAnimation(animation / 2),
      child: Icon(Icons.arrow_upward_rounded, color: Theme.of(context).colorScheme.outline, size: 24),
    );
  },
);
