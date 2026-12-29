/**
 * 启动覆盖层：LivePool「夜场放映厅」品牌启动图 + 图标 + 字标 + Slogan。
 *
 * 背景图 `launch_bg` 是烘好池青光晕与中心压暗的 1080x2400 竖图（深炭底
 * #0B0F14），图标与文字用原生组件叠在上面，保证不同分辨率下字迹清晰。
 *
 * 职责有两个，缺一不可：
 * 1. 盖住 Flutter 引擎出首帧之前的白底。系统启动窗口收起后、Flutter 首帧
 *    之前会闪白，这一层接住这段时间；
 * 2. 承担启动动画本身：入场依次是「图标缩放淡入 → 字标上浮淡入 → Slogan
 *    上浮淡入」，之后保持静止，等 Dart 侧首帧回调发 dismiss 再整层淡出。
 *
 * 背景图顶部和底部已渐变到 #0B0F14，与 start_window_background 及
 * FALLBACK_BACKGROUND 同色，因此启动窗口切到这一层时不会跳色。
 */

/** 兜底底色，与系统启动窗口 start_window_background 保持一致。 */
const FALLBACK_BACKGROUND: string = '#0B0F14';
/** 主字标前半段颜色。 */
const WORDMARK_COLOR: string = '#FFFFFF';
/** 主字标后半段（Pool）颜色：夜场设计池青强调色。 */
const WORDMARK_ACCENT: string = '#2EE6C5';
/** 中文副标颜色，取图标虹彩里的浅冰蓝。 */
const WORDMARK_SUB_COLOR: string = '#8FD9CD';
/** 中文 Slogan 颜色。 */
const SLOGAN_COLOR: string = '#E8F2F0';
/** 英文 Slogan 颜色。 */
const SLOGAN_SUB_COLOR: string = '#5FD8C8';
/** 图标圆角，和系统图标的观感对齐。 */
const LOGO_RADIUS: number = 24;

@Component
export struct LaunchOverlay {
  /**
   * 由 Index 页在淡出时驱动，0 表示完全透明。
   *
   * 不能叫 `opacity`：ArkUI 的 CustomComponent 基类已经占用了这个通用属性名，
   * 用同名 @Prop 会直接报 10505001「不可赋值给基类同名属性」。
   */
  @Prop layerOpacity: number = 1;

  @State private logoScale: number = 0.86;
  @State private logoOpacity: number = 0;
  @State private wordOffset: number = 16;
  @State private wordOpacity: number = 0;
  @State private sloganOffset: number = 20;
  @State private sloganOpacity: number = 0;

  aboutToAppear(): void {
    // 入场：图标先到位，字标随后上浮，Slogan 最后收尾，节奏 160ms 一档。
    animateTo({ duration: 560, curve: Curve.FastOutSlowIn }, (): void => {
      this.logoScale = 1;
      this.logoOpacity = 1;
    });
    animateTo({ duration: 480, delay: 160, curve: Curve.FastOutSlowIn }, (): void => {
      this.wordOffset = 0;
      this.wordOpacity = 1;
    });
    animateTo({ duration: 480, delay: 320, curve: Curve.FastOutSlowIn }, (): void => {
      this.sloganOffset = 0;
      this.sloganOpacity = 1;
    });
  }

  build() {
    Stack() {
      // 背景：夜场放映厅的池青光晕暗场，边缘与中心压暗已在图中处理过。
      Image($r('app.media.launch_bg'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .draggable(false)
        .interpolation(ImageInterpolation.High)

      // 内容：新品牌图标叠在背景中心，字标与 Slogan 落在下方压暗区。
      Column() {
        Image($r('app.media.icon'))
          .width(100)
          .height(100)
          .borderRadius(LOGO_RADIUS)
          .draggable(false)
          .interpolation(ImageInterpolation.High)
          .scale({ x: this.logoScale, y: this.logoScale })
          .opacity(this.logoOpacity)
          .shadow({ radius: 40, color: 0x702EE6C5, offsetY: 10 })

        Column() {
          Text() {
            Span('Live')
              .fontColor(WORDMARK_COLOR)
            Span('Pool')
              .fontColor(WORDMARK_ACCENT)
          }
          .fontSize(32)
          .fontWeight(FontWeight.Bold)
          .letterSpacing(1.5)

          Text('直播聚合播放器')
            .fontSize(13)
            .fontWeight(FontWeight.Normal)
            .fontColor(WORDMARK_SUB_COLOR)
            .letterSpacing(4)
            .margin({ top: 4 })
        }
        .margin({ top: 22 })
        .translate({ y: this.wordOffset })
        .opacity(this.wordOpacity)

        Column() {
          Text('万流汇池，一屏看遍。')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(SLOGAN_COLOR)
            .letterSpacing(2)

          Text('Every stream. One pool.')
            .fontSize(11)
            .fontWeight(FontWeight.Normal)
            .fontColor(SLOGAN_SUB_COLOR)
            .letterSpacing(2)
            .margin({ top: 6 })
        }
        .margin({ top: 24 })
        .translate({ y: this.sloganOffset })
        .opacity(this.sloganOpacity)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .padding({ bottom: 18 })
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .backgroundColor(FALLBACK_BACKGROUND)
    .opacity(this.layerOpacity)
    // 启动期间吃掉所有触摸，避免点到底下还没出首帧的 Flutter 画面。
    .hitTestBehavior(HitTestMode.Block)
  }
}