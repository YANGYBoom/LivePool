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
/**
 * 起窗后等待 XComponent 真正完成布局（surface 尺寸 > 0）的兜底时限。
 *
 * 系统会把 typeNode 搬进小窗，旧 surface 会销毁重建或改尺寸；在拿到
 * 「本轮起窗创建且已有正尺寸」的 surface 之前就把 AVPlayer 挂上去，解码帧
 * 会写进尺寸不匹配/正在销毁的 surface，表现就是小窗花屏。正常的
 * onSurfaceCreated/onSurfaceChanged 会很快到达；个别机型不回调时，最多等
 * 这么久再用当前 surfaceId 兜底，不能把起窗拖死。
 */
const SURFACE_READY_FALLBACK_MS: number = 800;

/** 保留 BusinessError 的 code（801 需要归一为 unsupported），同时满足 ArkTS 受限 throw。 */
class PipBusinessError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

/**
 * 跟踪 XComponent 的 surface 生命周期。
 *
 * 只记录本轮起窗（ABOUT_TO_START 之后）真正创建并完成布局的 surface：
 * prepare 阶段节点是在前台建好的，那时的 surface（如果有）不能被起窗复用。
 */
/** XComponentController 子类在原生回调里拿到的 `this` 不是 JS 里保存的那个实例（字段不共享），
 *  所以 surface 状态放在模块级对象里，arm 与回调读写的是同一份。 */
interface PipSurfaceState {
  armed: boolean;
  readyId: string;
  rectWidth: number;
  rectHeight: number;
}

const pipSurfaceState: PipSurfaceState = {
  armed: false,
  readyId: '',
  rectWidth: 0,
  rectHeight: 0,
};

class PipSurfaceTracker extends XComponentController {
  /** 新一次小窗会话开始：丢掉上一轮残留的 surface 信息。 */
  arm(): void {
    pipSurfaceState.armed = true;
    pipSurfaceState.readyId = '';
    pipSurfaceState.rectWidth = 0;
    pipSurfaceState.rectHeight = 0;
    hilog.info(DOMAIN, TAG, 'xcomponent surface tracker arm');
  }

  disarm(): void {
    pipSurfaceState.armed = false;
    pipSurfaceState.readyId = '';
    pipSurfaceState.rectWidth = 0;
    pipSurfaceState.rectHeight = 0;
    hilog.info(DOMAIN, TAG, 'xcomponent surface tracker disarm');
  }

  onSurfaceCreated(surfaceId: string): void {
    hilog.info(DOMAIN, TAG, 'xcomponent surface created id=%{public}s armed=%{public}s',
      surfaceId, pipSurfaceState.armed ? 'true' : 'false');
    if (!pipSurfaceState.armed) {
      return;
    }
    pipSurfaceState.readyId = surfaceId;
    pipSurfaceState.rectWidth = 0;
    pipSurfaceState.rectHeight = 0;
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    hilog.info(DOMAIN, TAG, 'xcomponent surface changed id=%{public}s size=%{public}dx%{public}d armed=%{public}s',
      surfaceId, rect.surfaceWidth, rect.surfaceHeight, pipSurfaceState.armed ? 'true' : 'false');
    if (!pipSurfaceState.armed) {
      return;
    }
    pipSurfaceState.readyId = surfaceId;
    pipSurfaceState.rectWidth = rect.surfaceWidth;
    pipSurfaceState.rectHeight = rect.surfaceHeight;
  }

  onSurfaceDestroyed(surfaceId: string): void {
    hilog.info(DOMAIN, TAG, 'xcomponent surface destroyed id=%{public}s', surfaceId);
    if (pipSurfaceState.readyId === surfaceId) {
      pipSurfaceState.readyId = '';
      pipSurfaceState.rectWidth = 0;
      pipSurfaceState.rectHeight = 0;
    }
  }

  /** 本轮起窗创建且布局尺寸有效的 surfaceId；没有就返回空串继续等。 */
  readySurfaceId(): string {
    if (!pipSurfaceState.armed || pipSurfaceState.readyId.length === 0) {
      return '';
    }
    if (pipSurfaceState.rectWidth <= 0 || pipSurfaceState.rectHeight <= 0) {
      return '';
    }
    return pipSurfaceState.readyId;
  }

  /** 兜底：拿当前已知 surfaceId（回调缺失的机型用）。 */
  fallbackSurfaceId(): string {
    if (pipSurfaceState.readyId.length > 0) {
      return pipSurfaceState.readyId;
    }
    try {
      return this.getXComponentSurfaceId();
    } catch (error) {
      return '';
    }
  }
}

export class PipBridge {
  private static instance: PipBridge | null = null;
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext | null = null;

  private pipController: PiPWindow.PiPController | null = null;
  private pipNode: FrameNode | null = null;
  private surfaceTracker: PipSurfaceTracker | null = null;
  /** 当前 controller 建窗时写入的 contentWidth/contentHeight：系统小窗比例由它决定，之后改不了。 */
  private controllerWidth: number = 0;
  private controllerHeight: number = 0;
  private player: media.AVPlayer | null = null;
  /**
   * 小窗会话世代：stop()/resetPip() 同步推进。所有跨 await 的流程（建控制器、
   * 预载、起播）在每个 await 之后都要核对世代，过期的流程必须自己清理干净，
   * 绝不能把新 controller/node 挂回来——否则「房间已关、切后台又自动起窗」。
   */
  private generation: number = 0;
  private surfacePollTimer: number = -1;
  private starting: boolean = false;
  /**
   * 最近一次请求要播的地址（prepare / start 同步写入）。
   *
   * 必须同步落地：切房间时前后两次 prepare 可能同时在飞，而系统随时可能在
   * 中途把窗口起起来。以前这个值在 `await ensureController()` 之后才写，
   * 慢的那次会覆盖快的那次，结果小窗里出的是上一个主播的流。
   */
  private desiredUrl: string = '';
  /** 小窗播放器当前实际在播的地址，用来判断窗口里的画面是不是上一个房间的流。 */
  private playingUrl: string = '';
  /** 播放器已经设好 url 的地址；预载过的播放器不用再 reset 重开一遍。 */
  private loadedUrl: string = '';
  /** 起播串行队列：同一个 AVPlayer 不能并发设 url / prepare / play。 */
  private playTask: Promise<void> | null = null;
  /** 预备请求的序号：只有最后一次请求有权改状态，过期请求直接放弃。 */
  private prepareSeq: number = 0;
  /** 预备请求串行队列，避免两次 prepare 交叉改 player / controller。 */
  private prepareChain: Promise<void> = Promise.resolve();
  /** 当前正在跑的预备请求，系统起窗时要等它落地再决定播哪条流。 */
  private inflightPrepare: Promise<void> | null = null;
  /** 控制器已建好、等待系统在切后台时自动起窗。 */
  private prepared: boolean = false;
  /** 小窗是否已经由系统起窗并在出画。 */
  private started: boolean = false;
  private autoStart: boolean = false;
  /** 应用级「固定静音」：小窗是另一条 AVPlayer，音量要由 Flutter 侧带过来。 */
  private muted: boolean = false;
  /** 上一次推给 Dart 的小窗状态：STARTED 与 start() 两路都会推，去重避免重复回调。 */
  private lastEmittedActive: boolean | null = null;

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

  private argBool(call: MethodCall, key: string): boolean {
    return this.argOf(call, key) === true;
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
      this.muted = this.argBool(call, 'muted');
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
      this.muted = this.argBool(call, 'muted');
      this.prepare(url, width, height).then((payload: Record<string, Object>) => {
        result.success(payload);
      }).catch((error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'prepare failed: %{public}s', error.message);
        result.success(this.failedPayload('prepare-error'));
      });
      return;
    }
    if (call.method === 'setMuted') {
      this.muted = this.argBool(call, 'muted');
      this.applyVolume();
      result.success(true);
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
    // 在飞的预备先落地，避免它和手动起窗各建一个 controller 互相覆盖。
    const pending = this.inflightPrepare;
    if (pending !== null) {
      try {
        await pending;
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'wait prepare before manual start failed: %{public}s', (error as BusinessError).message);
      }
    }
    if (this.pipController !== null && !this.prepared) {
      // 用户可能刚把上一个小窗关掉：STOPPED 之后这个 controller 的 surface 已经
      // 失效，复用它只会等到空 surfaceId 然后报失败。先彻底收掉，再重新建窗。
      // 已「前台预备」的控制器要留着 —— 它就是为了这次起窗建好的。
      await this.stop();
    }

    this.starting = true;
    // 手动起窗优先：让还在跑的预备请求立刻过期，并同步写入本次地址，
    // 保证 STARTED 回调看到的永远是这一条。
    this.prepareSeq++;
    this.desiredUrl = url;
    const gen: number = ++this.generation;
    try {
      this.prepared = false;
      const ensured: boolean = await this.ensureController(width, height, false, gen);
      if (!ensured || gen !== this.generation) {
        return this.failedPayload('stale');
      }
      await this.startWindow();
      hilog.info(DOMAIN, TAG, 'pip window started');
      if (gen !== this.generation) {
        return this.failedPayload('stopped');
      }
      // 窗口建好就立刻把应用收到后台：和「上滑自动进小窗」一样，系统马上走
      // 小窗过渡动画，而不是把暂停住的前台画面晾在房间里等播放器慢慢起播。
      // 起播在后台继续跑，起播完成后再补发 active 状态。
      await this.moveAppToBackground();
      if (gen !== this.generation) {
        return this.failedPayload('stopped');
      }
      await this.playIntoPipSurface(url, gen);
      if (gen !== this.generation) {
        // 起窗途中用户已经把窗口关了：别再报 active=true，否则 Dart 会把主播放器暂停住。
        hilog.info(DOMAIN, TAG, 'pip start finished after window stopped, drop active state');
        return this.failedPayload('stopped');
      }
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
  private prepare(url: string, width: number, height: number): Promise<Record<string, Object>> {
    if (url.length === 0) {
      return Promise.resolve(this.failedPayload('empty-url'));
    }
    if (!this.supported()) {
      return Promise.resolve(this.failedPayload('unsupported'));
    }
    // 同步落地最新地址与序号：慢的那次 prepare 不能覆盖这一次。
    const seq: number = ++this.prepareSeq;
    this.desiredUrl = url;
    const run: Promise<number> = this.prepareChain.then(() => this.applyPrepare(seq, url, width, height));
    // 队列自己吞掉异常，避免一次失败把后面的预备全堵住。
    this.prepareChain = run.then(() => {
    }, () => {
    });
    this.inflightPrepare = this.prepareChain;
    return run.then((mine: number): Record<string, Object> => {
      if (mine !== this.prepareSeq) {
        // 期间又来了更新的地址：这次结果没有意义，下一次请求会接手。
        return this.failedPayload('superseded');
      }
      hilog.info(DOMAIN, TAG, 'pip prepared (auto start on background) url=%{public}s', PipBridge.tail(url));
      return this.startedPayload();
    }).catch((error: BusinessError): Record<string, Object> => {
      hilog.error(DOMAIN, TAG, 'pip prepare failed code=%{public}d reason=%{public}s', error.code, error.message);
      return this.failedPayload('prepare-error');
    });
  }

  /** 返回本次请求最终持有的序号：调用方据此判断自己是否已被更新的请求取代。 */
  private async applyPrepare(seq: number, url: string, width: number, height: number): Promise<number> {
    let mine: number = seq;
    if (mine !== this.prepareSeq) {
      return mine;
    }
    // 上一次小窗的播放器还挂在同一个 surface 上时，绝不能带着旧流进入下一次
    // 自动起窗：系统起窗后只会看 desiredUrl，旧 player 会让窗口一直出上一个
    // 房间的画面。地址变了就先彻底收掉，再按新地址重新预备。
    if (this.player !== null && this.playingUrl !== url) {
      await this.stop();
      // stop() 会推进序号、清空地址：这一步之后由本次请求重新接管。
      mine = ++this.prepareSeq;
      this.desiredUrl = url;
    }
    if (mine !== this.prepareSeq) {
      return mine;
    }
    const gen: number = this.generation;
    const ensured: boolean = await this.ensureController(width, height, true, gen);
    if (!ensured || mine !== this.prepareSeq || gen !== this.generation) {
      // ensureController 已经自己清掉了过期的新控制器；这里不再写任何状态。
      return mine;
    }
    this.desiredUrl = url;
    this.prepared = true;
    if (this.started && this.playingUrl !== url) {
      // 系统已经把窗口起起来了（切后台比这次预备还快）：窗口里的画面必须
      // 当场换成当前房间，否则它会一直停在旧房间里，直到用户回到前台。
      hilog.info(DOMAIN, TAG, 'pip already started, switching stream to %{public}s', PipBridge.tail(url));
      await this.playIntoPipSurface(url, gen);
      return mine;
    }
    // 前台预载：把播放器先开到 initialized，起窗那一拍只差 surfaceId + prepare。
    await this.preload(url, gen);
    return mine;
  }

  /**
   * 前台静音预载一路流。
   *
   * 起窗到出画原本要等「surface 就绪 → 建 AVPlayer → 设 url → initialized →
   * prepare → play」，真机上这段黑窗 0.7–3.2s。前台还在播的时候先把 AVPlayer
   * 开到 initialized（DNS/TLS/播放列表解析都在这一步），起窗后就少一大截。
   *
   * 做成纯加法：surfaceId 前台拿不到就只开到 initialized，下一步照样能接上；
   * 任何失败都只记日志，不影响「预备好了、切后台能起窗」这个结论。
   */
  private async preload(url: string, gen: number): Promise<void> {
    if (url.length === 0 || this.started || gen !== this.generation) {
      return;
    }
    const t0: number = Date.now();
    try {
      if (this.player === null) {
        const created: media.AVPlayer = await media.createAVPlayer();
        if (gen !== this.generation) {
          // 建播放器期间小窗会话已经结束：不能把一个孤儿播放器挂到桥上来。
          created.release().catch((error: BusinessError) => {
            hilog.warn(DOMAIN, TAG, 'release stale player failed: %{public}s', error.message);
          });
          return;
        }
        this.player = created;
        this.bindPlayerEvents(created);
      }
      const player = this.player;
      if (player === null) {
        return;
      }
      if (this.loadedUrl !== url) {
        if (player.state !== 'idle') {
          this.loadedUrl = '';
          await player.reset();
          if (gen !== this.generation || this.player !== player) {
            return;
          }
        }
        player.url = url;
        this.loadedUrl = url;
      }
      await this.waitForState(player, 'initialized', gen);
      if (gen !== this.generation || this.player !== player) {
        return;
      }
      // 预载阶段不能带音量操作：initialized 上调 setVolume 会抛
      // 「Operate Not Permit」，那个异常会冒成 player error。
      hilog.info(DOMAIN, TAG, 'pip preloaded after %{public}d ms url=%{public}s',
        Date.now() - t0, PipBridge.tail(url));
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'pip preload failed: %{public}s', (error as BusinessError).message);
    }
  }

  /**
   * 播放器事件统一绑定：错误之外还要盯「第一帧」和「缓冲」。
   *
   * 起窗后画面会静止 1–3s 才动，是这条流的第一帧来得晚（native 侧重新连流、
   * 等首个关键帧），还是系统起窗后还盖着快照窗？只有 first frame 的落点能分辨：
   * 它早于可见的静止结束，就说明卡在系统合成；晚于静止结束，就是等在缓冲。
   */
  private bindPlayerEvents(player: media.AVPlayer): void {
    const born: number = Date.now();
    player.on('error', (error: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'player error: %{public}s', error.message);
      this.emitState(false, 'player-error');
    });
    player.on('startRenderFrame', () => {
      hilog.info(DOMAIN, TAG, 'pip first frame after %{public}d ms url=%{public}s',
        Date.now() - born, PipBridge.tail(this.playingUrl.length > 0 ? this.playingUrl : this.loadedUrl));
    });
    // bufferingUpdate 里 BUFFERING_PERCENT 是每隔几毫秒刷一次的高频事件，
    // 逐条打日志本身就会把起播这几百毫秒搅慢，只在「进/出缓冲」这种状态切换上打。
    let lastStall: boolean = false;
    player.on('bufferingUpdate', (infoType: media.BufferingInfoType, value: number) => {
      if (infoType !== media.BufferingInfoType.BUFFERING_END &&
        infoType !== media.BufferingInfoType.BUFFERING_START) {
        return;
      }
      const stalled: boolean = infoType === media.BufferingInfoType.BUFFERING_START;
      if (stalled === lastStall) {
        return;
      }
      lastStall = stalled;
      hilog.info(DOMAIN, TAG, 'pip %{public}s buffering', stalled ? 'enter' : 'leave');
    });
  }

  /** 日志里只打地址尾部：完整签名地址又长又敏感。 */
  private static tail(url: string): string {
    return url.length <= 24 ? url : `...${url.substring(url.length - 24)}`;
  }

  /** 建节点 + 控制器；autoStart 决定切后台时是否由系统自动起窗。 */
  private async ensureController(width: number, height: number, autoStart: boolean, gen: number): Promise<boolean> {
    if (gen !== this.generation) {
      return false;
    }
    if (this.pipController !== null) {
      if (!this.started && this.shouldReshapeController(width, height)) {
        // 首帧真实尺寸晚于首次 prepare 才到时，第一次建窗用的是兜底比例（16:9），
        // 同一个竖屏直播间会因此有时横屏小窗、有时竖屏小窗。窗口比例建完就改不了，
        // 只能把还没起窗的预备控制器收掉、按最新比例重建。
        hilog.info(DOMAIN, TAG, 'pip reshape prepared controller %{public}dx%{public}d -> %{public}dx%{public}d',
          this.controllerWidth, this.controllerHeight, width, height);
        this.discardPreparedController();
      } else {
        if (autoStart !== this.autoStart) {
          try {
            this.pipController.setAutoStartEnabled(autoStart);
            this.autoStart = autoStart;
          } catch (error) {
            hilog.warn(DOMAIN, TAG, 'setAutoStartEnabled failed: %{public}s', (error as BusinessError).message);
          }
        }
        return true;
      }
    }
    if (this.context === null) {
      return false;
    }
    const mainWindow = await window.getLastWindow(this.context as Context);
    if (gen !== this.generation) {
      // 等窗口这一拍里 stop()/resetPip() 已经发生：不要再造新节点和控制器。
      return false;
    }
    const uiContext: UIContext = mainWindow.getUIContext();
    const tracker: PipSurfaceTracker = new PipSurfaceTracker();
    const options: XComponentOptions = {
      // PiP 只接受 SURFACE 型 XComponent；TEXTURE 型（Flutter 整体画面）无法迁移。
      type: XComponentType.SURFACE,
      controller: tracker
    };
    const node: FrameNode = typeNode.createNode(uiContext, 'XComponent', options) as FrameNode;
    const config: PiPWindow.PiPConfiguration = {
      context: this.context as Context,
      componentController: tracker,
      templateType: PiPWindow.PiPTemplateType.VIDEO_LIVE,
      contentWidth: width,
      contentHeight: height,
      controlGroups: [
        PiPWindow.VideoLiveControlGroup.VIDEO_PLAY_PAUSE,
        PiPWindow.VideoLiveControlGroup.MUTE_SWITCH
      ]
    };
    let controller: PiPWindow.PiPController;
    try {
      controller = await PiPWindow.create(config, node as typeNode.XComponent);
    } catch (error) {
      this.disposeStaleNode(node);
      const err = error as BusinessError;
      throw new PipBusinessError(err.code, err.message);
    }
    if (gen !== this.generation) {
      // 创建期间小窗会话已经结束（STOPPED/stop/exitPip）：这个 controller
      // 绝不能挂回 this.pipController，也不能开着 autoStart——否则它会变成
      // 无人释放的僵尸控制器，房间都关了、下次切后台系统还会用它起窗。
      hilog.info(DOMAIN, TAG, 'pip controller created after session end, disposing stale controller');
      this.disposeStaleController(controller, node);
      return false;
    }
    this.surfaceTracker = tracker;
    this.pipNode = node;
    this.pipController = controller;
    this.controllerWidth = width;
    this.controllerHeight = height;
    this.bindPipEvents(controller);
    this.autoStart = autoStart;
    try {
      controller.setAutoStartEnabled(autoStart);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'setAutoStartEnabled failed: %{public}s', (error as BusinessError).message);
    }
    return true;
  }

  /** 请求比例和当前已建 window 的比例是否已经差到需要重建（2% 阈值）。 */
  private shouldReshapeController(width: number, height: number): boolean {
    if (this.controllerWidth <= 0 || this.controllerHeight <= 0 || width <= 0 || height <= 0) {
      return false;
    }
    const current: number = this.controllerWidth / this.controllerHeight;
    const wanted: number = width / height;
    return Math.abs(wanted - current) / current > 0.02;
  }

  /** 收掉还没起窗的预备控制器（窗口比例不对时重建用），保留预载的 player。 */
  private discardPreparedController(): void {
    const controller = this.pipController;
    this.pipController = null;
    if (controller !== null) {
      try {
        controller.setAutoStartEnabled(false);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'discard setAutoStartEnabled(false) failed: %{public}s', (error as BusinessError).message);
      }
      try {
        controller.off('stateChange');
        controller.off('controlEvent');
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'discard off event failed: %{public}s', (error as BusinessError).message);
      }
    }
    this.releaseWindow();
    this.prepared = false;
    this.autoStart = false;
    this.controllerWidth = 0;
    this.controllerHeight = 0;
  }

  private disposeStaleNode(node: FrameNode): void {
    try {
      node.dispose();
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'dispose stale node failed: %{public}s', (error as BusinessError).message);
    }
  }

  private disposeStaleController(controller: PiPWindow.PiPController, node: FrameNode): void {
    try {
      controller.setAutoStartEnabled(false);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'stale setAutoStartEnabled failed: %{public}s', (error as BusinessError).message);
    }
    try {
      controller.off('stateChange');
      controller.off('controlEvent');
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'stale off event failed: %{public}s', (error as BusinessError).message);
    }
    this.disposeStaleNode(node);
  }

  /** 把小窗起窗后的应用收进后台，让桌面 + 小窗接管画面。 */
  private async moveAppToBackground(): Promise<void> {
    const context = this.context;
    if (context === null) {
      return;
    }
    try {
      await context.moveAbilityToBackground();
      hilog.info(DOMAIN, TAG, 'app moved to background for pip');
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'moveAbilityToBackground failed: %{public}s', (error as BusinessError).message);
    }
  }

  /** 主动起窗（用户点画中画按钮）：必须在前台调用，后台调用会返回 1300013。 */
  private async startWindow(): Promise<void> {
    const controller = this.pipController;
    if (controller === null) {
      throw new Error('pip controller missing');
    }
    // 手动起窗不一定先收到 ABOUT_TO_START：起窗前先丢掉前台预备阶段的旧 surface 记录。
    this.surfaceTracker?.arm();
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
      if (this.pipController !== controller) {
        // 已经被 resetPip/stop 摘掉的旧 controller：它的事件与当前会话无关。
        return;
      }
      hilog.info(DOMAIN, TAG, 'pip state=%{public}d reason=%{public}s', state, reason);
      if (state === PiPWindow.PiPState.ABOUT_TO_START) {
        // 系统刚决定起窗、还没把节点搬进小窗：从现在起只认本轮重建/改尺寸后的 surface。
        this.surfaceTracker?.arm();
        return;
      }
      if (state === PiPWindow.PiPState.STARTED) {
        this.started = true;
        this.prepared = false;
        this.handleStarted(controller);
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
      if (this.pipController !== controller) {
        return;
      }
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

  /**
   * 系统把小窗起起来了：把 surface 交给原生播放器出画。
   *
   * 关键在「先等在飞的预备落地，再决定播哪条流」：切房间之后用户可能立刻
   * 上滑退后台，这时系统起窗比 Dart 侧那次 prepare 还早，窗口里只有上一个
   * 主播的旧流。等 prepare 收尾后 desiredUrl 已是当前房间，这里再换流，
   * 小窗就不会停在旧画面上。
   */
  private async handleStarted(controller: PiPWindow.PiPController): Promise<void> {
    const token: number = this.generation;
    const pending = this.inflightPrepare;
    if (pending !== null) {
      try {
        await pending;
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'wait prepare before play failed: %{public}s', (error as BusinessError).message);
      }
    }
    if (token !== this.generation || this.pipController !== controller || !this.started) {
      // 等预备/换流的这段时间里小窗已经被用户关掉了：不要再上报 active=true，
      // 否则 Dart 会以为还在小窗里，把主播放器暂停在「让声」状态。
      hilog.info(DOMAIN, TAG, 'pip start abandoned after window stopped');
      return;
    }
    const url: string = this.desiredUrl;
    hilog.info(DOMAIN, TAG, 'pip started, desired=%{public}s playing=%{public}s',
      PipBridge.tail(url), PipBridge.tail(this.playingUrl));
    if (url.length === 0) {
      this.emitState(true, 'started-no-url');
      return;
    }
    if (this.player !== null && this.playingUrl === url) {
      this.emitState(true, 'started');
      return;
    }
    try {
      await this.playIntoPipSurface(url, token);
      if (token !== this.generation || this.pipController !== controller || !this.started) {
        hilog.info(DOMAIN, TAG, 'pip play finished after window stopped, drop active state');
        return;
      }
      this.emitState(true, 'started');
    } catch (error) {
      if (token !== this.generation || this.pipController !== controller || !this.started) {
        // 失败是因为小窗已经被关掉：STOPPED 已经报过 false，这里不能再盖一次。
        return;
      }
      hilog.error(DOMAIN, TAG, 'auto pip play failed: %{public}s', (error as BusinessError).message);
      this.emitState(false, 'player-error');
    }
  }

  private setMuted(muted: boolean): void {
    this.muted = muted;
    this.applyVolume();
  }

  /** 把「固定静音」落到小窗播放器：音量直接给 0，不动系统媒体音量。 */
  private applyVolume(): void {
    const player = this.player;
    if (player === null) {
      return;
    }
    // AVPlayer 只在 prepared 之后才接受音量：在 idle/initialized 上调会抛
    // 「Operate Not Permit」，那个异常还会按 player error 冒到 stateChange 上，
    // 看起来就像小窗起窗失败。
    const state: string = player.state;
    if (state !== 'prepared' && state !== 'playing' && state !== 'paused' && state !== 'completed') {
      return;
    }
    try {
      player.setVolume(this.muted ? 0 : 1);
      hilog.info(DOMAIN, TAG, 'pip volume muted=%{public}s', this.muted ? 'true' : 'false');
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

  /** 把画面交给小窗 AVPlayer。
   *
   * 串行化：STARTED 回调与 `start()` 的兜底可能在同一拍都要求起播，对同一个
   * AVPlayer 并发「设 url → prepare → play」会撞上
   * 「current state is initialized, unsupport set url」。这里排成一条队列，
   * 后到的请求等前一条跑完再决定要不要换流。
   */
  private playIntoPipSurface(url: string, gen: number): Promise<void> {
    if (url.length === 0) {
      return Promise.resolve();
    }
    const previous: Promise<void> = this.playTask === null ? Promise.resolve() : this.playTask;
    const next: Promise<void> = previous.then(() => this.playUrlIntoSurface(url, gen));
    // 队列自身不吞错，但也不让一次失败挡住下一条：调用方各自处理 rejection。
    this.playTask = next.then(() => {
    }, () => {
    });
    return next;
  }

  /** 等小窗 surface 就绪后再把画面交给 AVPlayer；系统起窗是异步的。 */
  private async playUrlIntoSurface(url: string, gen: number): Promise<void> {
    const t0: number = Date.now();
    if (gen !== this.generation || url !== this.desiredUrl) {
      hilog.info(DOMAIN, TAG, 'pip drop stale play request %{public}s', PipBridge.tail(url));
      return;
    }
    const current = this.player;
    if (current !== null && this.playingUrl === url &&
        (current.state === 'playing' || current.state === 'prepared' || current.state === 'initialized')) {
      // 已经在播同一条流：重复设 url 只会报错，也没有换流的必要。
      return;
    }
    const surfaceId: string = await this.waitSurfaceId(gen);
    if (gen !== this.generation || url !== this.desiredUrl) {
      // 等 surface 的这一段里小窗会话结束了或地址变了（切房间/关小窗）：
      // 不要再用旧会话的 surface / 旧地址去起播。
      hilog.info(DOMAIN, TAG, 'pip drop play request after surface wait %{public}s', PipBridge.tail(url));
      return;
    }
    if (surfaceId.length === 0) {
      throw new Error('surface-not-ready');
    }
    hilog.info(DOMAIN, TAG, 'pip surface ready after %{public}d ms', Date.now() - t0);
    if (this.player === null) {
      const created: media.AVPlayer = await media.createAVPlayer();
      if (gen !== this.generation) {
        created.release().catch((error: BusinessError) => {
          hilog.warn(DOMAIN, TAG, 'release stale player failed: %{public}s', error.message);
        });
        return;
      }
      this.player = created;
      this.bindPlayerEvents(created);
    }
    const player = this.player;
    if (player === null) {
      return;
    }
    // 预载过的播放器（url 已设好、已到 initialized）直接接上 surface，
    // 不再 reset 重开一遍，这一段正是起窗黑窗的主要来源。
    if (this.loadedUrl !== url) {
      if (player.state !== 'idle') {
        this.playingUrl = '';
        this.loadedUrl = '';
        await player.reset();
        if (gen !== this.generation || this.player !== player) {
          return;
        }
      }
      // 顺序有硬约束：surfaceId 只能在 initialized 状态赋值，而 idle → initialized
      // 是设置 url 之后由系统异步推进的，必须等状态真正到位再赋值。
      player.url = url;
      this.loadedUrl = url;
      await this.waitForState(player, 'initialized', gen);
      if (gen !== this.generation || this.player !== player || url !== this.desiredUrl) {
        return;
      }
    }
    hilog.info(DOMAIN, TAG, 'pip initialized after %{public}d ms', Date.now() - t0);
    if (player.state !== 'initialized' && player.state !== 'prepared') {
      throw new Error(`player not ready for surface, state=${player.state}`);
    }
    player.surfaceId = surfaceId;
    if (player.state !== 'prepared') {
      await player.prepare();
      // prepare 也是异步推进到 prepared；不等就直接 play 会报
      // 「current state is initialized, play only supports prepared」。
      await this.waitForState(player, 'prepared', gen);
    }
    if (gen !== this.generation || this.player !== player) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'pip prepared after %{public}d ms', Date.now() - t0);
    if (player.state !== 'prepared') {
      throw new Error(`player not prepared, state=${player.state}`);
    }
    // prepared 之后才允许调音量：固定静音要从第一拍就成立，不能等 play() 返回。
    this.applyVolume();
    await player.play();
    if (gen !== this.generation || this.player !== player) {
      return;
    }
    this.playingUrl = url;
    // 部分机型在 play() 之后会把音量重置回 1，起播后再落一次。
    this.applyVolume();
    hilog.info(DOMAIN, TAG, 'pip player playing after %{public}d ms', Date.now() - t0);
  }

  /** AVPlayer 的状态推进是异步的；surfaceId 只能在 initialized 之后赋值。 */
  private waitForState(player: media.AVPlayer, expected: string, gen: number): Promise<void> {
    if (player.state === expected) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve: () => void) => {
      let waited: number = 0;
      const timer: number = setInterval(() => {
        waited += SURFACE_POLL_INTERVAL_MS;
        const stale: boolean = gen !== this.generation || this.player !== player;
        if (player.state === expected || stale || waited >= SURFACE_POLL_TIMEOUT_MS) {
          clearInterval(timer);
          if (player.state !== expected && !stale) {
            hilog.warn(DOMAIN, TAG, 'state wait timeout, state=%{public}s', player.state);
          }
          resolve();
        }
      }, SURFACE_POLL_INTERVAL_MS);
    });
  }

  /**
   * 等本轮小窗真正可用的 surface。
   *
   * 不能一看到 `getXComponentSurfaceId()` 非空就返回：prepare 阶段节点在前台
   * 建好，那时拿到的 surface 可能还没搬进小窗/尺寸为 0，甚至起窗时已经被
   * 销毁重建；把 AVPlayer 挂到这种 surface 上解码就是「小窗花屏」。现在只认
   * XComponentController 回调里「本轮起窗后创建并完成布局」的 surface。
   */
  private waitSurfaceId(gen: number): Promise<string> {
    return new Promise<string>((resolve: (value: string) => void) => {
      let waited: number = 0;
      let settled: boolean = false;
      const finish = (id: string): void => {
        if (settled) {
          return;
        }
        settled = true;
        this.clearSurfacePoll();
        resolve(id);
      };
      const tryAccept = (allowFallback: boolean): boolean => {
        if (gen !== this.generation) {
          // 会话已被 stop/reset 作废：结束等待，让 playTask 不会永远卡在这里。
          finish('');
          return true;
        }
        const tracker = this.surfaceTracker;
        if (tracker === null) {
          return false;
        }
        const ready: string = tracker.readySurfaceId();
        if (ready.length > 0) {
          finish(ready);
          return true;
        }
        if (allowFallback) {
          const fallback: string = tracker.fallbackSurfaceId();
          if (fallback.length > 0) {
            finish(fallback);
            return true;
          }
        }
        return false;
      };
      if (tryAccept(false)) {
        return;
      }
      this.clearSurfacePoll();
      this.surfacePollTimer = setInterval(() => {
        waited += SURFACE_POLL_INTERVAL_MS;
        if (tryAccept(waited >= SURFACE_READY_FALLBACK_MS)) {
          return;
        }
        if (waited >= SURFACE_POLL_TIMEOUT_MS) {
          const tracker = this.surfaceTracker;
          finish(tracker === null ? '' : tracker.fallbackSurfaceId());
        }
      }, SURFACE_POLL_INTERVAL_MS);
    });
  }

  private clearSurfacePoll(): void {
    if (this.surfacePollTimer >= 0) {
      clearInterval(this.surfacePollTimer);
      this.surfacePollTimer = -1;
    }
  }

  private async stop(): Promise<void> {
    // 先同步推进世代、清掉预备态：这一步之后所有在飞的 ensureController /
    // preload / play 都会在下一个 await 检查点自行放弃并清理，不会再往
    // 桥里挂新 controller 或打开 autoStart。
    const token: number = ++this.generation;
    this.prepareSeq++;
    this.desiredUrl = '';
    this.prepared = false;
    this.started = false;
    this.autoStart = false;
    const controller = this.pipController;
    if (controller !== null) {
      // 先关「切后台自动起窗」再关窗：只 stopPiP 不关这个开关，系统在后台
      // 仍会自己起一个没有内容的空窗口（白屏），退出直播间后切后台就是它。
      try {
        controller.setAutoStartEnabled(false);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'setAutoStartEnabled(false) failed: %{public}s', (error as BusinessError).message);
      }
      try {
        await controller.stopPiP();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'stopPiP failed: %{public}s', (error as BusinessError).message);
      }
    }
    if (token !== this.generation) {
      // await stopPiP 期间 STOPPED 回调已经 resetPip（或又开始了新一轮会话）：
      // 只收拾自己这一代，别误清后来者。
      return;
    }
    if (this.pipController === controller) {
      this.resetPip();
    }
  }

  /** 丢掉当前小窗的一切引用：controller、监听、原生播放道、渲染节点。 */
  private resetPip(): void {
    // 推进世代：在飞的建控制器/预载/起播流程从这一刻起全部过期。
    this.generation++;
    this.releasePlayer();
    // 注意：这里不能直接 clearSurfacePoll() 把定时器清掉——正在等 surface 的
    // Promise 会因为再也等不到回调而永远挂起，堵死后续所有 playTask。轮询
    // 自己会在下一拍看到 generation 变化后 resolve('') 并清掉定时器。
    const controller = this.pipController;
    this.pipController = null;
    if (controller !== null) {
      try {
        // 引用丢掉之后这个开关就没机会关掉了，下一次系统起窗也拦不住。
        controller.setAutoStartEnabled(false);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'reset auto start failed: %{public}s', (error as BusinessError).message);
      }
      try {
        controller.off('stateChange');
        controller.off('controlEvent');
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'off event failed: %{public}s', (error as BusinessError).message);
      }
    }
    // 预备态一并清空：留着上一次的地址，下一轮自动起窗就会拿它去起播。
    // 序号也要推进：正在飞的预备请求从这一刻起就算过期，不能再把地址写回来。
    this.prepareSeq++;
    this.desiredUrl = '';
    this.prepared = false;
    this.started = false;
    this.autoStart = false;
    this.controllerWidth = 0;
    this.controllerHeight = 0;
    this.playingUrl = '';
    this.loadedUrl = '';
    this.lastEmittedActive = null;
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
    const tracker = this.surfaceTracker;
    this.surfaceTracker = null;
    if (tracker !== null) {
      tracker.disarm();
    }
    const node = this.pipNode;
    this.pipNode = null;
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
    if (this.lastEmittedActive === active) {
      // STARTED 回调与 start() 的兜底会各推一次同一个状态，Dart 侧要的是「变化」。
      return;
    }
    this.lastEmittedActive = active;
    const payload: Record<string, Object> = {};
    payload['active'] = active;
    payload['reason'] = reason;
    channel.invokeMethod('onStateChange', payload);
  }
}