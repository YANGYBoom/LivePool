import { FlutterEngine, MethodChannel } from '@ohos/flutter_ohos';
import hilog from '@ohos.hilog';

/**
 * 系统返回键 → Flutter 的桥。
 *
 * 之前 Index 页的 `onBackPress()` 只往 eventHub 发了一个没人监听的事件并返回
 * true，返回键的语义完全落在原生这一层之外：Flutter 的直接 popRoute 会把直播间
 * 路由弹掉（全屏状态也不先退出），而 `LiveRouteObserver.didPop` 之外的分支
 * 又会漏掉状态恢复。现在把按键原样交给 Dart，由 `SystemBackBridge.handle()`
 * 决定：先退全屏/小窗，再退弹窗，最后才 pop 路由或退出应用。
 */

const DOMAIN: number = 0x5002;
const TAG: string = 'LivePoolBack';
const CHANNEL_NAME: string = 'livepool/system_back';

export class SystemBackBridge {
  private static instance: SystemBackBridge | null = null;
  private channel: MethodChannel | null = null;

  static getInstance(): SystemBackBridge {
    if (SystemBackBridge.instance === null) {
      SystemBackBridge.instance = new SystemBackBridge();
    }
    return SystemBackBridge.instance;
  }

  attach(engine: FlutterEngine): void {
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    hilog.info(DOMAIN, TAG, 'channel ready');
  }

  /** Index 页收到返回键时调用；通道未就绪时返回 false，交回系统默认行为。 */
  emit(): boolean {
    const channel = this.channel;
    if (channel === null) {
      return false;
    }
    hilog.info(DOMAIN, TAG, 'back pressed -> flutter');
    channel.invokeMethod('onBack', null);
    return true;
  }
}
