# LivePool 四模块实现方案与实施计划

> [!NOTE]
> 本文档已归档（2026-12-24）：文中描述的 `lib/domains/video/` 独立视频模块与 TVBox 订阅实现未在当前代码库中保留，仅作历史记录，不再作为实施或验收依据。

日期：2026-12-10
更新：2026-12-14
目标仓库：`/Users/2y/Desktop/AI/LivePool`
范围：TVBox JSON 订阅、独立视频播放模块、浏览器模块、网页收藏
状态：代码主体已落地，设备验收与交付记录待完成；视频页面已按设计稿重构

---

## 0. 范围与硬约束

### 本次做
1. TVBox JSON 订阅地址导入与解析
2. 独立的视频播放模块（订阅源里的点播内容）
3. 浏览器模块（打开网页）
4. 网页收藏（增删改查、分组）

### 本次不做（明确排除）
- ~~**JS.md5 / 远端脚本执行**~~：原计划排除，后按用户要求改为**受限脚本沙箱**，见 §9。约束为：只用 1×1 离屏 WebView，不落任何 UI；脚本的所有网络请求必须经同源 `/__catvod_req` 桥回 Dart，由 Dio 发出并统一 20s 超时；单次刷新最多 3 个分类 / 24 次详情 / 120 个条目 / 60s 总超时。不做任意页面导航与文件访问。
- **底部导航加项**：需同步改 `HomeMenu` 枚举、`AppSettingsController.normalizeMenuIds/toggleMenuVisibility`、原生 `GlassNavBar.ets`，还会被 pinned 逻辑钉回末位。改用独立路由 + "我的"页入口。
- **让 IPTV 的 Drift 数据库在鸿蒙可用**：改动面过大。新数据一律走 Hive。

### 必须在设计里绕开的现状
| 约束 | 证据 | 后果 |
|---|---|---|
| 鸿蒙跳过 Drift 注册 | `lib/app/bootstrap/initial_services.dart:128-133` | `IptvImportManager` 的 `Get.find<DbService>()`（:188/:236/:313）在鸿蒙必崩。TVBox 订阅**不能**复用它 |
| 鸿蒙未注册 FilePicker | `ohos/entry/src/main/ets/plugins/GeneratedPluginRegistrant.ets:20-28` | 只做 URL 导入，本地文件导入入口在鸿蒙隐藏 |
| 鸿蒙只有 AvPlayer | `lib/core/player/kernel/player_kernel_service.dart:51-56` | HLS/HTTP 可播，**RTMP 不可播**，解析时过滤并提示 |
| WebView 纹理上限 | `vendor/flutter_inappwebview/docs/zh_cn/WebView白屏问题说明.md:11,23,29` | 物理约 7680px，dpr=3 时逻辑约 2560vp。浏览器必须独占一屏，不能嵌在长列表里 |
| 收藏写法已有范式 | `lib/domains/live/data/favorite_room_controller.dart:27-47` | `hiveObject` + `fromJson/toJson` 直接照搬 |

---

## 1. 总体架构决策

核心决策：**新增一条与 IPTV/Drift 完全解耦的 Hive 数据通道**。TVBox 订阅源、播放历史、网页收藏都走 Hive；现有 IPTV 的 M3U/TXT + Drift 链路一行不动。这样既避开鸿蒙数据库缺口，也不会污染正在使用的直播 IPTV 数据。

```
订阅地址 ──> TvboxJsonParser ──> VodItem ──> SubscriptionRepository(Hive)
                                                    │
                    ┌───────────────────────────────┼────────────────────┐
                    ▼                               ▼                    ▼
             VideoLibraryPage                VideoPlayerPage        （后续复用）
             片库/分组/搜索                  FeedPlayerController
                                             + PlayerKernel（既有）

"我的"页 ──> BrowserPage(InAppWebView) ──> WebBookmarkController(Hive)
```

与现有播放内核的关系：视频播放**复用** `PlayerKernelService.instance.kernel` 和 `media_core_feed` 的 `FeedPlayerController`，参照 `lib/domains/recorder/presentation/pages/local_player/local_video_player_controller.dart:139,382-393` 的既有写法，只把 `SourceType.file` 换成 `SourceType.remote`。不新建解码链路，不动 `GlobalPlayerService` 的所有权。

---

## 2. 分功能实现方案

### 2.1 TVBox JSON 订阅

**数据形态要分开处理**（这点必须先定清楚，否则做出来不能播）：

- **形态 A：影片/频道列表 JSON**。含 `name` + `url` 或 `vod_name` + `vod_play_url`，可直接播放。**第一版支持**。
- **形态 B：TVBox 站点配置 JSON**（`sites` 数组 + `api` 接口）。这只是"源的配置"，要拿到影片还得按 `api` 再请求一次。**第一版不做**，解析时明确提示"该地址是站点配置，暂不支持"，避免用户误以为导入失败。

**新增文件**

| 文件 | 职责 |
|---|---|
| `lib/domains/video/domain/vod_item.dart` | `VodItem` 模型：`id/title/url/group/cover/siteId/providerId/streamType`，`fromJson/toJson` |
| `lib/domains/video/domain/subscription.dart` | `Subscription`：`id/name/url/createdAt/lastRefresh/itemCount/status` |
| `lib/domains/video/data/parsers/tvbox_json_parser.dart` | 解析形态 A，返回 `PlaylistParseResult` 同构结果（channels + errors） |
| `lib/domains/video/data/repositories/subscription_repository.dart` | Hive 持久化订阅与影片，提供 upsert/list/delete/refresh |
| `lib/domains/video/data/controllers/subscription_controller.dart` | GetX：`importFromUrl()`、`subscriptions` RxList、`activeSubscription` |

**解析要点**

1. 兼容三种顶层结构：裸数组、`{list:[...]}`、`{code:0, list:[...]}`。
2. 字段别名归一：`name/vod_name/title`、`url/vod_play_url/play_url`、`group/type/vod_class`。
3. `vod_play_url` 按 `#` 切集，每段 `标题$URL`，多线路用 `$$$` 分段时取第一条可用线路；拆出的每集作为独立 `VodItem`，继承父标题 + 集名。
4. URL 白名单：只收 `http/https`（含 `.m3u8`），拒绝 `rtmp/rtsp/udp/mms` 并在 `errors` 里记录条数，UI 显示"已跳过 N 个鸿蒙不支持的源"。
5. 沿用 `HttpHeaderPolicy.normalize`（`lib/core/network/http_header_policy.dart`）处理 `user-agent/referer`。
6. 任何一条解析失败不能丢掉整份列表：局部错误写 `errors`，与 `M3uParser` 的 `hasErrors` 语义保持一致。
7. ID 用 `providerId + url.hashCode`，与 M3U 解析器的稳定 ID 策略一致，刷新时才能 diff。

**导入入口**：在现有 `_NetworkImportDialog`（`iptv_page.dart:694-737`）里加格式侦测，或新开一个 `VideoSourceImportDialog`。推荐后者——IPTV 页归直播 IPTV，视频订阅归视频模块，职责清楚。输入框占位符照用户截图写"TVBox JSON 订阅地址"，加"当前仅支持列表型 JSON"的副标题。

**验收**：`test/domains/video/tvbox_json_parser_test.dart` 覆盖三种顶层结构、剧集拆分、RTMP 过滤、坏 JSON、空列表、字段缺失；Hive 仓库的 upsert/删除/刷新用 mock 存储做单测。

---

### 2.2 独立视频播放模块

**新增文件**（放在独立 domain `lib/domains/video/`，与 `live`、`recorder` 平级）

| 文件 | 职责 |
|---|---|
| `lib/domains/video/presentation/pages/video_library_page.dart` | 片库：订阅源切换、分组、搜索、影片卡片网格 |
| `lib/domains/video/presentation/controllers/video_library_controller.dart` | 片库状态、筛选、跳播放 |
| `lib/domains/video/presentation/pages/video_player_page.dart` | 播放页：视频 surface + 共享 Core 控制栏 |
| `lib/domains/video/presentation/controllers/video_player_controller.dart` | 实现 `PlayerUiController`，喂 `FeedPlayerController` |
| `lib/domains/video/presentation/widgets/vod_card.dart` | 封面 + 两行标题卡片，沿用现有 `RoomCardLayoutMetrics` 的响应式思路 |
| `lib/app/router/page_bindings.dart` | 新增 `VideoLibraryBinding`、`VideoPlayerBinding`（参照 :156/:205 的 Binding 写法） |

**路由与常量**：`route_path.dart` 加 `kVideoLibrary = "/video_library"`、`kVideoPlayer = "/video_player"`；`app_pages.dart:55` 的 routes 数组注册两个 `GetPage`。

**播放链路**（照抄 recorder 本地播放器的成熟结构）

1. 用 `FeedPlayerController(_kernel, preloadAhead: !PlatformUtils.isMobile)` 管理播放列表。
2. `PlayerSource(id: SourceId(item.id), uri: Uri.parse(item.url), type: SourceType.remote, title: item.title)`。
   `SourceType` 定义在 `vendor/media_core/packages/media_core/lib/source/source_type.dart:5`，`remote` 是网络源。
3. 打开前调用 `_pauseLivePlayback()`（照搬 `local_video_player_controller.dart:163-172`），避免直播间还在出声。
4. 订阅 `onItemStateChanged` / `onPlaybackStateChanged` 驱动进度、时长、播放状态；`onClose` 里取消订阅、dispose feed，并检查 `_handedToFloating` 分支。
5. 控制栏用 Core 的 `PlayerUiController` 契约（`uiPlay/uiPause/uiSeekTo/uiSetRate/uiVolume/...`），不要另写一套手势。
6. 全屏、小窗、画中画先**照搬可用的部分**（`enterFloating`、`enterPip`、`fullscreenDriver`），但**不在第一版承诺鸿蒙实机全部通过**——这些路径在鸿蒙没有验收过，单独列测试项。

**范围控制**：第一版只做"点开即播 + 播放列表上下集 + 进度/音量/倍速 + 全屏"。断流重试、后台持续播放、小窗移交列为第二阶段，先不写进验收。

**验收**：`test/domains/video/video_player_controller_test.dart` 用 mock kernel 验证 open/close/pause-live/lease 释放顺序；Widget 测试验证卡片列表在 360dp 和 2x 字号下不溢出。

---

### 2.3 浏览器模块

**新增文件**（放 `lib/features/browser/`，轻量独立模块）

| 文件 | 职责 |
|---|---|
| `lib/features/browser/presentation/browser_page.dart` | 页面骨架：地址栏 + 进度条 + WebView + 底部工具栏 |
| `lib/features/browser/presentation/browser_controller.dart` | WebViewController 持有、前进后退、刷新、加载状态、URL 规范化 |
| `lib/features/browser/presentation/widgets/browser_address_bar.dart` | 输入 URL/搜索词，规范化到 https |
| `lib/features/browser/presentation/widgets/browser_toolbar.dart` | 后退/前进/刷新/收藏/分享按钮 |
| `lib/features/browser/presentation/bookmarks_page.dart` | 收藏列表，支持搜索和分组 |
| `lib/app/router/page_bindings.dart` | 新增 `BrowserBinding` |

**关键实现点**

1. **直接复用** `web_search_page.dart:60-94` 的 `InAppWebView` 参数集（`javaScriptEnabled: true`、`useShouldOverrideUrlLoading: true`、`domStorageEnabled: true`、`cacheEnabled: true`），加上 `layoutMode: InAppWebViewLayoutMode.NONE` 规避鸿蒙白屏阈值。
2. 工具条按钮：后退 `canGoBack()` / 前进 `canGoForward()` / `reload()` / 跳收藏页 / 收藏当前页。WebView 必须放在 `Positioned.fill` 的独立页面里，不要和长列表共存。
3. **返回键语义**：照搬 `web_search_page.dart:27-31,197-214` 的 `PopScope + _allowPop + requestBack()` 模式——先退 WebView 历史，到底才出页面。这是最容易出 bug 的地方，必须写测试。
4. 外链拦截：`shouldOverrideUrlLoading` 里把视频链接（`http(s)` 且路径以 `.m3u8/.mp4/.mkv` 结尾）转给视频播放模块，其他留在 WebView。这条让浏览器和视频模块互相打通。
5. 路由常量 `route_path.dart` 已有 `kWebview = "/webview_all"`（:57）但没注册 `GetPage`；直接复用这个常量，别再造一个。
6. **入口**：`mine_page.dart:127` 的 `buildModernCard` 里加"浏览器"和"网页收藏"两项，走 `Get.toNamed(RoutePath.kWebview)`。不动底栏、`HomeMenu`、原生 `GlassNavBar.ets`。

**验收**：Widget 测试覆盖地址规范化、返回键历史栈、收藏按钮状态；鸿蒙实机单独验证白屏阈值和软键盘（`RESIZE_VISUAL`）行为。

---

### 2.4 网页收藏

**新增文件**

| 文件 | 职责 |
|---|---|
| `lib/features/browser/domain/web_bookmark.dart` | `WebBookmark`：`id/title/url/favicon/group/createdAt`，`fromJson/toJson` |
| `lib/features/browser/data/web_bookmark_controller.dart` | `hiveObject('webBookmarks', ...)`，增删改查、去重（按 url）、分组、搜索 |

**实现要点**

1. 完全照搬 `favorite_room_controller.dart:27-47` 的 `hiveObject` 写法，`fromJson`/`toJson` 必须对称，坏数据回退空列表。
2. 收藏按钮在浏览器页面：`controller.isBookmarked(url).obs` 驱动星标填充态；点击切换，收藏时从 `WebViewController.getTitle()` / `getUrl()` 抓标题和地址，favicon 拿不到就留空让 UI 显示默认图标。
3. 收藏列表页支持：按分组筛选、搜索、点击打开浏览器并带 URL 参数、长按删除或侧滑删除。
4. 去重键用规范化 URL（去掉 `#fragment`、统一 `https://`、去尾部 `/`），避免同一页被收藏多次。
5. 备份/恢复：如果 `BackupPage` 有 Hive key 白名单，把 `webBookmarks` 加进去；没有就明确记录"收藏不进备份"，列入后续。

**验收**：`test/features/browser/web_bookmark_controller_test.dart` 覆盖增删改、URL 去重、坏 JSON 回退、分组筛选。

---

## 3. 实施计划

按阶段串行，每阶段结束跑定向测试；全部 Dart 改动收敛后跑一次 Analyze（遵守 `BUILD_POLICY.md` §4），最后统一构建一次 HAP。

### 阶段 0：地基（约 0.5 天）
- 新增 `lib/domains/video/` 与 `lib/features/browser/` 目录骨架。
- `route_path.dart` / `app_pages.dart` / `page_bindings.dart` 加常量与路由（只注册空页，保证能编译）。
- `assets/translations/zh.json` / `en.json` 补齐所有新文案 key（`i18nOr` 的中文兜底一并写）。
- 验收：`flutter analyze` 对新增文件 0 error；空路由能打开。

### 阶段 1：TVBox JSON 解析 + Hive 订阅仓库（约 1 天）
- `VodItem`/`Subscription` 模型、`TvboxJsonParser`、`SubscriptionRepository`、`SubscriptionController`。
- 单元测试：三种 JSON 结构、剧集拆分、RTMP 过滤、异常输入、Hive 往返。
- 验收：解析器测试全绿；用一个真实 TVBox JSON 样本能解析出可播 URL。

### 阶段 2：视频播放模块（约 1.5 天）
- 片库页 + 卡片 + 播放页 + 播放控制器。
- 播放会话互斥、stable ID、进度保存（借用 `HivePlaybackProgressStore` 的模式）。
- 验收：定向测试 + 模拟器验证"订阅导入 → 片库 → 点播 → 上下集 → 返回"闭环；RTMP 源被跳过且有提示。

### 阶段 3：浏览器模块（约 1 天）
- WebView 页面、地址栏、工具栏、返回键历史、外链转视频。
- "我的"页两个入口。
- 验收：Widget 测试 + 模拟器打开 3 个网站，验证前进后退刷新与返回键；确认无白屏。

### 阶段 4：网页收藏（约 0.5 天）
- `WebBookmark` 模型与控制器、收藏按钮、收藏列表页。
- 验收：收藏/取消/去重/分组/搜索的单元测试；模拟器上收藏后重启 App 仍在。

### 阶段 5：收尾与交付（约 0.5 天）
- 格式化所有改动的 Dart 文件；跑一次 Analyze；跑全部四模块的定向测试（目标 ≥ 40 项）。
- 从原工程构建 Debug arm64 签名 HAP（复用 `tool/build_hap.sh`，按需通过 `FLUTTER_OHOS_ROOT` 指定 Flutter-OH SDK 路径）。
- 归档 HAP + SHA256 + 验证记录到工作区；模拟器安装验收。
- 源码保持未提交状态，等用户确认。

**合计约 5 人日**（不含真机长时间验收）。

---

## 4. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| TVBox JSON 形态 B（站点配置）被当成订阅导入 | 用户以为失败 | 解析时识别 `sites` 字段，明确提示"站点配置型暂不支持"，不静默失败 |
| 鸿蒙 WebView 白屏 | 浏览器完全不可用 | 独占一屏 + `layoutMode: NONE` + 模拟器实测；不做嵌套 WebView |
| 视频与直播争抢 AVSession | 无声或播放被掐 | 打开前暂停直播，复用既有内核 session 绑定，写测试锁定顺序 |
| `vod_play_url` 多线路/多集格式千差万别 | 解析不出可播链接 | 分集容错：坏 segment 只丢该集；提供"原始 JSON 预览"便于用户反馈 |
| 网页收藏不进备份 | 用户换机丢数据 | 阶段 4 先检查 `BackupPage` 的白名单，能加就加，不能加就在 UI 明示 |
| 新增 domain 触发架构门禁 | CI 失败 | `Video` domain 只依赖 core/shared，浏览器放 features；阶段 5 跑 `tool/validate_architecture.py` |

---

## 5. 实施中已确认的决策

1. **TVBox JSON 形态**：第一版支持直接包含影片/播放列表的 JSON。含 sites/api 的配置型 JSON 识别后提示暂不支持，不进行二次站点 API 请求。
2. **视频内容来源**：除订阅片库外，也支持直接粘贴 HTTP/HTTPS 视频地址播放。
3. **浏览器入口**：浏览器作为首页 Tab，与关注和我的同级；我的页保留浏览器和网页收藏入口。该决定覆盖原方案中不改底部导航的初始设想。

上述为当前代码采用的实施范围，设备验收仍待完成。

---

## 6. 实施进度更新（2026-12-13）

本节记录代码现状与验证结果。原计划章节保留为设计与验收依据。Git 工作区仍有多处未提交改动，以下状态只针对四模块相关实现。

### 阶段状态

| 阶段 | 状态 | 当前证据与剩余项 |
|---|---|---|
| 阶段 0：地基 | 基本完成 | 视频与浏览器路由、首页入口和中英文文案已接入。浏览器按后续决定加入首页 Tab。 |
| 阶段 1：TVBox 订阅 | 代码完成，定向测试通过 | `TvboxJsonParser`、模型、Hive 仓库、订阅控制器、URL 导入与订阅管理均已实现。站点配置型仅提示暂不支持。需要真实订阅源验收解析与刷新结果。 |
| 阶段 2：视频播放 | 代码主体完成，单测通过 | 片库、分组/搜索、直接 URL 播放、复用 `FeedPlayerController` 的远端播放、暂停直播与进度存储已实现。尚缺模拟器上的导入至上下集播放闭环验收。 |
| 阶段 3：浏览器 | 代码主体完成，设备验收待做 | 有网站导航、默认/自定义站点、长按编辑、图标库、置顶和排序、行数与图标尺寸设置、WebView 导航、返回处理及更多菜单。浏览器详情打开时由共享状态控制原生 TabBar 隐藏。需设备验证目标网站加载、切换/返回、软键盘及 TabBar 显隐。 |
| 阶段 4：网页收藏 | 主要功能完成，测试/备份待补 | Hive 收藏数据、规范化去重、分组、搜索、排序、删除和收藏入口已实现。尚未添加计划要求的收藏控制器专门测试；当前备份分区清单不含 `webBookmarks`，网页收藏不会随现有备份导出。 |
| 阶段 5：收尾交付 | 部分完成 | 定向测试和鸿蒙 Debug HAP 构建已通过。仍需最终全量 Analyze/架构校验、模拟器安装验收、HAP 哈希与验证记录归档。 |

### 最近验证记录

- `test/domains/video` 与 `test/features/browser` 定向测试共 41 项通过。
- 浏览器首页状态与底栏显隐定向测试共 16 项通过。
- 浏览器弹窗样式统一后，`test/features/browser` 的 14 项测试通过。
- 最近一次 `bash tool/build_hap.sh` 构建 Debug HAP 成功。当前产物位于 `build/ohos/hap/entry-default-signed.hap`。
- 最近修复的文件选择器依赖接口冲突：`file_picker_platform_interface 4.5.0` 要求平台实现包含 `allowedExtensions`。Android/Linux/Darwin/Web/Windows 对应实现已固定到兼容版本，并同步 `pubspec.lock`。该锁文件更新仅涵盖文件选择器相关依赖。
- 尚无本轮模拟器/真机运行验收记录。HAP 构建成功只证明编译与打包通过，不作为 WebView 实际网站加载、点播播放或页面视觉验收结论。

---

## 7. 视频页面视觉重构（2026-12-14 新增）

按用户提供的设计稿，对视频模块做完整视觉重构。设计目标：

| 页面 | 设计稿要点 | 状态 |
|---|---|---|
| 视频首页 | 左上角火焰图标源切换胶囊、右上角电视与搜索圆钮、模糊背景 Hero + 海报轮播、横向分类胶囊、推荐分区标题、3 列海报网格 | 已完成（待实机验收） |
| 源切换浮层 | 半透明毛玻璃列表，当前源高亮，底部附管理服务与直接播放入口 | 已完成（待实机验收） |
| 服务页 | 大标题 + 网格/列表切换与新增圆钮、按 Cat 订阅 / CMS 源分组、双列来源卡片（图标、名称、更新时间、线路数徽标、使用中/已就绪） | 已完成（待实机验收） |
| 编辑订阅页（Cat） | 圆形返回与保存按钮、头部信息卡（图标 + 标签）、订阅配置卡（链接订阅/本地包分段、名称、index.js.md5 地址 + 粘贴按钮 / 选择 ZIP 文件）、外观与偏好（服务器图标、记录观看历史）、底部提示条与主按钮 | 已完成（待实机验收） |
| 添加 CMS 源页 | 从链接导入/本地插件分段、插件链接 + 粘贴、本地插件列表（已检查、上移下移、删除）、外观与偏好、提示与保存源 | 已完成（待实机验收） |
| 左右滑动 | 海报卡片轮播、分类切换、海报网格卡片（圆角封面 + 底部渐变 + 集数角标） | 已完成（待实机验收） |

实现文件：`lib/domains/video/presentation/pages/video_library_page.dart`、
`video_subscription_page.dart`、新增 `video_source_editor_page.dart`、
`lib/domains/video/presentation/widgets/vod_card.dart`，文案键见 `assets/translations/{zh,en}.json`。

本轮验证：`flutter analyze lib/domains/video` 无问题；`test/domains/video` 与
`test/core/i18n_bundle_test.dart` 共 35 项通过。尚未构建新 HAP，页面视觉与交互
需在模拟器/真机确认。

修复记录：Cat 本地包「校验值不匹配，已重建」这类提示原先写进 `error`，导致片库
被整页「加载失败」占满，同时还会保留空的分区标题（如「推荐 0」）。现已拆分为
非阻断的 `warning`，片库只在无条目时显示加载失败，空列表不再渲染分区标题，
警告改在保存成功后以 toast 提示。

---

## 8. 待完成清单（标记为待完成）

以下条目均未完成，按优先级排列。

| # | 事项 | 状态 | 说明 |
|---|---|---|---|
| 1 | 视频首页 / 服务页 / 订阅编辑页按设计稿视觉重构 | 已完成（待实机验收） | 见 §7；`video_library_page.dart`、`video_subscription_page.dart`、新增 `video_source_editor_page.dart`、`vod_card.dart` 已按设计稿重绘 |
| 2 | 使用真实 TVBox 列表型 JSON 完成导入、刷新、分组与 RTMP 跳过提示验收 | 待完成 | 需要真实订阅地址；代码侧已就绪 |
| 3 | 模拟器/设备完成订阅点播、上下集、返回流程验收 | 待完成 | 属阶段 2 交付门禁 |
| 4 | 模拟器/设备完成浏览器多站点、回退/前进/刷新、缓存清理与软键盘验收 | 待完成 | 属阶段 3 交付门禁 |
| 5 | 新增网页收藏控制器的持久化/去重/分组专项测试 | 待完成 | `test/features/browser/web_bookmark_controller_test.dart` 缺失 |
| 6 | 决定 `webBookmarks` 是否纳入备份分区白名单 | 待完成 | `BackupController._sectionKeys` 当前不含该键，收藏不会随备份导出 |
| 7 | 收敛改动后执行全量 `flutter analyze` | 待完成 | 本轮重构后需重跑 |
| 8 | 架构门禁 `tool/validate_architecture.py --strict` 的 5 条未批准耦合 | 待完成 | 均为既有耦合（`core -> domains/live`、`domains/recorder -> domains/live`、`features/home/mobile_view.dart -> app/router/navigation_observer.dart`），需决定补入基线台账或登记为已知遗留 |
| 9 | 重新构建 HAP、记录 SHA256 并归档验证记录 | 待完成 | 现有产物 `build/ohos/hap/entry-default-signed.hap`（2026-12-13 22:56，SHA256 `e2321bb85f7e41eddd0a6bd0993178a138b87891dd2f6df4b813f8445de87744`）在重构前构建，需重出 |
| 10 | 模拟器安装验收 | 待完成 | 与 #3/#4 一并完成 |

---

## 9. Cat / CMS 取片单（2026-12-14 新增）

此前 Cat 本地包只做下载与 md5 校验，CMS 只存记录，两者都永远 0 条目。本轮补齐
「订阅 → 片单」的最后一段。

### 实现

| 文件 | 职责 |
|---|---|
| `lib/domains/video/data/services/cat_vod_sandbox_script.dart` | 沙箱页面与 CatVod 宿主 API：`req`（同步/回调）、`md5`、`base64*`、`joinUrl`、`pd/pdfh/pdfa/pdfl`、`local`、`print`、`sleep` |
| `lib/domains/video/data/services/vod_js_sandbox.dart` | `VodJsEngine` 接口 + 无头 WebView 实现；把脚本内的同源 `/__catvod_req` 拦截后交给 Dio，再回填状态码/响应头/base64 正文 |
| `lib/domains/video/data/services/cat_vod_spider.dart` | `homeContent/home → category → detail` 编排与 `VodItem` 映射，带分类/详情/条目/超时上限 |
| `lib/domains/video/data/services/cat_vod_playlist_loader.dart` | 从已安装包读 `index.js`，起沙箱执行并回收 |
| `lib/domains/video/data/services/cms_source_client.dart` | 苹果 CMS `?ac=videolist&pg=N` JSON 抓取，复用 `TvboxJsonParser` |
| `lib/domains/video/data/services/vod_playlist_resolver.dart` | 按 `SubscriptionKind` 分派 TVBox / CMS / Cat |
| `lib/domains/video/data/controllers/subscription_controller.dart` | 刷新与保存都真正落片单；失败保留旧条目，`message` 记录原因 |

### 关键决策

- **同步 `req` 的实现**：Dart 不能同步回调进 JS，所以让 JS 自己发同步 XHR，但地址
  是同源 `/__catvod_req?d=<base64url>`；Dart 在 `shouldInterceptRequest` 里解包、
  请求、回填。这样 POST body 也不再受「拦截回调拿不到 body」的限制。
- **编码**：Dart 返回 base64 原始字节，字面编码（GBK 等）由 JS 的 `TextDecoder`
  按响应头 `charset` 解码。
- **URL 上限**：POST body 走查询串，超过约 48KB 会被浏览器拒绝；这类源本轮不支持。
- **沙箱域名**：`https://sandbox.livepool.test/`。不要换 `.local`——鸿蒙适配把
  `.local` 当私网请求走代理分支。
- **上限**：单次刷新 3 个分类、24 次详情、120 个条目、单次调用 25s、总时长 60s。

### 已知限制

- CMS 本地插件（`.py` / `.js`）仍不可执行：它们的 API 与 TVBox `js` 源不同，本轮
  给出明确提示而不是静默 0 条目。
- Cat 的 `detail` 若是「播放页」而非直链，需要脚本再调 `play()`；本轮只映射
  `vod_play_url` 里已有的 http(s) 地址。

### 验证

- `test/domains/video/cat_vod_spider_test.dart`：假引擎覆盖 home 回退、错误透传、
  无播放地址、单次超时、推荐位与详情次数上限。
- `test/domains/video/cms_source_client_test.dart`：分页、参数覆盖、错误收敛。
- `test/domains/video/vod_playlist_resolver_test.dart`：三种来源分派。
- `test/domains/video` + `test/core/i18n_bundle_test.dart` 共 49 项通过；
  `flutter analyze lib/domains/video test/domains/video` 0 warning。

### 实机待验收

1. Cat 链接订阅 / 本地 ZIP 安装后，服务页卡片条目数是否大于 0、片库能否出海报。
2. 脚本刷新的耗时与失败提示是否可读（首页空态会直接显示订阅的 `message`）。
3. 若某源始终 0 条目，记录该源的 `message` 与是否为 POST-heavy 脚本。
