import { FlutterEngine, MethodChannel, MethodCall, MethodResult } from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { settings } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';

/**
 * 系统字号的桥。
 *
 * 为什么需要它：应用一直用固定倍率渲染，忽略系统的「字体大小」。引擎虽然会
 * 把 `Config.fontSizeScale` 塞进 settings channel，但在部分鸿蒙版本上 Dart
 * 侧读不到更新后的值（MediaQuery 仍是 1.0）。
 *
 * 另外，鸿蒙应用默认**不跟随**系统字号（要在 app.json5 配
 * `configuration.fontSizeScale = followSystem` 才会生效，见华为《字体设置与
 * 效果常见问题》）。本应用没有开这个配置——字号由 Dart 侧自己按「应用内倍率
 * × 系统倍率」算，所以 `context.config.fontSizeScale` 在这里恒为 1。
 * 系统字号档位的权威读取点是设置数据项 `settings.display.FONT_SCALE`
 * （DEVICE_SHARED 域：0.85 / 1 / 1.15 / 1.3 / 1.45，关怀模式 1.75 / 2 / 3.2）。
 * 这里先读它，读不到再退回 `context.config.fontSizeScale`。
 *
 * 通道名与 Dart 侧 `lib/core/platform/system_text_scale.dart` 对应。
 */

const DOMAIN: number = 0x5003;
const TAG: string = 'LivePoolSystemFont';
const CHANNEL_NAME: string = 'livepool/system_font';

/** 系统字号倍率的兜底值：读不到就按 1.0，等同未放大。 */
const DEFAULT_SCALE: number = 1.0;

/** 系统字号档位（FONT_SCALE）所在的设置域。 */
const FONT_SCALE_DOMAIN: string = settings.domainName.USER_PROPERTY;

export class SystemFontBridge {
  private static instance: SystemFontBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;
  private observing: boolean = false;

  static getInstance(): SystemFontBridge {
    if (SystemFontBridge.instance === null) {
      SystemFontBridge.instance = new SystemFontBridge();
    }
    return SystemFontBridge.instance;
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method !== 'currentScale') {
          result.notImplemented();
          return;
        }
        const scale = this.readScale();
        hilog.info(DOMAIN, TAG, 'currentScale -> ' + String(scale));
        result.success(scale);
      }
    });
    this.startObserving();
    hilog.info(DOMAIN, TAG, 'channel ready, scale=' + String(this.readScale()));
  }

  /** 系统字号档位变化时，设置数据项会通知；直接推给 Dart，不依赖配置回调。 */
  private startObserving(): void {
    if (this.observing || this.context === null) {
      return;
    }
    try {
      const ok = settings.registerKeyObserver(
        this.context,
        settings.display.FONT_SCALE,
        FONT_SCALE_DOMAIN,
        () => {
          this.notifyChanged();
        }
      );
      this.observing = ok;
      hilog.info(DOMAIN, TAG, 'font scale observer registered=' + String(ok)
        + ' domain=' + FONT_SCALE_DOMAIN);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'font scale observer failed: ' + String(error));
    }
  }

  /** 系统字号倍率。优先读设置数据项，读不到再退回应用配置。 */
  readScale(): number {
    const fromSettings = this.readSettingsFontScale();
    if (fromSettings !== null) {
      return fromSettings;
    }
    const scale = this.context?.config?.fontSizeScale;
    if (typeof scale === 'number' && isFinite(scale) && scale > 0) {
      return scale;
    }
    return DEFAULT_SCALE;
  }

  private readSettingsFontScale(): number | null {
    if (this.context === null) {
      return null;
    }
    // 先读 FONT_SCALE 文档标注的 USER_PROPERTY 域（系统「字体大小」档位），
    // 没有再退回 DEVICE_SHARED 域（旧版/部分设备把档位存在这里）。
    for (const domain of [settings.domainName.USER_PROPERTY, settings.domainName.DEVICE_SHARED]) {
      try {
        const raw = settings.getValueSync(this.context, settings.display.FONT_SCALE, '', domain);
        hilog.info(DOMAIN, TAG, 'settings FONT_SCALE domain=' + domain + ' raw=' + raw);
        if (raw === '') {
          continue;
        }
        const parsed = Number.parseFloat(raw);
        if (isFinite(parsed) && parsed > 0) {
          return parsed;
        }
        hilog.warn(DOMAIN, TAG, 'settings FONT_SCALE unreadable: ' + raw);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'settings FONT_SCALE read failed domain=' + domain + ': ' + String(error));
      }
    }
    return null;
  }

  /** 配置变化（字号、深浅色等）后把新的倍率推给 Dart。 */
  notifyChanged(): void {
    const channel = this.channel;
    if (channel === null) {
      return;
    }
    const scale = this.readScale();
    hilog.info(DOMAIN, TAG, 'notifyChanged scale=' + String(scale));
    channel.invokeMethod('onScaleChanged', scale, null);
  }
}