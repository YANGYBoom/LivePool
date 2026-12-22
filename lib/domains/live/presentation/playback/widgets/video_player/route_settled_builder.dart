import 'package:flutter/widgets.dart';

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

  /// 逐帧检查而不是只监听状态：
  /// - 路由入场第一帧会被 HeroController 临时置为 offstage，此时
  ///   `ModalRoute.animation` 挂在恒为 1.0 的 kAlwaysCompleteAnimation 上，
  ///   单看 status 会把「还没开始」误判成「已结束」；
  /// - 零时长转场可能直接从 completed 开始，状态监听不一定触发。
  /// 等待窗口最多就是一次转场动画（约 300ms），逐帧检查开销可以忽略。
  void _scheduleCheck() {
    if (_settled || _checking) return;
    _checking = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checking = false;
      if (!mounted || _settled) return;
      final ModalRoute<dynamic>? route = ModalRoute.of(context);
      final Animation<double>? animation = route?.animation;
      final bool transitionDone =
          route == null || animation == null || (!route.offstage && animation.status == AnimationStatus.completed);
      if (!transitionDone) {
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
