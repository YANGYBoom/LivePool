import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_playback_view.dart';

/// 小心心官方 App 的直播流走声网 Agora RTC，旧 H5 直播间已经下线。
/// 插件取到 `rtc_token` 后把参数塞进这个本地地址，播放页据此挂内置 Agora 播放页。
const String kAgoraXiaoxinxinHost = 'livepool.local';
const String kAgoraXiaoxinxinPath = '/xiaoxinxin-agora';
const String kAgoraXiaoxinxinHtmlAsset = 'assets/agora/xiaoxinxin_agora.html';

bool isLocalAgoraXiaoxinxinUrl(String url) {
  final Uri? uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'https' && uri.host == kAgoraXiaoxinxinHost && uri.path == kAgoraXiaoxinxinPath;
}

Map<String, String> agoraXiaoxinxinConfigFromUrl(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null || uri.host != kAgoraXiaoxinxinHost || uri.path != kAgoraXiaoxinxinPath) {
    return const <String, String>{};
  }
  return Map<String, String>.from(uri.queryParameters);
}

/// 内置本地页面播放小心心声网房间。
///
/// 页面脚本只订阅主播（房间列表里的 `uid`）的视频，其他连麦者的音频一并播放；
/// 房间本身是 Agora 直播频道（频道名 = 主播 `anchorUserId`）。
class AgoraXiaoxinxinPlaybackView extends StatefulWidget {
  const AgoraXiaoxinxinPlaybackView({super.key, required this.configUrl});

  final String configUrl;

  @override
  State<AgoraXiaoxinxinPlaybackView> createState() => _AgoraXiaoxinxinPlaybackViewState();
}

class _AgoraXiaoxinxinPlaybackViewState extends State<AgoraXiaoxinxinPlaybackView> {
  InAppWebViewController? _webView;
  StreamSubscription<bool>? _muteSub;

  @override
  void initState() {
    super.initState();
    _muteSub = SettingsService.to.vol.globalVolumeMute.stream.listen((_) => unawaited(_applyMuteAndTrace()));
    _reportPlaybackActive(true);
    if (kDebugMode) {
      unawaited(InAppWebViewController.setWebContentsDebuggingEnabled(true));
    }
  }

  @override
  void dispose() {
    _reportPlaybackActive(false);
    unawaited(_muteSub?.cancel());
    _muteSub = null;
    final InAppWebViewController? controller = _webView;
    if (controller != null) {
      unawaited(() async {
        try {
          await controller.evaluateJavascript(source: 'window.__plStop && window.__plStop();');
        } on Object {
          // 页面已经销毁时 JS 上下文没了，忽略即可。
        }
      }());
    }
    super.dispose();
  }

  String _configScript() {
    final Map<String, String> config = agoraXiaoxinxinConfigFromUrl(widget.configUrl);
    return 'window.__LIVEPOOL_AGORA_CONFIG__ = ${jsonEncode(<String, Object?>{'appId': config['appId'] ?? '', 'channel': config['channel'] ?? '', 'uid': int.tryParse(config['uid'] ?? '') ?? 0, 'token': config['token'] ?? '', 'hostUid': config['hostUid'] ?? ''})};';
  }

  @override
  Widget build(BuildContext context) {
    final String configScript = _configScript();
    return InAppWebView(
      key: ValueKey<String>('agora-xiaoxinxin-$configScript'),
      initialFile: kAgoraXiaoxinxinHtmlAsset,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        transparentBackground: false,
        supportZoom: false,
        disableVerticalScroll: true,
        disableHorizontalScroll: true,
        verticalScrollBarEnabled: false,
        horizontalScrollBarEnabled: false,
        cacheEnabled: false,
      ),
      initialUserScripts: UnmodifiableListView<UserScript>(<UserScript>[
        UserScript(
          source: configScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: true,
        ),
        // 固定静音沿用网页播放的声音闸门：先于 Agora SDK 的 AudioContext 安装。
        UserScript(
          source: audioGateScriptFor(SettingsService.to.vol.forceMute),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      ]),
      onWebViewCreated: (InAppWebViewController controller) {
        _webView = controller;
        controller.addJavaScriptHandler(
          handlerName: 'plAgoraState',
          callback: (List<dynamic> args) {
            if (args.isNotEmpty) plTrace('[web][agora] state=${args.first}');
            return null;
          },
        );
        unawaited(_applyMute());
      },
      onLoadStop: (InAppWebViewController controller, WebUri? url) {
        unawaited(_applyMute());
        unawaited(_traceReport('load'));
      },
    );
  }

  Future<void> _applyMute() async {
    final InAppWebViewController? controller = _webView;
    if (!mounted || controller == null) return;
    try {
      await controller.evaluateJavascript(
        source: 'window.__plSetAudioMuted && window.__plSetAudioMuted(${SettingsService.to.vol.forceMute});',
      );
      if (PlatformUtils.isOhos) {
        await (controller.platform as dynamic).setAudioMuted(SettingsService.to.vol.forceMute);
      }
    } on Object catch (error) {
      developer.log('agora playback mute skipped', error: error);
    }
  }

  Future<void> _applyMuteAndTrace() async {
    await _applyMute();
    await _traceReport('toggle');
  }

  Future<void> _traceReport(String reason) async {
    final InAppWebViewController? controller = _webView;
    if (!mounted || controller == null) return;
    try {
      final Object? result = await controller.evaluateJavascript(
        source: 'window.__plAgoraReport ? window.__plAgoraReport() : ""',
      );
      plTrace('[web][agora] report $reason forceMute=${SettingsService.to.vol.forceMute} $result');
    } on Object catch (error) {
      plTrace('[web][agora] report $reason probe failed: $error');
    }
  }

  void _reportPlaybackActive(bool active) {
    if (!GlobalPlayerService.instance.initialized) return;
    GlobalPlayerService.instance.player.setWebPlaybackActive(active);
  }
}
