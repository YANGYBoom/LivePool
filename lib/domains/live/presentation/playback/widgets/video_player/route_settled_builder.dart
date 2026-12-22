import 'package:flutter/widgets.dart';

/// 当前路由是否已经走完入场转场（且不在 Hero 测量的首帧 offstage 上）。
bool _routeTransitionDone(BuildContext context) {
  final ModalRoute<dynamic>? route = ModalRoute.of(context);
  final Animation<double>? animation = route?.animation;
  // 路由入场第一帧会被 HeroController 临时置为 offstage，此时
  // `ModalRoute.animation` 挂在恒为 1.0 的 kAlwaysCompleteAnimation 上，
  // 单看 status 会把「还没开始」误判成「已结束」；零时长转场又可能直接
  // 从 completed 开始，状态监听不一定触发。所以统一按 offstage + status 判断。
  return route == null || animation == null || (!route.offstage && animation.status == AnimationStatus.completed);
}

/// 等当前路由的入场转场结束后再构建 [builder]。
///
/// 网页播放（小心心这类只有自建 RTC 播放器的平台）要在视频区挂一个原生
/// WebView。鸿蒙的 ArkWeb 平台视图是在 UI 线程同步创建的，如果在播放页推入
/// 转场还在跑的时候建，整段转场会冻住——用户看到的就是「点一下，卡一下，
/// 然后页面才进来」。这里先让转场把页面画完，等路由动画走到 completed
/// 之后再在下一帧挂平台视图；转场期间和普通 loading 一样只显示 [placeholder]。
///
/// 没有转场（首屏、测试里直接当 home 用、转场已结束）时仍然至少等一帧：
/// 页面骨架先上屏，平台视图的创建开销不落在首帧上。
class RouteSettledBuilder extends StatefulWidget {
  const RouteSettledBuilder({super.key, required this.builder, this.placeholder = const SizedBox.shrink()});

  final WidgetBuilder builder;
  final Widget placeholder;

  @override
  State<RouteSettledBuilder> createState() => _RouteSettledBuilderState();
}

class _RouteSettledBuilderState extends State<RouteSettledBuilder> {
  bool _settled = false;
  bool _checking = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_settled) return;
    _scheduleCheck();
  }

  /// 逐帧检查，等待窗口最多就是一次转场动画（约 300ms），开销可以忽略。
  void _scheduleCheck() {
    if (_settled || _checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted || _settled) return;
      if (!_routeTransitionDone(context)) {
        _scheduleCheck();
        return;
      }
      setState(() => _settled = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_settled) return widget.builder(context);
    return widget.placeholder;
  }
}

/// 当前路由入场转场结束后回调一次 [onSettled]，不改动 [child] 的渲染。
///
/// 播放页的房间初始化（插件取流、状态写入、布局切换）如果和推入转场抢同一段
/// UI 时间，页面切进来的动画会掉帧、发涩。把初始化推迟到转场结束再启动，
/// 转场期间只渲染静态骨架，动画就能完整跑完。
class RouteSettledCallback extends StatefulWidget {
  const RouteSettledCallback({super.key, required this.onSettled, required this.child});

  final VoidCallback onSettled;
  final Widget child;

  @override
  State<RouteSettledCallback> createState() => _RouteSettledCallbackState();
}

class _RouteSettledCallbackState extends State<RouteSettledCallback> {
  bool _fired = false;
  bool _checking = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_fired) return;
    _scheduleCheck();
  }

  void _scheduleCheck() {
    if (_fired || _checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted || _fired) return;
      if (!_routeTransitionDone(context)) {
        _scheduleCheck();
        return;
      }
      _fired = true;
      widget.onSettled();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
