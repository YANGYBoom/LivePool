import { SymbolGlyphModifier } from '@kit.ArkUI';
import {
  hdsMaterial,
  HdsTabs,
  HdsTabsBackgroundStyle,
  HdsTabsController,
  HdsTabsFloatingStyle
} from '@kit.UIDesignKit';
import { GlassNavItem } from '../common/GlassNavBridge';

/**
 * 原生悬浮底栏：浅色模式使用 HDS 沉浸材质，深色模式使用 ArkUI 自绘深色胶囊。
 *
 * HDS 沉浸材质会根据系统外观绘制背景，无法可靠跟随 Flutter 内部切换的 App 主题；
 * 深色分支因此完全绕过 HDS 材质层，确保胶囊背景始终使用应用的深色表面。
 * 浅色模式按官方要求探测材质能力，不支持 IMMERSIVE 时降级到 SMOOTH。
 *
 * 两种样式共用栏目、图标、主题主色和底栏尺寸。
 */

/** 悬浮页签栏高度（官方默认，设置悬浮样式时为 56vp）。 */
const BAR_HEIGHT: number = 56;
/** 页签栏与屏幕左右边缘的距离（官方宽 <600vp 档的默认值）。 */
const BAR_SIDE_MARGIN: number = 16;
/** 页签栏与屏幕底边的距离。 */
const BAR_BOTTOM_MARGIN: number = 16;

/** Material highlight tint follows the app theme. */

/** Compact width for short labels; long labels get extra room below. */
const BAR_WIDTH: number = 288;
const BAR_WIDTH_WITH_LONG_LABELS: number = 320;

@Component
export struct GlassNavBar {
  @Prop items: GlassNavItem[] = [];
  @Prop selectedIndex: number = 0;
  @Prop isDarkTheme: boolean = false;
  @Prop primaryColor: string = '#FF159B65';
  /** Flutter 上报的逻辑窗口宽度（vp）。宽屏（Pura X 内屏 / 折叠屏展开）按档放大底栏。 */
  @Prop viewportWidth: number = 360;
  onSelect: (index: number) => void = (index: number): void => {
  };

  private controller: HdsTabsController = new HdsTabsController();
  /** 默认最高档：沉浸风格 + 最强强度。 */
  @State materialLevel: hdsMaterial.MaterialLevel = hdsMaterial.MaterialLevel.EXQUISITE;

  aboutToAppear(): void {
    // 官方明文要求：先查设备支持的材质类型再选档位，不支持 IMMERSIVE 必须降级。
    const types: Array<hdsMaterial.MaterialType> = hdsMaterial.getSystemMaterialTypes();
    if (types.indexOf(hdsMaterial.MaterialType.IMMERSIVE) < 0) {
      this.materialLevel = hdsMaterial.MaterialLevel.SMOOTH;
    }
  }

  /** $r 是编译期资源，只能写字面量分支，不能拼变量。 */
  private symbolFor(key: string, selected: boolean): Resource {
    if (key === 'popular') {
      return selected ? $r('sys.symbol.house_fill') : $r('sys.symbol.house');
    }
    if (key === 'areas') {
      return selected ? $r('sys.symbol.square_fill_grid_2x2') : $r('sys.symbol.square_grid_2x2');
    }
    if (key === 'favorites') {
      return selected ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart');
    }
    if (key === 'record') {
      return selected ? $r('sys.symbol.download_fill') : $r('sys.symbol.download');
    }
    if (key === 'settings') {
      return selected ? $r('sys.symbol.person_fill') : $r('sys.symbol.person');
    }
    // Keep the browser on a known system symbol until a dedicated browser
    // symbol is available in every supported system resource bundle.
    if (key === 'browser') {
      return $r('sys.symbol.website');
    }
    return $r('sys.symbol.dot_grid_2x2');
  }

  /**
   * 底栏尺寸档位。
   *
   * 手机上固定 56vp 是对的；Pura X 内屏、折叠屏展开这类 600vp 以上的宽度里，
   * 同一套尺寸只占屏幕一小块，看起来又小又空。这里按视口宽度放大胶囊高度、
   * 图标与文字，并让宽度随视口一起增长，保持「悬浮胶囊」的比例。
   */
  private sizeScale(): number {
    if (this.viewportWidth >= 840) {
      return 1.3;
    }
    if (this.viewportWidth >= 600) {
      return 1.18;
    }
    return 1;
  }

  private barHeight(): number {
    return Math.round(BAR_HEIGHT * this.sizeScale());
  }

  private iconSize(): number {
    return Math.round(22 * this.sizeScale());
  }

  private labelSize(): number {
    return Math.round(12 * this.sizeScale());
  }

  /** Keeps the compact capsule for short Chinese labels without clipping longer labels. */
  private barWidth(): number {
    const width: number = this.viewportWidth > 0 ? this.viewportWidth : 360;
    const base: number = this.items.length >= 5
      ? 300
      : (this.items.some((item: GlassNavItem) => item.label.length > 2) ? BAR_WIDTH_WITH_LONG_LABELS : BAR_WIDTH);
    // 手机（≈360–430vp）保持原来的 300vp 胶囊；更宽的视口按 72% 铺开，避免
    // 在 Pura X / 折叠屏展开态里只占屏幕中间一小块。
    const preferred: number = Math.min(Math.max(base, width * 0.72), 520);
    return Math.min(width - BAR_SIDE_MARGIN * 2, preferred);
  }

  /** 主题主色统一驱动图标、文字与沉浸材质高光。 */
  private activeColor(): string {
    return this.primaryColor;
  }

  private inactiveColor(): string {
    return this.isDarkTheme ? '#FFB7C1CC' : '#FF536273';
  }

  private glowColor(): string {
    if (this.primaryColor.length === 9 && this.primaryColor.startsWith('#')) {
      return '#33' + this.primaryColor.substring(3);
    }
    return this.isDarkTheme ? '#336FAEFF' : '#334A90E2';
  }

  private tabStyle(item: GlassNavItem): BottomTabBarStyle {
    const symbol: TabBarSymbol = {
      normal: new SymbolGlyphModifier(this.symbolFor(item.key, false))
        .fontColor([this.inactiveColor()])
        .fontSize(22),
      selected: new SymbolGlyphModifier(this.symbolFor(item.key, true))
        .fontColor([this.activeColor()])
        .fontSize(22)
    };
    const style: BottomTabBarStyle = new BottomTabBarStyle(symbol, item.label);
    const label: LabelStyle = {
      selectedColor: this.activeColor(),
      unselectedColor: this.inactiveColor()
    };
    style.labelStyle(label);
    return style;
  }

  /** 蒙层结构保留但置透明：内容要能干净地穿过胶囊。 */
  private maskStyle(): HdsTabsBackgroundStyle {
    return { maskColor: '#00000000' };
  }

  /** 深色主题使用显式深色底，避免系统外观覆盖 App 自己的主题。 */
  private floatingStyle(): HdsTabsFloatingStyle {
    const style: HdsTabsFloatingStyle = {
      barSideMargin: BAR_SIDE_MARGIN,
      barBottomMargin: BAR_BOTTOM_MARGIN,
      adaptToHandedness: true,
      gradientMask: {
        maskColor: this.isDarkTheme ? '#99000000' : '#CCF1F3F5',
        maskHeight: 92,
      },
      lightColor: this.glowColor(),
    };
    if (!this.isDarkTheme) {
      style.systemMaterialEffect = {
        materialType: hdsMaterial.MaterialType.IMMERSIVE,
        materialLevel: this.materialLevel
      };
    }
    return style;
  }

  @Builder
  private compactBar() {
    Row() {
      ForEach(this.items, (item: GlassNavItem, index: number) => {
        Column({ space: Math.round(this.sizeScale()) }) {
          SymbolGlyph(this.symbolFor(item.key, index === this.selectedIndex))
            .fontColor([index === this.selectedIndex ? this.activeColor() : this.inactiveColor()])
            .fontSize(this.iconSize())
          Text(item.label)
            .fontColor(index === this.selectedIndex ? this.activeColor() : this.inactiveColor())
            .fontSize(this.labelSize())
        }
        .layoutWeight(1)
        .height(this.barHeight())
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .onClick((): void => {
          this.onSelect(index);
        })
      }, (item: GlassNavItem) => item.key)
    }
    .width(this.barWidth())
    .height(this.barHeight())
    .padding({ left: Math.round(8 * this.sizeScale()), right: Math.round(8 * this.sizeScale()) })
    .backgroundColor(this.isDarkTheme ? '#FF1B222A' : '#E6F8FAFC')
    .borderRadius(this.barHeight() / 2)
    .border({ width: 1, color: this.isDarkTheme ? '#FF303943' : '#80FFFFFF' })
    // The system blur material follows the *system* appearance. When the app
    // is dark while the system stays light it painted a light frosted capsule
    // over the dark page (and ignored the dark background colour). Keep the
    // material only for the light branch and use the explicit dark surface.
    .backgroundBlurStyle(this.isDarkTheme ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
    .margin({ bottom: BAR_BOTTOM_MARGIN })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.compactBar()
    }
    .width('100%')
    .height(this.barHeight() + BAR_BOTTOM_MARGIN + 4)
  }
}
