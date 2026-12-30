import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/history_controller.dart';
import 'package:livepool/core/config/refresh_config_controller.dart';
import 'package:livepool/core/widgets/refresh_indicators.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_layout.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.loadRoom});

  final Future<LiveRoom> Function(LiveRoom liveroom)? loadRoom;
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

/// 当前可展示的历史记录：已隐藏平台（如 IPTV）的旧条目不再显示。
/// 原始数据仍保留，重新放开平台后可恢复。
List<LiveRoom> visibleHistoryRooms(Iterable<LiveRoom> rooms) {
  return rooms
      .where((room) {
        final String platform = room.normalizedPlatformId;
        return platform.isEmpty || Sites.isSupported(platform);
      })
      .toList(growable: false);
}

class _HistoryPageState extends State<HistoryPage> {
  final refreshController = EasyRefreshController(controlFinishRefresh: true, controlFinishLoad: true);
  Future<void>? _refreshTask;
  bool _historyMutationBusy = false;

  @override
  void dispose() {
    refreshController.dispose();
    super.dispose();
  }

  Future<void> onRefresh() => _refreshTask ??= _refreshHistory().whenComplete(() => _refreshTask = null);

  Future<void> _refreshHistory() async {
    bool result = true;
    final history = HistoryController.to;
    final list = visibleHistoryRooms(history.historyRooms.v);
    final concurrency = RefreshConfigController.normalizeMaxConcurrentRefresh(
      SettingsService.to.refreshConfig.maxConcurrentRefresh.v,
    );
    final refreshed = await boundedAsyncMap<LiveRoom, LiveRoom>(
      list,
      maxConcurrent: concurrency,
      task: (room) async {
        final platform = room.platform;
        final roomId = room.roomId;
        if (platform == null || platform.isEmpty || roomId == null || roomId.isEmpty) {
          result = false;
          return room;
        }
        try {
          final newRoom = await (widget.loadRoom?.call(room) ?? Sites.of(platform).liveSite.getRoomDetail(room))
              .timeout(const Duration(seconds: 12));
          return preserveHistoryMetadata(newRoom, room);
        } catch (_) {
          result = false;
          return room;
        }
      },
      shouldCancel: () => !mounted,
    );
    if (!mounted || history.isClosed) return;
    try {
      await history.applyRefreshedRoomsDurably(list, refreshed);
    } catch (error) {
      debugPrint('History refresh persistence failed: $error');
      result = false;
      if (mounted) ToastUtil.show(i18n('history_changes_save_failed'));
    }
    if (result) {
      refreshController.finishRefresh(IndicatorResult.success);
      refreshController.resetFooter();
    } else {
      refreshController.finishRefresh(IndicatorResult.fail);
    }
  }

  void _showHistoryLimitDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => _HistoryLimitDialog(controller: HistoryController.to),
    );
  }

  Future<void> _clearHistory() async {
    final controller = HistoryController.to;
    if (_historyMutationBusy || controller.historyRooms.v.isEmpty || !mounted) return;
    final snapshot = List<LiveRoom>.from(controller.historyRooms.v);
    setState(() => _historyMutationBusy = true);
    try {
      final confirmed = await _showDestructiveConfirmation(
        title: i18n('clear_history'),
        message: i18n('clear_history_confirm_named', args: {'count': snapshot.length.toString()}),
        actionLabel: i18n('clear'),
      );
      if (confirmed && mounted && !controller.isClosed) {
        await controller.clearHistorySnapshotDurably(snapshot);
      }
    } catch (error) {
      debugPrint('Clearing history failed: $error');
      if (mounted) ToastUtil.show(i18n('history_changes_save_failed'));
    } finally {
      if (mounted) setState(() => _historyMutationBusy = false);
    }
  }

  Future<void> _deleteHistoryRoom(LiveRoom liveroom) async {
    final controller = HistoryController.to;
    if (_historyMutationBusy || !mounted || !controller.historyRooms.v.any((entry) => identical(entry, liveroom))) {
      return;
    }
    final title = _historyRoomLabel(liveroom);
    setState(() => _historyMutationBusy = true);
    try {
      final confirmed = await _showDestructiveConfirmation(
        title: i18n('delete'),
        message: i18n('remove_history_confirm_named', args: {'title': title}),
        actionLabel: i18n('delete'),
      );
      if (confirmed && mounted && !controller.isClosed) {
        await controller.clearHistorySnapshotDurably([liveroom]);
      }
    } catch (error) {
      debugPrint('Deleting history item failed: $error');
      if (mounted) ToastUtil.show(i18n('history_changes_save_failed'));
    } finally {
      if (mounted) setState(() => _historyMutationBusy = false);
    }
  }

  Future<bool> _showDestructiveConfirmation({
    required String title,
    required String message,
    required String actionLabel,
  }) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          useRootNavigator: true,
          builder: (dialogContext) => AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            title: Text(title, style: AppTextStyles.t16Bold),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(message, style: AppTextStyles.t14),
            ),
            actionsOverflowDirection: VerticalDirection.down,
            actionsOverflowButtonSpacing: 8,
            actions: [
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => Navigator.of(dialogContext, rootNavigator: true).pop(false),
                child: Text(i18n('cancel'), style: AppTextStyles.t14Muted),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                  foregroundColor: Theme.of(dialogContext).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(dialogContext, rootNavigator: true).pop(true),
                child: Text(actionLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LivePoolAppBar(
        title: Obx(() {
          final controller = HistoryController.to;
          final visibleCount = visibleHistoryRooms(controller.historyRooms.v).length;
          return Text(
            '${i18n("history")} '
            '($visibleCount/${_historyLimitLabel(controller.historyLimit.v)})',
          );
        }),
        actions: [
          IconButton(
            tooltip: i18n("history_limit"),
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => _showHistoryLimitDialog(context),
          ),
          Obx(() {
            if (visibleHistoryRooms(HistoryController.to.historyRooms.v).isEmpty) {
              return const SizedBox.shrink();
            }
            return IconButton(
              tooltip: i18n("clear_history"),
              icon: const Icon(Icons.delete_forever),
              onPressed: _historyMutationBusy ? null : _clearHistory,
            );
          }),
        ],
      ),
      body: Obx(() {
        const dense = true;
        final rooms = visibleHistoryRooms(HistoryController.to.historyRooms.v);
        return LayoutBuilder(
          builder: (context, constraint) {
            final width = constraint.maxWidth;
            int crossAxisCount = width > 1280 ? 4 : (width > 960 ? 3 : (width > 640 ? 2 : 1));
            if (dense) crossAxisCount = width > 1280 ? 5 : (width > 960 ? 4 : (width > 640 ? 3 : 2));
            final indicators = appRefreshIndicators(context, maxWidth: width);
            // 间距与页面留白沿用主题里的 grid 设置，和热门 / 关注页保持一致。
            final spacing = SettingsService.to.theme.liveGridCrossAxisSpacing;
            final mainAxisSpacing = SettingsService.to.theme.liveGridMainAxisSpacing;
            const horizontalPadding = 16.0;
            final itemWidth = (width - horizontalPadding * 2 - spacing * (crossAxisCount - 1)) / crossAxisCount;
            return EasyRefresh(
              header: indicators.header,
              footer: indicators.footer,
              controller: refreshController,
              onRefresh: onRefresh,
              onLoad: () => refreshController.finishLoad(IndicatorResult.noMore),
              child: rooms.isEmpty
                  ? EmptyView(icon: Icons.history_rounded, title: i18n("empty_history"), subtitle: '')
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(horizontalPadding, 12, horizontalPadding, 24),
                      // 历史记录是等高卡片列表。曾经用 WaterfallFlow 按列各堆各的：
                      // 卡片高度取决于标题行数和有无主播名，「【单排第一人】」这种
                      // 两行标题比「许多恩」高，两列一错位就一路歪下去，截图里到
                      // 第四张时右列已经被推后了 58px。改成定高网格后每行严格对齐。
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        crossAxisSpacing: spacing,
                        mainAxisSpacing: mainAxisSpacing,
                        mainAxisExtent: RoomCardLayoutMetrics.gridMainAxisExtent(
                          itemWidth: itemWidth,
                          appearance: SettingsService.to.roomCard.resolve(),
                          dense: dense,
                          textScaler: MediaQuery.textScalerOf(context),
                        ),
                      ),
                      itemCount: rooms.length,
                      itemBuilder: (context, index) => RoomCard(
                        room: rooms[index],
                        dense: dense,
                        showDelete: true,
                        deleteTooltip: i18n(
                          'remove_history_entry_named',
                          args: {'title': _historyRoomLabel(rooms[index])},
                        ),
                        onDelete: _historyMutationBusy ? null : () => _deleteHistoryRoom(rooms[index]),
                      ),
                    ),
            );
          },
        );
      }),
    );
  }
}

String _historyLimitLabel(int limit) => limit == unlimitedHistoryLimit ? i18n('history_unlimited') : '$limit';

String _historyRoomLabel(LiveRoom liveroom) {
  for (final candidate in [liveroom.title, liveroom.nick, liveroom.roomId]) {
    final value = candidate?.trim() ?? '';
    if (value.isNotEmpty) return value;
  }
  return i18n('untitled_room');
}

class _HistoryLimitDialog extends StatefulWidget {
  const _HistoryLimitDialog({required this.controller});
  final HistoryController controller;
  @override
  State<_HistoryLimitDialog> createState() => _HistoryLimitDialogState();
}

class _HistoryLimitDialogState extends State<_HistoryLimitDialog> {
  late int draftLimit;
  final customController = TextEditingController();
  String? customErrorKey;
  bool _saving = false;
  static const presetOptions = <int>[20, 50, 100, 200, 500];

  @override
  void initState() {
    super.initState();
    draftLimit = widget.controller.historyLimit.v;
  }

  @override
  void dispose() {
    customController.dispose();
    super.dispose();
  }

  void _selectLimit(int value) {
    setState(() {
      draftLimit = value;
      customErrorKey = null;
    });
  }

  void _applyCustomLimit() {
    if (_saving) return;
    final value = int.tryParse(customController.text.trim());
    if (value == null || value < 0) {
      setState(() => customErrorKey = 'history_limit_invalid');
      return;
    }
    setState(() {
      draftLimit = normalizeHistoryLimit(value);
      customErrorKey = null;
      customController.clear();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.controller.setHistoryLimitDurably(draftLimit);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      debugPrint('Saving history limit failed: $error');
      if (mounted) ToastUtil.show(i18n('history_changes_save_failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(i18n("history_limit"), style: AppTextStyles.t16Bold),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SizedBox(
          width: MediaQuery.sizeOf(context).width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(i18n('history_limit_presets'), style: AppTextStyles.t12Muted),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ...presetOptions.map(
                    (value) => ChoiceChip(
                      label: Text('$value', style: AppTextStyles.t12),
                      selected: draftLimit == value,
                      onSelected: _saving ? null : (_) => _selectLimit(value),
                    ),
                  ),
                  ChoiceChip(
                    label: Text(i18n('history_unlimited'), style: AppTextStyles.t12),
                    selected: draftLimit == unlimitedHistoryLimit,
                    onSelected: _saving ? null : (_) => _selectLimit(unlimitedHistoryLimit),
                  ),
                  if (!presetOptions.contains(draftLimit) && draftLimit != unlimitedHistoryLimit)
                    ChoiceChip(
                      label: Text('$draftLimit', style: AppTextStyles.t12),
                      selected: true,
                      onSelected: _saving ? null : (_) {},
                    ),
                ],
              ),
              const SizedBox(height: 24),
              Text(i18n('history_limit_custom'), style: AppTextStyles.t13Medium),
              const SizedBox(height: 12),
              TextField(
                controller: customController,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _applyCustomLimit(),
                onChanged: (_) {
                  if (customErrorKey != null) setState(() => customErrorKey = null);
                },
                style: AppTextStyles.t14,
                decoration: InputDecoration(
                  hintText: '50',
                  suffixText: i18n("items"),
                  suffixStyle: AppTextStyles.t12Muted,
                  errorText: customErrorKey == null ? null : i18n(customErrorKey!),
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _saving ? null : _applyCustomLimit,
                  child: Text(i18n("apply"), style: AppTextStyles.t13Medium.copyWith(color: theme.colorScheme.primary)),
                ),
              ),
              const SizedBox(height: 16),
              Text('${i18n("current_value")}: ${_historyLimitLabel(draftLimit)}', style: AppTextStyles.t12Muted),
              const SizedBox(height: 6),
              Text(i18n('history_limit_desc'), style: AppTextStyles.t12Muted),
            ],
          ),
        ),
      ),
      actionsOverflowDirection: VerticalDirection.down,
      actionsOverflowButtonSpacing: 8,
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(i18n("cancel"), style: AppTextStyles.t14Muted),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(i18n("confirm"), style: AppTextStyles.t14Primary),
        ),
      ],
    );
  }
}
