import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_controller.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_service.dart';

/// 直播源检测页：枚举平台目录房间，检查直播状态并验证取流可播放，
/// 结果按「可播放 / 无法播放」上下分组。
class SourceCheckPage extends GetView<SourceCheckController> {
  const SourceCheckPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(i18n('source_check_title')), centerTitle: true, elevation: 0),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        physics: const LivePoolScrollPhysics(),
        children: <Widget>[
          context.buildGroupTitle(i18n('source_check_scope')),
          Obx(
            () => SegmentedButton<String>(
              segments: <ButtonSegment<String>>[
                ButtonSegment<String>(
                  value: SourceCheckController.scopePlatform,
                  label: Text(i18n('source_check_scope_platform')),
                  icon: const Icon(Remix.live_line, size: 18),
                ),
                ButtonSegment<String>(
                  value: SourceCheckController.scopeAngel,
                  label: Text(i18n('source_check_scope_angel')),
                  icon: const Icon(Remix.puzzle_line, size: 18),
                ),
              ],
              selected: <String>{controller.scope.value},
              onSelectionChanged: controller.running.value
                  ? null
                  : (Set<String> selection) => controller.setScope(selection.first),
            ),
          ),
          const SizedBox(height: 16),
          Obx(
            () => controller.scope.value == SourceCheckController.scopePlatform
                ? _buildPlatformPicker(context)
                : _buildAngelHint(context),
          ),
          const SizedBox(height: 16),
          _buildAction(context),
          const SizedBox(height: 16),
          Obx(() => _buildProgress(context)),
          Obx(() => _buildResults(context)),
        ],
      ),
    );
  }

  Widget _buildPlatformPicker(BuildContext context) {
    final List<Site> sites = controller.sites;
    final String? selected = controller.selectedPlatformId.value;
    final bool allSelected = selected == SourceCheckController.allPlatformsId;
    final String value = allSelected || !sites.any((Site site) => site.id == selected)
        ? SourceCheckController.allPlatformsId
        : selected!;
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: i18n('source_check_platform'),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      items: <DropdownMenuItem<String>>[
        DropdownMenuItem<String>(
          value: SourceCheckController.allPlatformsId,
          child: Text(i18n('source_check_all_platforms'), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        for (final Site site in sites)
          DropdownMenuItem<String>(
            value: site.id,
            child: Text(site.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: controller.running.value ? null : controller.selectPlatform,
    );
  }

  Widget _buildAngelHint(BuildContext context) {
    final int count = controller.angelSites.length;
    return Text(
      '${i18n('source_check_scope_angel_hint')} ($count)',
      style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor),
    );
  }

  Widget _buildAction(BuildContext context) {
    return Obx(() {
      final bool running = controller.running.value;
      return Row(
        children: <Widget>[
          Expanded(
            child: FilledButton.icon(
              onPressed: running ? null : controller.start,
              icon: running
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Remix.radar_line, size: 18),
              label: Text(i18n('source_check_start')),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
            ),
          ),
          if (running) ...<Widget>[
            const SizedBox(width: 12),
            OutlinedButton(onPressed: controller.cancel, child: Text(i18n('source_check_cancel'))),
          ],
        ],
      );
    });
  }

  Widget _buildProgress(BuildContext context) {
    if (controller.phase.value.isEmpty) {
      return const SizedBox.shrink();
    }
    final int total = controller.total.value;
    final int done = controller.done.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(controller.phase.value, style: AppTextStyles.t12),
        if (controller.running.value) ...<Widget>[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: total > 0 ? done / total : null),
          ),
        ],
        if (total > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('$done / $total', style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor)),
          ),
      ],
    );
  }

  Widget _buildResults(BuildContext context) {
    final List<SourceCheckRoomResult> ok = controller.playable;
    final List<SourceCheckRoomResult> bad = controller.unplayable;
    if (ok.isEmpty && bad.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        context.buildGroupTitle('${i18n('source_check_playable')} (${ok.length})'),
        if (ok.isNotEmpty)
          context.buildModernCard(<Widget>[
            for (final SourceCheckRoomResult result in ok) _buildTile(context, result, true),
          ])
        else
          _buildEmptyNote(context, i18n('source_check_playable_empty')),
        const SizedBox(height: 16),
        context.buildGroupTitle('${i18n('source_check_unplayable')} (${bad.length})'),
        if (bad.isNotEmpty)
          context.buildModernCard(<Widget>[
            for (final SourceCheckRoomResult result in bad) _buildTile(context, result, false),
          ])
        else
          _buildEmptyNote(context, i18n('source_check_unplayable_empty')),
      ],
    );
  }

  Widget _buildEmptyNote(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 4),
      child: Text(text, style: AppTextStyles.t12.copyWith(color: Theme.of(context).hintColor)),
    );
  }

  Widget _buildTile(BuildContext context, SourceCheckRoomResult result, bool playable) {
    final String name = controller.displayNameFor(result.room);
    final String roomId = result.room.roomId?.trim() ?? '';
    final String label = playable
        ? (result.qualityLabel.isEmpty ? i18n('source_check_reason_playable') : result.qualityLabel)
        : _reasonLabel(result.reason);
    final String subtitle = <String>[result.platformName, if (roomId.isNotEmpty) roomId, label].join(' · ');
    return ListTile(
      leading: Icon(
        playable ? Remix.play_circle_fill : Remix.error_warning_line,
        // Playable/not-playable is a semantic pair: the failure side already uses
        // colorScheme.error, so the success side keeps a success green rather
        // than a theme accent. shade600 stays legible on dark presets, where
        // the old #2E7D32 nearly disappeared.
        color: playable ? Colors.green.shade600 : Theme.of(context).colorScheme.error,
      ),
      title: Text(name.isEmpty ? roomId : name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Remix.arrow_right_s_line, size: 18),
      onTap: () {
        unawaited(AppNavigator.toLiveRoomDetail(liveRoom: result.room));
      },
    );
  }

  String _reasonLabel(SourceCheckReason reason) {
    return switch (reason) {
      SourceCheckReason.offline => i18n('source_check_reason_offline'),
      SourceCheckReason.replay => i18n('source_check_reason_replay'),
      SourceCheckReason.banned => i18n('source_check_reason_banned'),
      SourceCheckReason.noQuality => i18n('source_check_reason_no_quality'),
      SourceCheckReason.noUrl => i18n('source_check_reason_no_url'),
      SourceCheckReason.probeFailed => i18n('source_check_reason_probe_failed'),
      SourceCheckReason.error => i18n('source_check_reason_error'),
      SourceCheckReason.timeout => i18n('source_check_reason_timeout'),
      _ => i18n('source_check_reason_unknown'),
    };
  }
}
