
import common from '@ohos.app.ability.common';
import { FlutterPage } from '@ohos/flutter_ohos'
import { GlassNavBar } from '../components/GlassNavBar';
import { LaunchOverlay } from '../components/LaunchOverlay';
import { GlassNavBridge, GlassNavItem } from '../common/GlassNavBridge';
import { LaunchOverlayBridge } from '../common/LaunchOverlayBridge';
import { BrandingBridge } from '../common/BrandingBridge';
import { SystemBackBridge } from '../common/SystemBackBridge';

let storage = LocalStorage.getShared()
/** 兜底：Flutter 引擎异常时不要把界面永久盖住。 */
const LAUNCH_TIMEOUT_MS: number = 8000
/** 淡出时长，与 `animateTo` 里的数字必须一致，卸载要等它播完。 */
const LAUNCH_FADE_MS: number = 260

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";
  /** 栏目清单 / 选中项 / 显隐，全部由 Flutter 通过 MethodChannel 下推。 */
  @StorageLink('glassNavItems') navItems: GlassNavItem[] = [];
  @StorageLink('glassNavSelected') navSelected: number = 0;
  @StorageLink('glassNavVisible') navVisible: boolean = false;
  @StorageLink('glassNavDark') navDark: boolean = false;
  @StorageLink('glassNavPrimaryColor') navPrimaryColor: string = '#FF3478A8';
  @StorageLink('glassNavBarSurface') navBarSurface: string = '#EB1B222A';
  @StorageLink('glassNavBarIdle') navBarIdle: string = '#D1B7C1CC';
  @StorageLink('glassNavBarOutline') navBarOutline: string = '#38303943';
  /** Flutter 上报的逻辑窗口宽度（vp），用于在宽屏上放大底栏。 */
  @StorageLink('glassNavViewportWidth') navViewportWidth: number = 360;

  /** 启动覆盖层：是否挂载 / 淡出透明度。 */
  @State launchMounted: boolean = true;
  @State launchOpacity: number = 1;
  private launchTimerId: number = -1;

  aboutToAppear(): void {
    console.info('[LivePoolIndex] aboutToAppear')
    LaunchOverlayBridge.getInstance().onDismiss = (): void => {
      this.hideLaunch();
    };
    this.launchTimerId = setTimeout((): void => {
      this.hideLaunch();
    }, LAUNCH_TIMEOUT_MS);
  }

  aboutToDisappear(): void {
    console.info('[LivePoolIndex] aboutToDisappear')
    LaunchOverlayBridge.getInstance().onDismiss = null;
    if (this.launchTimerId >= 0) {
      clearTimeout(this.launchTimerId);
      this.launchTimerId = -1;
    }
  }

  /**
   * 撤掉启动层。先播淡出再卸载：直接置 false 会硬切一帧，
   * 覆盖层和 Flutter 首帧画面会同时露出来。
   */
  private hideLaunch(): void {
    if (!this.launchMounted || this.launchOpacity < 1) {
      return;
    }
    if (this.launchTimerId >= 0) {
      clearTimeout(this.launchTimerId);
      this.launchTimerId = -1;
    }
    animateTo({
      duration: LAUNCH_FADE_MS,
      curve: Curve.EaseOut,
      onFinish: (): void => {
        this.launchMounted = false;
      }
    }, (): void => {
      this.launchOpacity = 0;
    });
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        // 必须用 TEXTURE 合成：SURFACE 型 XComponent 是独立原生图层，
        // 一旦 Flutter 侧发生重新布局（例如切页签）就会盖到 ArkUI 之上，
        // 悬浮底栏被吃掉。TEXTURE 走 ArkUI 的渲染树，层序稳定。
        FlutterPage({ viewId: this.viewId, xComponentType: XComponentType.TEXTURE })
      }
      .width('100%')
      .height('100%')

      // 原生沉浸光感底栏浮在 Flutter 画面之上；少于两个栏目时（例如用户只留一项）
      // 保持原有全屏观感，不显示底栏。
      if (this.navVisible && this.navItems.length > 1) {
        GlassNavBar({
          items: this.navItems,
          selectedIndex: this.navSelected,
          isDarkTheme: this.navDark,
          primaryColor: this.navPrimaryColor,
          barSurfaceColor: this.navBarSurface,
          barIdleColor: this.navBarIdle,
          barOutlineColor: this.navBarOutline,
          viewportWidth: this.navViewportWidth,
          onSelect: (index: number): void => {
            GlassNavBridge.getInstance().select(index);
          }
        })
      }

      // 启动层压在最上面：白底是 Flutter 画的，必须连底栏一起盖住。
      if (this.launchMounted) {
        LaunchOverlay({ layerOpacity: this.launchOpacity, nightHall: BrandingBridge.isNightHall(this.context) })
      }
    }
    .width('100%')
    .height('100%')
  }

  /**®
   * 返回键交给 Flutter 决定（先退全屏/小窗 → 再退弹窗 → 最后 pop 或退出应用）。
   * 返回 true 表示事件已被消费，系统不要再自己弹页面。
   */
  onBackPress(): boolean {
    console.info('[LivePoolIndex] onBackPress')
    return SystemBackBridge.getInstance().emit()
  }
}
