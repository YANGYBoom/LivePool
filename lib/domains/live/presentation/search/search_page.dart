import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/search/search_ranking.dart';
import 'package:livepool/domains/live/presentation/search/search_controller.dart' as livepool;
import 'package:livepool/domains/live/presentation/search/search_platform_strip.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';

ScrollPhysics resolveSearchResultScrollPhysics(TargetPlatform platform) {
  return switch (platform) {
    TargetPlatform.iOS => const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
    _ => const LivePoolScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
  };
}

@visibleForTesting
AppStatusType resolveSearchEmptyStatusType({
  required bool loading,
  required bool searched,
  required bool hasError,
  required bool filteredOffline,
}) {
  if (loading) return AppStatusType.loading;
  if (searched && hasError && !filteredOffline) return AppStatusType.error;
  return AppStatusType.empty;
}

class SearchPage extends GetView<livepool.SearchController> {
  const SearchPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 0,
        leadingWidth: kCompactAppBarLeadingWidth,
        leading: const LivePoolBackButton(),
        automaticallyImplyLeading: false,
        scrolledUnderElevation: 0,
        title: TextField(
          controller: controller.searchController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: i18n('search_input_hint'),
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            prefixIcon: Icon(Icons.search_rounded, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          onSubmitted: (_) => controller.doSearch(),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Tooltip(
              message: i18n('search_live'),
              child: TextButton(
                key: const ValueKey('search-submit-action'),
                onPressed: controller.doSearch,
                child: Text(
                  i18n('search'),
                  style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(searchPlatformStripHeightFor(context)),
          child: Obx(
            () => SearchPlatformStrip(
              labels: [i18n('site_all'), ...controller.sites.map((site) => site.name)],
              logos: [Sites.allLogo, ...controller.sites.map((site) => site.logo)],
              selectedIndex: controller.index.v,
              onSelected: controller.selectPlatform,
            ),
          ),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => Obx(
          () => CustomScrollView(
            key: const ValueKey('search-content'),
            controller: controller.scrollController,
            physics: resolveSearchResultScrollPhysics(Theme.of(context).platform),
            scrollCacheExtent: ScrollCacheExtent.pixels(constraints.maxWidth > 680 ? 480 : 320),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            semanticChildCount: controller.loading.v ? 0 : controller.results.length,
            slivers: _buildSlivers(context, constraints.maxWidth),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSlivers(BuildContext context, double width) {
    final columns = width > 1280 ? 5 : (width > 960 ? 4 : (width > 640 ? 3 : 2));
    const spacing = 8.0;

    return [
      // Let all explanatory text scroll instead of consuming a fixed header
      // above an Expanded result region (which can shrink to zero).
      SliverToBoxAdapter(child: _SearchOptions(controller: controller)),
      if (!controller.searched.v && controller.recentKeywords.isNotEmpty)
        SliverToBoxAdapter(child: _RecentSearches(controller: controller)),
      if (controller.pendingSiteCount.v > 0 && !controller.loading.v)
        const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 2)),
      if (controller.loading.v || !controller.searched.v || controller.results.isEmpty)
        _buildStatusSliver(_buildStatus(context))
      else ...[
        if (controller.errorMessage.v.isNotEmpty)
          SliverToBoxAdapter(
            child: MaterialBanner(
              content: Text(controller.errorMessage.v),
              forceActionsBelow: true,
              actions: [
                if (controller.canOpenWebSearch)
                  TextButton(onPressed: controller.openWebSearch, child: Text(i18n('continue_web_search'))),
                TextButton(
                  onPressed: () => controller.errorMessage.v = '',
                  child: Text(MaterialLocalizations.of(context).closeButtonLabel),
                ),
              ],
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          // Lay out one lazy row at a time. Its natural height follows the
          // actual RoomCard text metrics, including nonlinear font scaling.
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, row) => Padding(
                padding: const EdgeInsets.only(bottom: spacing),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var column = 0; column < columns; column++) ...[
                      if (column > 0) const SizedBox(width: spacing),
                      Expanded(
                        child: row * columns + column < controller.results.length
                            ? IndexedSemantics(
                                index: row * columns + column,
                                child: RoomCard(
                                  key: ValueKey(
                                    '${controller.results[row * columns + column].platform}:${controller.results[row * columns + column].roomId}',
                                  ),
                                  room: controller.results[row * columns + column],
                                  dense: true,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
              childCount: (controller.results.length + columns - 1) ~/ columns,
              addSemanticIndexes: false,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: true,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              child: Center(
                child: controller.loadingMore.v
                    ? const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.5))
                    : controller.hasMore.v
                    ? TextButton.icon(
                        onPressed: controller.loadMore,
                        icon: const Icon(Icons.expand_more_rounded),
                        label: Text(i18n('load_more_results')),
                      )
                    : Text(
                        i18n('all_results_loaded'),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
              ),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _buildStatusSliver(Widget status) {
    return SliverLayoutBuilder(
      builder: (context, constraints) => SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.viewportMainAxisExtent - constraints.precedingScrollExtent).clamp(
              0.0,
              double.infinity,
            ),
          ),
          child: status,
        ),
      ),
    );
  }

  Widget _buildStatus(BuildContext context) {
    if (controller.loading.v) {
      return const AppStatusView(type: AppStatusType.loading);
    }
    if (!controller.searched.v) {
      return AppStatusView(
        type: AppStatusType.empty,
        icon: Icons.travel_explore_rounded,
        title: i18n('native_search_title'),
        subtitle: i18n('native_search_desc'),
      );
    }
    if (controller.results.isEmpty) {
      final filteredOffline = controller.hasFilteredOfflineResults;
      final canRetry = controller.errorMessage.v.isNotEmpty && controller.canSearchNatively;
      final statusType = resolveSearchEmptyStatusType(
        loading: controller.loading.v,
        searched: controller.searched.v,
        hasError: controller.errorMessage.v.isNotEmpty,
        filteredOffline: filteredOffline,
      );
      return AppStatusView(
        type: statusType,
        icon: statusType == AppStatusType.error ? Icons.cloud_off_rounded : Icons.search_off_rounded,
        title: statusType == AppStatusType.error
            ? i18n('search_failed_title')
            : filteredOffline
            ? i18n('search_no_live_results')
            : i18n('search_no_results'),
        subtitle: controller.errorMessage.v,
        buttonText: filteredOffline
            ? i18n('search_show_offline')
            : canRetry
            ? i18n('retry')
            : !controller.canOpenWebSearch
            ? null
            : i18n('continue_web_search'),
        onButtonPressed: filteredOffline
            ? () => controller.setIncludeOffline(true)
            : canRetry
            ? controller.doSearch
            : !controller.canOpenWebSearch
            ? null
            : controller.openWebSearch,
      );
    }
    throw StateError('Search status requested with visible results');
  }
}

class _RecentSearches extends StatelessWidget {
  const _RecentSearches({required this.controller});

  final livepool.SearchController controller;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  i18n('search_recent_title'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                key: const ValueKey('search-clear-history'),
                onPressed: controller.clearRecentKeywords,
                style: TextButton.styleFrom(
                  foregroundColor: colors.onSurfaceVariant,
                  textStyle: AppTextStyles.t12,
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(i18n('search_recent_clear')),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final keyword in controller.recentKeywords)
                Material(
                  key: ValueKey('search-history-${keyword.toLowerCase()}'),
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      controller.searchController.value = TextEditingValue(
                        text: keyword,
                        selection: TextSelection.collapsed(offset: keyword.length),
                      );
                      controller.doSearch();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.58),
                        child: Text(
                          keyword,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.t12.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SearchOptions extends StatelessWidget {
  const _SearchOptions({required this.controller});

  final livepool.SearchController controller;

  String _sortLabel(LiveSearchSortMode mode) => switch (mode) {
    LiveSearchSortMode.smart => i18n('search_sort_smart'),
    LiveSearchSortMode.platform => i18n('search_sort_platform'),
    LiveSearchSortMode.audience => i18n('search_sort_audience'),
    LiveSearchSortMode.followers => i18n('search_sort_followers'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Obx(
      () => Container(
        key: const ValueKey('search-options-card'),
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.55)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const LivePoolBoundedScrollPhysics(),
                clipBehavior: Clip.hardEdge,
                child: Row(
                  children: [
                    FilterChip(
                      avatar: const Icon(Icons.offline_bolt_rounded, size: 17),
                      label: Text(i18n('search_include_offline')),
                      selected: controller.includeOffline.v,
                      onSelected: controller.setIncludeOffline,
                    ),
                    const SizedBox(width: 8),
                    PopupMenuButton<LiveSearchSortMode>(
                      key: const ValueKey('search-sort-selector'),
                      tooltip: _sortLabel(controller.sortMode.v),
                      constraints: anchoredMenuConstraints(context),
                      initialValue: controller.sortMode.v,
                      onSelected: controller.setSortMode,
                      itemBuilder: (context) => [
                        for (final mode in LiveSearchSortMode.values)
                          PopupMenuItem(value: mode, child: Text(_sortLabel(mode))),
                      ],
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: kMinInteractiveDimension,
                          minHeight: kMinInteractiveDimension,
                        ),
                        child: Chip(
                          avatar: const Icon(Icons.sort_rounded, size: 17),
                          label: Text(_sortLabel(controller.sortMode.v)),
                        ),
                      ),
                    ),
                    if (controller.canOpenWebSearch) ...[
                      const SizedBox(width: 8),
                      ActionChip(
                        avatar: const Icon(Icons.open_in_browser_rounded, size: 17),
                        label: Text(i18n('continue_web_search')),
                        onPressed: controller.openWebSearch,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(child: _CapabilityNotice(text: controller.capabilityText)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Coverage notes can run to several lines for the "all platforms" tab; show
/// one line and let the user expand the rest instead of pushing results down.
class _CapabilityNotice extends StatefulWidget {
  const _CapabilityNotice({required this.text});
  final String text;

  @override
  State<_CapabilityNotice> createState() => _CapabilityNoticeState();
}

class _CapabilityNoticeState extends State<_CapabilityNotice> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant _CapabilityNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.3);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        final text = Text(
          widget.text,
          key: const ValueKey('search-capability-notice'),
          style: style,
          maxLines: _expanded ? null : 1,
          overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
        );
        if (!overflows) return text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            text,
            TextButton(
              key: const ValueKey('search-capability-toggle'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(i18n(_expanded ? 'notice_collapse' : 'notice_expand')),
            ),
          ],
        );
      },
    );
  }
}
