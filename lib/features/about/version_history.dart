import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/features/version/app_update_flow.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:markdown_widget/widget/all.dart';
import 'package:markdown_widget/config/configs.dart';
import 'package:livepool/core/models/release_model.dart';
import 'package:livepool/features/about/widgets/release_history_repository.dart';

class VersionHistoryPage extends StatefulWidget {
  const VersionHistoryPage({super.key, this.openExternalUrl, this.downloadRelease, this.releaseLoader});

  final ReleaseHistoryExternalLauncher? openExternalUrl;
  final ReleaseHistoryDownloadHandler? downloadRelease;

  /// Defaults to [ReleaseHistoryRepository.load]; tests supply fixed history.
  final ReleaseHistoryLoader? releaseLoader;

  @override
  State<VersionHistoryPage> createState() => _VersionHistoryPageState();
}

class _VersionHistoryPageState extends State<VersionHistoryPage> {
  final RxList<ReleaseModel> allReleased = <ReleaseModel>[].obs;
  final RxBool historyLoading = false.obs;
  final RxBool historyError = false.obs;
  final RxInt _selectedHistoryIndex = 0.obs;
  bool _downloadInProgress = false;

  ReleaseHistoryRepository get _repository => ReleaseHistoryRepository.instance;

  @override
  void initState() {
    super.initState();
    unawaited(loadReleaseHistory());
  }

  Future<void> loadReleaseHistory({bool forceRefresh = false}) async {
    if (allReleased.isNotEmpty && !forceRefresh) return;
    if (historyLoading.value) return;

    final selectedIndex = _selectedHistoryIndex.value;
    final selectedVersion = selectedIndex >= 0 && selectedIndex < allReleased.length
        ? allReleased[selectedIndex].version
        : null;
    historyLoading.value = true;
    historyError.value = false;
    try {
      final loader = widget.releaseLoader;
      final releases = loader != null ? await loader() : await _repository.load(forceRefresh: forceRefresh);
      if (!mounted) return;
      allReleased.assignAll(releases);
      final preservedIndex = selectedVersion == null
          ? -1
          : releases.indexWhere((release) => release.version == selectedVersion);
      _selectedHistoryIndex.value = preservedIndex >= 0 ? preservedIndex : 0;
    } catch (_) {
      if (!mounted) return;
      historyError.value = true;
      if (allReleased.isNotEmpty) _showMessage(context, 'version_history_load_failed');
    } finally {
      if (mounted) historyLoading.value = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final textScale = mediaQuery.textScaler.scale(1);
    final isDesktopLayout = screenWidth > 760 && textScale <= 1.5;
    final toolbarHeight = textScale <= 1.5 ? kToolbarHeight : math.min(152.0, 44 + 36 * textScale);

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: LivePoolAppBar(
        toolbarHeight: toolbarHeight,
        title: Text(i18n('version_history_desc'), maxLines: 2, overflow: TextOverflow.ellipsis),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Obx(
              () => IconButton(
                onPressed: historyLoading.value ? null : () => loadReleaseHistory(forceRefresh: true),
                style: IconButton.styleFrom(
                  backgroundColor: theme.colorScheme.surfaceContainerLow,
                  foregroundColor: theme.colorScheme.primary,
                  disabledForegroundColor: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                  side: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5), width: 0.7),
                ),
                icon: historyLoading.value
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Remix.refresh_line, size: 20),
                tooltip: i18n('refresh'),
              ),
            ),
          ),
        ],
      ),
      body: Obx(() {
        final versions = allReleased.toList(growable: false);
        final loading = historyLoading.value;
        if (loading && versions.isEmpty) return const AppStatusView(type: AppStatusType.loading);
        if (historyError.value && versions.isEmpty) {
          return AppStatusView(
            type: AppStatusType.error,
            onButtonPressed: () => loadReleaseHistory(forceRefresh: true),
          );
        }
        if (versions.isEmpty) return const AppStatusView(type: AppStatusType.empty);

        final selectedIndex = math.min(_selectedHistoryIndex.value, versions.length - 1);
        final content = isDesktopLayout
            ? _buildDesktopHistory(context, versions, selectedIndex)
            : _buildMobileHistory(context, versions);
        return Stack(
          children: [
            Positioned.fill(child: content),
            if (loading)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(key: ValueKey('release-history-refresh-progress'), minHeight: 2),
              ),
          ],
        );
      }),
    );
  }

  Widget _buildDesktopHistory(BuildContext context, List<ReleaseModel> versions, int selectedIndex) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Row(
      key: const ValueKey('release-history-desktop-layout'),
      children: [
        Container(
          width: 320,
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow.withValues(alpha: 0.45),
            border: Border(right: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4), width: 1)),
          ),
          child: ListView.builder(
            key: const ValueKey('release-history-desktop-list'),
            physics: const LivePoolScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
            itemCount: versions.length,
            itemBuilder: (context, index) {
              final item = versions[index];
              final isCurrent = selectedIndex == index;
              final isLatest = index == 0;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: isCurrent
                      ? colors.primary.withValues(alpha: isDark ? 0.16 : 0.09)
                      : colors.surfaceContainerLow,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: isCurrent
                          ? colors.primary.withValues(alpha: 0.45)
                          : colors.outlineVariant.withValues(alpha: 0.5),
                      width: isCurrent ? 1.2 : 0.7,
                    ),
                  ),
                  child: InkWell(
                    key: ValueKey('release-history-desktop-${item.version}'),
                    onTap: () => _selectedHistoryIndex.value = index,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                      child: Row(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 4,
                            height: 34,
                            decoration: BoxDecoration(
                              color: isCurrent ? colors.primary : Colors.transparent,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'v${item.version}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: isCurrent ? colors.primary : colors.onSurface,
                                      ),
                                    ),
                                    if (isLatest) const _LatestTag(),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Icon(
                                      Remix.calendar_2_line,
                                      size: 12,
                                      color: colors.onSurfaceVariant.withValues(alpha: 0.65),
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        item.date,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall?.copyWith(
                                          color: colors.onSurfaceVariant.withValues(alpha: 0.75),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(Remix.arrow_right_s_line, size: 16, color: isCurrent ? colors.primary : colors.outline),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: _DesktopChangelogDetailPanel(
            key: ValueKey('release-history-detail-${versions[selectedIndex].version}'),
            item: versions[selectedIndex],
            isLatest: selectedIndex == 0,
            isDark: Theme.of(context).brightness == Brightness.dark,
            onOpenRelease: _releaseAction(context, versions[selectedIndex].github),
            onCopy: (file) => _copyDownloadLink(context, file),
            onDownload: (file) => _confirmDownload(context, file),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileHistory(BuildContext context, List<ReleaseModel> versions) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListView.separated(
      key: const ValueKey('release-history-mobile-list'),
      physics: const LivePoolScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      itemCount: versions.length,
      separatorBuilder: (context, index) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = versions[index];
        final isLatest = index == 0;
        final fileSize = item.files.isNotEmpty ? item.files.first.size : '--';
        return Material(
          color: colors.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.55), width: 0.7),
          ),
          child: InkWell(
            key: ValueKey('release-history-mobile-${item.version}'),
            onTap: () => _showMobileDetailsDialog(context, item, isLatest: isLatest),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _VersionBadge(version: item.version),
                            if (isLatest) const _LatestTag(),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 14,
                          runSpacing: 4,
                          children: [
                            _MetaLabel(icon: Remix.calendar_2_line, text: item.date),
                            _MetaLabel(
                              icon: Remix.inbox_archive_line,
                              text: i18n('version_file_size', args: {'size': fileSize}),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainer,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.45), width: 0.7),
                    ),
                    child: Icon(Remix.arrow_right_s_line, size: 16, color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showMobileDetailsDialog(BuildContext context, ReleaseModel item, {bool isLatest = false}) async {
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (dialogContext) {
        final mediaQuery = MediaQuery.of(dialogContext);
        final dialogTheme = Theme.of(dialogContext);
        final colors = dialogTheme.colorScheme;
        final dialogHeight = math.max(
          320.0,
          math.min(680.0, mediaQuery.size.height - mediaQuery.padding.vertical - 48),
        );
        return SafeArea(
          child: Dialog(
            clipBehavior: Clip.antiAlias,
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
            backgroundColor: colors.surfaceContainerLow,
            surfaceTintColor: Colors.transparent,
            child: SizedBox(
              width: math.min(680, mediaQuery.size.width - 32),
              height: dialogHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _VersionDetailHeader(
                    item: item,
                    isLatest: isLatest,
                    onOpenRelease: _releaseAction(dialogContext, item.github),
                    onClose: () => Navigator.of(dialogContext).pop(),
                  ),
                  Divider(height: 1, thickness: 1, color: colors.outlineVariant.withValues(alpha: 0.45)),
                  Expanded(
                    child: SingleChildScrollView(
                      key: const ValueKey('release-history-detail-scroll'),
                      physics: const LivePoolScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                      child: _VersionChangelogAndFilesWidget(
                        item: item,
                        isDark: dialogTheme.brightness == Brightness.dark,
                        onCopy: (file) => _copyDownloadLink(dialogContext, file),
                        onDownload: (file) => _confirmDownload(dialogContext, file),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      border: Border(top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45), width: 1)),
                    ),
                    child: SizedBox(
                      height: 44,
                      child: FilledButton.tonal(
                        key: const ValueKey('release-history-close-details'),
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          textStyle: dialogTheme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        child: Text(i18n('close')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  VoidCallback? _releaseAction(BuildContext context, String rawUrl) {
    final uri = _repository.webUri(rawUrl);
    return uri == null ? null : () => _openRelease(context, uri);
  }

  Future<void> _openRelease(BuildContext context, Uri uri) async {
    var opened = false;
    try {
      opened = await (widget.openExternalUrl?.call(uri) ?? launchUrl(uri, mode: LaunchMode.externalApplication));
    } catch (_) {
      opened = false;
    }
    if (context.mounted && !opened) _showMessage(context, 'external_browser_not_opened');
  }

  Future<void> _copyDownloadLink(BuildContext context, ReleaseFileModel file) async {
    final uri = _repository.webUri(file.url);
    if (uri == null) return;
    await Clipboard.setData(ClipboardData(text: uri.toString()));
    if (context.mounted) _showMessage(context, 'copied_to_clipboard');
  }

  Future<void> _confirmDownload(BuildContext context, ReleaseFileModel file) async {
    if (_downloadInProgress || !mounted || !context.mounted) return;
    final uri = _repository.webUri(file.url);
    if (uri == null) return;
    _downloadInProgress = true;
    try {
      final declaredName = file.name.trim();
      final pathName = uri.pathSegments.reversed
          .map((segment) => segment.trim())
          .firstWhere((segment) => segment.isNotEmpty, orElse: () => '');
      final displayName = declaredName.isNotEmpty
          ? declaredName
          : pathName.isNotEmpty
          ? pathName
          : i18n('version_history_unnamed_file');
      final confirmed = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          title: Text(i18n('download')),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(i18n('open_download_confirm_named', args: {'name': displayName})),
          ),
          actionsOverflowDirection: VerticalDirection.down,
          actionsOverflowButtonSpacing: 8,
          actions: [
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(i18n('cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(i18n('download'), textAlign: TextAlign.center),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !context.mounted) return;

      final handler = widget.downloadRelease;
      if (handler != null) {
        await handler(uri.toString(), fileName: file.name);
      } else {
        await downloadAndInstallApk(uri.toString(), fileName: file.name);
      }
    } catch (_) {
      if (mounted && context.mounted) _showMessage(context, 'version_history_download_failed');
    } finally {
      _downloadInProgress = false;
    }
  }

  void _showMessage(BuildContext context, String key) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(i18n(key))));
  }
}

class _VersionBadge extends StatelessWidget {
  const _VersionBadge({required this.version, this.large = false});

  final String version;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: large ? 12 : 10, vertical: large ? 6 : 5),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: theme.brightness == Brightness.dark ? 0.72 : 0.9),
        borderRadius: BorderRadius.circular(large ? 12 : 10),
        border: Border.all(color: colors.primary.withValues(alpha: 0.16), width: 1),
      ),
      child: Text(
        'v$version',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
          color: colors.onPrimaryContainer,
          letterSpacing: 0.2,
          fontSize: large ? (theme.textTheme.titleLarge?.fontSize ?? 20) : null,
        ),
      ),
    );
  }
}

class _LatestTag extends StatelessWidget {
  const _LatestTag();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.primary.withValues(alpha: 0.22), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Remix.fire_line, size: 12, color: colors.primary),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              i18n('version_history_latest_badge'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.primary, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaLabel extends StatelessWidget {
  const _MetaLabel({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: colors.onSurfaceVariant.withValues(alpha: 0.65)),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant.withValues(alpha: 0.85)),
          ),
        ),
      ],
    );
  }
}

class _DesktopChangelogDetailPanel extends StatelessWidget {
  const _DesktopChangelogDetailPanel({
    super.key,
    required this.item,
    required this.isLatest,
    required this.isDark,
    required this.onOpenRelease,
    required this.onCopy,
    required this.onDownload,
  });

  final ReleaseModel item;
  final bool isLatest;
  final bool isDark;
  final VoidCallback? onOpenRelease;
  final ValueChanged<ReleaseFileModel> onCopy;
  final ValueChanged<ReleaseFileModel> onDownload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 24, 24),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _VersionDetailHeader(item: item, isLatest: isLatest, onOpenRelease: onOpenRelease),
            Divider(height: 1, thickness: 1, color: colors.outlineVariant.withValues(alpha: 0.45)),
            Expanded(
              child: SingleChildScrollView(
                physics: const LivePoolScrollPhysics(),
                padding: const EdgeInsets.all(20),
                child: _VersionChangelogAndFilesWidget(
                  item: item,
                  isDark: isDark,
                  onCopy: onCopy,
                  onDownload: onDownload,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VersionDetailHeader extends StatelessWidget {
  const _VersionDetailHeader({required this.item, required this.isLatest, required this.onOpenRelease, this.onClose});

  final ReleaseModel item;
  final bool isLatest;
  final VoidCallback? onOpenRelease;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final authorName = item.author.name.trim();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primary.withValues(alpha: isDark ? 0.22 : 0.13),
            colors.primaryContainer.withValues(alpha: isDark ? 0.30 : 0.55),
            colors.surfaceContainerLow.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.6, 1.0],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _VersionBadge(version: item.version, large: true),
                        if (isLatest) const _LatestTag(),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _ReleaseAvatar(url: item.author.avatar, size: 24),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (authorName.isNotEmpty)
                                Text(
                                  authorName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface,
                                  ),
                                ),
                              Text(
                                i18n('version_published_at', args: {'date': item.date}),
                                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (onClose != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: i18n('close'),
                  visualDensity: VisualDensity.compact,
                  style: IconButton.styleFrom(
                    backgroundColor: colors.surfaceContainerLow.withValues(alpha: 0.75),
                    foregroundColor: colors.onSurfaceVariant,
                    side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.45), width: 0.7),
                  ),
                  onPressed: onClose,
                  icon: const Icon(Remix.close_line, size: 18),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('release-history-open-release'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                foregroundColor: colors.primary,
                backgroundColor: colors.surfaceContainerLow.withValues(alpha: 0.65),
                side: BorderSide(color: colors.primary.withValues(alpha: 0.28), width: 1),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
              onPressed: onOpenRelease,
              icon: const Icon(Remix.link, size: 16),
              label: Text(i18n('version_history_open_release'), textAlign: TextAlign.center),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReleaseAvatar extends StatelessWidget {
  const _ReleaseAvatar({required this.url, this.size = 24});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = ReleaseHistoryRepository.instance.webUri(url);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        shape: BoxShape.circle,
        border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5), width: 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: uri == null
          ? Icon(Remix.user_line, size: size * 0.55, color: theme.colorScheme.onSurfaceVariant)
          : Image.network(
              uri.toString(),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) =>
                  Icon(Remix.user_line, size: size * 0.55, color: theme.colorScheme.onSurfaceVariant),
            ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 14, color: colors.primary),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface),
        ),
      ],
    );
  }
}

class _VersionChangelogAndFilesWidget extends StatelessWidget {
  const _VersionChangelogAndFilesWidget({
    required this.item,
    required this.isDark,
    required this.onCopy,
    required this.onDownload,
  });

  final ReleaseModel item;
  final bool isDark;
  final ValueChanged<ReleaseFileModel> onCopy;
  final ValueChanged<ReleaseFileModel> onDownload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final baseConfig = isDark ? MarkdownConfig.darkConfig : MarkdownConfig.defaultConfig;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeading(icon: Remix.article_line, title: i18n('update_log')),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: MarkdownBlock(
            data: item.changelog,
            config: baseConfig.copy(
              configs: [
                PConfig(
                  textStyle: (textTheme.bodyMedium ?? const TextStyle()).copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.65,
                  ),
                ),
                H1Config(
                  style: (textTheme.titleLarge ?? const TextStyle()).copyWith(
                    fontWeight: FontWeight.bold,
                    color: colors.onSurface,
                    height: 1.4,
                  ),
                ),
                H2Config(
                  style: (textTheme.titleMedium ?? const TextStyle()).copyWith(
                    fontWeight: FontWeight.bold,
                    color: colors.onSurface,
                    height: 1.4,
                  ),
                ),
                H3Config(
                  style: (textTheme.titleSmall ?? const TextStyle()).copyWith(
                    fontWeight: FontWeight.bold,
                    color: colors.onSurface,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (item.files.isNotEmpty) ...[
          const SizedBox(height: 24),
          _SectionHeading(icon: Remix.box_3_line, title: i18n('download_files')),
          const SizedBox(height: 10),
          for (var index = 0; index < item.files.length; index++)
            _ReleaseFileCard(
              key: ValueKey('release-history-file-$index'),
              file: item.files[index],
              onCopy: () => onCopy(item.files[index]),
              onDownload: () => onDownload(item.files[index]),
            ),
        ],
      ],
    );
  }
}

class _ReleaseFileCard extends StatelessWidget {
  const _ReleaseFileCard({super.key, required this.file, required this.onCopy, required this.onDownload});

  final ReleaseFileModel file;
  final VoidCallback onCopy;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasLink = ReleaseHistoryRepository.instance.webUri(file.url) != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: colors.surfaceContainer.withValues(alpha: 0.75),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.45), width: 0.8),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          final compact = constraints.maxWidth < 420 || textScale > 1.5;
          final verticalActions = constraints.maxWidth < 300 || textScale > 2;
          final details = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [colors.primary.withValues(alpha: 0.16), colors.primary.withValues(alpha: 0.06)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.primary.withValues(alpha: 0.12), width: 1),
                ),
                child: Icon(Remix.box_3_line, color: colors.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      maxLines: compact ? null : 3,
                      overflow: compact ? TextOverflow.visible : TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: colors.onSurface),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      i18n('version_downloads_count', args: {'size': file.size, 'count': file.downloads.toString()}),
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant.withValues(alpha: 0.8)),
                    ),
                  ],
                ),
              ),
            ],
          );
          if (!compact) {
            return Row(
              children: [
                Expanded(child: details),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: i18n('copy_link'),
                  style: _fileActionStyle(theme),
                  onPressed: hasLink ? onCopy : null,
                  icon: const Icon(Remix.file_copy_2_fill, size: 16),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: i18n('download'),
                  style: _fileActionStyle(theme),
                  onPressed: hasLink ? onDownload : null,
                  icon: const Icon(Remix.download_2_line, size: 16),
                ),
              ],
            );
          }

          final copyButton = Tooltip(
            message: i18n('copy_link'),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.7), width: 0.8),
                foregroundColor: colors.onSurface,
              ),
              onPressed: hasLink ? onCopy : null,
              icon: const Icon(Remix.file_copy_2_fill, size: 16),
              label: Text(i18n('copy_link'), textAlign: TextAlign.center),
            ),
          );
          final downloadButton = Tooltip(
            message: i18n('download'),
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: hasLink ? onDownload : null,
              icon: const Icon(Remix.download_2_line, size: 16),
              label: Text(i18n('download'), textAlign: TextAlign.center),
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              details,
              const SizedBox(height: 12),
              if (verticalActions) ...[
                copyButton,
                const SizedBox(height: 8),
                downloadButton,
              ] else
                Row(
                  children: [
                    Expanded(child: copyButton),
                    const SizedBox(width: 8),
                    Expanded(child: downloadButton),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  ButtonStyle _fileActionStyle(ThemeData theme) {
    return IconButton.styleFrom(
      backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.08),
      foregroundColor: theme.colorScheme.primary,
    );
  }
}
