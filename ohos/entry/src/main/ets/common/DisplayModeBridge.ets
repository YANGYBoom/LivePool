import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { display } from '@kit.ArkUI';
import { displaySync } from '@kit.ArkGraphics2D';
import { BusinessError } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';

/**
 * Dart `DisplayModeService` 的鸿蒙实现。
 *
 * HarmonyOS 没有公开的“把窗口物理刷新率固定为 N Hz”接口，应用只能通过
 * DisplaySync 向系统提交期望帧率范围，由系统在 LTPO 屏上综合调度。
 * 因此这里把三种界面策略映射为：
 *   - powerSaving：不提交请求，交还系统动态调度；
 *   - balanced：触摸/滑动/转场期间由 Dart 请求最高档，结束后撤掉请求；
 *   - performance：前台持续提交设备支持的期望帧率。
 * 返回信息统一走 JSON 字符串，避免 flutter_ohos 的 StandardMessageCodec
 * 在 ArkTS 侧对 Map 的类型转换问题（与 GlassNavBridge 保持一致）。
 */

const DOMAIN: number = 0x5004;
const TAG: string = 'LivePoolDisplayMode';
const CHANNEL_NAME: string = 'livepool/display_mode';

interface DisplayModePayload {
  enabled: boolean;
  currentRefreshRate: number;
  maxRefreshRate: number;
  preferredRefreshRate: number;
  supportedRefreshRates: number[];
  requestedRefreshRate: number | null;
  displayId: number;
  width: number;
  height: number;
}

export class DisplayModeBridge {
  private static instance: DisplayModeBridge | null = null;
  private channel: MethodChannel | null = null;
  private enabled: boolean = false;
  private sync: displaySync.DisplaySync | null = null;
  private syncStarted: boolean = false;
  private registeredDisplayListener: boolean = false;

  static getInstance(): DisplayModeBridge {
    if (DisplayModeBridge.instance === null) {
      DisplayModeBridge.instance = new DisplayModeBridge();
    }
    return DisplayModeBridge.instance;
  }

  attach(engine: FlutterEngine): void {
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.onMethodCall(call, result);
      }
    });
    this.watchDisplayChanges();
    hilog.info(DOMAIN, TAG, 'channel ready');
  }

  private watchDisplayChanges(): void {
    if (this.registeredDisplayListener) {
      return;
    }
    this.registeredDisplayListener = true;
    try {
      display.on('change', (_displayId: number): void => {
        this.applyFrameRateRequest();
        this.emitInfo();
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'display listener failed: %{public}s', (error as BusinessError).message);
    }
  }

  private onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'getDisplayModeInfo') {
      result.success(JSON.stringify(this.buildInfo()));
      return;
    }
    if (call.method === 'setHighRefreshRate') {
      this.enabled = this.argBool(call, 'enabled');
      this.applyFrameRateRequest();
      const payload = this.buildInfo();
      hilog.info(DOMAIN, TAG, 'setHighRefreshRate enabled=%{public}s requested=%{public}d current=%{public}d max=%{public}d',
        this.enabled ? 'true' : 'false', payload.requestedRefreshRate ?? 0, payload.currentRefreshRate, payload.maxRefreshRate);
      result.success(JSON.stringify(payload));
      return;
    }
    result.notImplemented();
  }

  /** 与 PlaybackSessionBridge 一致：StandardMessageCodec 的 Map 参数按 Map 读取。 */
  private argBool(call: MethodCall, key: string): boolean {
    const args: Object = call.args;
    if (args === null || args === undefined) {
      return false;
    }
    try {
      const map = args as Map<string, Object>;
      if (map instanceof Map) {
        return map.get(key) === true;
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'arg read failed: %{public}s', (error as BusinessError).message);
    }
    return false;
  }

  private supportedRates(): number[] {
    try {
      const screen = display.getDefaultDisplaySync();
      const current = Math.round(screen.refreshRate > 0 ? screen.refreshRate : 60);
      const raw = screen.supportedRefreshRates;
      const rates: number[] = raw === undefined || raw === null ? [] : raw;
      const normalized: number[] = [];
      for (let i = 0; i < rates.length; i++) {
        const rate = Math.round(rates[i]);
        if (rate > 0 && normalized.indexOf(rate) < 0) {
          normalized.push(rate);
        }
      }
      if (normalized.length === 0) {
        normalized.push(current);
      }
      normalized.sort((a: number, b: number): number => a - b);
      return normalized;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'read display failed: %{public}s', (error as BusinessError).message);
      return [60];
    }
  }

  private buildInfo(): DisplayModePayload {
    let current: number = 60;
    let displayId: number = 0;
    let width: number = 0;
    let height: number = 0;
    try {
      const screen = display.getDefaultDisplaySync();
      current = Math.round(screen.refreshRate > 0 ? screen.refreshRate : 60);
      displayId = screen.id;
      width = screen.width;
      height = screen.height;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'display info fallback: %{public}s', (error as BusinessError).message);
    }
    const supported = this.supportedRates();
    let maxRate = current;
    for (let i = 0; i < supported.length; i++) {
      if (supported[i] > maxRate) {
        maxRate = supported[i];
      }
    }
    const target = this.enabled ? maxRate : current;
    return {
      enabled: this.enabled,
      currentRefreshRate: current,
      maxRefreshRate: maxRate,
      preferredRefreshRate: target,
      supportedRefreshRates: supported,
      requestedRefreshRate: this.enabled ? maxRate : null,
      displayId: displayId,
      width: width,
      height: height
    };
  }

  /**
   * 最高档通过 DisplaySync 的 ExpectedFrameRateRange 向系统提交期望帧率。
   * 60Hz 及以下不启动，省掉没有收益的逐帧回调；释放请求时直接 stop，
   * 由系统恢复动态刷新率调度。
   */
  private applyFrameRateRequest(): void {
    let maxRate = 60;
    const rates = this.supportedRates();
    for (let i = 0; i < rates.length; i++) {
      if (rates[i] > maxRate) {
        maxRate = rates[i];
      }
    }
    if (!this.enabled || maxRate <= 60) {
      this.stopSync();
      return;
    }
    try {
      if (this.sync === null) {
        const sync = displaySync.create();
        sync.on('frame', (_info: displaySync.IntervalInfo): void => {
        });
        this.sync = sync;
      }
      const range: ExpectedFrameRateRange = {
        expected: maxRate,
        min: maxRate >= 90 ? 90 : maxRate,
        max: maxRate
      };
      this.sync.setExpectedFrameRateRange(range);
      if (!this.syncStarted) {
        this.sync.start();
        this.syncStarted = true;
      }
      hilog.info(DOMAIN, TAG, 'frame rate request %{public}d..%{public}d..%{public}d Hz',
        range.min, range.expected, range.max);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'frame rate request failed: %{public}s', (error as BusinessError).message);
    }
  }

  private stopSync(): void {
    if (this.sync === null || !this.syncStarted) {
      return;
    }
    try {
      this.sync.stop();
      this.syncStarted = false;
      hilog.info(DOMAIN, TAG, 'frame rate request released');
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'stop sync failed: %{public}s', (error as BusinessError).message);
    }
  }

  private emitInfo(): void {
    const channel = this.channel;
    if (channel === null) {
      return;
    }
    channel.invokeMethod('displayModeChanged', JSON.stringify(this.buildInfo()));
  }
}