import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import common from '@ohos.app.ability.common';
import hilog from '@ohos.hilog';

/**
 * 外链打开桥。
 *
 * 为什么需要它：url_launcher 没有鸿蒙实现，GeneratedPluginRegistrant 里根本
 * 没有它的条目，Dart 侧调用只会拿到 MissingPluginException，表现为「点了没
 * 反应」。所以这里直接用系统能力替代：优先 openLink（https 链接走浏览器或已
 * 声明的 App Linking），失败再退回 startAbility + viewData 的隐式拉起。
 *
 * 通道名与 Dart 侧 `lib/core/platform/external_url.dart` 对应。
 */

const DOMAIN: number = 0x5002;
const TAG: string = 'LivePoolUrlOpen';
const CHANNEL_NAME: string = 'livepool/url_open';
/** 系统浏览器包名：社区链接要的是网页，所以点名浏览器而不是交给 App Linking。 */
const BROWSER_BUNDLE: string = 'com.huawei.hmos.browser';

export class UrlOpenBridge {
  private static instance: UrlOpenBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  static getInstance(): UrlOpenBridge {
    if (UrlOpenBridge.instance === null) {
      UrlOpenBridge.instance = new UrlOpenBridge();
    }
    return UrlOpenBridge.instance;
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

  private onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method !== 'open') {
      result.notImplemented();
      return;
    }
    const url = call.args as string;
    if (url === undefined || url === null || url.length === 0) {
      result.success(false);
      return;
    }
    this.handleOpen(url, result);
  }

  private async handleOpen(url: string, result: MethodResult): Promise<void> {
    try {
      const ok: boolean = await this.openUrl(url);
      result.success(ok);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'open crashed: %{public}s', (error as Error).message);
      result.success(false);
    }
  }

  private async openUrl(url: string): Promise<boolean> {
    const ctx = this.context;
    if (ctx === null) {
      return false;
    }
    // 1) 指定系统浏览器：社区链接（t.me / qm.qq.com）要的是网页，不是被
    //    第三方应用按 App Linking 抢走，因此这里直接点名浏览器。
    try {
      await ctx.startAbility({
        bundleName: BROWSER_BUNDLE,
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      });
      hilog.info(DOMAIN, TAG, 'browser ok');
      return true;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'browser failed: %{public}s', (error as Error).message);
    }
    // 2) 兜底一：不点名应用，让系统挑一个能处理 browsable 的（通常仍是浏览器）。
    try {
      await ctx.startAbility({
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      });
      hilog.info(DOMAIN, TAG, 'startAbility ok');
      return true;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'startAbility failed: %{public}s', (error as Error).message);
    }
    // 3) 兜底二：官方 openLink（允许 App Linking 接管）。
    try {
      await ctx.openLink(url);
      hilog.info(DOMAIN, TAG, 'openLink ok');
      return true;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'openLink failed: %{public}s', (error as Error).message);
      return false;
    }
  }
}
