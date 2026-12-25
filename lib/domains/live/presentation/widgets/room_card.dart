import 'dart:async';

import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/common_avatar.dart';
import 'package:livepool/core/widgets/fallback_network_image.dart';
import 'package:livepool/core/platform/share_command_handler.dart';
import 'package:livepool/domains/live/presentation/tags/tag_management_controller.dart';
import 'package:livepool/core/utils/event_bus.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/data/favorite_room_controller.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_parts.dart';
import 'package:livepool/domains/live/presentation/widgets/pk_badge.dart';
import 'package:livepool/domains/live/presentation/widgets/room_card_layout.dart';
import 'package:livepool/domains/live/presentation/widgets/source_check_status.dart';
import 'package:livepool/core/source_check/source_check_result_store.dart';

double _roomTagTextScale(BuildContext context) {
  final style = AppTextStyles.t13;
  final fontSize = style.fontSize ?? 13;
  return fontSize > 0 ? MediaQuery.textScalerOf(context).scale(fontSize) / fontSize : 1;
}

double _roomTagItemExtent(BuildContext context) {
  final textScaler = MediaQuery.textScalerOf(context);

  double singleLineHeight(TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: 'Ag', style: style),
      textDirection: Directionality.of(context),
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }

  return (singleLineHeight(AppTextStyles.t13) + 3 + singleLineHeight(AppTextStyles.t11) + 24).ceilToDouble().clamp(
    68.0,
    double.infinity,
  );
}

class RoomCard extends StatelessWidget {
  const RoomCard({
    super.key,
    required this.room,
    this.dense = false,
    this.statusPending = false,
    this.statusPendingLabel,
    this.showDelete = false,
    this.onDelete,
    this.deleteTooltip,
    this.settingsViewport,
    this.forceCoverPlatformBadge = false,
  });
  final LiveRoom room;
  final bool dense;
  final bool statusPending;
  final String? statusPendingLabel;
  final bool showDelete;
  final VoidCallback? onDelete;
  final String? deleteTooltip;
  final RoomCardViewport? settingsViewport;

  /// 关注页要无条件在封面左上角标出平台，不能被卡片外观设置关掉。
  final bool forceCoverPlatformBadge;
  Widget _buildCover(BuildContext context, bool isDark, double availableWidth) {
    final coverUrl = normalizeNetworkImageUrl(room.cover);

    if (coverUrl.isEmpty) {
      return _coverFallback(context);
    }

    // 封面宽度直接沿用 build() 里那一层 LayoutBuilder 已经量到的卡片宽度，
    // 不再在封面内部再套一层 LayoutBuilder：每张卡片两个布局边界，滚动时新建
    // 的行要多走一轮「布局 -> 再 build」，是甩动中最容易堆积的那部分开销。
    // 宽度不可知时退回屏宽一半，与原来的兜底一致。
    final double logicalWidth = availableWidth.isFinite ? availableWidth : MediaQuery.sizeOf(context).width / 2;
    final int cacheWidth = (logicalWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(240, 720).toInt();

    // Keep a stable image element and an encoded disk entry. The previous
    // global epoch rebuilt every visible Image.network at once, discarded the
    // old pixels and forced independent network/decode progress callbacks for
    // the full grid. That was the main source of mixed placeholders, flashes
    // and CPU spikes during refresh and tab switching.
    return Obx(() {
      final epoch = SettingsService.to.cache.imageCacheEpoch.value;
      return FallbackNetworkImage(
        imageUrl: coverUrl,
        cacheKeySuffix: epoch == 0 ? null : '$epoch',
        memCacheWidth: cacheWidth,
        placeholder: (BuildContext context) => _coverPlaceholder(context, isDark),
        errorWidget: (BuildContext context) => _coverFallback(context),
      );
    });
  }

  Widget _coverPlaceholder(BuildContext context, bool isDark) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        // Do not create one infinite AnimationController per loading card. A
        // page of failed/slow covers used to repaint the complete grid at the
        // monitor refresh rate and could saturate Android CPU during startup.
        child: Icon(
          Icons.live_tv_rounded,
          size: 24,
          color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.48),
        ),
      ),
    );
  }

  /// 封面彻底拿不到时的占位。
  ///
  /// 用主播名首字而不是一个「加载失败」图标：插件没给台标的分区（小雅直播的
  /// TW 频道就是这样，六个频道共用一张已经不存在的默认封面）整页都会落到这里，
  /// 破图图标看着像功能坏了，首字方块至少读得出是哪个房间。
  Widget _coverFallback(BuildContext context) {
    final String nick = room.nick?.trim() ?? '';
    final String title = room.title?.trim() ?? '';
    final String name = nick.isNotEmpty ? nick : title;
    final String initial = name.isEmpty ? '·' : String.fromCharCode(name.runes.first);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('room-card-cover-fallback'),
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: AppTextStyles.t20.copyWith(fontWeight: FontWeight.w700, color: scheme.primary),
      ),
    );
  }

  void onTap(BuildContext context) {
    unawaited(AppNavigator.toLiveRoomDetail(liveRoom: room));
  }

  void showFollowDialog(
    BuildContext context,
    ThemeData theme, {
    required String anchorName,
    required VoidCallback onConfirm,
  }) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: theme.colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            i18n('follow'),
            style: AppTextStyles.t16.copyWith(fontWeight: FontWeight.bold, color: theme.colorScheme.onSurface),
          ),
          content: Text(
            i18n('dialog_follow_anchor_ask').replaceAll('{name}', anchorName),
            style: AppTextStyles.t14.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(i18n('cancel'), style: AppTextStyles.t14.copyWith(color: theme.colorScheme.secondary)),
            ),
            Theme(
              data: ThemeData(useMaterial3: true),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                  onConfirm();
                },
                child: Text(
                  i18n('follow'),
                  style: AppTextStyles.t14.copyWith(color: theme.colorScheme.onPrimary, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void onLongPress(BuildContext context) {
    final TagManagementController tagController = Get.find<TagManagementController>();
    final theme = Theme.of(context);
    final bool isFollowed = FavoriteRoomController.to.isFavorite(room);
    final bool isImportant = FavoriteRoomController.to.isImportant(room);

    unawaited(
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: theme.colorScheme.surface,
          elevation: 6,
          shadowColor: Colors.black.withValues(alpha: 0.12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          titlePadding: const EdgeInsets.fromLTRB(24, 20, 16, 0),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: PlatformLogoAsset(asset: Sites.logoForId(room.normalizedPlatformId), size: 28),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  room.nick ?? '',
                  style: AppTextStyles.t16.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.3),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),

              IconButton(
                tooltip: i18n('share'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(RemixIcons.share_forward_line, size: 20, color: theme.colorScheme.primary),
                onPressed: () {
                  Navigator.pop(dialogContext);
                  ShareCommandHandler.instance.onShareRoomPressed(room);
                },
              ),
              SizedBox(width: 6),
              IconButton(
                tooltip: i18n('set_room_tags'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(
                  Remix.price_tag_3_line,
                  size: 20,
                  color: isFollowed ? theme.colorScheme.primary : theme.disabledColor.withValues(alpha: 0.6),
                ),
                onPressed: () {
                  Navigator.pop(dialogContext);
                  if (isFollowed) {
                    unawaited(_showTagSelectionGridModal(context, theme, tagController));
                  } else {
                    ToastUtil.show(i18n('tags_need_follow_tip'));
                    showFollowDialog(
                      context,
                      theme,
                      anchorName: room.nick ?? '',
                      onConfirm: () async {
                        try {
                          final favorites = FavoriteRoomController.to;
                          final changed = await favorites.addRoomDurably(room);
                          if (changed) EventBus.instance.emit('changeFavorite', true);
                          if (context.mounted && favorites.isFavorite(room)) {
                            await _showTagSelectionGridModal(context, theme, tagController);
                          }
                        } catch (error) {
                          debugPrint('Favorite room change failed: $error');
                          ToastUtil.show(i18n('favorite_changes_save_failed'));
                        }
                      },
                    );
                  }
                },
              ),
              SizedBox(width: 6),
              // 重点关注：关注页顶部头像横排只画这一批主播。必须是已关注状态
              // 才有意义（横排是关注集合的子集），未关注时给一句提示而不是静默。
              IconButton(
                tooltip: isImportant ? i18n('favorite_important_remove') : i18n('favorite_important_add'),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(
                  isImportant ? Remix.star_fill : Remix.star_line,
                  size: 20,
                  color: isImportant
                      ? theme.colorScheme.primary
                      : (isFollowed ? theme.colorScheme.onSurfaceVariant : theme.disabledColor.withValues(alpha: 0.6)),
                ),
                onPressed: () {
                  final favorites = FavoriteRoomController.to;
                  final result = favorites.toggleImportant(room);
                  if (result == null) {
                    ToastUtil.show(i18n('favorite_important_need_follow'));
                    return;
                  }
                  Navigator.pop(dialogContext);
                  ToastUtil.show(i18n(result ? 'favorite_important_added' : 'favorite_important_removed'));
                },
              ),
            ],
          ),
          content: Container(
            width: double.maxFinite,
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.dividerColor.withValues(alpha: 0.04), width: 0.8),
                  ),
                  child: Text(
                    room.title ?? '',
                    style: AppTextStyles.t14.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w500,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    i18n('room_id_label', args: {"id": ?room.roomId}),
                    style: AppTextStyles.t11.copyWith(
                      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FollowButton(room: room),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                i18n('close'),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showTagSelectionGridModal(
    BuildContext context,
    ThemeData theme,
    TagManagementController tagController,
  ) async {
    final availableTagIds = tagController.tags.map((tag) => tag.id).toSet();
    final tempSelectedIds = tagController
        .getTagsForRoom(room)
        .where(availableTagIds.contains)
        .toSet()
        .toList(growable: true);
    final nameController = TextEditingController();
    final descController = TextEditingController();
    final nameFocusNode = FocusNode();

    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final bool isSmallScreen = screenWidth < 600;

    bool showAddSection = false;
    bool tagCreationPending = false;
    bool assignmentPending = false;
    String? nameErrorText;
    final tagScrollController = ScrollController();
    void clearName(StateSetter setModalState) {
      nameController.clear();
      if (nameErrorText != null) setModalState(() => nameErrorText = null);
      nameFocusNode.requestFocus();
    }

    Future<void> submitNewTag(BuildContext dialogContext, StateSetter setModalState) async {
      if (tagCreationPending || assignmentPending) return;
      final name = nameController.text.trim();
      final validation = tagController.validateTagName(name);
      if (validation != TagNameValidation.valid) {
        setModalState(() {
          nameErrorText = switch (validation) {
            TagNameValidation.empty => i18n('tag_name_empty_error'),
            TagNameValidation.duplicate => i18n('tag_name_duplicate_error'),
            TagNameValidation.valid => null,
          };
        });
        nameFocusNode.requestFocus();
        return;
      }
      setModalState(() => tagCreationPending = true);
      try {
        if (!await tagController.addTag(name, descController.text)) {
          if (!dialogContext.mounted) return;
          setModalState(() {
            tagCreationPending = false;
            nameErrorText = i18n('tag_invalid_or_duplicate');
          });
          nameFocusNode.requestFocus();
          return;
        }
        if (!dialogContext.mounted) return;
        final newTag = tagController.tags.firstWhere((tag) => tag.name.toLowerCase() == name.toLowerCase());
        tempSelectedIds.add(newTag.id);
        nameController.clear();
        descController.clear();
        nameFocusNode.unfocus();
        setModalState(() {
          tagCreationPending = false;
          nameErrorText = null;
          showAddSection = false;
        });
      } catch (error) {
        debugPrint('Creating a room tag failed: $error');
        if (!dialogContext.mounted) return;
        setModalState(() => tagCreationPending = false);
        ToastUtil.show(i18n('tag_changes_save_failed'));
      }
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          backgroundColor: theme.colorScheme.surface,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.15),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
          titlePadding: EdgeInsets.fromLTRB(16, _roomTagTextScale(context) >= 2 ? 8 : 24, 16, 0),
          contentPadding: _roomTagTextScale(context) >= 2
              ? const EdgeInsets.fromLTRB(12, 8, 12, 4)
              : const EdgeInsets.fromLTRB(28, 20, 28, 12),
          actionsPadding: _roomTagTextScale(context) >= 2
              ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
              : const EdgeInsets.fromLTRB(20, 0, 20, 20),
          insetPadding: isSmallScreen
              ? EdgeInsets.symmetric(horizontal: screenWidth * 0.05, vertical: _roomTagTextScale(context) >= 2 ? 8 : 24)
              : const EdgeInsets.symmetric(horizontal: 40.0, vertical: 24.0),
          title: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: showAddSection ? 4 : 12),
                  child: Text(
                    i18n('set_room_tags'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.t16.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.4),
                  ),
                ),
              ),
              showAddSection
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const ValueKey('room-tag-cancel-new'),
                          tooltip: i18n('cancel'),
                          onPressed: tagCreationPending
                              ? null
                              : () {
                                  nameController.clear();
                                  descController.clear();
                                  nameFocusNode.unfocus();
                                  setModalState(() {
                                    nameErrorText = null;
                                    showAddSection = false;
                                  });
                                },
                          icon: const Icon(Icons.close_rounded),
                        ),
                        IconButton(
                          key: const ValueKey('room-tag-submit-new'),
                          tooltip: i18n('add_tag'),
                          onPressed: tagCreationPending
                              ? null
                              : () => unawaited(submitNewTag(dialogContext, setModalState)),
                          icon: tagCreationPending
                              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.check_rounded),
                        ),
                      ],
                    )
                  : IconButton(
                      key: const ValueKey('room-tag-open-new'),
                      tooltip: i18n('add_tag'),
                      visualDensity: VisualDensity.standard,
                      constraints: const BoxConstraints(
                        minWidth: kMinInteractiveDimension,
                        minHeight: kMinInteractiveDimension,
                      ),
                      icon: Icon(Remix.add_circle_line, size: 20, color: theme.colorScheme.primary),
                      onPressed: assignmentPending
                          ? null
                          : () {
                              setModalState(() {
                                showAddSection = true; // Slide open text fields inputs section block
                              });
                            },
                    ),
            ],
          ),
          content: Container(
            width: isSmallScreen ? screenWidth : 440,
            height: isSmallScreen && _roomTagTextScale(context) >= 2 ? screenHeight * 0.42 : null,
            constraints: BoxConstraints(
              maxHeight: isSmallScreen ? screenHeight * (_roomTagTextScale(context) >= 2 ? 0.42 : 0.54) : 390,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showAddSection)
                  Expanded(
                    child: SingleChildScrollView(
                      key: const ValueKey('room-tag-add-form-scroll'),
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.03), width: 0.5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              i18n('add_tag'),
                              style: AppTextStyles.t12.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const ValueKey('room-tag-name'),
                              controller: nameController,
                              focusNode: nameFocusNode,
                              autofocus: true,
                              maxLength: 15,
                              maxLines: 1,
                              textInputAction: TextInputAction.next,
                              enabled: !tagCreationPending,
                              onChanged: (_) {
                                if (nameErrorText != null) setModalState(() => nameErrorText = null);
                              },
                              style: AppTextStyles.t13.copyWith(fontWeight: FontWeight.w500),
                              decoration: InputDecoration(
                                hintText: i18n('tag_input_hint'),
                                errorText: nameErrorText,
                                counterText: '',
                                hintStyle: TextStyle(color: theme.hintColor.withValues(alpha: 0.5)),
                                filled: true,
                                fillColor: theme.colorScheme.surface,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: theme.dividerColor.withValues(alpha: 0.05)),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(
                                    color: theme.colorScheme.primary.withValues(alpha: 0.5),
                                    width: 1.2,
                                  ),
                                ),
                                errorBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: theme.colorScheme.error.withValues(alpha: 0.75)),
                                ),
                                focusedErrorBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: theme.colorScheme.error, width: 1.2),
                                ),
                                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: nameController,
                                  builder: (context, value, _) => value.text.isNotEmpty
                                      ? Semantics(
                                          key: const ValueKey('room-tag-clear-name'),
                                          container: true,
                                          excludeSemantics: true,
                                          label: i18n('clear_tag_name'),
                                          button: true,
                                          onTap: () => clearName(setModalState),
                                          child: IconButton(
                                            tooltip: i18n('clear_tag_name'),
                                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                            icon: const Icon(Icons.clear, size: 18),
                                            onPressed: () => clearName(setModalState),
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              key: const ValueKey('room-tag-description'),
                              controller: descController,
                              maxLength: 40,
                              maxLines: 1,
                              textInputAction: TextInputAction.done,
                              enabled: !tagCreationPending,
                              onSubmitted: (_) => unawaited(submitNewTag(dialogContext, setModalState)),
                              style: AppTextStyles.t13.copyWith(fontWeight: FontWeight.w500),
                              decoration: InputDecoration(
                                hintText: i18n('tag_desc_hint'),
                                counterText: '',
                                hintStyle: TextStyle(color: theme.hintColor.withValues(alpha: 0.5)),
                                filled: true,
                                fillColor: theme.colorScheme.surface,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: theme.dividerColor.withValues(alpha: 0.05)),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(
                                    color: theme.colorScheme.primary.withValues(alpha: 0.5),
                                    width: 1.2,
                                  ),
                                ),
                                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: descController,
                                  builder: (context, value, _) => value.text.isNotEmpty
                                      ? Semantics(
                                          key: const ValueKey('room-tag-clear-description'),
                                          container: true,
                                          excludeSemantics: true,
                                          label: i18n('clear_tag_description'),
                                          button: true,
                                          onTap: descController.clear,
                                          child: IconButton(
                                            tooltip: i18n('clear_tag_description'),
                                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                            icon: const Icon(Icons.clear, size: 18),
                                            onPressed: descController.clear,
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (!showAddSection)
                  Expanded(
                    child: tagController.tags.isEmpty
                        ? SingleChildScrollView(
                            key: const ValueKey('room-tag-empty-scroll'),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Remix.price_tag_3_line,
                                    size: 36,
                                    color: theme.disabledColor.withValues(alpha: 0.4),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    i18n('no_tags_tip'),
                                    textAlign: TextAlign.center,
                                    style: AppTextStyles.t13.copyWith(color: theme.disabledColor),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Scrollbar(
                            controller: tagScrollController,
                            thumbVisibility: true,
                            thickness: 4.0,
                            radius: const Radius.circular(4),
                            child: GridView.builder(
                              key: const ValueKey('room-tag-assignment-list'),
                              controller: tagScrollController,
                              shrinkWrap: true,
                              physics: const LivePoolScrollPhysics(),
                              itemCount: tagController.tags.length,
                              padding: const EdgeInsets.only(right: 10, top: 4, bottom: 4, left: 2),
                              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: isSmallScreen || _roomTagTextScale(context) >= 1.6 ? 1 : 2,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                mainAxisExtent: _roomTagItemExtent(context),
                              ),
                              itemBuilder: (context, index) {
                                final tag = tagController.tags[index];
                                final isSelected = tempSelectedIds.contains(tag.id);
                                return Semantics(
                                  label: tag.name,
                                  selected: isSelected,
                                  button: true,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeInOut,
                                    child: InkWell(
                                      onTap: () {
                                        if (isSelected) {
                                          tempSelectedIds.remove(tag.id);
                                        } else {
                                          tempSelectedIds.add(tag.id);
                                        }
                                        setModalState(() {});
                                      },
                                      borderRadius: BorderRadius.circular(14),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? theme.colorScheme.primary.withValues(alpha: 0.06)
                                              : theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.6),
                                          borderRadius: BorderRadius.circular(14),
                                          border: Border.all(
                                            color: isSelected
                                                ? theme.colorScheme.primary
                                                : theme.dividerColor.withValues(alpha: 0.05),
                                            width: isSelected ? 1.4 : 0.6,
                                          ),
                                          boxShadow: isSelected
                                              ? [
                                                  BoxShadow(
                                                    color: theme.colorScheme.primary.withValues(alpha: 0.04),
                                                    blurRadius: 8,
                                                    offset: const Offset(0, 2),
                                                  ),
                                                ]
                                              : null,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                mainAxisAlignment: MainAxisAlignment.center,
                                                children: [
                                                  Text(
                                                    tag.name,
                                                    style: AppTextStyles.t13.copyWith(
                                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                                      color: isSelected
                                                          ? theme.colorScheme.primary
                                                          : theme.colorScheme.onSurface,
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                  if (tag.description.isNotEmpty) ...[
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      tag.description,
                                                      style: AppTextStyles.t11.copyWith(
                                                        color: theme.colorScheme.onSurfaceVariant.withValues(
                                                          alpha: 0.5,
                                                        ),
                                                        fontWeight: FontWeight.w500,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            AnimatedContainer(
                                              duration: const Duration(milliseconds: 150),
                                              width: 18,
                                              height: 18,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: isSelected ? theme.colorScheme.primary : Colors.transparent,
                                                border: Border.all(
                                                  color: isSelected
                                                      ? Colors.transparent
                                                      : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.25),
                                                  width: isSelected ? 0 : 1.5,
                                                ),
                                              ),
                                              child: isSelected
                                                  ? Icon(
                                                      Icons.check_rounded,
                                                      size: 12,
                                                      color: theme.colorScheme.onPrimary,
                                                    )
                                                  : null,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
              ],
            ),
          ),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: tagCreationPending || assignmentPending ? null : () => Navigator.pop(context),
                      child: Text(
                        i18n('cancel'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        elevation: 0,
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: theme.colorScheme.onPrimary,
                        shadowColor: Colors.transparent,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      ),
                      onPressed: showAddSection || tagCreationPending || assignmentPending
                          ? null
                          : () async {
                              setModalState(() => assignmentPending = true);
                              try {
                                await tagController.setRoomTags(room, tempSelectedIds);
                                if (context.mounted) Navigator.pop(context);
                              } catch (error) {
                                debugPrint('Room tag assignment failed: $error');
                                if (context.mounted) {
                                  setModalState(() => assignmentPending = false);
                                  ToastUtil.show(i18n('tag_assignment_save_failed'));
                                }
                              }
                            },
                      child: assignmentPending
                          ? SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: i18n('refresh_loading')),
                            )
                          : Text(
                              i18n('confirm'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      nameController.dispose();
      descController.dispose();
      nameFocusNode.dispose();
      tagScrollController.dispose();
    });
  }

  Widget _buildAudienceMetric({required bool dense}) {
    return Obx(() {
      final app = SettingsService.to.app;
      final preferReal = app.preferRealOnlineCounts.v;
      final platformEnabled = app.isRealOnlineEnabledFor(room.platform);
      final type = room.audienceType(preferRealOnline: preferReal, platformEnabled: platformEnabled);
      final value = room.audienceValue(preferRealOnline: preferReal, platformEnabled: platformEnabled);
      final labelKey = switch (type) {
        AudienceMetricType.popularity => 'audience_popularity',
        AudienceMetricType.onlineViewers => 'audience_online',
        AudienceMetricType.totalViewers => 'audience_total',
        AudienceMetricType.followers => 'audience_followers',
        AudienceMetricType.unknown => 'audience_count',
      };
      // 插件平台（小雅等）根本没有人数口径：它们的 `watching` 只是占位 "0"，
      // 每张卡片都挂一枚「待刷新」既没信息量又像加载失败。真正会补齐的数据
      // （B 站/虎牙的真实在线、实时心跳）不属于这一档，仍然照常显示待刷新。
      final bool neverMeasured =
          value.isEmpty && type == AudienceMetricType.unknown && !room.supportsRealOnlineCount;
      if (neverMeasured) {
        return const SizedBox.shrink();
      }
      final displayValue = value.isEmpty ? i18n('audience_waiting') : readableCount(value);
      return CoverMetricBadge(
        key: const ValueKey('cover-audience-metric'),
        icon: switch (type) {
          AudienceMetricType.onlineViewers => Icons.people_alt_rounded,
          AudienceMetricType.followers => Icons.favorite_rounded,
          AudienceMetricType.totalViewers => Icons.visibility_rounded,
          _ => Icons.whatshot_rounded,
        },
        value: displayValue,
        semanticLabel: '${i18n(labelKey)} $displayValue',
        dense: dense,
      );
    });
  }

  /// 封面左上角的平台标识：图标 + 本地化平台名，比原始 id 更好认。
  /// 关注页由 [forceCoverPlatformBadge] 强制打开，不受卡片外观设置影响。
  Widget _buildCoverPlatformBadge({required bool dense}) {
    final platformId = room.normalizedPlatformId;
    return ConstrainedBox(
      key: const ValueKey('room-card-cover-platform-badge'),
      constraints: const BoxConstraints(maxWidth: 132),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 3 : 4),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.58), borderRadius: BorderRadius.circular(8)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlatformLogoAsset(asset: Sites.logoForId(platformId), size: dense ? 12 : 14),
            SizedBox(width: dense ? 4 : 5),
            Flexible(
              child: Text(
                platformDisplayName(platformId),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.t11.copyWith(
                  fontSize: dense ? 10 : 11,
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactPlatformBadge(ColorScheme colors) {
    return Container(
      key: const ValueKey('room-card-platform-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        // 语义色而不是写死的灰阶：换主题时要跟着走，否则角标在暖色主题里
        // 会成为唯一一块冷灰。
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        platformDisplayName(room.platform ?? ''),
        maxLines: 1,
        overflow: TextOverflow.fade,
        softWrap: false,
        style: AppTextStyles.t11.copyWith(fontSize: 10, fontWeight: FontWeight.w600, color: colors.onSurfaceVariant),
      ),
    );
  }

  Widget _buildCompactTrailing({
    required RoomCardAppearance config,
    required bool isDark,
    required ColorScheme colors,
    required bool showAutomaticPlatformBadge,
    required double availableWidth,
    required double textScale,
  }) {
    return Obx(() {
      final SourceCheckResultStore checkStore = SourceCheckResultStore.instance;
      // 订阅检测结果版本号，让角标与列表筛选保持同步。
      checkStore.revision.value;
      final minimumMetricWidth = showDelete ? 360.0 : (dense ? 260.0 : 300.0);
      final canShowMetrics = availableWidth >= minimumMetricWidth && textScale < 1.8;
      final children = <Widget>[];

      if (canShowMetrics && (config.showPlatformBadge || showAutomaticPlatformBadge)) {
        children.add(_buildCompactPlatformBadge(colors));
      }
      if (checkStore.hasResult(room)) {
        children.add(SourceCheckStatusBadge(room: room, dense: true));
      }
      if (canShowMetrics) {
        if (statusPending) {
          children.add(
            CoverMetricBadge(
              icon: Icons.sync_rounded,
              value: statusPendingLabel ?? i18n('favorite_status_verifying'),
              semanticLabel: statusPendingLabel ?? i18n('favorite_status_verifying'),
              dense: true,
            ),
          );
        } else if (config.showAudience && room.isLiveNow) {
          children.add(_buildAudienceMetric(dense: true));
        } else if (config.showReplayBadge && room.isRecord == true) {
          children.add(const ReplayBadge(dense: true));
        }
      } else if (statusPending) {
        children.add(
          Tooltip(
            message: statusPendingLabel ?? i18n('favorite_status_verifying'),
            child: const Icon(Icons.sync_rounded, size: 18),
          ),
        );
      }

      if (showDelete) {
        children.add(
          IconButton(
            key: const ValueKey('room-card-delete'),
            tooltip: deleteTooltip ?? i18n('delete'),
            onPressed: onDelete,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(RemixIcons.delete_bin_line, size: dense ? 17 : 19),
          ),
        );
      }
      if (children.isEmpty) return const SizedBox.shrink();

      return Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < children.length; index++) ...[
              if (index > 0) const SizedBox(width: 4),
              children[index],
            ],
          ],
        ),
      );
    });
  }

  /// 标题固定占两行高度：短标题不塌陷，同一行的卡片封面、主播名保持对齐。
  /// 标题只占一行，超出部分省略。
  Widget _buildRoomTitle(BuildContext context, String title, {required bool dense}) {
    return Text(
      title,
      key: const ValueKey('room-card-title'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      // 标题与主播名一律左对齐：卡片在不同列表里可能被居中容器包住，
      // 显式指定比依赖继承更稳。
      textAlign: TextAlign.left,
      style: AppTextStyles.t13.copyWith(
        fontSize: dense ? 13.5 : 15,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  /// 主播行：头像 + 昵称 + 平台归属（纯文字，不再用灰底 chip）。
  Widget _buildAnchorRow(
    BuildContext context,
    LiveRoom room, {
    required bool dense,
    required bool showAvatar,
    required bool showPlatform,
  }) {
    final colors = Theme.of(context).colorScheme;
    final String platformId = (room.platform ?? '').trim();
    final String platform = platformId.isEmpty ? '' : platformDisplayName(platformId);
    return SizedBox(
      height: dense ? 20 : 22,
      child: Row(
        children: <Widget>[
          if (showAvatar) ...[
            KeyedSubtree(
              key: const ValueKey('room-card-avatar'),
              child: CommonAvatar(avatarUrl: room.avatar, fallbackName: room.nick, radius: dense ? 8 : 10),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            // 字号与行高都固定：主播名一旦走了回退字体或受系统字号影响，
            // 行高就会超过这里固定的 20，网格里定高的文字区会被撑破。
            child: Text(
              room.nick ?? '',
              key: const ValueKey('room-card-anchor-name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.left,
              style: AppTextStyles.t12.copyWith(
                fontSize: 12,
                height: 1.15,
                fontWeight: FontWeight.w500,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (showPlatform && platform.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(
              platform,
              key: const ValueKey('room-card-platform-badge'),
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: AppTextStyles.t11.copyWith(
                fontSize: 10.5,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: colors.outline,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCompactLayout({
    required BuildContext context,
    required RoomCardAppearance config,
    required bool isDark,
    required bool showAutomaticPlatformBadge,
    required double availableWidth,
    required double textScale,
  }) {
    final height = RoomCardLayoutMetrics.compactHeight(
      appearance: config,
      dense: dense,
      hasAction: showDelete,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final trailing = _buildCompactTrailing(
      config: config,
      isDark: isDark,
      colors: Theme.of(context).colorScheme,
      showAutomaticPlatformBadge: showAutomaticPlatformBadge,
      availableWidth: availableWidth,
      textScale: textScale,
    );

    return SizedBox(
      key: const ValueKey('room-card-compact-layout'),
      height: height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 8 : 10),
        child: Row(
          children: [
            if (config.showAvatar) ...[
              KeyedSubtree(
                key: const ValueKey('room-card-avatar'),
                child: CommonAvatar(avatarUrl: room.avatar, fallbackName: room.nick, dense: dense),
              ),
              SizedBox(width: dense ? 8 : 10),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          room.title ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: (dense ? AppTextStyles.t13 : AppTextStyles.t15).copyWith(
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                      // 紧凑布局没有封面，没有「右上角」可放。标题行末尾是这张
                      // 卡片上唯一还能表达状态的位置，且和封面布局的角标形成
                      // 一致的视觉语言：PK 永远贴在标题的末端。
                      if (shouldShowPkBadge(room)) ...[const SizedBox(width: 6), PkBadge(dense: true)],
                    ],
                  ),
                  if (config.showAnchorName) ...[
                    SizedBox(height: dense ? 2 : 3),
                    Text(
                      room.nick ?? '',
                      key: const ValueKey('room-card-anchor-name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.left,
                      style: (dense ? AppTextStyles.t12 : AppTextStyles.t13).copyWith(
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        // 语义色：主播名属于次要文字，必须跟随主题而不是写死灰阶。
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 有些平台（插件榜单接口常见）只给主播名不给直播间标题，用昵称顶上，避免标题留白。
    final roomTitleText = (room.title ?? '').trim();
    final roomNickText = (room.nick ?? '').trim();
    final cardTitleText = roomTitleText.isEmpty ? roomNickText : roomTitleText;

    // GridView already inserts a RepaintBoundary around every child. Avoid a
    // second composited layer per card and keep the cover clip lightweight.
    return Obx(() {
      final config = SettingsService.to.roomCard.resolve(viewport: settingsViewport);
      final radius = config.cornerRadius;

      return LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          final showAutomaticPlatformBadge =
              config.automaticPlatformBadge && !dense && constraints.maxWidth >= 280 && textScale < 1.8;
          // 右上角从右往左是：删除按钮 → PK 标签。回放徽章不可能与 PK 共存：
          // `isRecord == true` 会让 effectiveLiveStatus 恒为 replay，而 PK 标签
          // 要求 isLiveNow，两者互斥（见 shouldShowPkBadge），所以回放沿用同一
          // 个 right 值即可，不需要再往后推。
          final showPk = shouldShowPkBadge(room);
          // 52 而不是 48：删除按钮的 IconButton 实测宽 50（minWidth 48 加 1px
          // 边框），按 48 算会让 PK 标签压上去 2px。dense 下 IconButton 的约束
          // 同样是 48，所以两档共用这个值。
          final pkRight = showDelete ? 52.0 : 8.0;
          return Card(
            key: const ValueKey('room-card-surface'),
            margin: EdgeInsets.zero,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
            color: config.layout == RoomCardLayout.compact
                ? Theme.of(context).colorScheme.surfaceContainerLow
                : Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(radius),
              // 封面卡片的文字区是透明的：悬停/聚焦遮罩会从文字区透出来，
              // 看起来像一块多余底色（桌面/模拟器鼠标停在卡片上时尤其明显）。
              hoverColor: Colors.transparent,
              focusColor: Colors.transparent,
              onTap: () => onTap(context),
              onLongPress: () => onLongPress(context),
              onSecondaryTap: () => onLongPress(context),
              child: config.layout == RoomCardLayout.compact
                  ? _buildCompactLayout(
                      context: context,
                      config: config,
                      isDark: isDark,
                      showAutomaticPlatformBadge: showAutomaticPlatformBadge,
                      availableWidth: constraints.maxWidth,
                      textScale: textScale,
                    )
                  : Column(
                      key: const ValueKey('room-card-cover-layout'),
                      mainAxisSize: MainAxisSize.min,
                      // 封面布局必须把子项拉满宽度：默认的 center 对齐会让文字区按
                      // 自身固有宽度居中（标题短的卡片看起来像居中排版，长标题又能
                      // 占满整行显示成左对齐），同一页里就出现两种对齐状态。
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Stack(
                          children: [
                            AspectRatio(
                              aspectRatio: 16 / 9,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(radius),
                                child: ColoredBox(
                                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                                  child: _buildCover(context, isDark, constraints.maxWidth),
                                ),
                              ),
                            ),
                            if (config.showPlatformBadge || forceCoverPlatformBadge)
                              Positioned(left: 8, top: 8, child: _buildCoverPlatformBadge(dense: dense)),
                            // PK 标签占右上角；有删除按钮时让到它左边。
                            if (showPk)
                              Positioned(
                                right: pkRight,
                                top: 8,
                                child: PkBadge(dense: dense),
                              ),
                            if (config.showReplayBadge && room.isRecord == true)
                              Positioned(
                                key: const ValueKey('room-card-replay-badge'),
                                right: pkRight,
                                top: 8,
                                child: ReplayBadge(dense: dense),
                              ),
                            Positioned(
                              left: 8,
                              bottom: 8,
                              child: SourceCheckStatusBadge(room: room, dense: dense),
                            ),
                            if (statusPending)
                              Positioned(
                                right: 8,
                                bottom: 8,
                                child: CoverMetricBadge(
                                  icon: Icons.sync_rounded,
                                  value: statusPendingLabel ?? i18n('favorite_status_verifying'),
                                  semanticLabel: statusPendingLabel ?? i18n('favorite_status_verifying'),
                                  dense: dense,
                                ),
                              )
                            else if (config.showAudience && room.isLiveNow)
                              Positioned(right: 8, bottom: 8, child: _buildAudienceMetric(dense: dense)),
                            if (showDelete)
                              Positioned(
                                right: 0,
                                top: 0,
                                child: IconButton(
                                  key: const ValueKey('room-card-delete'),
                                  tooltip: deleteTooltip ?? i18n('delete'),
                                  onPressed: onDelete,
                                  padding: const EdgeInsets.all(10),
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  icon: Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.6),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(RemixIcons.delete_bin_line, color: Colors.white, size: dense ? 16 : 18),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        // 文字区：标题（自然高度，最多两行）+ 主播行。
                        // 不再使用 ListTile，避免它的最小高度与垂直居中在单行标题时
                        // 把主播名推远（旧实现还会给标题预留一整行空白）。
                        Padding(
                          padding: EdgeInsets.fromLTRB(dense ? 2 : 4, 8, dense ? 2 : 4, 2),
                          child: Column(
                            key: const ValueKey('room-card-caption'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildRoomTitle(context, cardTitleText, dense: dense),
                              if (config.showAnchorName && roomTitleText.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                _buildAnchorRow(
                                  context,
                                  room,
                                  dense: dense,
                                  showAvatar: config.showAvatar && constraints.maxWidth >= 150,
                                  // 封面已有强制角标时主播行不再重复写一遍平台名。
                                  showPlatform: showAutomaticPlatformBadge && !forceCoverPlatformBadge,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          );
        },
      );
    });
  }
}
