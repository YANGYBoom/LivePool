/**
 * 启动覆盖层：接住系统启动窗口收起后、Flutter 首帧之前的空白，
 * 并按当前页面设计显示对应启动画面：
 * - 夜场放映厅：深炭底 #0B0F14 + 居中透明水滴标（与系统启动窗口同尺寸，无跳变）；
 * - 经典设计：星系背景 + 旧版星系图标 + LivePool 字标 + Slogan 入场动画。
 *
 * 系统启动窗口的图标是静态资源，无法随页面设计切换；这里把系统
 * startWindowIcon 配成透明占位，由本层负责真正的模式化启动图，避免
 * 经典模式先闪一眼夜场水滴标再切到旧启动图。
 */

/** 夜场兜底底色，与夜场系统启动窗口 start_window_background 一致。 */
const NIGHT_BACKGROUND: string = '#0B0F14';
/** 经典兜底底色，与旧版星系启动图边缘一致。 */
const CLASSIC_BACKGROUND: string = '#060B1A';
const WORDMARK_COLOR: string = '#FFFFFF';
const WORDMARK_SUB_COLOR: string = '#C7D8FF';
const SLOGAN_COLOR: string = '#F4F8FF';
const SLOGAN_SUB_COLOR: string = '#9FD8FF';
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
  /** 是否夜场放映厅设计；经典模式走旧版星系启动图。 */
  @Prop nightHall: boolean = false;

  @State private logoScale: number = 0.86;
  @State private logoOpacity: number = 0;
  @State private wordOffset: number = 16;
  @State private wordOpacity: number = 0;
  @State private sloganOffset: number = 20;
  @State private sloganOpacity: number = 0;

  aboutToAppear(): void {
    if (this.nightHall) {
      return;
    }
    // 经典启动图入场：图标先到位，字标随后上浮，Slogan 最后收尾，节奏 160ms 一档。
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

  @Builder
  NightLaunch() {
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

  @Builder
  ClassicLaunch() {
    Stack() {
      Image($r('app.media.launch_bg_classic'))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .draggable(false)
        .interpolation(ImageInterpolation.High)

      Column() {
        Image($r('app.media.icon_classic'))
          .width(100)
          .height(100)
          .borderRadius(LOGO_RADIUS)
          .draggable(false)
          .interpolation(ImageInterpolation.High)
          .scale({ x: this.logoScale, y: this.logoScale })
          .opacity(this.logoOpacity)
          .shadow({ radius: 40, color: 0x704C6FFF, offsetY: 10 })

        Column() {
          Text('LivePool')
            .fontSize(32)
            .fontWeight(FontWeight.Bold)
            .fontColor(WORDMARK_COLOR)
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
    .backgroundColor(CLASSIC_BACKGROUND)
  }

  build() {
    Stack() {
      if (this.nightHall) {
        this.NightLaunch()
      } else {
        this.ClassicLaunch()
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .opacity(this.layerOpacity)
    // 启动期间吃掉所有触摸，避免点到底下还没出首帧的 Flutter 画面。
    .hitTestBehavior(HitTestMode.Block)
  }
}
