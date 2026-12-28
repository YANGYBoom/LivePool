import { FlutterEngine, MethodChannel, MethodCall, MethodResult } from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import hilog from '@ohos.hilog';

/**
 * 系统字号的桥。
 *
 * 为什么需要它：应用一直用固定倍率渲染，忽略系统的「字体大小」。引擎虽然会
 * 把 `Config.fontSizeScale` 塞进 settings channel，但在部分鸿蒙版本上 Dart
 * 侧读不到更新后的值（MediaQuery 仍是 1.0）。原生侧是系统配置的权威读取点，
 * 所以由这里读 `context.config.fontSizeScale`，配置变化时主动推给 Dart。
 *
 * 通道名与 Dart 侧 `lib/core/platform/system_text_scale.dart` 对应。
 */

const DOMAIN: number = 0x5003;
const TAG: string = 'LivePoolSystemFont';
const CHANNEL_NAME: string = 'livepool/system_font';

/** 系统字号倍率的兜底值：读不到就按 1.0，等同未放大。 */
const DEFAULT_SCALE: number = 1.0;

export class SystemFontBridge {
  private static instance: SystemFontBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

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
        hilog.info(DOMAIN, TAG, 'currentScale -> %{public}f', scale);
        result.success(scale);
      }
    });
    hilog.info(DOMAIN, TAG, 'channel ready, scale=%{public}f', this.readScale());
  }

  /** 系统字号倍率。鸿蒙把「设置 → 字体大小」折算成 fontSizeScale。 */
  readScale(): number {
    const scale = this.context?.config?.fontSizeScale;
    if (typeof scale === 'number' && isFinite(scale) && scale > 0) {
      return scale;
    }
    return DEFAULT_SCALE;
  }

  /** 配置变化（字号、深浅色等）后把新的倍率推给 Dart。 */
  notifyChanged(): void {
    const channel = this.channel;
    if (channel === null) {
      return;
    }
    const scale = this.readScale();
    hilog.info(DOMAIN, TAG, 'notifyChanged scale=%{public}f', scale);
    channel.invokeMethod('onScaleChanged', scale, null);
  }
}