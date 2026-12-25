# Angel Live 插件支持（livepool 侧）

这个模块把 Angel Live（上游 LiveParse）的插件包接进 livepool，让插件平台和内置平台
一样出现在列表、搜索、播放、收藏里。

## 边界

- 只新增，不改内置适配器：`lib/shared/platforms/*` 一行不动。
- 插件站点 id 统一是 `angel_<pluginId>`。内置的 `bilibili` 和插件的 `bilibili` 是两套
  实现，靠 id 区分，收藏/历史/录制不会串。
- 模块内部分四层，依赖单向向下：

```
model/     插件清单与返回数据模型（纯 Dart，dart:io / dart:convert）
install/   本地插件仓库：扫描、校验、删除（纯 Dart）
runtime/   JS 引擎接口、宿主契约、bootstrap.js、HTTP/WS 实现、引擎与装配
site/      PluginLiveSite（含插件弹幕 PluginDanmaku）
```

`model` 和 `install` 刻意不依赖 Flutter，`tool/angel/angel_plugin_audit.dart` 可以脱离
Flutter 环境直接跑，用来批量体检插件包。

## 宿主契约

插件只有两类宿主能力：

1. **同步**：`Host.crypto.md5`、`Host.crypto.base64Decode`、`Host.session.getCookieHeader`、
   `Host.time.nowMillis`、`Host.runtime.inflateZlib / inflateGzip / decompressGzip`、
   `Host.runtime.loadBuiltinScript`、`Host.capabilities.*`、`Host.raise / makeError`。
   这些全部在 `bootstrap.js` 里就地实现——因为插件在普通函数里同步调用它们，Dart 无法
   同步重入 JS 上下文。需要宿主提供状态的部分（cookie、能力位、预加载清单）由 Dart 通过
   `__lpSetSession` / `__lpSetCapabilities` / `__lpSetPreloads` 预先注入。
2. **异步**：`Host.http.request`、`Host.ws.open / send / close`、
   `Host.session.seedTransactionCookies`、`Host.log`。走 Promise，由 `AngelHostDelegate`
   在 Dart 侧实现，结果通过 `__lpSettle` 回填。

新增能力时先确认插件里真的有调用点，再决定放哪一侧。

`Host.http.request` 有两种入参形态，宿主必须都认：

- 扁平：`{url, method, headers, timeout, body, followRedirects}`
- 登录助手包装：`{platformId, authMode, transactionId, request:{...}}`

`authMode` 决定 Cookie 策略：`none` 匿名、`platform_cookie` 用平台会话罐、
`login_transaction` 用登录事务临时罐（[AngelTransactionJar]，与平台 Cookie 隔离，
响应里的 `Set-Cookie` 会回灌进罐）。
bilibili 插件的取流、扫码、状态检查全部走第二种形态。

## 与 livepool 的接入点（已经改完，只动了 4 处）

1. `sites.dart` 的 `isSupported` / `logoForId` / `of` / `supportSites`：加 `angel_` 前缀分支，
   插件站点不在常量表里，走 `AngelPluginCatalog` 查询。
2. `FavoriteRoomController`：平台列表归一化原来只认静态 `supportedSiteIds`，会把插件站点
   过滤掉；改成 `Sites.isSupported`，并在启动扫描后 `addRuntimeSites` 把插件站点补进列表。
2. 图标：插件图标暂时统一给 `assets/images/logo.png`，等 `PlatformLogoAsset` 支持文件路径
   后再换成 `plugin.iconPath()`。

播放侧不用改：插件返回的 `userAgent` / `headers` 直接写进 `LiveRoom.httpHeaders`。

启动流程只加了一处：`AppInitializer` 里 `await _startAngelPlugins()`——扫
`AppPathManager.angelPluginsDir`（`AppData/../ANGEL_PLUGINS`）并注册站点。JS 引擎是
懒创建的，扫描本身只读 manifest。

## 引擎

鸿蒙版的 `runtime/angel_webview_js_engine.dart` 使用项目已集成的 headless WebView，
避免引入没有 OHOS 原生实现的 `flutter_js`。每个首次使用的插件按需创建独立 JS 会话；
Dart 与脚本通过 WebView JavaScript handler 异步通信，保留参考实现的两个通道：

- `angelHostCall`：`[id, method, argsJson]`，宿主处理完用 `__lpSettle` 回填；
- `angelEngineResolve`：`[token, ok, payloadJson]`，插件导出函数返回/抛错。

WebView 自行推进 Promise 微任务；插件脚本仍在入口调用前按 manifest 顺序预加载。

## 里程碑

- M1（已完成）：manifest 解析、本地扫描、宿主契约、bootstrap.js、HTTP 桥、包体检脚本。
- M2（已完成）：`AngelPluginLiveSite` 接 `getCategories / getRooms / search /
  getRoomDetail / getPlayback`，`AngelPluginCatalog` 注册表，`Sites` 四处接入，
  `test/plugins/angel/plugin_live_site_test.dart` 覆盖分类、房间、状态、清晰度、多 CDN。
- M2.5（鸿蒙适配）：headless WebView JS 引擎、`AngelHostDelegateImpl`（HTTP + WS）、
  `AngelPluginRuntime`（扫描→注册、懒启动、失败隔离）和启动装配。
- M3（已完成）：插件弹幕。`PluginDanmaku` 复刻 Angel Live 的驱动协议：
  `getDanmaku` 拿 transport → 宿主建 WS → `createDanmakuSession` → `onDanmakuOpen /
  onDanmakuFrame / onDanmakuTick`，插件回 `writes` 和 `messages`；宿主只负责发帧和
  把 `{nickname, text, color, segments/image}` 翻成 `LiveMessage`。
- M3.5（已完成）：安装、图标与管理入口。`PluginInstaller` 支持 ZIP（校验 manifest、防目录穿越、
  按 `<pluginId>/<version>/` 落盘），`AngelPluginRuntime.installZip / uninstall` 装完
  即重扫；插件自带图标经 `PlatformLogoAsset` 的 `Image.file` 分支显示。管理页在
  「设置 → 平台显示与授权 → Angel 插件」（`/angel_plugins`），能看版本、装 ZIP、删插件。
- M4（已完成）：Cookie 与登录。两条路都覆盖：
  1. `AngelCookieBridge` 把应用里已登录的平台 Cookie 交给插件（`platform_cookie` 与
     `Host.session.getCookieHeader`），插件自己登录过的 Cookie 优先；
  2. 管理页「登录」：有 `loginChallenge` 走 `AngelQrLoginPage`（二维码 + 轮询），
     否则/回退走 `AngelLoginPage`（官方网页登录 + 按 `cookieDomains` 抓 Cookie）。
  `AngelTransactionJar` 实现了 `login_transaction` 独立 Cookie 罐和
  `session.seedTransactionCookies`，扫码确认后的 `Set-Cookie` 落成 `angelCookie_<pluginId>`。
  实测 bilibili：`createLoginChallenge` 返回真实二维码内容，轮询 `waiting`，取消正常。
- M5（已完成，除插件源）：ZIP 安装 / 删除、插件图标、管理页、登录入口。
- 平台显隐统一由「平台显示」页管理，Angel 插件页不再提供停用开关（旧数据
  `angelPluginEnabled_<id>` 仍保留在备份里，但不再使插件从平台集合消失）。
- M6（基本完成）：启用/停用（`angelPluginEnabled_<id>`，停用只影响平台列表，登录态
  保留）、直链 ZIP 安装、语义化版本排序、显式版本槽与回滚（最多留两份，
  `angelPluginVersion_<id>` 锁定旧版；管理页点插件选版本）、**在线插件源**
  （`https://plugins.carsonn.works` 的 `/s/<key>.json` 安装源 / 站点根目录的
  `/api/plugins` 目录 / `angellive://install-source` 深链）、**SHA-256 校验**。
  未做：同名平台的内置/插件二选一。

## 在线插件源（2026-12 更新）

官方源 `https://plugins.carsonn.works` 已下线：域名 `carsonn.works` 于 2026-12-08 到期，
`plugins` / `www` / `api` / `cdn` 各子域现在统一解析到 `91.195.240.94`（Sedo 域名停放），
安装源与 `/api/plugins` 目录接口一起失效，没有可用的新地址。当前改用社区仍在维护的替代源，
内置清单见 `lib/plugins/angel/install/recommended_sources.dart`（管理页「推荐插件源」直接点选）。

- 下线源按域名识别，清单在 `lib/plugins/angel/install/retired_sources.dart`：已配置的
  旧地址在「已配置的插件源」里显示为「官方源 · carsonn.works（已下线）」并附下线原因，
  点它只给提示、不再发请求；手动把该域名填进输入框时，「读取」按钮直接禁用。
  命中判定只看域名（含子域），覆盖当年 `/s/<key>.json` 与站点根两种入口；只写 key 的裸短链
  和 `angellive://install-source?source=<key>` 深链也一并按失效处理（短链要靠官方站点展开）。

- 源 JSON 统一为 `plugins[].zipURL / zipURLs` 结构：`zipURL` / `zipURLs` 是安装包
  直链，`sha256` 用于下载后校验。
- `AngelRemoteSource.load` 支持镜像回退：GitHub 原始地址按 jsDelivr →
  `gh-proxy.com` / `edgeone.gh-proxy.org` / `hk.gh-proxy.org` 的顺序重试（`ghfast.top`
  已失效）；推荐源里 GitHub Pages 的分发地址另带 jsDelivr 备用。
- 源里 `zipURLs` 中以 `ghfast.top/` 开头的残留地址会自动去掉前缀；ZIP 下载同样走
  `AngelRemoteSource.downloadCandidates` 展开镜像，逐个候选尝试下载与校验。
- 推荐源已去掉 Stripchat（shi113）、小平台合集 · stripchat 与 twitcher，Stripchat 使用
  内置 `stripchat-1.1.6.zip`；它不随启动自动安装（`BundledAngelPlugins.manualInstallPluginIds`），
  只在「内置插件包」里默认未勾选，由用户手动勾选后再装。
- 来秀（laixiu）上游 1.2.0 使用的登录版接口已关闭（返回「该账号被登出，需要重新登录」），
  不再放进推荐源；改为随 App 内置修复版 `assets/angellive_plugins/laixiu-1.2.1.zip`
  （列表走 `getBannerAndLiveHot/v2` guest 接口、取流走 `getPlayUrlGuest`、每请求重新签名，免登录）。
- 小心心直播（`xiaoxinxin`）与来秀直播（`laixiu`）仍是内置插件，但允许删除：插件
  管理页可正常删除；插件源页的「内置插件包」用勾选框表示是否已安装，取消勾选即卸载
  （会写 `angelBundled_*` 标记，重启后不自动补装），再勾选则从内置 ZIP 重新安装。
- 管理页「在线插件源」接受：安装源 JSON（`…/plugins.json`）、站点根地址、
  完整 `angellive://install-source?source=<完整 URL>` 深链。读取成功的地址会存进
  `angelPluginSources`（最多 20 条，新的在前），下次打开直接点选，也可以逐条删除。
  下载后先校验 SHA-256，再走本地 ZIP 同一套安装流程。

## 鸿蒙运行边界

此移植版复用应用现有的 `flutter_inappwebview_ohos`，插件 JS 在本地空白页面运行；
HTTP 和 WebSocket 请求由 Dart 宿主处理。JS 引擎在用户首次打开插件平台时懒启动，
扫描本地插件目录只读取 manifest，不会在应用启动时创建 WebView。

## 还没接的

- 同名平台二选一：内置 bilibili/douyu/huya/douyin/ks/yy/cc 与插件站点目前并列存在，
  靠启用开关手动取舍，没有「同名时优先用插件」的自动策略。
- 鸿蒙真机回归：当前变更尚未在设备上验证插件安装、登录、弹幕和直播播放。

## 已知取舍

- WebView 提供标准 JavaScript 定时器；弹幕保活仍由宿主按 `onDanmakuTick` 的 `timer` 驱动。
- `Host.http.request` 的响应同时给 `bodyText` 和 `bodyBase64`，请求支持 `body` 和
  `bodyBase64`（虎牙 WUP 这类二进制协议必须走后者，否则对端拿空 body 一直挂着）。
- `Host.runtime.loadBuiltinScript` 无法同步读文件，只能由宿主在入口脚本之前把
  `manifest.preloadScripts` 全部执行完，函数退化成「确认已预加载」。
- zlib/gzip 解压依赖插件预加载的 `fflate`；没预加载的插件会在用到时报 `UNSUPPORTED`。
- 能力位按 manifest 与 `bootstrap.js` 注入：`loginTransaction=true`、
  `loginChallengeProtocol=1`；插件仍会检查宿主能力位决定走不走登录事务。
