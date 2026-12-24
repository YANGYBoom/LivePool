import 'package:flutter/material.dart';
import 'package:livepool/get/get.dart';
import 'package:livepool/core/network/network_image_url.dart';
import 'package:livepool/core/widgets/fallback_network_image.dart';
import 'package:livepool/core/config/settings_service.dart';

class CommonAvatar extends StatelessWidget {
  final String? avatarUrl;
  final bool dense;
  final double? radius;
  final String? fallbackName;
  const CommonAvatar({super.key, required this.avatarUrl, this.dense = false, this.radius, this.fallbackName});

  @override
  Widget build(BuildContext context) {
    final double r = radius ?? (dense ? 17.0 : 20.0);
    final double size = r * 2;
    final normalizedAvatarUrl = normalizeNetworkImageUrl(avatarUrl);
    final hasAvatar = normalizedAvatarUrl.isNotEmpty;

    Widget fallback() {
      final String text = (fallbackName != null && fallbackName!.isNotEmpty)
          ? fallbackName!.characters.first.toUpperCase()
          : '';
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: Theme.of(context).disabledColor.withAlpha(80)),
        child: Text(
          text,
          style: TextStyle(fontSize: r * 0.8, fontWeight: FontWeight.bold),
        ),
      );
    }

    if (!hasAvatar) return fallback();

    return Obx(() {
      final epoch = SettingsService.to.cache.imageCacheEpoch.value;
      return SizedBox(
        width: size,
        height: size,
        child: ClipOval(
          child: FallbackNetworkImage(
            imageUrl: normalizedAvatarUrl,
            cacheKeySuffix: epoch == 0 ? null : '$epoch',
            memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(48, 256).toInt(),
            placeholder: (BuildContext context) =>
                Container(color: Theme.of(context).disabledColor.withValues(alpha: 0.2)),
            errorWidget: (BuildContext context) => fallback(),
          ),
        ),
      );
    });
  }
}
