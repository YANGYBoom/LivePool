import 'dart:async';

import 'package:livepool/core/index.dart';
import 'package:livepool/core/widgets/fallback_network_image.dart';
import 'package:livepool/domains/live/data/platforms/sites.dart';
import 'package:livepool/domains/live/presentation/widgets/platform_tab.dart';

/// 统一页面设计下的直播卡片：
/// 封面满铺 + 底部渐变压字、右上 LIVE 胶囊、左下标题/主播、右下人气。
/// 边框、阴影、占位与强调色跟随当前浅色 / 深色主题。
class NightHallRoomCard extends StatelessWidget {
  const NightHallRoomCard({super.key, required this.room, this.large = false});

  final LiveRoom room;
  final bool large;

  void _open() {
    unawaited(AppNavigator.toLiveRoomDetail(liveRoom: room));
  }

  String _audienceText() {
    final app = SettingsService.to.app;
    final type = room.audienceType(
      preferRealOnline: app.preferRealOnlineCounts.v,
      platformEnabled: app.isRealOnlineEnabledFor(room.platform),
    );
    final value = room.audienceValue(
      preferRealOnline: app.preferRealOnlineCounts.v,
      platformEnabled: app.isRealOnlineEnabledFor(room.platform),
    );
    final bool neverMeasured = value.isEmpty && type == AudienceMetricType.unknown && !room.supportsRealOnlineCount;
    if (neverMeasured) return '';
    return value.isEmpty ? i18n('audience_waiting') : readableCount(value);
  }

  Widget _cover(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final String coverUrl = normalizeNetworkImageUrl(room.cover);
    final double logicalWidth = MediaQuery.sizeOf(context).width;
    final int cacheWidth = (logicalWidth * MediaQuery.devicePixelRatioOf(context) * (large ? 1 : 0.5))
        .round()
        .clamp(240, 900)
        .toInt();
    final Color placeholder = colors.surfaceContainerHigh;
    if (coverUrl.isEmpty) {
      return Container(color: placeholder);
    }
    return FallbackNetworkImage(
      imageUrl: coverUrl,
      memCacheWidth: cacheWidth,
      placeholder: (_) => Container(color: placeholder),
      errorWidget: (_) => Container(
        color: placeholder,
        alignment: Alignment.center,
        child: Icon(Icons.live_tv_rounded, size: 28, color: colors.onSurfaceVariant),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String title = (room.title ?? '').trim().isEmpty ? (room.nick ?? '') : room.title!.trim();
    final String nick = (room.nick ?? '').trim();
    final String audience = _audienceText();
    final String platformId = room.normalizedPlatformId;
    final colorScheme = Theme.of(context).colorScheme;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color cardColor = colorScheme.surfaceContainerLow;
    final Color borderColor = colorScheme.outlineVariant.withValues(alpha: isDark ? 0.8 : 0.9);
    final Color shadowColor = Colors.black.withValues(alpha: isDark ? 0.35 : 0.12);
    // 人气数字压在封面底部暗色渐变上，用主题主色并略微提亮以保证对比度。
    final Color audienceColor = Color.lerp(colorScheme.primary, Colors.white, isDark ? 0.35 : 0.2)!;
    const Color liveRed = Color(0xFFFF4D5E);

    return Semantics(
      button: true,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: AspectRatio(
          aspectRatio: large ? 16 / 10 : 0.98,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(large ? 22 : 16),
              color: cardColor,
              border: Border.all(color: borderColor, width: 0.8),
              boxShadow: <BoxShadow>[
                BoxShadow(color: shadowColor, blurRadius: 14, offset: const Offset(0, 6)),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                _cover(context),
                // 底部渐变压暗，保证标题与人数在亮封面上也可读。
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const <double>[0.0, 0.45, 1.0],
                      colors: <Color>[
                        Colors.black.withValues(alpha: large ? 0.10 : 0.0),
                        Colors.black.withValues(alpha: 0.12),
                        Colors.black.withValues(alpha: 0.88),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: liveRed,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: <BoxShadow>[
                        BoxShadow(color: liveRed.withValues(alpha: 0.45), blurRadius: 10),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        // 文字行盒含下沉的字体度量，视觉字心比行盒中心低约 0.6vp；
                        // 圆点跟着下移同样距离，才和 LIVE 大写字母看起来居中对齐。
                        Transform.translate(
                          offset: const Offset(0, 0.6),
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'LIVE',
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1.1,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (platformId.isNotEmpty)
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: PlatformLogoAsset(asset: Sites.logoForId(platformId), size: large ? 16 : 13),
                    ),
                  ),
                Positioned(
                  left: large ? 16 : 11,
                  right: large ? 16 : 11,
                  bottom: large ? 14 : 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        maxLines: large ? 2 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: large ? 20 : 13.5,
                          height: 1.25,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              nick.isEmpty ? platformDisplayName(platformId) : nick,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
                                fontSize: large ? 13 : 10.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (audience.isNotEmpty) ...<Widget>[
                            const SizedBox(width: 6),
                            Icon(Icons.people_alt_rounded, size: 12, color: audienceColor),
                            const SizedBox(width: 3),
                            Text(
                              audience,
                              style: TextStyle(
                                color: audienceColor,
                                fontSize: large ? 13 : 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
