/**
 * 启动覆盖层：接住系统启动窗口收起后、Flutter 首帧之前的空白，
 * 并显示统一的深炭底 + 居中透明水滴标启动画面。
 *
 * 系统启动窗口的图标是静态资源，这里把系统 startWindowIcon 配成透明占位，
 * 由本层负责真正的启动图，并让图标尺寸与系统启动窗口保持一致，避免跳变。
 */

/** 兜底底色，与系统启动窗口 start_window_background 一致。 */
const NIGHT_BACKGROUND: string = '#0B0F14';

@Component
export struct LaunchOverlay {
  /**
   * 由 Index 页在淡出时驱动，0 表示完全透明。
   *
   * 不能叫 `opacity`：ArkUI 的 CustomComponent 基类已经占用了这个通用属性名，
   * 用同名 @Prop 会直接报 10505001「不可赋值给基类同名属性」。
   */
  @Prop layerOpacity: number = 1;

  @Builder
  LaunchMark() {
    Stack() {
      // 与系统启动窗口同尺寸的透明水滴标：系统 startWindowIcon 渲染画布实测约
      // 147vp（start_icon 标记高约占画布 72%，可见高度约 106vp、占屏宽 0.24）。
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
    .backgroundColor(NIGHT_BACKGROUND)
  }

  build() {
    Stack() {
      this.LaunchMark()
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .opacity(this.layerOpacity)
    // 启动期间吃掉所有触摸，避免点到底下还没出首帧的 Flutter 画面。
    .hitTestBehavior(HitTestMode.Block)
  }
}