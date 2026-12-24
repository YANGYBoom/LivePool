import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';

/**
 * Dart `LocalNotificationService` 的鸿蒙实现：申请通知权限并发布本地通知。
 * 点击通知会通过 WantAgent 拉起 EntryAbility，payload 暂存在 Want.parameters，
 * 后续由开播提醒跳转逻辑消费。
 */
const DOMAIN: number = 0x5005;
const TAG: string = 'LivePoolLocalNotification';
const CHANNEL_NAME: string = 'livepool/local_notification';
const PAYLOAD_KEY: string = 'livepool_notification_payload';

export class LocalNotificationBridge {
  private static instance: LocalNotificationBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;
  private pendingLaunchPayload: string = '';

  static getInstance(): LocalNotificationBridge {
    if (LocalNotificationBridge.instance === null) {
      LocalNotificationBridge.instance = new LocalNotificationBridge();
    }
    return LocalNotificationBridge.instance;
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.onMethodCall(call, result);
      }
    });
    hilog.info(DOMAIN, TAG, 'channel ready');
  }

  private async onMethodCall(call: MethodCall, result: MethodResult): Promise<void> {
    if (call.method === 'isNotificationEnabled') {
      result.success(await this.enabledPayload());
      return;
    }
    if (call.method === 'requestNotificationPermission') {
      result.success(await this.requestPermissionPayload());
      return;
    }
    if (call.method === 'showNotification') {
      result.success(await this.showNotificationPayload(call));
      return;
    }
    if (call.method === 'openNotificationSettings') {
      result.success(await this.openSettingsPayload());
      return;
    }
    if (call.method === 'takePendingNotificationPayload') {
      result.success(this.takePendingPayload());
      return;
    }
    result.notImplemented();
  }

  /** 冷启动时 Want 里的通知 payload 先暂存，等 Dart 主动取走，避免首帧前丢事件。 */
  handleLaunchWant(want: Want): void {
    const payload = this.payloadFromWant(want);
    if (payload.length > 0) {
      this.pendingLaunchPayload = payload;
      hilog.info(DOMAIN, TAG, 'stored launch notification payload');
    }
  }

  /** 热启动点击通知：直接通过同一通道推送给 Dart。 */
  handleNewWant(want: Want): void {
    const payload = this.payloadFromWant(want);
    if (payload.length === 0) {
      return;
    }
    if (this.channel !== null) {
      this.channel.invokeMethod('notificationTapped', payload);
      hilog.info(DOMAIN, TAG, 'forwarded warm notification tap');
    } else {
      this.pendingLaunchPayload = payload;
    }
  }

  private payloadFromWant(want: Want): string {
    if (want === null || want === undefined || want.parameters === undefined) {
      return '';
    }
    const raw = want.parameters[PAYLOAD_KEY];
    return raw === null || raw === undefined ? '' : String(raw);
  }

  private takePendingPayload(): string {
    const payload = this.pendingLaunchPayload;
    this.pendingLaunchPayload = '';
    return payload;
  }

  private async safeEnabled(): Promise<boolean> {
    try {
      return await notificationManager.isNotificationEnabled();
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'isNotificationEnabled failed: %{public}s', (error as BusinessError).message);
      return false;
    }
  }

  private async enabledPayload(): Promise<string> {
    return JSON.stringify({ enabled: await this.safeEnabled() });
  }

  private async requestPermissionPayload(): Promise<string> {
    if (this.context === null) {
      return JSON.stringify({ enabled: false, error: 'no ability context' });
    }
    try {
      await notificationManager.requestEnableNotification(this.context);
      const enabled = await this.safeEnabled();
      return JSON.stringify({ enabled });
    } catch (error) {
      const message = (error as BusinessError).message;
      const enabled = await this.safeEnabled();
      hilog.warn(DOMAIN, TAG, 'requestEnableNotification failed: %{public}s', message);
      return JSON.stringify({ enabled, error: message });
    }
  }

  /**
   * 拉起本应用的通知设置半模态页。
   *
   * `requestEnableNotification` 在部分真机（如 HarmonyOS 7.0.0.115）上直接返回
   * 1600004 Notification disabled 且不弹授权框，只能由用户手动打开通知。这里
   * 走官方 `openNotificationSettings`（API 13+），比让用户自己去设置里翻路径稳。
   */
  private async openSettingsPayload(): Promise<string> {
    if (this.context === null) {
      return JSON.stringify({ ok: false, error: 'no ability context' });
    }
    try {
      await notificationManager.openNotificationSettings(this.context);
      return JSON.stringify({ ok: true });
    } catch (error) {
      const message = (error as BusinessError).message;
      hilog.warn(DOMAIN, TAG, 'openNotificationSettings failed: %{public}s', message);
      return JSON.stringify({ ok: false, error: message });
    }
  }

  private async showNotificationPayload(call: MethodCall): Promise<string> {
    const id = this.argInt(call, 'id', 1001);
    const title = this.argString(call, 'title');
    const text = this.argString(call, 'text');
    const payload = this.argString(call, 'payload');
    if (title.length === 0 || text.length === 0) {
      return JSON.stringify({ ok: false, error: 'empty title or text' });
    }
    try {
      if (!(await this.safeEnabled())) {
        return JSON.stringify({ ok: false, error: 'notification disabled' });
      }
      const agent = await this.buildWantAgent(id, payload);
      const request: notificationManager.NotificationRequest = {
        id: id,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text
          }
        },
        wantAgent: agent,
        tapDismissed: true
      };
      await notificationManager.publish(request);
      hilog.info(DOMAIN, TAG, 'published id=%{public}d title=%{public}s', id, title);
      return JSON.stringify({ ok: true });
    } catch (error) {
      const message = (error as BusinessError).message;
      hilog.warn(DOMAIN, TAG, 'publish failed: %{public}s', message);
      return JSON.stringify({ ok: false, error: message });
    }
  }

  private async buildWantAgent(id: number, payload: string): Promise<WantAgent> {
    const context = this.context;
    const parameters: Record<string, Object> = {};
    if (payload.length > 0) {
      parameters[PAYLOAD_KEY] = payload;
    }
    const want: Want = {
      bundleName: context !== null ? context.abilityInfo.bundleName : 'com.livepool.live_pool',
      abilityName: context !== null ? context.abilityInfo.name : 'EntryAbility',
      parameters: parameters
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [want],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: id,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private argString(call: MethodCall, key: string): string {
    const args: Object = call.args;
    if (args === null || args === undefined) {
      return '';
    }
    try {
      const map = args as Map<string, Object>;
      if (map instanceof Map) {
        const value = map.get(key);
        return value === null || value === undefined ? '' : String(value);
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'arg read failed: %{public}s', (error as BusinessError).message);
    }
    return '';
  }

  private argInt(call: MethodCall, key: string, fallback: number): number {
    const raw = this.argString(call, key);
    if (raw.length === 0) {
      return fallback;
    }
    const parsed = Number.parseInt(raw, 10);
    return Number.isNaN(parsed) ? fallback : parsed;
  }
}
