/**
 * 启动覆盖层：只负责接住系统启动窗口收起后、Flutter 首帧之前的空白，
 * 视觉与系统启动窗口完全一致（#0B0F14 底色 + 居中透明水滴标），
 * 不再叠背景图/字标，避免冷启动看起来像「两个启动图」。
 *
 * 时序：系统启动窗口（startWindowBackground + startWindowIcon）→ 本层
 * （同底色同图标，肉眼无跳变）→ Dart 侧首帧回调发 dismiss → 整层淡出。
 */

/** 兜底底色，与系统启动窗口 start_window_background 保持一致。 */
const FALLBACK_BACKGROUND: string = '#0B0F14';

@Component
export struct LaunchOverlay {
  /**
   * 由 Index 页在淡出时驱动，0 表示完全透明。
   *
   * 不能叫 `opacity`：ArkUI 的 CustomComponent 基类已经占用了这个通用属性名，
   * 用同名 @Prop 会直接报 10505001「不可赋值给基类同名属性」。
   */
  @Prop layerOpacity: number = 1;

  build() {
    Stack() {
      // 与系统启动窗口同尺寸的透明水滴标：系统 startWindowIcon 渲染画布实测约
      // 147vp（start_icon 标记高约占画布 72%，可见高度约 106vp、占屏宽 0.24）。
      // 这里取同一画布尺寸和居中位置，系统窗口切到覆盖层图标不缩放，避免「二次启动」。
      Image($r('app.media.start_icon'))
        .width(147)
        .height(147)
        .draggable(false)
        .interpolation(ImageInterpolation.High)
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
    .clip(true)
    .backgroundColor(FALLBACK_BACKGROUND)
    .opacity(this.layerOpacity)
    // 启动期间吃掉所有触摸，避免点到底下还没出首帧的 Flutter 画面。
    .hitTestBehavior(HitTestMode.Block)
  }
}
