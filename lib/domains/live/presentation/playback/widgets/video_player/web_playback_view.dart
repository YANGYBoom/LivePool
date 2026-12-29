import 'dart:async';
import 'dart:collection';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/platform_utils.dart';
import 'package:livepool/domains/live/domain/global_player_service.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_split_controller.dart';
import 'package:url_launcher/url_launcher.dart';

/// 把只能网页播的直播间内嵌在播放页里。
///
/// 小心心这类平台只有自建 RTC 播放器，接口不给媒体地址；跳到站点页面去看会丢掉
/// 播放页上下文（返回后还停在网页上）。这里直接在视频区域跑一个 WebView，
/// 页面自带的播放遮罩、退出网页都跟着播放页一起生死。
class WebPlaybackView extends StatefulWidget {
  const WebPlaybackView({super.key, required this.url, this.split, this.webFullscreen = false});

  final String url;

  /// 网页全屏时外层 SafeArea 是关掉的，底部提示条要自己避开圆角/手势区。
  final bool webFullscreen;

  /// 分屏状态的共享源。传进来时，本视图只负责往里面写页面上报的状态，并把
  /// 切换意图下发给页面。不传就没有分屏能力：控制行没有状态可读，页面推送的
  /// 分屏消息也不会被接收。
  final WebSplitController? split;

  @override
  State<WebPlaybackView> createState() => _WebPlaybackViewState();
}

class _WebPlaybackViewState extends State<WebPlaybackView> {
  InAppWebViewController? _webView;
  Timer? _autoplayRetry;
  int _autoplayAttempts = 0;

  /// 固定静音开关的监听：网页播放面的声音只能靠页面里的闸门关，
  /// 开关在播放中翻转时要把新状态推回页面。
  StreamSubscription<bool>? _muteSub;

  WebSplitController? get _split => widget.split;

  /// 「切到某一格」的执行出口。初始化时就建好，dispose 时按同一个实例撤销，
  /// 免得换房间/重建后把新视图的出口顺手清掉。
  late final SplitFocusDelegate _splitDelegate = _SplitFocusDelegateImpl(this);

  /// 网页当前处在哪一步，用来决定底部要不要给一条提示。
  /// 页面里的滑块验证浮层是「预加载 + 隐藏」的，只有真的显示出来才算被挡；
  /// 停在封面上则说明这一页要用户亲手点一下画面才会开始拉流。
  _WebHint _hint = _WebHint.none;

  @override
  void initState() {
    super.initState();
    // 本视图是「切到某一格」的执行出口：控制行点下去，最终由这里转成
    // window.__plSplit 的调用。
    _split?.delegate = _splitDelegate;
    _muteSub = SettingsService.to.vol.globalVolumeMute.stream.listen((_) => unawaited(_applyWebAudioMuteAndTrace()));
    // 网页房间没有内核句柄：告诉全局播放器「网页有画面在播」，退到后台自动小窗、
    // 后台播放策略才有判断依据。
    _reportPlaybackActive(true);
    // 仅 Debug 包开放 ArkWeb 远程调试，方便排查网页播放问题；Release 不开。
    if (kDebugMode) {
      unawaited(InAppWebViewController.setWebContentsDebuggingEnabled(true));
    }
  }

  @override
  void dispose() {
    _reportPlaybackActive(false);
    _autoplayRetry?.cancel();
    unawaited(_muteSub?.cancel());
    _muteSub = null;
    if (identical(_split?.delegate, _splitDelegate)) _split?.delegate = null;
    _split?.reset();
    final InAppWebViewController? controller = _webView;
    if (controller != null) {
      unawaited(() async {
        try {
          await controller.evaluateJavascript(source: 'window.__plStop && window.__plStop();');
        } on Object {
          // 页面已经销毁时 JS 上下文没了，定时器也跟着没了，忽略即可。
        }
      }());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        InAppWebView(
          key: ValueKey<String>('web-playback-${widget.url}'),
          initialUrlRequest: URLRequest(url: WebUri(widget.url)),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            // 网页端按 UA 做风控：系统 WebView 的默认 UA 会被判成可疑客户端，直接弹
            // 腾讯滑块验证（页面白得像没加载）。用小心的移动端 UA，和接口请求保持一致。
            userAgent:
                'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
                'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
            // 网页直播默认要用户先点一下才出声。放开这个限制，让页面自己起播，
            // 不必让用户在内嵌页面里再点一次播放。
            mediaPlaybackRequiresUserGesture: false,
            allowsInlineMediaPlayback: true,
            cacheEnabled: true,
            cacheMode: CacheMode.LOAD_DEFAULT,
            useShouldOverrideUrlLoading: false,
            transparentBackground: false,
            supportZoom: false,
            // 页面在播放前可能先出安全验证（滑动拼图要拖动、可能要滚动），
            // 禁滚动会让验证层直接看不见，看起来就是白屏。
            disableVerticalScroll: false,
            disableHorizontalScroll: false,
            verticalScrollBarEnabled: false,
            horizontalScrollBarEnabled: false,
            // 安全验证（腾讯滑块）依赖第三方域名下的脚本与本地存储，Cookie/存储被
            // 隔离时验证层会加载失败、只剩空白，所以这里显式放开跨站 Cookie 和存储。
            thirdPartyCookiesEnabled: true,
            sharedCookiesEnabled: true,
            domStorageEnabled: true,
            databaseEnabled: true,
          ),
          onWebViewCreated: (controller) {
            _webView = controller;
            // 页面脚本可能先跑一步，挂完控制器立刻把静音状态对齐一次
            // （内核静音 + 页面闸门各来一遍，前者兜底、后者即时）。
            unawaited(_applyNativeAudioMute());
            unawaited(_applyWebAudioMute());
            controller.addJavaScriptHandler(
              handlerName: 'plWebState',
              callback: (List<dynamic> args) {
                if (!mounted || args.isEmpty) return null;
                final String state = '${args.first}';
                final _WebHint next = state == 'verify'
                    ? _WebHint.verify
                    : (state == 'cover' ? _WebHint.tapToPlay : _WebHint.none);
                // 真正开始出声的这一刻才是闸门的关键时刻：这里探一次，能看出
                // 页面在播时元素还压不压得住、声音是不是改走了 Web Audio。
                if (state == 'playing') unawaited(_traceWebAudioGate('playing'));
                if (next == _hint) return null;
                setState(() => _hint = next);
                // 停在封面或被验证挡住时，脚本里的合成点击都点不动页面（合成事件
                // 不算用户手势），再连打只是白耗电，直接停掉等用户亲手点。
                if (next == _WebHint.none) {
                  _scheduleRetry();
                } else {
                  _autoplayRetry?.cancel();
                }
                return null;
              },
            );
            controller.addJavaScriptHandler(
              handlerName: 'plSplitState',
              callback: (List<dynamic> args) {
                if (!mounted || args.isEmpty) return null;
                // 状态写到播放页级别的共享源上，控制行读到它才画得出入口。
                _split?.applyRawState('${args.first}');
                return null;
              },
            );
          },
          // 页面一加载就在网页内部自轮询「进房」，比等 Dart 侧 evaluateJavascript
          // 往返要早：组件挂载的那一刻就能点掉遮罩，少等 0.3~0.5 秒。
          initialUserScripts: UnmodifiableListView<UserScript>(<UserScript>[
            // 声音闸门要第一个装：页面脚本一跑就会建 AudioContext 与媒体元素，
            // 装晚了第一次出声就已经漏过去了。播放器可能整个跑在 iframe 里，
            // 所以这条脚本不限定主框架。
            UserScript(
              source: _audioGateScriptFor(SettingsService.to.vol.forceMute),
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              forMainFrameOnly: false,
            ),
            UserScript(
              source: _bootstrapScript,
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              forMainFrameOnly: true,
            ),
            // 分屏切换必须在页面建好播放器之前就挂上：等到 onLoadStop 再注入
            // 会错过 Agora 首次 joinChannel 抛出的 track 事件，声音就分不了路。
            UserScript(
              source: _splitScript,
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              forMainFrameOnly: true,
            ),
          ]),
          onLoadStop: (controller, _) {
            // 每次导航落定都重新落一次内核静音：换页/重定向之后不能回到有声。
            unawaited(_applyNativeAudioMute());
            unawaited(_startPlayback(controller));
            _scheduleRetry();
            // 页面组件与播放器都是异步长出来的，隔几秒各探一次闸门状态。
            unawaited(_traceWebAudioGate('load'));
            for (final int seconds in <int>[4, 10]) {
              unawaited(Future<void>.delayed(Duration(seconds: seconds), () => _traceWebAudioGate('load+${seconds}s')));
            }
          },
        ),
        if (_hint != _WebHint.none) _buildHintBar(context),
      ],
    );
  }

  /// 底部提示条。只占一条，绝不覆盖画面：这一页的进度要靠用户点画面/拖滑块，
  /// 一旦被盖住就彻底没法操作，只能被赶去浏览器（这正是之前的毛病）。
  Widget _buildHintBar(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool verify = _hint == _WebHint.verify;
    final EdgeInsets safe = widget.webFullscreen ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    return Positioned(
      left: 10 + safe.left,
      // 右下角留给播放页叠上来的「网页全屏」按钮，提示条别盖住它。
      // 全屏时按钮按安全区往里挪了，这里同步让开，圆角屏才不会挤在一起。
      right: 72 + safe.right,
      bottom: 18 + safe.bottom,
      child: Material(
        color: Colors.black.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Icon(verify ? Icons.verified_user_outlined : Icons.touch_app_outlined, size: 18, color: Colors.white70),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  verify
                      ? i18nOr('web_room_verify_hint', '请在画面中拖动滑块完成安全验证')
                      : i18nOr('web_room_tap_to_play', '点击画面开始播放'),
                  style: AppTextStyles.t12.copyWith(color: Colors.white, height: 1.35),
                ),
              ),
              TextButton(
                onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
                child: Text(i18nOr('open_in_browser', '浏览器'), style: TextStyle(color: colors.primary)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 页面挂载比 onLoadStop 晚是常态（框架要等自己的 JS 加载完），
  /// 所以用较短的间隔连打几次：进房时间主要就损失在这段等待上。
  void _scheduleRetry() {
    _autoplayRetry?.cancel();
    _autoplayAttempts = 0;
    _autoplayRetry = Timer.periodic(const Duration(milliseconds: 700), (Timer timer) {
      final InAppWebViewController? controller = _webView;
      if (!mounted || controller == null || _autoplayAttempts >= 30) {
        timer.cancel();
        return;
      }
      _autoplayAttempts += 1;
      unawaited(_startPlayback(controller));
    });
  }

  /// 起播：先放开页面里 `<video>` 的 `play()`，再直接调用页面自己的「开始观看」
  /// 处理函数（`coverEvent`），最后才退回到在画面中央补一次点击。
  Future<void> _startPlayback(InAppWebViewController controller) async {
    try {
      // 同一趟里先把静音状态对齐：页面每轮巡检都可能重建播放器与 AudioContext，
      // 状态跟着这一趟走，就不会出现「开关开着、页面却按自己默认音量出声」。
      final Object? result = await controller.evaluateJavascript(source: '${_webAudioMuteCall()}\n$_autoplayScript');
      // 已经进房（或在播）就把重试停掉：语音房没有 <video>，再多点几次只会
      // 让网页重复进房，最后自己断线跳回首页。
      if (result is String && (result == 'cover' || result == 'waiting' || result == 'playing')) {
        _autoplayRetry?.cancel();
      }
    } on Object catch (error) {
      developer.log('web playback autoplay skipped', error: error);
    }
  }

  /// 把当前固定静音状态推回页面里的声音闸门。
  ///
  /// 网页播放面没有原生播放器，`setVolume` 到不了它的音频输出，闸门是唯一
  /// 能真正关掉小心心这类 RTC 平台声音的入口。
  Future<void> _applyWebAudioMute() async {
    final InAppWebViewController? controller = _webView;
    if (!mounted || controller == null) return;
    try {
      await controller.evaluateJavascript(source: _webAudioMuteCall());
    } on Object catch (error) {
      developer.log('web playback mute skipped', error: error);
    }
  }

  /// 开关翻转后：先推状态，再把落点记一行日志。
  Future<void> _applyWebAudioMuteAndTrace() async {
    await _applyNativeAudioMute();
    await _applyWebAudioMute();
    await _traceWebAudioGate('toggle');
  }

  /// ArkWeb 内核级整页静音。
  ///
  /// 页面闸门压得住 `<video>` 与 Web Audio 的直连，但页面随时能重建媒体元素、
  /// 也可能把播放器塞进跨域 iframe（脚本进不去）。固定静音是用户的硬约束，
  /// 这里再叠一层内核静音：对整页所有帧、所有音频路径一次性生效。
  /// 插件没有公开这个能力，走它自己通道上新增的 `setAudioMuted`。
  Future<void> _applyNativeAudioMute() async {
    if (!PlatformUtils.isOhos) return;
    final InAppWebViewController? controller = _webView;
    if (controller == null) return;
    final bool muted = SettingsService.to.vol.forceMute;
    try {
      await (controller.platform as dynamic).setAudioMuted(muted);
      plTrace('[web] native mute applied muted=$muted');
    } on Object catch (error) {
      // 插件旧版没有这个方法时不能把固定静音整体打死：页面闸门那层还在。
      plTrace('[web] native mute failed: $error');
    }
  }

  String _webAudioMuteCall() =>
      'window.__plSetAudioMuted && window.__plSetAudioMuted(${SettingsService.to.vol.forceMute});';

  /// 把页面里声音闸门的状态回传成一行日志。
  ///
  /// 真机 release 包没有 ArkWeb 远程调试，`固定静音开着页面却还在出声` 只能靠
  /// 这一行分辨：闸门没装上、元素没压住、还是声音根本走了 Web Audio（`audioGates`）。
  Future<void> _traceWebAudioGate(String reason) async {
    final InAppWebViewController? controller = _webView;
    if (!mounted || controller == null) return;
    try {
      final Object? result = await controller.evaluateJavascript(
        source: 'window.__plGateReport ? window.__plGateReport() : ""',
      );
      plTrace('[web] audio gate $reason forceMute=${SettingsService.to.vol.forceMute} report=$result');
    } on Object catch (error) {
      plTrace('[web] audio gate $reason probe failed: $error');
    }
  }

  /// 上报网页播放面的存活状态。
  ///
  /// 原生播放的「在播」由内核 transport 事件驱动；网页播放没有内核句柄，全局
  /// 播放器只能靠这条上报判断该不该为它登记退到后台自动小窗。
  void _reportPlaybackActive(bool active) {
    if (!GlobalPlayerService.instance.initialized) return;
    GlobalPlayerService.instance.player.setWebPlaybackActive(active);
  }
}

/// 分屏（PK / 连麦）控制脚本。
///
/// 小心心的多人画面是**服务端混流**：整个播放器里只有一路
/// `video.agora_video_player`，几路主播的画面已经在流里拼好了（实测 4 人 PK 是
/// 816x1088 的 2x2 拼图，页面只挂 1 个 video）。`.anchorConn_line_box` 下的
/// `.auther_cell` 只是名字/分数/边框这些浮层，里面没有画面。
///
/// 页面自己按布局给播放器盒子加了比例类：`anchorConnBox2/3/4/4Main/Full`
/// （如 4 人 2x2 是 3:4、左边 1 格 + 右边 3 格是 1:1、全屏小窗是 9:16）。
/// 所以必须先识别当前是哪种分屏布局，不能在默认状态就对所有布局套同一套
/// 「铺满 + 裁切」规则 —— 那会把左边 1 格 + 右边 N 格之类的非 4 宫格画面裁坏。
///
/// 所以「隐藏另一格」做不到——画面是同一张图。但反过来可以：先让整幅画面
/// 完整、按原比例显示在网页自己的比例盒里（浮层与画面天然对齐），再在用户
/// 主动选中某一格时把这一路 video 放大到目标格子完整贴合视口内的一个等比
/// 矩形，矩形之外压黑。单人视角是「按目标格比例完整显示 + 四周留黑」，不做
/// cover 裁切；且只有「格子真正铺满整幅混流」的布局才允许按格裁剪。
///
/// 几个必须守住的点：
/// 1. 浮层的位置来自 Vue 绑定的内联 style，分数/倒计时一变就整体重算，所以格子
///    位置一律现读 `getBoundingClientRect()`，不缓存、不写死比例。
/// 2. PK 结束（节点整个退场）时必须自动退出，否则用户会卡在一个不存在的视角。
/// 3. 人数与布局会随 PK 进程切换（2↔3↔4、普通网格↔左1右N、主麦↔全屏小窗），
///    每次同步都重新测量并分类；排版切换中的过渡态一律不动画面，等稳定再画。
/// 4. 人数支持 1~9（布局表），一律按「格子索引」抽象，不写死左右。
///
/// 声音：这一路 video 是 `muted=true` 且只有 1 条 video track，页面里没有
/// `<audio>` 元素，音频由 Agora 的 WebAudio 单独播放。也就是说前端拿到的音频
/// 同样是**一路混音**，没法只留一个人——切到单人视角时只能整体静音或保持原样，
/// 脚本会把这两种状态报给 Dart 侧，由 UI 明说。
const String _splitScript = r'''
(function () {
  if (window.__plSplitInstalled) return;
  window.__plSplitInstalled = true;

  /* 画面是服务端混流：4 人房只有一路 <video>（原生 1440×1440 拼成 2×2）。
     分屏不是 DOM 排列，所以「隐藏另一路画面」不存在——能做的是把画面放大，
     只留目标那一格在视口里。 */

  var BOX_SELECTOR = '.anchorConn_line_box';   /* 浮层：名字 / 分数 / 边框 / 语音状态 */
  var CELL_SELECTOR = '.auther_cell';
  var VIDEO_SELECTOR = '.agora_video_player';

  /* 进全屏时一起收掉的覆盖层。都是实测出来的选择器：
     top_live_info 顶部头像与在线人数、say_wrap 聊天、gif_wrap 礼物动效、
     tag_box 底部输入框与标签。

     anchorConn_line_box 也在列表里：它是格子浮层（名字 / 分数 / 边框）的容器。
     单人格视角下这些浮层必须收掉，否则放大后其他格的分数会浮在这张人脸上。
     用 visibility 而不是 display，所以它的 rect 仍然可读——归一化格子位置
     正拿它当分母，收掉不能影响布局。 */
  var HIDE_SELECTORS = [
    '.anchorConn_line_box',
    '.top_live_info',
    '.say_wrap',
    '.gif_wrap',
    '.tag_box'
  ];

  /* 网页自己给每一格画的黑边框。实测 CSS 原文：
     .anchorConn_line_box .auther_cell { box-sizing: border-box;
       border: 1px solid rgb(0, 0, 0); position: absolute; }
     四人 PK 是 2×2 的绝对定位格子，相邻两条 1px 黑边在拼缝处叠成 2px 黑条，
     再随裁剪层放大到整屏，就是用户截图里那两道扎眼的十字线。这条不是我们加的，
     我们原来也没清——但它显然不是设计意图（同一个页面里
     .audienceConnectionBoxNoBorder .auther_cell 就把边框全归零了）。
     所以自己在样式表里显式归零，并记下来以便退出时复位。
     同样的规则还覆盖 .person_position（语音房麦位）。 */
  var CELL_BORDER_SELECTORS = [
    '.anchorConn_line_box .auther_cell',
    '.anchorConn_line_box .person_position'
  ];

  var BOX = null;
  var CELLS = [];
  var NAMES = [];
  /* 每格在整幅画面里的归一化矩形 [{x,y,w,h}]，供控制条的 PK 分屏面板按
     真实排布画缩略图。页面排版切换中的过渡态不更新它，宁可让面板按名字平铺
     也不拿半截坐标画错位置。 */
  var RECTS = [];
  var FOCUSED = -1;
  var VIDEO = null;
  var HIDDEN = [];          /* [{el, visibility}] 进全屏前的原值，退出时还原 */
  var MASK = null;          /* 画面区域之外压黑的四块，盖住页面滚动区 */
  var OVERFLOWS = [];       /* [{el, ov, ovx, ovy}] 进全屏时放开的裁剪层 */
  var AUDIO_MODE = 'idle';
  var LAST_REPORT = '';
  var OBSERVER = null;
  var SYNC_TIMER = null;
  var SYNCING = false;
  var REPORT_TIMER = null;
  /* 当前分屏布局类型：none / grid / onePlusN / other / overlay / unstable。
     默认和裁剪都要看它，不能把不同分屏当成同一种网格处理。 */
  var LAYOUT = 'none';
  /* 上一次同步时格子矩形的签名，巡检拿它发现「布局变了但没人通知」。 */
  var LAST_SIG = '';
  /* 排版过渡态连续重试次数，封顶避免卡死在轮询上。 */
  var UNSTABLE_TRIES = 0;

  function readCells() {
    var out = [];
    if (!BOX || !BOX.children) return out;
    for (var i = 0; i < BOX.children.length; i++) {
      var node = BOX.children[i];
      if (node && node.classList && node.classList.contains('auther_cell')) out.push(node);
    }
    return out;
  }

  function readName(cell) {
    var node = cell.querySelector('.user_name_box');
    if (!node) return '';
    return (node.textContent || '').replace(/\s+/g, ' ').trim();
  }

  function report() {
    var payload = JSON.stringify({
      count: CELLS.length,
      names: NAMES,
      focused: FOCUSED,
      audio: AUDIO_MODE,
      /* 布局类型一并发给 Dart 侧，排查时能直接看出当前是 2x2 还是左1右N。 */
      layout: LAYOUT,
      /* 各格子的归一化位置，和 names 一一对应。数量对不上时整份不发，
         让 Dart 侧退回按名字平铺。 */
      cells: (CELLS.length >= 2 && RECTS.length === CELLS.length) ? RECTS : [],
      /* 画面原始宽高比。竖屏主播（9:16）和横屏的差别很大：Dart 侧要按它决定
         视频区的高度，否则一律套 16:9，竖屏画面会被 cover 裁成一张放大的人脸。 */
      aspect: videoAspect()
    });
    if (payload === LAST_REPORT) return;
    /* 关键：先确认桥接可用，再决定「这条算不算发过了」。
       之前这里先把 payload 记进 LAST_REPORT、再判断 window.flutter_inappwebview，
       而注入时机是 AT_DOCUMENT_START——比插件自己的 JS 桥更早。第一次 sync 时
       桥还没建好，消息被丢掉，可 LAST_REPORT 已经写上了；之后每次 sync 算出的
       都还是同一份 payload，被当成「没变化」直接 return。分屏状态于是永远停在
       空值，控制行画不出入口，用户就既切不了主播也回不到完整 PK 画面。 */
    if (!window.flutter_inappwebview || !window.flutter_inappwebview.callHandler) {
      if (!REPORT_TIMER) {
        REPORT_TIMER = setTimeout(function () {
          REPORT_TIMER = null;
          report();
        }, 300);
      }
      return;
    }
    LAST_REPORT = payload;
    try {
      window.flutter_inappwebview.callHandler('plSplitState', payload);
    } catch (error) {
      /* 调用失败也不要把这次算成已发送，否则同样会卡死在旧状态上。 */
      LAST_REPORT = '';
    }
  }

  /* 当前画面比例。优先信播放器解出来的帧尺寸；没出帧时用上一次真帧量到的值
    顶着，最后才用 9:16 这个平台默认值。
     不用浮层 BOX 的矩形兜底：多人 PK 时浮层是整块拼图（1:1 或 4:3），按它算
     出来的不是「画面比例」，而是「拼图比例」。而且浮层在单人视角下还会被
     transform 缩放，量出来的东西会随我们自己的操作变 —— 拿它当上报值，Dart
     那边视频区高度就会来回跳。 */
  var LAST_ASPECT = 0;

  function videoAspect() {
    var video = findVideo();
    if (video && video.videoWidth > 0 && video.videoHeight > 0) {
      var aspect = video.videoWidth / video.videoHeight;
      if (isFinite(aspect) && aspect > 0) {
        LAST_ASPECT = aspect;
        return aspect;
      }
    }
    if (LAST_ASPECT > 0) return LAST_ASPECT;
    return 9 / 16;
  }

  function findVideo() {
    var candidates = document.querySelectorAll(VIDEO_SELECTOR);
    for (var i = 0; i < candidates.length; i++) {
      if (candidates[i] && candidates[i].videoWidth > 0) return candidates[i];
    }
    return candidates.length ? candidates[candidates.length - 1] : null;
  }

  /* 沿 video 往上把裁剪层放开。
     网页把自己的画面框裁在固定高度（两人房 953x635、四人房 953x1271），
     放大后的 video 会被最近的 overflow:hidden 父级切掉，就只剩中间一条。
     要让画面真正铺满，必须先把沿途 overflow 全部放开。
     只改 overflow，不改尺寸，所以不会引起页面重新布局。 */
  function unclip(video) {
    if (OVERFLOWS.length) return;
    var node = video;
    while (node && node !== document.body) {
      var style = getComputedStyle(node);
      if (style.overflow !== 'visible' ||
          style.overflowX !== 'visible' ||
          style.overflowY !== 'visible') {
        OVERFLOWS.push({
          el: node,
          ov: node.style.getPropertyValue('overflow'),
          ovx: node.style.getPropertyValue('overflow-x'),
          ovy: node.style.getPropertyValue('overflow-y'),
          priority: node.style.getPropertyPriority('overflow')
        });
        node.style.setProperty('overflow', 'visible', 'important');
      }
      node = node.parentElement;
    }
  }

  function reclip() {
    for (var i = 0; i < OVERFLOWS.length; i++) {
      var item = OVERFLOWS[i];
      try {
        item.el.style.removeProperty('overflow');
        if (item.ov) item.el.style.setProperty('overflow', item.ov, item.priority || '');
        if (item.ovx) item.el.style.setProperty('overflow-x', item.ovx, item.priority || '');
        if (item.ovy) item.el.style.setProperty('overflow-y', item.ovy, item.priority || '');
      } catch (error) {}
    }
    OVERFLOWS = [];
  }

  /* 放开裁剪之后的可用视口。目标格会按自己的比例等比放进这个区域里，
     剩下的区域由黑色遮罩盖住，而不是把目标格裁切铺满。 */
  function screenFrame() {
    return { l: 0, t: 0, r: window.innerWidth, b: window.innerHeight };
  }

  /* 画面区域之外（页面滚动区、下方「为您推荐」、底部白边）压黑。
     浮层能用 visibility 收掉，但那些是页面正常流里的内容，收掉会改变布局、
     退出时还可能闪一下，所以用一块 fixed 遮罩按画面矩形挖洞挡掉。 */
  function ensureMask() {
    if (MASK) return;
    var root = document.createElement('div');
    root.id = 'livepool-split-mask';
    root.style.cssText =
      'position:fixed;left:0;top:0;right:0;bottom:0;z-index:98;' +
      'pointer-events:none;display:none;';
    function piece() {
      var d = document.createElement('div');
      d.style.cssText = 'position:absolute;background:#000;pointer-events:none;';
      root.appendChild(d);
      return d;
    }
    MASK = { root: root, top: piece(), bottom: piece(), left: piece(), right: piece() };
    document.body.appendChild(root);
  }

  function setBox(el, x, y, w, h) {
    if (!el) return;
    el.style.display = (w > 0 && h > 0) ? 'block' : 'none';
    el.style.left = x + 'px';
    el.style.top = y + 'px';
    el.style.width = Math.max(0, w) + 'px';
    el.style.height = Math.max(0, h) + 'px';
  }

  function drawMask(frame) {
    ensureMask();
    var vw = window.innerWidth;
    var vh = window.innerHeight;
    var holeL = Math.max(0, Math.min(frame.l, vw));
    var holeT = Math.max(0, Math.min(frame.t, vh));
    var holeR = Math.max(0, Math.min(frame.r, vw));
    var holeB = Math.max(0, Math.min(frame.b, vh));
    setBox(MASK.top, 0, 0, vw, holeT);
    setBox(MASK.bottom, 0, holeB, vw, vh - holeB);
    setBox(MASK.left, 0, holeT, holeL, holeB - holeT);
    setBox(MASK.right, holeR, holeT, vw - holeR, holeB - holeT);
    MASK.root.style.display = 'block';
  }

  function hideMask() {
    if (MASK) MASK.root.style.display = 'none';
  }

  function hideLayer(el) {
    if (!el) return;
    for (var i = 0; i < HIDDEN.length; i++) {
      if (HIDDEN[i].el === el) {
        /* 已经在队列里就不要再写一次 style：MutationObserver 盯着属性变化，
           重复 setProperty 同一值也会唤醒 schedule → sync → paint 循环。 */
        if (el.style.getPropertyValue('visibility') !== 'hidden') {
          el.style.setProperty('visibility', 'hidden', 'important');
        }
        return;
      }
    }
    HIDDEN.push({ el: el, value: el.style.getPropertyValue('visibility'),
                  priority: el.style.getPropertyPriority('visibility') });
    el.style.setProperty('visibility', 'hidden', 'important');
  }

  /* 全部用 visibility 而不是 display：display:none 会让选择器的
     getBoundingClientRect 归零，而归一化格子位置正是拿它当分母的。 */
  function hideAllOverlays() {
    for (var i = 0; i < HIDE_SELECTORS.length; i++) {
      var nodes = document.querySelectorAll(HIDE_SELECTORS[i]);
      for (var j = 0; j < nodes.length; j++) hideLayer(nodes[j]);
    }
  }

  function restoreOverlays() {
    for (var i = 0; i < HIDDEN.length; i++) {
      var item = HIDDEN[i];
      try {
        if (item.value) item.el.style.setProperty('visibility', item.value, item.priority || '');
        else item.el.style.removeProperty('visibility');
      } catch (error) {}
    }
    HIDDEN = [];
  }

  /* 格子之间那两条黑线来自网页自己的 `border: 1px solid rgb(0,0,0)`。
     4 人 2×2 是绝对定位，相邻两格的黑边在拼缝处叠成 2px，再被裁剪层放大
     铺满整屏，就是用户截图里那道十字。
     这里用一张自己创建的样式表覆盖它，而不是改每个格子的内联样式：格子是
     Vue 动态渲染的，PK 中途可能增删（2 人↔4 人、有人退场），内联样式会跟着
     新节点丢失；样式表按选择器生效，新格子自动命中。
     同样按选择器兜住 .person_position（语音房麦位）。
     退出全屏时移除这张表，恢复页面原有观感。 */
  var BORDER_STYLE_ID = 'livepool-split-noborder';

  function applyCellBorderReset() {
    if (document.getElementById(BORDER_STYLE_ID)) return;
    var style = document.createElement('style');
    style.id = BORDER_STYLE_ID;
    var rules = '';
    for (var i = 0; i < CELL_BORDER_SELECTORS.length; i++) {
      rules += CELL_BORDER_SELECTORS[i] +
        '{border:0 none!important;outline:0 none!important;box-shadow:none!important;}';
    }
    style.textContent = rules;
    (document.head || document.documentElement).appendChild(style);
  }

  function removeCellBorderReset() {
    var style = document.getElementById(BORDER_STYLE_ID);
    if (style && style.parentNode) style.parentNode.removeChild(style);
  }

  /* 边框归零是否该生效，只由「现在是不是多格画面」决定，不由调用点决定。
     之前 apply 撒在 paint()、remove 撒在 clearCrop()，看似对称，实际上
     unfocus() 走的是 dropFocus → clearCrop → 撤边框 → report()，中间不经过
     sync()；而 restoreOverlays() 只改 visibility 内联样式，MutationObserver
     看的是 childList，也不会被唤醒。于是「从单人视角切回完整 PK」那一瞬间
     边框被撤掉，用户看到的完整画面里那两道黑十字又回来了 —— 正是他要修的东西。
     统一成一个函数后，任何路径退出单人视角都落在同一个答复上。 */
  function syncCellBorders() {
    if (CELLS.length >= 2) applyCellBorderReset();
    else removeCellBorderReset();
  }

  /* 测量每个格子在整幅混流画面里的归一化矩形。
     基准取 <video> 自身的显示矩形（宽高已由网页自己的 anchorConnBox* 比例盒
     对齐），而不是写死的网格比例：左 1 右 N、2 人左右、3 人左大右二都能用
     同一套坐标。任何一格的矩形还不可用（排版切换中）就返回 null，等下一拍。 */
  function measureRects(video) {
    var base = video.getBoundingClientRect();
    if (!(base.width > 8 && base.height > 8)) return null;
    var out = [];
    for (var i = 0; i < CELLS.length; i++) {
      var r = CELLS[i].getBoundingClientRect();
      if (!(r.width > 4 && r.height > 4)) return null;
      out.push({
        x: (r.left - base.left) / base.width,
        y: (r.top - base.top) / base.height,
        w: r.width / base.width,
        h: r.height / base.height
      });
    }
    return out;
  }

  /* 识别当前分屏布局，不能把不同布局当成同一种网格处理：
     - grid：规则网格铺满整幅（2 人 2×1、4 人 2×2 等）
     - onePlusN：一个大格占满整高/整宽，另一侧排 N 个小格
       （「左边 1 分屏，右边 N 分屏」及其镜像都属于这一类）
     - other：铺满整幅但排列不规则
     - overlay：格子只是叠在主画面上的小窗（FullStyle），不对应混流里的真实
       分区，按格裁剪只会裁到别人画面的一角，所以不允许裁剪
     - unstable：格子互相重叠/越界/面积对不上，通常是 PK 切换中的过渡态 */
  function classifyLayout(rects) {
    if (!rects || rects.length < 2) return 'none';
    var area = 0;
    for (var i = 0; i < rects.length; i++) {
      var r = rects[i];
      if (!isFinite(r.x) || !isFinite(r.y) || !isFinite(r.w) || !isFinite(r.h)) return 'unstable';
      if (r.w <= 0.02 || r.h <= 0.02) return 'unstable';
      if (r.x < -0.04 || r.y < -0.04 || r.x + r.w > 1.04 || r.y + r.h > 1.04) return 'unstable';
      area += r.w * r.h;
    }
    for (var a = 0; a < rects.length; a++) {
      for (var b = a + 1; b < rects.length; b++) {
        var ox = Math.min(rects[a].x + rects[a].w, rects[b].x + rects[b].w) - Math.max(rects[a].x, rects[b].x);
        var oy = Math.min(rects[a].y + rects[a].h, rects[b].y + rects[b].h) - Math.max(rects[a].y, rects[b].y);
        if (ox > 0.03 && oy > 0.03 && ox * oy > 0.02) return 'unstable';
      }
    }
    if (area < 0.55) {
      var tiny = true;
      var allRight = true;
      var allLeft = true;
      for (var t = 0; t < rects.length; t++) {
        if (rects[t].w > 0.4) tiny = false;
        if (rects[t].x < 0.4) allRight = false;
        if (rects[t].x + rects[t].w > 0.6) allLeft = false;
      }
      if (tiny && (allRight || allLeft)) return 'overlay';
      return 'unstable';
    }
    if (area < 0.85 || area > 1.12) return 'unstable';
    for (var j = 0; j < rects.length; j++) {
      var q = rects[j];
      if ((q.h > 0.9 && q.w > 0.5) || (q.w > 0.9 && q.h > 0.5)) return 'onePlusN';
    }
    function axisCount(values) {
      var clusters = [];
      for (var k = 0; k < values.length; k++) {
        var hit = false;
        for (var c = 0; c < clusters.length; c++) {
          if (Math.abs(clusters[c] - values[k]) < 0.03) { hit = true; break; }
        }
        if (!hit) clusters.push(values[k]);
      }
      return clusters.length;
    }
    var xs = [];
    var ys = [];
    for (var m = 0; m < rects.length; m++) { xs.push(rects[m].x); ys.push(rects[m].y); }
    if (axisCount(xs) * axisCount(ys) === rects.length) return 'grid';
    return 'other';
  }

  function canCropLayout() {
    return LAYOUT === 'grid' || LAYOUT === 'onePlusN' || LAYOUT === 'other';
  }

  function layoutSignature() {
    var sig = '';
    for (var i = 0; i < CELLS.length; i++) {
      var r = CELLS[i].getBoundingClientRect();
      sig += Math.round(r.left) + ',' + Math.round(r.top) + ',' +
        Math.round(r.width) + ',' + Math.round(r.height) + ';';
    }
    return sig + window.innerWidth + 'x' + window.innerHeight;
  }

  function resetTransform() {
    var targets = [VIDEO, findVideo()];
    for (var i = 0; i < targets.length; i++) {
      var el = targets[i];
      if (!el) continue;
      try {
        el.style.removeProperty('transform');
        el.style.removeProperty('transform-origin');
      } catch (error) {}
    }
  }

  function setSplitActive(active) {
    if (typeof window.__plSetSplitMode === 'function') window.__plSetSplitMode(!!active);
  }

  function paint() {
    if (FOCUSED < 0 || FOCUSED >= CELLS.length) { clearCrop(); return; }
    /* 小窗叠层（FullStyle）里的格子只是浮在主画面上的缩略块，不是混流里的
       真实分区；按它裁剪只会裁到主画面的一角，宁可不裁。 */
    if (!canCropLayout()) return;
    var video = findVideo();
    if (!video) return;
    var cell = CELLS[FOCUSED];
    if (!cell) { clearCrop(); return; }

    /* 每次都重读基准，不做缓存。transform 会改变 getBoundingClientRect，
       所以量之前必须先清掉自己写的那一条（旧 video 也要清）。 */
    resetTransform();
    var base = video.getBoundingClientRect();
    if (base.width < 8 || base.height < 8) return;
    var rect = cell.getBoundingClientRect();
    if (rect.width < 4 || rect.height < 4) return;

    /* 目标格在整幅混流画面里的归一化矩形。 */
    var nx = (rect.left - base.left) / base.width;
    var ny = (rect.top - base.top) / base.height;
    var nw = rect.width / base.width;
    var nh = rect.height / base.height;
    /* 格子跑出当前画面边界，多半是 PK 切换中的临时排版：先退回完整画面，
       稍后重算，不能拿过期的矩形把画面推到错误位置。 */
    if (nx < -0.02 || ny < -0.02 || nx + nw > 1.02 || ny + nh > 1.02) {
      clearCrop();
      schedule();
      return;
    }
    var cellW = nw * base.width;
    var cellH = nh * base.height;
    if (!(cellW > 2) || !(cellH > 2)) return;

    unclip(video);
    var view = screenFrame();
    var frameL = view.l;
    var frameT = view.t;
    var fw = view.r - view.l;
    var fh = view.b - view.t;
    if (fw < 2 || fh < 2) return;

    /* contain 语义：目标格整块画面按原始比例放进视口，取两个方向里更小的
       缩放比。以前用 max 是 cover，横屏两人分屏选中一格时会把竖屏单格放大到
       铺满横向视口，上下只剩一半画面。剩下的空间用黑遮罩盖住，邻格不会漏出。 */
    var scale = Math.min(fw / cellW, fh / cellH);
    if (!(scale > 0) || !isFinite(scale)) return;

    /* 等比矩形在视口里居中，遮罩只在这个矩形之外压黑。 */
    var frameW = cellW * scale;
    var frameH = cellH * scale;
    var frameLeft = frameL + (fw - frameW) / 2;
    var frameTop = frameT + (fh - frameH) / 2;
    var contentFrame = { l: frameLeft, t: frameTop, r: frameLeft + frameW, b: frameTop + frameH };

    /* 目标格中心 → 等比矩形中心。注意 base 常常带非零 left / 负 top，
       所以两边都要显式减掉自己坐标系的原点。 */
    var cx = (nx + nw / 2) * base.width;
    var cy = (ny + nh / 2) * base.height;
    var tx = contentFrame.l + frameW / 2 - base.left - scale * cx;
    var ty = contentFrame.t + frameH / 2 - base.top - scale * cy;

    video.style.setProperty('transform-origin', '0 0', 'important');
    video.style.setProperty('transform',
      'translate(' + tx + 'px,' + ty + 'px) scale(' + scale + ')', 'important');
    VIDEO = video;

    hideAllOverlays();
    syncCellBorders();
    drawMask(contentFrame);
    refreshAudioMode();
  }

  function clearCrop() {
    if (VIDEO) {
      try {
        VIDEO.style.removeProperty('transform');
        VIDEO.style.removeProperty('transform-origin');
      } catch (error) {}
    }
    VIDEO = null;
    restoreOverlays();
    /* 不写 removeCellBorderReset()：退出单人视角不等于退出 PK。还在多格画面
       里就得继续压黑边（见 syncCellBorders 的注释）。 */
    syncCellBorders();
    reclip();
    hideMask();
    AUDIO_MODE = 'idle';
  }

  function dropFocus() {
    FOCUSED = -1;
    clearCrop();
  }

  function sync() {
    if (SYNCING) return;
    SYNCING = true;
    try {
      BOX = document.querySelector(BOX_SELECTOR);
      if (!BOX) {
        CELLS = [];
        NAMES = [];
        RECTS = [];
        LAYOUT = 'none';
        LAST_SIG = layoutSignature();
        UNSTABLE_TRIES = 0;
        if (FOCUSED >= 0) dropFocus();
        /* 离开 PK 后回到单主播页面：恢复网页原来的铺满策略。 */
        setSplitActive(false);
        syncCellBorders();
        observe();
        report();
        return;
      }
      var cells = readCells();
      var names = [];
      for (var i = 0; i < cells.length; i++) names.push(readName(cells[i]));
      CELLS = cells;
      NAMES = names;
      /* 两格以上就是分屏态：让播放器页面按自己的比例盒排版，别套单主播的
         100vh + cover（那会把左1右N等非 4 宫格裁掉一截、浮层错位）。 */
      setSplitActive(CELLS.length >= 2);
      syncCellBorders();

      resetTransform();
      var video = findVideo();
      var rects = (video && CELLS.length >= 2) ? measureRects(video) : null;
      if (rects) RECTS = rects;
      else if (CELLS.length < 2) RECTS = [];
      LAYOUT = CELLS.length < 2 ? 'none' : (rects ? classifyLayout(rects) : 'unstable');
      LAST_SIG = layoutSignature();

      if (LAYOUT === 'unstable' || LAYOUT === 'overlay') {
        /* 过渡态不等同于没分屏：继续保留分屏样式；裁剪等稳定后再做。
           overlay（小窗叠层）压根不能按格裁剪，进来就退回完整画面。 */
        if (FOCUSED >= 0) clearCrop();
        if (LAYOUT === 'overlay' && FOCUSED >= 0) dropFocus();
        if (LAYOUT === 'unstable' && CELLS.length >= 2 && UNSTABLE_TRIES < 15) {
          UNSTABLE_TRIES += 1;
          schedule();
        } else if (LAYOUT !== 'unstable') {
          UNSTABLE_TRIES = 0;
        }
        if (OBSERVER === null && BOX) observe();
        report();
        return;
      }
      UNSTABLE_TRIES = 0;

      /* 格子变少、索引越界或布局变成不可裁剪：继续停在旧视角会让用户看着
         不存在/错误的画面。 */
      if (FOCUSED >= 0 && (CELLS.length < 2 || FOCUSED >= CELLS.length)) dropFocus();

      if (FOCUSED >= 0) paint();
      else hideMask();
      if (OBSERVER === null && BOX) observe();
      report();
    } finally {
      SYNCING = false;
    }
  }

  function schedule() {
    if (SYNC_TIMER) return;
    SYNC_TIMER = setTimeout(function () {
      SYNC_TIMER = null;
      sync();
    }, 120);
  }

  function observe() {
    if (OBSERVER) { OBSERVER.disconnect(); OBSERVER = null; }
    if (!BOX) return;
    try {
      OBSERVER = new MutationObserver(schedule);
      /* 除了增删节点，还要盯内联 style / class：PK 切换阵容时 Vue 改的是
         格子的 width/height/left/top 内联样式，PLAYER 盒子的比例类也会换。 */
      OBSERVER.observe(BOX, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['style', 'class']
      });
    } catch (error) {
      OBSERVER = null;
    }
  }

  /* 低频巡检，兜住 MutationObserver 够不到的几种情况：
     1. PK 结束，Vue 移除的是 BOX 节点**本身**。observer 挂在这个节点上，
        观测不到自己被摘掉（规范如此），sync() 的 `if (!BOX)` 分支就永远等不到
        调用 —— 结果 FOCUSED 停在旧值、画面还放大着、黑色遮罩还盖在屏幕上，
        用户盯着一个不存在的人。
     2. 桥接晚于脚本就绪（report 自带重试，但桥接整整晚一拍时也需要有人再敲一下）。
     3. 分屏切换时播放器盒子换了比例类（anchorConnBox4 ↔ anchorConnBox4Main），
        变化的节点在 BOX 外面，靠格子矩形的签名变化来发现并重算。 */
  function tick() {
    if (!BOX || !BOX.isConnected) { sync(); return; }
    if (SYNC_TIMER) return;
    var sig = layoutSignature();
    if (sig !== LAST_SIG) { schedule(); return; }
    /* 单人视角下 BOX 是我们自己用 visibility:hidden 收掉的，不是退场。 */
    if (FOCUSED >= 0) return;
    /* 还在 DOM 里但被网页自己藏掉（切后台、切下一间房重建容器）也算退场。 */
    var style = getComputedStyle(BOX);
    if (style.display === 'none' || style.visibility === 'hidden') sync();
  }

  setInterval(tick, 250);

  /* 声音：前端只有一路混音（video 是 muted 的，音轨数为 0，声音由 Agora 走
     WebAudio 播），没有按人分轨的可能。这里只如实报告能力，不假装能分开。 */
  function refreshAudioMode() {
    if (FOCUSED < 0) { AUDIO_MODE = 'idle'; return; }
    var video = findVideo();
    if (!video) { AUDIO_MODE = 'pending'; return; }
    var stream = video.srcObject;
    var tracks = stream && stream.getAudioTracks ? stream.getAudioTracks().length : 0;
    AUDIO_MODE = tracks >= 2 ? 'isolated' : 'merged';
  }

  /* 没有整体静音。
     实测：这一路 <video> 是 muted 的、音轨数 0、页面里没有 <audio> 元素，
     声音由 Agora 5.x 经 AudioWorklet 直接送到 AudioDestinationNode。
     前端既没有可开关的音频轨，也拿不到那个上下文，任何「静音」开关都点不动
     声音——留一个按了没反应的按钮，比不给按钮更糟。 */

  window.__plSplit = {
    focus: function (index) {
      sync();
      if (CELLS.length < 2) return false;
      /* 小窗叠层（FullStyle）里的格子不对应混流分区，不能按格裁剪。 */
      if (LAYOUT === 'overlay') return false;
      var target = Number(index);
      if (isNaN(target) || target < 0 || target >= CELLS.length) return false;
      FOCUSED = target;
      if (LAYOUT === 'unstable') schedule();
      else paint();
      report();
      return true;
    },
    unfocus: function () {
      dropFocus();
      report();
      return true;
    },
    refresh: function () {
      sync();
      return CELLS.length;
    },
    layout: function () {
      return LAYOUT;
    }
  };

  window.addEventListener('resize', function () {
    schedule();
  });

  setTimeout(sync, 600);
  setTimeout(sync, 2500);
})();
''';

/// 网页播放页当前需要提示用户做什么。
enum _WebHint {
  /// 页面自己在跑，不需要提示。
  none,

  /// 停在封面上等一次真实点击：脚本里的合成点击不算用户手势，起不了播。
  tapToPlay,

  /// 真的被安全验证挡住，需要用户拖动滑块。
  verify,
}

/// 「固定静音」在网页播放里的实现。
///
/// 小心心这类平台的画面是页面自带的 RTC 播放器，声音由页面自己的 WebAudio
/// （Agora）直接送到 AudioDestinationNode，根本没有原生播放器可以 `setVolume`，
/// 所以只能在页面里装一道输出闸门：
///
/// 1. `<video>/<audio>` 一律强制 `muted`，并在 play / volumechange 时再按一次
///    （页面随时可能自己解掉）；
/// 2. 所有 `AudioNode` 连向 `AudioContext.destination` 的连接改走一个 0 增益节点。
///    这是 WebAudio 唯一的必经之路，Agora 换多少种节点组合都要经过它；
/// 3. 闸门常驻，静音状态由 `window.__plSetAudioMuted(bool)` 切换，播放中翻转
///    开关不需要重载页面，也不会漏一段声音。
///
/// 必须 `AT_DOCUMENT_START` 注入：页面脚本一跑就会建 AudioContext，晚一步就
/// 保证不了「第一次出声前闸门已经在」。
const String _audioGateScript = r'''
(function () {
  if (window.__plAudioGateInstalled) return;
  window.__plAudioGateInstalled = true;

  var MUTED = window.__plAudioMutedInitial === true;
  var GATES = [];
  var NODE_PROTO = window.AudioNode && window.AudioNode.prototype;
  var RAW_CONNECT = NODE_PROTO && NODE_PROTO.connect ? NODE_PROTO.connect : null;

  /* 页面自己随时会把 video 解静音：每次 play / volumechange 都按一次。
     只压我们压过的那一类状态：记下页面的原音量，解除静音时原样还回去，
     不去改页面本来就想静音的 video。 */
  function muteElement(el) {
    if (!el.__plGateMuted) {
      el.__plGateMuted = true;
      el.__plGateVolume = typeof el.volume === 'number' ? el.volume : 1;
      el.__plGateWasMuted = el.muted === true;
    }
    try { if (!el.muted) el.muted = true; } catch (error) {}
    try { if (el.volume !== 0) el.volume = 0; } catch (error) {}
  }

  function restoreElement(el) {
    if (!el.__plGateMuted) return;
    el.__plGateMuted = false;
    try { el.volume = typeof el.__plGateVolume === 'number' ? el.__plGateVolume : 1; } catch (error) {}
    try { el.muted = el.__plGateWasMuted === true; } catch (error) {}
  }

  function enforceElements() {
    var list = document.querySelectorAll('video, audio');
    for (var i = 0; i < list.length; i++) {
      if (MUTED) muteElement(list[i]);
      else restoreElement(list[i]);
    }
  }

  /* 静音期间才需要常驻巡检（页面晚到的元素要补压），解除后立刻停掉。 */
  var TIMER = null;
  function syncTimer() {
    if (MUTED && !TIMER) TIMER = setInterval(enforceElements, 1000);
    else if (!MUTED && TIMER) { clearInterval(TIMER); TIMER = null; }
  }

  /* 每个 AudioContext 只建一个闸门，闸门自己常驻连到 destination。 */
  function gateFor(context) {
    if (!context || !RAW_CONNECT) return null;
    var gate = context.__plAudioGate;
    if (gate) return gate;
    try {
      gate = context.createGain();
      gate.gain.value = MUTED ? 0 : 1;
      RAW_CONNECT.call(gate, context.destination);
      context.__plAudioGate = gate;
      GATES.push(gate);
    } catch (error) {
      return null;
    }
    return gate;
  }

  if (RAW_CONNECT) {
    NODE_PROTO.connect = function (destination) {
      try {
        if (destination && this.context && destination === this.context.destination) {
          var gate = gateFor(this.context);
          if (gate) return RAW_CONNECT.call(this, gate);
        }
      } catch (error) {}
      return RAW_CONNECT.apply(this, arguments);
    };
  }

  function applyMuted(muted) {
    MUTED = muted === true;
    for (var i = 0; i < GATES.length; i++) {
      try { GATES[i].gain.value = MUTED ? 0 : 1; } catch (error) {}
    }
    enforceElements();
    syncTimer();
  }

  /* 播放器可能整个跑在 iframe 里（跨域也常见）：主框架的开关要往每个子框架
     广播一次，子框架里装的是同一个闸门，收到消息自己压自己的媒体元素与
     AudioContext。直接调 contentWindow 只对同源框架有效，跨域靠 postMessage。 */
  function broadcast(muted) {
    var frames = window.frames;
    for (var i = 0; i < frames.length; i++) {
      try { frames[i].postMessage({ __plMute: muted }, '*'); } catch (error) {}
    }
    var list = document.querySelectorAll('iframe');
    for (var j = 0; j < list.length; j++) {
      try { list[j].contentWindow.postMessage({ __plMute: muted }, '*'); } catch (error) {}
    }
  }

  window.addEventListener('message', function (event) {
    var data = event && event.data;
    if (!data || typeof data !== 'object') return;
    if (typeof data.__plMute === 'boolean') applyMuted(data.__plMute);
  });

  window.__plSetAudioMuted = function (muted) {
    applyMuted(muted);
    broadcast(MUTED);
  };

  /* 诊断出口：真机上没有远程调试，只能把闸门自己的状态回传给 Dart 侧打日志。 */
  window.__plGateReport = function () {
    var list = document.querySelectorAll('video, audio');
    var mutedCount = 0;
    var playingCount = 0;
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      if (el.muted === true || el.volume === 0) mutedCount += 1;
      if (!el.paused && el.readyState > 2) playingCount += 1;
    }
    return JSON.stringify({
      muted: MUTED,
      elements: list.length,
      mutedElements: mutedCount,
      playingElements: playingCount,
      audioGates: GATES.length,
      frames: window.frames.length
    });
  };

  document.addEventListener('play', enforceElements, true);
  document.addEventListener('volumechange', enforceElements, true);

  /* 页面是 Vue 渲染的，元素与音轨都会晚到：静音期间顺手再压一遍。 */
  enforceElements();
  syncTimer();
})();
''';

/// 注入闸门脚本，并把「注入时该不该静音」一起带进页面。
///
/// 关掉固定静音时闸门仍然装（页面随时可能再建一个 AudioContext），只是增益
/// 为 1，不做任何衰减，所以不需要重新加载页面。
String _audioGateScriptFor(bool muted) =>
    'window.__plAudioMutedInitial = $muted;\n'
    '$_audioGateScript';

/// 供同目录的其他网页播放页（例如小心心 Agora 本地页）复用同一套固定静音闸门。
String audioGateScriptFor(bool muted) => _audioGateScriptFor(muted);

/// 加载前注入的脚本：文档一开始就挂上，页面组件一出现就进房，
/// 不必等 Dart 侧 evaluateJavascript 往返。
///
/// 同时常驻一个很轻的巡检：只关心页面停在封面、真在播放，还是被安全验证挡住，
/// 状态有变化才回调一次 Dart 侧（正常播放时几乎零开销）。
const String _bootstrapScript =
    '$_webPlayFunction'
    '\n'
    '(function () {'
    '  var tries = 0;'
    '  var fastTimer = null;'
    '  var slowTimer = null;'
    '  var reportTimer = null;'
    '  var reportStopped = false;'
    '  function stopAutoplay() {'
    '    if (fastTimer) clearInterval(fastTimer);'
    '    if (slowTimer) clearInterval(slowTimer);'
    '    fastTimer = null;'
    '    slowTimer = null;'
    '  }'
    '  function attempt() {'
    '    tries += 1;'
    '    var result = "";'
    '    try { result = window.__plWebPlay && window.__plWebPlay(); } catch (error) {}'
    '    /* 进房成功、已点掉封面或撞上验证后都不再高频轮询；后两种要用户操作，'
    '       再点只会让页面重复进房。 */'
    '    if (result === "playing" || result === "waiting" || result === "verify") stopAutoplay();'
    '  }'
    '  fastTimer = setInterval(function () {'
    '    attempt();'
    '    if (fastTimer && tries >= 24) {'
    '      clearInterval(fastTimer);'
    '      fastTimer = null;'
    '      slowTimer = setInterval(function () {'
    '        attempt();'
    '        if (slowTimer && tries >= 64) { clearInterval(slowTimer); slowTimer = null; }'
    '      }, 800);'
    '    }'
    '  }, 120);'
    '  function captchaVisible() {'
    '    var layer = document.querySelector("'
    '#tcaptcha_transform_dy, #tcaptcha_iframe_dy, iframe[src*=\\"turing.captcha\\"], .tcaptcha-transform"'
    '    );'
    '    if (!layer) return false;'
    '    try {'
    '      var cs = getComputedStyle(layer);'
    '      /* 页面一进来就会预建这层验证浮层，默认是 opacity:0 + top:-1000000px，'
    '         只看文字会一直误判成「被验证挡住」，必须确认它真的显示在视口里。 */'
    '      if (cs.display === "none" || cs.visibility === "hidden" || parseFloat(cs.opacity) === 0) return false;'
    '      var r = layer.getBoundingClientRect();'
    '      return r.width > 0 && r.height > 0 && r.bottom > 0 && r.top < window.innerHeight;'
    '    } catch (error) {'
    '      return false;'
    '    }'
    '  }'
    '  function playing() {'
    '    /* 只认播放器区域里的 <video>：页面背景层还有一个 #bgVideoId（语音房/背景视频），'
    '       它自己会播放，不能拿来当「直播已经起播」。 */'
    '    var list = document.querySelectorAll(".livebox video");'
    '    for (var i = 0; i < list.length; i++) {'
    '      if (list[i].readyState > 2 && !list[i].paused && list[i].videoWidth > 0) return true;'
    '    }'
    '    return false;'
    '  }'
    '  var reported = "";'
    '  var coverSince = 0;'
    '  function report() {'
    '    if (reportStopped) return;'
    '    if (!window.flutter_inappwebview) {'
    '      reportTimer = setTimeout(report, 1200);'
    '      return;'
    '    }'
    '    var state = "ok";'
    '    if (captchaVisible()) state = "verify";'
    '    else if (playing()) state = "playing";'
    '    else if (document.querySelector(".cover_box, .loading_img")) {'
    '      /* 正常进房时封面不到一秒就会被脚本点掉，停留超过 2.5 秒才算真卡住，'
    '         避免自动起播过程中底部提示条闪一下。 */'
    '      if (!coverSince) coverSince = Date.now();'
    '      state = Date.now() - coverSince > 2500 ? "cover" : "loading";'
    '    } else {'
    '      coverSince = 0;'
    '    }'
    '    if (state !== reported) {'
    '      reported = state;'
    '      try { window.flutter_inappwebview.callHandler("plWebState", state); } catch (error) {}'
    '    }'
    '    /* 稳定播放后把巡检降到 4 秒一次；状态没变时不再频繁查 DOM。 */'
    '    reportTimer = setTimeout(report, state === "playing" ? 4000 : 1200);'
    '  }'
    '  reportTimer = setTimeout(report, 1200);'
    '  /* WebView 销毁前由 Dart 调用，避免页面存活期间留下了两个常驻定时器。 */'
    '  window.__plStop = function () {'
    '    reportStopped = true;'
    '    stopAutoplay();'
    '    if (reportTimer) clearTimeout(reportTimer);'
    '    reportTimer = null;'
    '  };'
    '})();';

/// Dart 侧的兜底调用（网页内轮询已覆盖大部分场景）。
const String _autoplayScript = '$_webPlayFunction\nwindow.__plWebPlay && window.__plWebPlay();';

/// 自动起播脚本，返回值用来判断走到哪一步（诊断用：cover / video / tap / none）。
///
/// 这个网页把「进入房间并起播」绑在自身组件的方法上（`coverEvent()`），
/// 单纯派发点击事件并不可靠：Vue 的绑定、touch 与 click 的差异都会让合成事件
/// 落空。所以优先直接调用页面自己的处理函数，其次才在画面中央补一次点击。
const String _webPlayFunction = r'''
/* 单主播页面沿用「拉满视口 + cover」的铺满策略；PK/连麦分屏（>=2 格）必须保留
   网页自己的比例盒（anchorConnBox2/3/4/4Main/Full），否则左1右N 这类非 4 宫格
   布局会被 cover 裁掉一截、浮层与画面错位。分屏脚本识别到 2 格以上时调用这里切模式。 */
window.__plSplitActive = false;
window.__plSetSplitMode = function (active) {
  var next = active === true;
  if (window.__plSplitActive === next) return;
  window.__plSplitActive = next;
  try {
    document.documentElement.classList.toggle('__pl-split', next);
  } catch (error) {}
  if (typeof window.__plModeHooks === 'function') {
    try { window.__plModeHooks(next); } catch (error) {}
  }
};
window.__plWebPlay = function () {
  // 没有播放器容器时什么都不做：页面此时可能还停在安全验证（滑块拼图）上，
  // 提前注入样式会盖掉验证层，用户只看到一片空白。
  if (!document.querySelector('.livebox, video, canvas')) return 'skeleton';
  applyStyles();
  // 网页底部的「说点什么…」输入框和礼物按钮在纯观看场景里只会挡住画面/误触，
  // 整条 tag_box 一起隐藏（两者是同一个横向条）；say_box_wrap 是浮在画面上的
  // 聊天/送礼弹幕列表；recommend + live_room_wrap 是页面底部的「为您推荐」区块。
  function buildStyleText() {
    var base =
      '.tag_box{display:none!important;}' +
      '.say_box_wrap{display:none!important;}' +
      // 小心心网页内的主播信息和在线人数与应用标题栏重复，隐藏这两块覆盖层。
      '.top_live_info .userAvatarBox,.top_live_info .online_num{display:none!important;}' +
      '.recommend{display:none!important;}' +
      '.live_room_wrap{display:none!important;}' +
      // 隐藏上面这些区块后页面底部会剩一条空白（输入条/推荐列表的占位），
      // 顺手去掉占位并把页面撑满视口。
      '.tag_box_wrap{display:none!important;}' +
      '.last-div{display:none!important;}' +
      'html,body{height:100%!important;background:#000!important;}' +
      // 网页把 .live-wrap 固定成 95vh、.livebox 再按 top:50% + translate(-51%) 居中，
      // 底部会漏出约 25px 的 body 白底。这里把外层拉到整屏并把播放区改成精确居中。
      '.live-wrap{height:100vh!important;min-height:100vh!important;max-height:100vh!important;}' +
      '.livebox{height:100vh!important;min-height:100vh!important;top:50%!important;' +
      'transform:translate(-50%,-50%)!important;}';
    if (window.__plSplitActive) {
      // 分屏态：画面是服务端拼好的整幅混流，播放器盒子由网页自己的
      // anchorConnBox2/3/4/4Main/Full 比例类定位（如 2x2 是 3:4、左1右N 是 1:1、
      // 全屏小窗是 9:16）。绝不能再把 .livebox>div 拉成 100vh 或裁切成 cover，
      // 只保证 video 完整等比显示在比例盒里，浮层才会和画面逐格对齐。
      return base +
        // 只把比例盒**内部**的子层拉满（Agora 包装层要跟盒子一样高，浮层与
        // 画面才能对齐）；比例盒 .player 自己的高度由网页的比例类决定，不能被覆盖。
        '.livebox .player>div{height:100%!important;min-height:100%!important;}' +
        '.livebox video{object-fit:contain!important;width:100%!important;height:100%!important;}';
    }
    // 单人直播：<video> 按原始比例等比放大到刚好铺满容器（cover），不拉伸；
    // canvas 不支持 object-fit，交给下面的 fitMedia() 按画面比例算尺寸。
    return base +
      '.livebox>div{height:100vh!important;min-height:100vh!important;}' +
      '.livebox video{object-fit:cover!important;width:100%!important;height:100%!important;}';
  }
  function applyStyles() {
    var style = document.getElementById('livepool-clean');
    if (!style) {
      style = document.createElement('style');
      style.id = 'livepool-clean';
      (document.head || document.documentElement).appendChild(style);
    }
    var css = buildStyleText();
    if (style.textContent !== css) style.textContent = css;
    if (!window.__plStylesApplied) {
      window.__plStylesApplied = true;
      /* 画布尺寸只随容器/窗口变化，事件驱动比重算每一轮轮询便宜。 */
      window.addEventListener('resize', fitMedia);
      document.addEventListener('loadedmetadata', fitMedia, true);
    }
  }
  function videos() {
    /* 只处理播放器区域内的视频。页面外层还有一个背景视频 #bgVideoId（在 .live-wrap
       里），如果把它的祖先链也设成 height:100%，会把页面固定的 95vh 布局撑坏，
       .livebox 被顶出屏幕上半截，页面只剩一半高度。 */
    return document.querySelectorAll('.livebox video');
  }
  // 按画面原始宽高比等比缩放铺满容器：取「宽比」和「高比」里更大的那个放大系数，
  // 保证不拉伸、不留黑边，超出容器的部分居中裁掉。video 用 object-fit: cover 即可，
  // canvas 没有 object-fit，只能按内部分辨率手动算 CSS 尺寸并居中。
  function fitMedia() {
    var box = document.querySelector('.livebox');
    if (!box) return;
    var list = document.querySelectorAll('.livebox canvas');
    for (var i = 0; i < list.length; i++) {
      var canvas = list[i];
      var w = canvas.width || 0;
      var h = canvas.height || 0;
      if (!w || !h) continue;
      var host = canvas.parentElement || box;
      var bw = host.clientWidth || box.clientWidth || window.innerWidth;
      var bh = host.clientHeight || box.clientHeight || window.innerHeight;
      if (!bw || !bh) continue;
      var scale = Math.max(bw / w, bh / h);
      var signature = w + 'x' + h + '@' + bw + 'x' + bh;
      /* 同一个尺寸不要反复写内联样式：轮询/I/O 事件可能高频触发。 */
      if (canvas.__plFit === signature) continue;
      canvas.__plFit = signature;
      canvas.style.setProperty('width', Math.round(w * scale) + 'px', 'important');
      canvas.style.setProperty('height', Math.round(h * scale) + 'px', 'important');
      canvas.style.setProperty('max-width', 'none', 'important');
      canvas.style.setProperty('max-height', 'none', 'important');
      canvas.style.setProperty('position', 'absolute', 'important');
      canvas.style.setProperty('left', '50%', 'important');
      canvas.style.setProperty('top', '50%', 'important');
      canvas.style.setProperty('transform', 'translate(-50%,-50%)', 'important');
    }
  }
  // 记录我们对 video 祖先链写过的内联样式，切到分屏态时需要原样恢复 ——
  // 否则网页自己的 anchorConnBox* 比例高度会被 100% 盖掉。
  function patchProp(el, prop, value) {
    var patches = window.__plChainPatches || (window.__plChainPatches = []);
    for (var i = 0; i < patches.length; i++) {
      if (patches[i].el === el && patches[i].prop === prop) {
        el.style.setProperty(prop, value, 'important');
        return;
      }
    }
    patches.push({
      el: el,
      prop: prop,
      value: el.style.getPropertyValue(prop),
      priority: el.style.getPropertyPriority(prop)
    });
    el.style.setProperty(prop, value, 'important');
  }
  function restoreVideoChain() {
    var patches = window.__plChainPatches || [];
    for (var i = 0; i < patches.length; i++) {
      var item = patches[i];
      try {
        if (item.value) item.el.style.setProperty(item.prop, item.value, item.priority || '');
        else item.el.style.removeProperty(item.prop);
      } catch (error) {}
    }
    window.__plChainPatches = [];
    window.__plChainDone = false;
  }
  // 网页播放器给 <video> 的父级留了约 36px 的底部空间，画面就短出一截。
  // 把视频及其播放器内部的祖先链一起拉满，画面才能铺到屏幕最底部；
  // 到 .livebox 为止，绝不改 .livebox 及其外层节点。分屏态不参与。
  function fillVideoChain() {
    if (window.__plSplitActive) return;
    /* 祖先链只设置一次：页面结构不随轮询改变，重复写同样样式没有收益。 */
    if (window.__plChainDone) return;
    window.__plChainDone = true;
    var list = videos();
    for (var j = 0; j < list.length; j++) {
      var video = list[j];
      patchProp(video, 'height', '100%');
      patchProp(video, 'width', '100%');
      patchProp(video, 'object-fit', 'cover');
      var node = video.parentElement;
      var guard = 0;
      while (node && node !== document.body && guard < 6) {
        if (node.classList && node.classList.contains('livebox')) break;
        patchProp(node, 'height', '100%');
        patchProp(node, 'min-height', '100%');
        node = node.parentElement;
        guard += 1;
      }
    }
  }
  // 分屏态只把 video 到网页比例盒（.player，带 anchorConnBox* 类的盒子）
  // 之间的 Agora 包装层拉满，绝不碰比例盒本身：盒子的高度由网页按混流比例
  // 决定（3:4 / 1:1 / 9:16），改它就会把整幅拼图裁坏。这样既对齐浮层格子，
  // 又不会让 video 比比例盒短一截。
  function fillStageChain() {
    if (!window.__plSplitActive) return;
    var box = document.querySelector('.anchorConn_line_box');
    var stage = box ? box.parentElement : null;
    var list = videos();
    for (var j = 0; j < list.length; j++) {
      var video = list[j];
      patchProp(video, 'height', '100%');
      patchProp(video, 'width', '100%');
      patchProp(video, 'object-fit', 'contain');
      var node = video.parentElement;
      var guard = 0;
      while (node && node !== document.body && node !== stage && guard < 6) {
        if (node.classList && node.classList.contains('livebox')) break;
        patchProp(node, 'height', '100%');
        patchProp(node, 'min-height', '100%');
        node = node.parentElement;
        guard += 1;
      }
    }
  }
  /* 分屏脚本切模式时立即生效：进分屏恢复网页比例盒，退回单主播重新铺满。 */
  window.__plModeHooks = function (split) {
    applyStyles();
    if (split) {
      restoreVideoChain();
      fillStageChain();
    } else {
      restoreVideoChain();
      window.__plChainDone = false;
      fillVideoChain();
      fitMedia();
    }
  };
  if (window.__plSplitActive) document.documentElement.classList.add('__pl-split');
  function anyPlaying() {
    var list = videos();
    for (var i = 0; i < list.length; i++) {
      if (!list[i].paused && list[i].readyState > 2) return true;
    }
    return false;
  }
  function resume() {
    var list = videos();
    for (var i = 0; i < list.length; i++) {
      if (!list[i].paused) continue;
      try {
        var result = list[i].play();
        if (result && result.catch) result.catch(function () {});
      } catch (error) {}
    }
  }
  function findPageHandler() {
    var nodes = [document.querySelector('.livebox'), document.querySelector('#app'), document.body];
    for (var i = 0; i < nodes.length; i++) {
      var instance = nodes[i] && nodes[i].__vueParentComponent;
      var depth = 0;
      while (instance && depth < 12) {
        var proxy = instance.proxy;
        if (proxy && typeof proxy.coverEvent === 'function') return proxy;
        instance = instance.parent;
        depth += 1;
      }
    }
    return null;
  }
  function tapAt(x, y) {
    var node = document.elementFromPoint(x, y);
    if (!node) return;
    var base = {
      bubbles: true,
      cancelable: true,
      view: window,
      clientX: x,
      clientY: y,
      screenX: x,
      screenY: y
    };
    try {
      var touch = new Touch({ identifier: 1, target: node, clientX: x, clientY: y, screenX: x, screenY: y });
      var touchBase = { bubbles: true, cancelable: true, targetTouches: [touch], changedTouches: [touch] };
      node.dispatchEvent(new TouchEvent('touchstart', Object.assign({ touches: [touch] }, touchBase)));
      node.dispatchEvent(new TouchEvent('touchend', Object.assign({ touches: [] }, touchBase)));
    } catch (error) {}
    try {
      node.dispatchEvent(new PointerEvent('pointerdown', base));
      node.dispatchEvent(new PointerEvent('pointerup', base));
      node.dispatchEvent(new MouseEvent('mousedown', base));
      node.dispatchEvent(new MouseEvent('mouseup', base));
      node.dispatchEvent(new MouseEvent('click', base));
    } catch (error) {}
  }
  if (anyPlaying()) {
    fitMedia();
    return 'playing';
  }
  resume();
  fillVideoChain();
  fitMedia();
  var handler = findPageHandler();
  if (!handler) {
    if (!window.innerWidth) return 'none';
    // 生产构建的页面拿不到 Vue 组件实例，只能走合成点击。封面已经消失说明
    // 进房了，别再反复点画面中间，免得误触页面控件。
    if (!document.querySelector('.cover_box, .loading_img')) return 'waiting';
    tapAt(window.innerWidth / 2, window.innerHeight * 0.5);
    return 'tap';
  }
  // 已经点过了：语音房没有 <video>，不能靠 anyPlaying 判断成功，
  // 更不能反复触发（重复进房会让页面自己断线并跳回首页）。
  if (handler.isCover === false) return 'waiting';
  // 房间数据没回来之前不能点：页面此时还没建好播放器，coverEvent 进去也起不了播，
  // 反复调用还会让页面自己断线跳回首页（表现为一片空白）。
  if (!handler.liveInfo || !handler.liveInfo.status) return 'not-ready';
  try {
    handler.coverEvent();
    return 'cover';
  } catch (error) {
    return 'cover-err';
  }
};
''';

/// 把「切到某一格 / 退出单人视角」翻译成页面脚本调用。
///
/// 分屏入口已经挪到播放器控制条上，本视图不再自己画按钮，只作为执行出口：
/// 控制条拿到共享状态后点哪一格，最终都由这里下发。
class _SplitFocusDelegateImpl implements SplitFocusDelegate {
  _SplitFocusDelegateImpl(this._view);

  final _WebPlaybackViewState _view;

  @override
  void toggleSplitFocus(int index) {
    final InAppWebViewController? controller = _view._webView;
    if (controller == null) return;
    // 点同一格退出全屏，点另一格直接换人。当前选中态从共享源读，不从控件
    // 自己的局部变量读 —— 页面随时可能推来新的人数与索引。
    final bool exit = _view._split?.focused == index;
    unawaited(
      controller.evaluateJavascript(
        source: exit
            ? 'window.__plSplit && window.__plSplit.unfocus();'
            : 'window.__plSplit && window.__plSplit.focus($index);',
      ),
    );
  }
}
