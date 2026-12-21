import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import hilog from '@ohos.hilog';

/**
 * 原生启动层（ArkTS 全屏覆盖层）的桥。
 *
 * 为什么需要它：Flutter 的 XComponent（TEXTURE 合成）在引擎出首帧之前是一块
 * 白底，系统启动窗口（startWindowBackground #0B0820）收起后到 Flutter 首帧
 * 之间就会闪一下白。这层 ArkTS 覆盖层用同一套底色把这段时间盖住，顺带承担
 * 「图标 + LivePool / 直播聚合播放器」的入场动画。
 *
 * 时序：Index 页一挂载就显示覆盖层 → Dart 侧 `runApp` 后的首帧回调发
 * `dismiss` → 这里回调 Index 淡出并卸载。
 *
 * 通道名与 Dart 侧 `lib/core/platform/launch_overlay.dart` 对应。
 */

const DOMAIN: number = 0x5003;
const TAG: string = 'LivePoolLaunch';
const CHANNEL_NAME: string = 'livepool/launch';

export class LaunchOverlayBridge {
  private static instance: LaunchOverlayBridge | null = null;
  private channel: MethodChannel | null = null;

  /** 由 Index 页注册：收到 dismiss 时先播放淡出动画，再卸载覆盖层。 */
  onDismiss: (() => void) | null = null;

  static getInstance(): LaunchOverlayBridge {
    if (LaunchOverlayBridge.instance === null) {
      LaunchOverlayBridge.instance = new LaunchOverlayBridge();
    }
    return LaunchOverlayBridge.instance;
  }

  attach(engine: FlutterEngine): void {
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method !== 'dismiss') {
          result.notImplemented();
          return;
        }
        const handler = this.onDismiss;
        if (handler !== null) {
          handler();
        }
        hilog.info(DOMAIN, TAG, 'dismiss received');
        result.success(true);
      }
    });
    hilog.info(DOMAIN, TAG, 'channel ready');
  }
}
