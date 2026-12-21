import 'package:remixicon/remixicon.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/common_avatar.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/button/favorite_floating_button.dart';

/// 简介和标题是不是同一句话。
///
/// 虎牙的详情响应只有一个 `introduction` 字段，站点代码把它同时填进了
/// `title`、`introduction`、`notice`，于是信息块把同一行字纵向印两遍
/// （大标题一行 + 灰色小字一行）。这是数据缺陷，不是排版缺陷，所以在
/// 渲染前先判一下。
///
/// 为什么不在虎牙的解析代码里把 introduction 置空：虎牙确实没有独立的
/// 简介字段，`introduction` 本身就是标题，置空等于伪造信息；而且那只会
/// 修一家平台，别的站点同样可能重复填。挡在渲染层对所有人成立。
///
/// 比较用归一化后的文本：抹掉对眼睛不可见的字符（零宽空格、方向标记、
/// 占位符）和所有空白，再忽略大小写。
/// 只挡「完全相同」，不做前缀/相似度判断 —— 那会把真正有信息的简介误吞。
@visibleForTesting
bool isDuplicateRoomIntroduction({required String title, required String introduction}) {
  final trimmedIntroduction = introduction.trim();
  final trimmedTitle = title.trim();
  if (trimmedIntroduction.isEmpty || trimmedTitle.isEmpty) return false;
  return _normalizeRoomText(trimmedTitle) == _normalizeRoomText(trimmedIntroduction);
}

/// 零宽与方向控制字符。`stripInvisiblePlaceholders` 只覆盖 C0/C1 控制符和
/// 私有区占位符，不含这些 —— 平台文案里塞 U+200B 是常事，肉眼完全看不出来。
final RegExp _zeroWidthCharacters = RegExp(
  '[\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]',
);

String _normalizeRoomText(String text) => stripInvisiblePlaceholders(
  text,
).replaceAll(_zeroWidthCharacters, '').replaceAll(RegExp(r'\s+'), '').toLowerCase();

/// 这段文字在给定宽度和行数下会不会被截断。
///
/// 为什么要真的排版一次而不是用字符数估：`绝地2019微博杯S3冠军战神；2020PGL冠军`
/// 这种中英数字混排，每个字符宽度差一倍，「超过 N 个字就折行」的估算在两个
/// 方向上都会错 —— 估长了会在没截断的地方冒出一个多余的「展开」，估短了则
/// 会漏掉真正被省略号吃掉的文字，用户永远看不到全部内容。
///
/// 用和 [Text] 完全相同的 style / textScaler / 行数上限去量，量出来的折行数
/// 一旦超过允许行数，就说明多出来的部分只能变成省略号。
@visibleForTesting
bool roomTextOverflows({
  required String text,
  required TextStyle? style,
  required double maxWidth,
  required int maxLines,
  required TextScaler textScaler,
  required TextDirection textDirection,
}) {
  if (text.isEmpty || maxWidth <= 0 || maxWidth.isInfinite) return false;
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: maxLines,
    textDirection: textDirection,
    textScaler: textScaler,
  )..layout(maxWidth: maxWidth);
  final double lineHeight = painter.preferredLineHeight;
  final bool overflow = painter.didExceedMaxLines || (lineHeight > 0 && painter.height > lineHeight * maxLines + 1);
  if (painter.didExceedMaxLines) painter.dispose();
  return overflow;
}

/// 标题和简介要不要显示「展开」按钮。
///
/// 任一被截断就要 —— 用户的要求是「展开之后查看所有」，所以只要页面上还有
/// 看不见的字，就欠一个入口。两者都完整显示时按钮不出现，免得页面上多一个
/// 点了没反应的装饰。
@visibleForTesting
bool shouldOfferRoomInfoExpansion({required bool titleTruncated, required bool introductionTruncated}) {
  return titleTruncated || introductionTruncated;
}

/// 标题 + 简介这两段文字，以及「展开 / 收起」。
///
/// 单独拆出来是为了**能测**。原来的写法把这两段文字和 `LivePlayRoomInfo`
/// 焊在一起，而后者必须拿到一个活的 `LivePlayController`（它的字段初始化器
/// 会 `Get.find<RecorderController>()`，后者又往下 `Get.find<
/// RecordSettingsController>()`、`FFmpegManager.to`……），组件测试里根本拼不
/// 出这个依赖链。结果就是「按钮长什么样、点一下会不会真的展开」只能靠肉眼
/// 在真机上碰运气 —— 而恰好又碰不到标题够长的房间。
///
/// 这两段文字的显示逻辑跟播放会话没有任何关系：给两串字符，量一次，决定要不
/// 要省略号、要不要按钮。所以让它只依赖自己。
class RoomInfoTextView extends StatefulWidget {
  const RoomInfoTextView({super.key, required this.title, required this.introduction});

  final String title;
  final String introduction;

  @override
  State<RoomInfoTextView> createState() => _RoomInfoTextViewState();
}

class _RoomInfoTextViewState extends State<RoomInfoTextView> {
  bool _expanded = false;

  /// 文字换了就把展开状态收回默认值。
  ///
  /// 换房间时标题和简介都会变，沿用上一个房间的「已展开」会出现一段本来装得
  /// 下的简介被强行摊开，或反过来该有的「展开」不见了。这里不比房间 id，比
  /// 文字本身 —— 更直接，且标题相同但房间不同的情况本来也不需要重置。
  @override
  void didUpdateWidget(RoomInfoTextView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool sameText =
        oldWidget.title == widget.title && oldWidget.introduction == widget.introduction;
    if (!sameText && _expanded) setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 2 倍字体下压缩介绍文案行数，把纵向空间留给弹幕列表与输入栏。
    final textScaler = MediaQuery.textScalerOf(context);
    final largeText = textScaler.scale(14) / 14 > 1.5;
    final textDirection = Directionality.of(context);

    final title = widget.title;
    final introduction = widget.introduction;

    final titleStyle = Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface, height: 1.35);
    final introductionStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant, height: 1.4);

    final collapsedTitleLines = 2;
    final collapsedIntroductionLines = largeText ? 1 : 2;
    final titleLines = _expanded ? null : collapsedTitleLines;
    final introductionLines = _expanded ? null : collapsedIntroductionLines;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 「要不要显示展开」必须真的量一遍。没有可用的有限宽度（例如被放进
        // 横向滚动容器）时按「不截断」处理：宁可少一个按钮，也不要在文字
        // 完整显示时凭空给出一个点了没反应的「展开」。
        final double availableWidth = constraints.maxWidth;
        final bool canMeasure = availableWidth.isFinite && availableWidth > 0;
        final bool titleTruncated =
            canMeasure &&
            roomTextOverflows(
              text: title,
              style: titleStyle,
              maxWidth: availableWidth,
              maxLines: collapsedTitleLines,
              textScaler: textScaler,
              textDirection: textDirection,
            );
        final bool introductionTruncated =
            canMeasure &&
            roomTextOverflows(
              text: introduction,
              style: introductionStyle,
              maxWidth: availableWidth,
              maxLines: collapsedIntroductionLines,
              textScaler: textScaler,
              textDirection: textDirection,
            );
        final bool offerExpansion = shouldOfferRoomInfoExpansion(
          titleTruncated: titleTruncated,
          introductionTruncated: introductionTruncated,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title.isNotEmpty)
              Text(
                title,
                key: const ValueKey('live-play-room-title'),
                maxLines: titleLines,
                overflow: _expanded ? TextOverflow.clip : TextOverflow.ellipsis,
                softWrap: true,
                style: titleStyle,
              ),
            if (introduction.isNotEmpty) ...[
              if (title.isNotEmpty) const SizedBox(height: 4),
              Text(
                introduction,
                key: const ValueKey('live-play-room-introduction'),
                maxLines: introductionLines,
                overflow: _expanded ? TextOverflow.clip : TextOverflow.ellipsis,
                softWrap: true,
                style: introductionStyle,
              ),
            ],
            if (offerExpansion) _buildExpansionToggle(),
          ],
        );
      },
    );
  }

  /// 「展开 / 收起」按钮。
  ///
  /// 贴在文字块左下方、与文字同一根起始线，而不是右上角 —— 右上角会和身份行
  /// 的关注按钮挤在同一块视觉区，两个都靠右的控件很难分辨谁管什么。放在正文
  /// 末尾读起来就是「这句话还有下文」，与它的作用一致。
  Widget _buildExpansionToggle() {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: TextButton(
        key: const ValueKey('live-play-room-info-expand'),
        onPressed: () => setState(() => _expanded = !_expanded),
        style: TextButton.styleFrom(
          // 视觉上是一行小字，点击区仍保留 44dp 的可点高度减去 padding 后的
          // 实际手感：这里用紧凑密度把按钮压到和两行正文同一量级，避免它把
          // 整个信息块撑高一大截、挤掉弹幕列表的空间。
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: colors.primary,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              i18nOr(_expanded ? 'room_info_collapse' : 'room_info_expand', _expanded ? '收起' : '展开'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.primary),
            ),
            Icon(
              _expanded ? Remix.arrow_up_s_line : Remix.arrow_down_s_line,
              size: 14,
              color: colors.primary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Room information shown directly under the video, matching the playback
/// design's information block: streamer identity + follow action on one row,
/// followed by the room title and introduction.
class LivePlayRoomInfo extends StatelessWidget {
  const LivePlayRoomInfo({super.key, required this.controller, this.showIdentity = true});

  final LivePlayController controller;
  final bool showIdentity;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Obx(() {
      final detail = controller.state.value.room.detail;
      if (detail == null) return const SizedBox.shrink();
      final title = detail.title?.trim() ?? '';
      final rawIntroduction = detail.introduction?.trim() ?? '';
      // 和标题重复的简介不画：同一句话出现两次，用户只会以为界面坏了。
      final introduction = isDuplicateRoomIntroduction(title: title, introduction: rawIntroduction)
          ? ''
          : rawIntroduction;
      if (!showIdentity && title.isEmpty && introduction.isEmpty) return const SizedBox.shrink();

      // 身份行不在时这两个量都不参与绘制，别留无用的计算。
      final platform = detail.platform ?? '';
      final area = detail.area ?? '';
      final subtitle = area.isEmpty ? platformDisplayName(platform) : '$platform / $area';

      return Padding(
        key: const ValueKey('live-play-room-info'),
        padding: EdgeInsets.fromLTRB(16, showIdentity ? 10 : 8, 16, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showIdentity)
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.primary.withValues(alpha: 0.45), width: 1),
                    ),
                    child: CommonAvatar(avatarUrl: detail.avatar, radius: 19, fallbackName: detail.nick),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          detail.nick ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: colors.onSurface),
                        ),
                        if (subtitle.trim().isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FavoriteFloatingButton(room: detail),
                ],
              ),
            if (title.isNotEmpty || introduction.isNotEmpty) ...[
              if (showIdentity) const SizedBox(height: 8),
              RoomInfoTextView(title: title, introduction: introduction),
            ],
          ],
        ),
      );
    });
  }
}
