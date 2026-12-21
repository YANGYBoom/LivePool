import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { image } from '@kit.ImageKit';
import { wantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import common from '@ohos.app.ability.common';
import hilog from '@ohos.hilog';

/**
 * 后台播放 + 系统媒体会话桥。
 *
 * 为什么需要它：Flutter 侧的 `BackgroundPlaybackService` 原先只对 Android 生效，
 * 鸿蒙上应用一退到后台就会被冻结，锁屏后音频直接停。这里补两件事：
 *   1. 长时任务（AUDIO_PLAYBACK）—— 让系统允许应用在后台持续播放，不冻结进程；
 *   2. AVSession —— 让系统播控中心 / 锁屏卡片认得这个音频应用，并回传播放/暂停指令。
 *
 * 通道名与 Dart 侧 `lib/core/platform/playback_session_bridge.dart` 对应。
 */

const DOMAIN: number = 0x5003;
const TAG: string = 'LivePoolSession';
const CHANNEL_NAME: string = 'livepool/playback_session';
/** 后台任务回跳用的 bundleName 从运行时 context 读取，改包名不用再动代码。 */
const SESSION_TAG: string = 'livepool_audio';

export class PlaybackSessionBridge {
  private static instance: PlaybackSessionBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;
  private session: avSession.AVSession | null = null;
  private keepAlive: boolean = false;
  /** 长时任务是否已在跑。会话可以早于开播建立，长时任务却可能要等有音频流才能申请成功。 */
  private backgroundStarted: boolean = false;
  private artwork: image.PixelMap | null = null;

  static getInstance(): PlaybackSessionBridge {
    if (PlaybackSessionBridge.instance === null) {
      PlaybackSessionBridge.instance = new PlaybackSessionBridge();
    }
    return PlaybackSessionBridge.instance;
  }

  attach(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.context = context;
    if (this.channel !== null) {
      return;
    }
    this.channel = new MethodChannel(engine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.dispatch(call, result);
      }
    });
    hilog.info(DOMAIN, TAG, 'channel ready');
  }

  /**
   * 读取通道参数。
   *
   * 注意：flutter_ohos 的 StandardMessageCodec 把 Dart 的 Map 解码成 JS 的 `Map`，
   * 不是普通对象，所以 `call.args as XxxPayload` 之后 `payload.enabled` 恒为
   * undefined（曾导致 setKeepAlive 永远走关闭分支）。这里统一按 Map 取值。
   */
  private argOf(call: MethodCall, key: string): Object | undefined {
    const args: Object = call.args;
    if (args === null || args === undefined) {
      return undefined;
    }
    try {
      const map = args as Map<string, Object>;
      if (map instanceof Map) {
        return map.get(key);
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'arg read failed: %{public}s', (error as BusinessError).message);
    }
    return undefined;
  }

  private argBool(call: MethodCall, key: string): boolean {
    return this.argOf(call, key) === true;
  }

  private argString(call: MethodCall, key: string): string {
    const value = this.argOf(call, key);
    return typeof value === 'string' ? value as string : '';
  }

  private argNumber(call: MethodCall, key: string): number {
    const value = this.argOf(call, key);
    return typeof value === 'number' ? value as number : 0;
  }

  private dispatch(call: MethodCall, result: MethodResult): void {
    if (call.method === 'setKeepAlive') {
      const enabled: boolean = this.argBool(call, 'enabled');
      hilog.info(DOMAIN, TAG, 'setKeepAlive request: %{public}s', enabled ? 'on' : 'off');
      this.setKeepAlive(enabled).then((ok: boolean) => {
        result.success(ok);
      }).catch((error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'setKeepAlive failed: %{public}s', error.message);
        result.success(false);
      });
      return;
    }
    if (call.method === 'updateMetadata') {
      const title: string = this.argString(call, 'title');
      const artist: string = this.argString(call, 'artist');
      this.updateMetadata(title, artist).then(() => {
        result.success(true);
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'updateMetadata failed: %{public}s', error.message);
        result.success(false);
      });
      return;
    }
    if (call.method === 'updateState') {
      const playing: boolean = this.argBool(call, 'playing');
      const position: number = this.argNumber(call, 'position');
      this.updateState(playing, position).then(() => {
        result.success(true);
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'updateState failed: %{public}s', error.message);
        result.success(false);
      });
      return;
    }
    result.notImplemented();
  }

  private async setKeepAlive(enabled: boolean): Promise<boolean> {
    if (enabled) {
      // 先建会话：即使长时任务被系统拒绝，播控中心 / 锁屏卡片仍能用。
      await this.ensureSession();
      // 会话在开播前就建好了，此时申请长时任务可能被系统拒绝（还没有音频流）；
      // 开播后 Dart 会再调一次，这里补上重试。
      let backgroundOk = this.backgroundStarted;
      if (!this.backgroundStarted) {
        try {
          await this.startBackground();
          this.backgroundStarted = true;
          backgroundOk = true;
        } catch (error) {
          backgroundOk = false;
        }
      }
      this.keepAlive = true;
      hilog.info(DOMAIN, TAG, 'keep alive on (background=%{public}s)', backgroundOk ? 'ok' : 'denied');
      return backgroundOk;
    }
    this.keepAlive = false;
    this.backgroundStarted = false;
    await this.stopBackground();
    await this.destroySession();
    hilog.info(DOMAIN, TAG, 'keep alive off');
    return true;
  }

  private async startBackground(): Promise<void> {
    const ctx = this.context;
    if (ctx === null) {
      hilog.warn(DOMAIN, TAG, 'background task skipped: no context');
      return;
    }
    const info: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: ctx.abilityInfo.bundleName,
          abilityName: 'EntryAbility'
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 100,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent = await wantAgent.getWantAgent(info);
    try {
      await backgroundTaskManager.startBackgroundRunning(
        ctx,
        backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        agent
      );
      hilog.info(DOMAIN, TAG, 'background task started');
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'background task failed: code=%{public}d msg=%{public}s', err.code, err.message);
      throw new Error(err.message);
    }
  }

  private async stopBackground(): Promise<void> {
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.context);
      hilog.info(DOMAIN, TAG, 'background task stopped');
    } catch (error) {
      // 没有在跑长时任务时停止会报错，属于正常情况。
      hilog.info(DOMAIN, TAG, 'stopBackground noop: %{public}s', (error as BusinessError).message);
    }
  }

  private async ensureSession(): Promise<void> {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    if (this.session !== null) {
      await this.session.activate();
      return;
    }
    const session = await avSession.createAVSession(ctx, SESSION_TAG, 'audio');
    const bridge = this;
    session.on('play', () => {
      bridge.emit('play');
    });
    session.on('pause', () => {
      bridge.emit('pause');
    });
    session.on('stop', () => {
      bridge.emit('stop');
    });
    session.on('playNext', () => {
      bridge.emit('next');
    });
    session.on('playPrevious', () => {
      bridge.emit('previous');
    });
    await session.activate();
    this.session = session;
    hilog.info(DOMAIN, TAG, 'avsession created');
  }

  private async destroySession(): Promise<void> {
    const session = this.session;
    if (session === null) {
      return;
    }
    this.session = null;
    try {
      await session.destroy();
      hilog.info(DOMAIN, TAG, 'avsession destroyed');
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'destroy session failed: %{public}s', (error as BusinessError).message);
    }
  }

  /// 播控卡片的封面：直播源没有可用的专辑图，直接用应用图标。
  ///
  /// 之前没设 `mediaImage`，系统只能显示一个空白/音符占位方块。
  private async ensureArtwork(): Promise<image.PixelMap | null> {
    if (this.artwork !== null) {
      return this.artwork;
    }
    const ctx = this.context;
    if (ctx === null) {
      return null;
    }
    try {
      const raw = await ctx.resourceManager.getMediaContent($r('app.media.icon').id);
      const source = image.createImageSource(raw.buffer as ArrayBuffer);
      const pixelMap = await source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      await source.release();
      this.artwork = pixelMap;
      hilog.info(DOMAIN, TAG, 'artwork ready: %{public}dx%{public}d', pixelMap.getImageInfoSync().size.width,
        pixelMap.getImageInfoSync().size.height);
      return pixelMap;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'artwork load failed: %{public}s', (error as BusinessError).message);
      return null;
    }
  }

  private async updateMetadata(title: string, artist: string): Promise<void> {
    const session = this.session;
    if (session === null) {
      hilog.warn(DOMAIN, TAG, 'updateMetadata skipped: no session');
      return;
    }
    const metadata: avSession.AVMetadata = {
      assetId: 'livepool_current',
      title: title,
      artist: artist,
      album: 'LivePool'
    };
    const artwork = await this.ensureArtwork();
    if (artwork !== null) {
      metadata.mediaImage = artwork;
    }
    await session.setAVMetadata(metadata);
    hilog.info(DOMAIN, TAG, 'metadata: %{public}s / %{public}s', title, artist);
  }

  private async updateState(playing: boolean, position: number): Promise<void> {
    const session = this.session;
    if (session === null) {
      hilog.warn(DOMAIN, TAG, 'updateState skipped: no session');
      return;
    }
    const playbackState: avSession.AVPlaybackState = {
      state: playing
        ? avSession.PlaybackState.PLAYBACK_STATE_PLAY
        : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      position: {
        elapsedTime: position > 0 ? position : 0,
        updateTime: Date.now()
      },
      // 直播恒为 1 倍速；speed 传 0 会被系统拒绝
      //（SetAVPlaybackState failed: native invalid parameters）。
      speed: 1
    };
    await session.setAVPlaybackState(playbackState);
    hilog.info(DOMAIN, TAG, 'state: %{public}s', playing ? 'playing' : 'paused');
  }

  /** 系统播控中心按下的按键，回传给 Flutter 侧执行。 */
  private emit(command: string): void {
    const channel = this.channel;
    if (channel === null) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'command from system: %{public}s', command);
    channel.invokeMethod('onCommand', command);
  }
}
