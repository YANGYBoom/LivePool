import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:livepool/core/network/image_cache_manager.dart';
import 'package:livepool/core/network/network_image_url.dart';

/// 带「回源兜底」的网络图片。
///
/// 封面/头像的地址可能是插件自建图片代理包出来的
/// （`https://<worker>/?url=<原图>`）。代理域名下线时，图片请求直接失败，
/// 整页卡片就只剩灰色占位。这里在主地址失败后自动换成代理里包着的原始地址
/// 再试一次 —— 地址候选由 [networkImageCandidates] 给出，普通图片只有一个
/// 候选，行为与直接使用 `CachedNetworkImage` 完全一致。
class FallbackNetworkImage extends StatefulWidget {
  const FallbackNetworkImage({
    super.key,
    required this.imageUrl,
    required this.placeholder,
    required this.errorWidget,
    this.cacheKeySuffix,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.filterQuality = FilterQuality.low,
    this.memCacheWidth,
    this.maxWidthDiskCache,
    this.useOldImageOnUrlChange = true,
    this.fadeInDuration = Duration.zero,
    this.fadeOutDuration = Duration.zero,
  });

  final String? imageUrl;
  final WidgetBuilder placeholder;
  final WidgetBuilder errorWidget;

  /// 图片缓存版本号（设置页「刷新缩略图」用的 epoch），拼在 cacheKey 后面。
  final String? cacheKeySuffix;
  final BoxFit fit;
  final Alignment alignment;
  final FilterQuality filterQuality;
  final int? memCacheWidth;
  final int? maxWidthDiskCache;
  final bool useOldImageOnUrlChange;
  final Duration fadeInDuration;
  final Duration fadeOutDuration;

  @override
  State<FallbackNetworkImage> createState() => _FallbackNetworkImageState();
}

class _FallbackNetworkImageState extends State<FallbackNetworkImage> {
  List<String> _candidates = const <String>[];
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _syncCandidates();
  }

  @override
  void didUpdateWidget(covariant FallbackNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _syncCandidates();
    }
  }

  void _syncCandidates() {
    _candidates = networkImageCandidates(widget.imageUrl);
    _index = 0;
  }

  void _tryNextCandidate() {
    if (!mounted) return;
    if (_index + 1 >= _candidates.length) return;
    setState(() => _index += 1);
  }

  @override
  Widget build(BuildContext context) {
    if (_candidates.isEmpty) {
      return widget.errorWidget(context);
    }
    // 每个候选地址单独挂在 key 上：换地址时重建图片子树，否则
    // CachedNetworkImage 会因为 imageUrl 变化走它自己的淡入逻辑，把兜底当成
    // 「同一张图换地址」处理，失败态残留。
    final String url = _candidates[_index];
    final String suffix = widget.cacheKeySuffix ?? '';
    return CachedNetworkImage(
      key: ValueKey<String>('$url#$suffix'),
      imageUrl: url,
      cacheKey: suffix.isEmpty ? url : '$url#$suffix',
      httpHeaders: networkImageHeaders(url),
      cacheManager: AppImageCacheManager.instance,
      fit: widget.fit,
      alignment: widget.alignment,
      filterQuality: widget.filterQuality,
      memCacheWidth: widget.memCacheWidth,
      maxWidthDiskCache: widget.maxWidthDiskCache,
      fadeInDuration: widget.fadeInDuration,
      fadeOutDuration: widget.fadeOutDuration,
      useOldImageOnUrlChange: widget.useOldImageOnUrlChange,
      placeholder: (BuildContext context, String _) => widget.placeholder(context),
      errorWidget: (BuildContext context, String url, Object error) {
        // 记录这次失败：插件自建图片代理连续挂两次就被判死，之后同代理的图片
        // 直接用拆包后的原图，不再每张都先等一轮超时。
        markImageProxyFailure(url);
        // 在下一帧再切候选，避免在 build/layout 过程中同步 setState。
        WidgetsBinding.instance.addPostFrameCallback((_) => _tryNextCandidate());
        return widget.errorWidget(context);
      },
    );
  }
}