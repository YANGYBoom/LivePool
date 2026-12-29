import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { bundleManager, common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';

/**
 * 页面设计 ↔ 系统品牌资源的桥。
 *
 * 夜场放映厅使用新版水滴图标与极简启动层；经典设计沿用旧版星系图标与
 * 星系启动图。鸿蒙的启动窗口图标/桌面图标由系统静态配置，不能在进程内
 * 直接替换资源，但 API 26 起支持 `app.json5` 的 alternateIcons +
 * `bundleManager.setAlternateIcon`：默认图标是新版（夜场），经典设计
 * 切到备用图标 `classic`，夜场则清空备用图标回到默认。
 *
 * Dart 侧切换页面设计时会调用 `setPageDesign` 并把模式存到原生
 * Preferences；冷启动时 LaunchOverlay 与 EntryAbility 同步读取它，
 * 决定启动图样式与桌面图标，避免出现「界面已经切回经典、图标/启动图
 * 还是夜场」的错位。低版本系统没有动态图标 API，只跳过桌面图标切换，
 * 启动层仍然按模式显示。
 */

const DOMAIN: number = 0x5003;
const TAG: string = 'LivePoolBranding';
const CHANNEL_NAME: string = 'livepool/branding';
const PREF_NAME: string = 'livepool_brand';
const KEY_PAGE_DESIGN: string = 'pageDesign';
const DESIGN_CLASSIC: string = 'classic';
const DESIGN_NIGHT: string = 'nightHall';
const ALT_ICON_CLASSIC: string = 'classic';
const MIN_ALT_ICON_API: number = 26;

export class BrandingBridge {
  private static instance: BrandingBridge | null = null;
  private context: common.UIAbilityContext | null = null;
  private channel: MethodChannel | null = null;
  private prefs: preferences.Preferences | null = null;
  private applying: boolean = false;

  static getInstance(): BrandingBridge {
    if (BrandingBridge.instance === null) {
      BrandingBridge.instance = new BrandingBridge();
    }
    return BrandingBridge.instance;
  }

  /** 冷启动时由 EntryAbility 调用：先按上次保存的页面设计同步桌面图标。 */
  init(context: common.UIAbilityContext): void {
    this.context = context;
    this.ensurePrefs();
    this.applyIcon(this.readPageDesign());
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    this.ensurePrefs();
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method !== 'setPageDesign') {
          result.notImplemented();
          return;
        }
        const design = this.readDesignArg(call);
        this.writePageDesign(design);
        this.applyIcon(design);
        hilog.info(DOMAIN, TAG, 'setPageDesign -> ' + design);
        result.success(true);
      }
    });
    hilog.info(DOMAIN, TAG, 'channel ready, design=' + this.readPageDesign());
  }

  /** 启动层读取用：当前保存的页面设计是否是夜场放映厅。 */
  static isNightHall(context: common.Context): boolean {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREF_NAME });
      const value = prefs.getSync(KEY_PAGE_DESIGN, DESIGN_CLASSIC);
      return value === DESIGN_NIGHT;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'read design failed: ' + String(error));
      return false;
    }
  }

  private ensurePrefs(): void {
    if (this.prefs !== null || this.context === null) {
      return;
    }
    try {
      this.prefs = preferences.getPreferencesSync(this.context, { name: PREF_NAME });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'open prefs failed: ' + String(error));
    }
  }

  private readPageDesign(): string {
    this.ensurePrefs();
    if (this.prefs === null) {
      return DESIGN_CLASSIC;
    }
    try {
      const value = this.prefs.getSync(KEY_PAGE_DESIGN, DESIGN_CLASSIC);
      return typeof value === 'string' ? value : DESIGN_CLASSIC;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'read pref failed: ' + String(error));
      return DESIGN_CLASSIC;
    }
  }

  private writePageDesign(design: string): void {
    this.ensurePrefs();
    if (this.prefs === null) {
      return;
    }
    try {
      this.prefs.putSync(KEY_PAGE_DESIGN, design);
      this.prefs.flush().catch((error: Error) => {
        hilog.warn(DOMAIN, TAG, 'flush pref failed: ' + String(error));
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'write pref failed: ' + String(error));
    }
  }

  private readDesignArg(call: MethodCall): string {
    const args: Object = call.args;
    if (args === null || args === undefined) {
      return DESIGN_CLASSIC;
    }
    try {
      const map = args as Map<string, Object>;
      if (map instanceof Map) {
        const value = map.get(KEY_PAGE_DESIGN);
        if (typeof value === 'string' && value.length > 0) {
          return value;
        }
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'read arg failed: ' + String(error));
    }
    return DESIGN_CLASSIC;
  }

  private async applyIcon(design: string): Promise<void> {
    if (deviceInfo.sdkApiVersion < MIN_ALT_ICON_API) {
      hilog.info(DOMAIN, TAG, 'alternate icon unsupported on api ' + String(deviceInfo.sdkApiVersion));
      return;
    }
    if (this.applying) {
      return;
    }
    this.applying = true;
    const alternateName = design === DESIGN_NIGHT ? '' : ALT_ICON_CLASSIC;
    try {
      await bundleManager.setAlternateIcon(alternateName);
      hilog.info(DOMAIN, TAG, 'alternate icon -> "' + alternateName + '"');
    } catch (error) {
      const code = (error as BusinessError).code;
      if (code === 17700309) {
        // 当前没有启用备用图标（已经是默认的新版图标），无需再取消。
        hilog.info(DOMAIN, TAG, 'alternate icon already default');
      } else {
        hilog.warn(DOMAIN, TAG, 'setAlternateIcon failed: ' + String(error));
      }
    } finally {
      this.applying = false;
    }
  }
}