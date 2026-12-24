import { FlutterEngine, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { PiPWindow, typeNode, window } from '@kit.ArkUI';
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import common from '@ohos.app.ability.common';
import hilog from '@ohos.hilog';

/**
 * 系统画中画（PiP）桥。
 *
 * 为什么需要它：Flutter 侧的视频是「AVPlayer → TextureRegistry surfaceId → Flutter 纹理」，
 * 而 `PiPWindow` 只能承载 `XComponentType.SURFACE` 的 XComponent，两者的画面通道不通用，
 * 所以这里单独建一条原生渲染道：
 *   1. 用 `typeNode.createNode` 造一个不对应任何屏幕上组件的 SURFACE XComponent；
 *   2. 交给 `PiPWindow.create` 后 `startPiP()`，由系统把它搬进小窗；
 *   3. 小窗 surface 建好后，把它的 surfaceId 交给这里自己的 AVPlayer 出画。
 *
 * 通道名与 Dart 侧 `lib/core/platform/pip_bridge.dart` 对应。
 * 小窗期间 Flutter 播放器会让出声音（暂停），退出时由 Dart 侧重连复原。
 */

const DOMAIN: number = 0x5003;
const TAG: string = 'LivePoolPip';
const CHANNEL_NAME: string = 'livepool/pip';
/** 小窗 surface 创建依赖系统起窗，按帧轮询等一小段时间。 */
const SURFACE_POLL_INTERVAL_MS: number = 80;
const SURFACE_POLL_TIMEOUT_MS: number = 6000;

export class PipBridge {
  private static instance: PipBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  private pipController: PiPWindow.PiPController | null = null;
  private pipNode: FrameNode | null = null;
  private xController: XComponentController | null = null;
  private player: media.AVPlayer | null = null;
  private surfacePollTimer: number = -1;
  private starting: boolean = false;
  /** 前台预备好的流地址：系统自动起窗时用它起播。 */
  private pendingUrl: string = '';
  /** 控制器已建好、等待系统在切后台时自动起窗。 */
  private prepared: boolean = false;
  private autoStart: boolean = false;

  static getInstance(): PipBridge {
    if (PipBridge.instance === null) {
      PipBridge.instance = new PipBridge();
    }
    return PipBridge.instance;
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

  /** flutter_ohos 把 Dart 的 Map 解码成 JS Map，不能按键直接取属性。 */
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

  private argString(call: MethodCall, key: string): string {
    const value = this.argOf(call, key);
    return typeof value === 'string' ? value as string : '';
  }

  private argNumber(call: MethodCall, key: string, fallback: number): number {
    const value = this.argOf(call, key);
    return typeof value === 'number' && (value as number) > 0 ? value as number : fallback;
  }

  private dispatch(call: MethodCall, result: MethodResult): void {
    if (call.method === 'isSupported') {
      result.success(this.supported());
      return;
    }
    if (call.method === 'start') {
      const url: string = this.argString(call, 'url');
      const width: number = this.argNumber(call, 'width', 1280);
      const height: number = this.argNumber(call, 'height', 720);
      this.start(url, width, height).then((payload: Record<string, Object>) => {
        result.success(payload);
      }).catch((error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'start failed: %{public}s', error.message);
        result.success(this.failedPayload('start-error'));
      });
      return;
    }
    if (call.method === 'prepare') {
      const url: string = this.argString(call, 'url');
      const width: number = this.argNumber(call, 'width', 1280);
      const height: number = this.argNumber(call, 'height', 720);
      this.prepare(url, width, height).then((payload: Record<string, Object>) => {
        result.success(payload);
      }).catch((error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'prepare failed: %{public}s', error.message);
        result.success(this.failedPayload('prepare-error'));
      });
      return;
    }
    if (call.method === 'stop') {
      this.stop().then(() => {
        result.success(true);
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'stop failed: %{public}s', error.message);
        result.success(false);
      });
      return;
    }
    result.notImplemented();
  }

  private supported(): boolean {
    try {
      return PiPWindow.isPiPEnabled();
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'isPiPEnabled threw: %{public}s', (error as BusinessError).message);
      return false;
    }
  }

  private failedPayload(reason: string): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['started'] = false;
    payload['reason'] = reason;
    return payload;
  }

  private async start(url: string, width: number, height: number): Promise<Record<string, Object>> {
    if (url.length === 0) {
      return this.failedPayload('empty-url');
    }
    if (!this.supported()) {
      return this.failedPayload('unsupported');
    }
    if (this.starting) {
      return this.failedPayload('busy');
    }
    if (this.pipController !== null && !this.prepared) {
      // 用户可能刚把上一个小窗关掉：STOPPED 之后这个 controller 的 surface 已经
      // 失效，复用它只会等到空 surfaceId 然后报失败。先彻底收掉，再重新建窗。
      // 已「前台预备」的控制器要留着 —— 它就是为了这次起窗建好的。
      await this.stop();
    }

    this.starting = true;
    try {
      await this.ensureController(width, height, false);
      await this.startWindow();
      hilog.info(DOMAIN, TAG, 'pip window started');
      await this.playIntoPipSurface(url);
      this.emitState(true, 'started');
      return this.startedPayload();
    } catch (error) {
      const err = error as BusinessError;
      const reason: string = err.code === 801 ? 'unsupported' : 'start-error';
      hilog.error(DOMAIN, TAG, 'pip start failed code=%{public}d reason=%{public}s', err.code, err.message);
      await this.stop();
      this.emitState(false, reason);
      return this.failedPayload(reason);
    } finally {
      this.starting = false;
    }
  }

  /**
   * 前台预备：把控制器和小窗节点先建好，并打开系统「切后台自动起窗」。
   *
   * 为什么不能等切后台再建：鸿蒙在应用已经退到后台后 `startPiP()` 会直接
   * 建窗失败（1300013），实测 inactive 这一拍也已经晚了。官方路线就是
   * 前台把 controller 备好，`setAutoStartEnabled(true)` 交给系统在后台时自己起窗，
   * 所以这里只备份、不 `startPiP()`。
   */
  private async prepare(url: string, width: number, height: number): Promise<Record<string, Object>> {
    if (url.length === 0) {
      return this.failedPayload('empty-url');
    }
    if (!this.supported()) {
      return this.failedPayload('unsupported');
    }
    try {
      await this.ensureController(width, height, true);
      this.pendingUrl = url;
      this.prepared = true;
      hilog.info(DOMAIN, TAG, 'pip prepared (auto start on background)');
      return this.startedPayload();
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'pip prepare failed code=%{public}d reason=%{public}s', err.code, err.message);
      await this.stop();
      return this.failedPayload('prepare-error');
    }
  }

  /** 建节点 + 控制器；autoStart 决定切后台时是否由系统自动起窗。 */
  private async ensureController(width: number, height: number, autoStart: boolean): Promise<void> {
    if (this.pipController !== null) {
      if (autoStart !== this.autoStart) {
        try {
          this.pipController.setAutoStartEnabled(autoStart);
          this.autoStart = autoStart;
        } catch (error) {
          hilog.warn(DOMAIN, TAG, 'setAutoStartEnabled failed: %{public}s', (error as BusinessError).message);
        }
      }
      return;
    }
    const mainWindow = await window.getLastWindow(this.context as Context);
      const uiContext: UIContext = mainWindow.getUIContext();
      this.xController = new XComponentController();
      const options: XComponentOptions = {
        // PiP 只接受 SURFACE 型 XComponent；TEXTURE 型（Flutter 整体画面）无法迁移。
        type: XComponentType.SURFACE,
        controller: this.xController
      };
      this.pipNode = typeNode.createNode(uiContext, 'XComponent', options) as FrameNode;
      const config: PiPWindow.PiPConfiguration = {
        context: this.context as Context,
        componentController: this.xController,
        templateType: PiPWindow.PiPTemplateType.VIDEO_LIVE,
        contentWidth: width,
        contentHeight: height,
        controlGroups: [
          PiPWindow.VideoLiveControlGroup.VIDEO_PLAY_PAUSE,
          PiPWindow.VideoLiveControlGroup.MUTE_SWITCH
        ]
      };
      this.pipController = await PiPWindow.create(config, this.pipNode as typeNode.XComponent);
      this.bindPipEvents(this.pipController);
      this.autoStart = autoStart;
      try {
        this.pipController.setAutoStartEnabled(autoStart);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'setAutoStartEnabled failed: %{public}s', (error as BusinessError).message);
      }
  }

  /** 主动起窗（用户点画中画按钮）：必须在前台调用，后台调用会返回 1300013。 */
  private async startWindow(): Promise<void> {
    const controller = this.pipController;
    if (controller === null) {
      throw new Error('pip controller missing');
    }
    await controller.startPiP();
  }

  private startedPayload(): Record<string, Object> {
    const payload: Record<string, Object> = {};
    payload['started'] = true;
    payload['reason'] = '';
    return payload;
  }

  private bindPipEvents(controller: PiPWindow.PiPController): void {
    controller.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
      hilog.info(DOMAIN, TAG, 'pip state=%{public}d reason=%{public}s', state, reason);
      if (state === PiPWindow.PiPState.STARTED) {
        // 系统自动起窗时（切后台）这里才拿到 STARTED：把小窗的 surface 交给
        // 原生播放器起播，否则小窗里只有一张静止帧。
        if (this.player === null && this.pendingUrl.length > 0) {
          this.prepared = false;
          this.playIntoPipSurface(this.pendingUrl).then(() => {
            this.emitState(true, 'started');
          }).catch((error: BusinessError) => {
            hilog.error(DOMAIN, TAG, 'auto pip play failed: %{public}s', error.message);
            this.emitState(false, 'player-error');
          });
          return;
        }
        this.emitState(true, 'started');
        return;
      }
      if (state === PiPWindow.PiPState.STOPPED) {
        // 小窗被关掉：controller 已经作废，必须连引用一起清掉，否则下次 start()
        // 会以为「还在小窗里」，最终因为取不到 surface 而报开启失败。
        this.resetPip();
        this.emitState(false, 'stopped');
        return;
      }
      if (state === PiPWindow.PiPState.ERROR) {
        this.resetPip();
        this.emitState(false, 'error');
        return;
      }
    });
    controller.on('controlEvent', (event: PiPWindow.ControlEventParam) => {
      if (event.controlType === PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE) {
        this.togglePlay(event.status === PiPWindow.PiPControlStatus.PLAY);
        return;
      }
      if (event.controlType === PiPWindow.PiPControlType.MUTE_SWITCH) {
        // 静音组用 OPEN/CLOSE 表达：OPEN=取消静音，CLOSE=静音。
        const muted: boolean = event.status === PiPWindow.PiPControlStatus.CLOSE;
        this.setMuted(muted);
      }
    });
  }

  private setMuted(muted: boolean): void {
    const player = this.player;
    if (player === null) {
      return;
    }
    try {
      player.setVolume(muted ? 0 : 1);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'setVolume failed: %{public}s', (error as BusinessError).message);
    }
  }

  private togglePlay(play: boolean): void {
    const player = this.player;
    if (player === null) {
      return;
    }
    if (play && player.state === 'paused') {
      player.play().catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'play failed: %{public}s', error.message);
      });
      return;
    }
    if (!play && player.state === 'playing') {
      player.pause().catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'pause failed: %{public}s', error.message);
      });
    }
  }

  /** 等小窗 surface 就绪后再把画面交给 AVPlayer；系统起窗是异步的。 */
  private async playIntoPipSurface(url: string): Promise<void> {
    const surfaceId: string = await this.waitSurfaceId();
    if (surfaceId.length === 0) {
      throw new Error('surface-not-ready');
    }
    if (this.player === null) {
      this.player = await media.createAVPlayer();
      this.player.on('error', (error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'player error: %{public}s', error.message);
        this.emitState(false, 'player-error');
      });
    }
    const player = this.player;
    if (player === null) {
      return;
    }
    if (player.state !== 'idle') {
      await player.reset();
    }
    // 顺序有硬约束：surfaceId 只能在 initialized 状态赋值，而 idle → initialized
    // 是设置 url 之后由系统异步推进的，必须等状态真正到位再赋值。
    player.url = url;
    await this.waitForState(player, 'initialized');
    player.surfaceId = surfaceId;
    await player.prepare();
    // prepare 也是异步推进到 prepared；不等就直接 play 会报
    // 「current state is initialized, play only supports prepared」。
    await this.waitForState(player, 'prepared');
    if (player.state !== 'prepared') {
      throw new Error(`player not prepared, state=${player.state}`);
    }
    await player.play();
    hilog.info(DOMAIN, TAG, 'pip player playing');
  }

  /** AVPlayer 的状态推进是异步的；surfaceId 只能在 initialized 之后赋值。 */
  private waitForState(player: media.AVPlayer, expected: string): Promise<void> {
    if (player.state === expected) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve: () => void) => {
      let waited: number = 0;
      const timer: number = setInterval(() => {
        waited += SURFACE_POLL_INTERVAL_MS;
        if (player.state === expected || waited >= SURFACE_POLL_TIMEOUT_MS) {
          clearInterval(timer);
          if (player.state !== expected) {
            hilog.warn(DOMAIN, TAG, 'state wait timeout, state=%{public}s', player.state);
          }
          resolve();
        }
      }, SURFACE_POLL_INTERVAL_MS);
    });
  }

  private waitSurfaceId(): Promise<string> {
    const immediate: string = this.currentSurfaceId();
    if (immediate.length > 0) {
      return Promise.resolve(immediate);
    }
    return new Promise<string>((resolve: (value: string) => void) => {
      let waited: number = 0;
      this.clearSurfacePoll();
      this.surfacePollTimer = setInterval(() => {
        waited += SURFACE_POLL_INTERVAL_MS;
        const id: string = this.currentSurfaceId();
        if (id.length > 0) {
          this.clearSurfacePoll();
          resolve(id);
          return;
        }
        if (waited >= SURFACE_POLL_TIMEOUT_MS) {
          this.clearSurfacePoll();
          resolve('');
        }
      }, SURFACE_POLL_INTERVAL_MS);
    });
  }

  private currentSurfaceId(): string {
    const controller = this.xController;
    if (controller === null) {
      return '';
    }
    try {
      return controller.getXComponentSurfaceId();
    } catch (error) {
      return '';
    }
  }

  private clearSurfacePoll(): void {
    if (this.surfacePollTimer >= 0) {
      clearInterval(this.surfacePollTimer);
      this.surfacePollTimer = -1;
    }
  }

  private async stop(): Promise<void> {
    const controller = this.pipController;
    if (controller !== null) {
      try {
        await controller.stopPiP();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'stopPiP failed: %{public}s', (error as BusinessError).message);
      }
    }
    this.resetPip();
  }

  /** 丢掉当前小窗的一切引用：controller、监听、原生播放道、渲染节点。 */
  private resetPip(): void {
    this.clearSurfacePoll();
    this.releasePlayer();
    const controller = this.pipController;
    this.pipController = null;
    if (controller !== null) {
      try {
        controller.off('stateChange');
        controller.off('controlEvent');
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'off event failed: %{public}s', (error as BusinessError).message);
      }
    }
    this.releaseWindow();
  }

  private releasePlayer(): void {
    const player = this.player;
    this.player = null;
    if (player === null) {
      return;
    }
    player.release().catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'release player failed: %{public}s', error.message);
    });
  }

  private releaseWindow(): void {
    const node = this.pipNode;
    this.pipNode = null;
    this.xController = null;
    if (node !== null) {
      try {
        node.dispose();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'dispose node failed: %{public}s', (error as BusinessError).message);
      }
    }
  }

  private emitState(active: boolean, reason: string): void {
    const channel = this.channel;
    if (channel === null) {
      return;
    }
    const payload: Record<string, Object> = {};
    payload['active'] = active;
    payload['reason'] = reason;
    channel.invokeMethod('onStateChange', payload);
  }
}