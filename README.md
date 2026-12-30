<div align="center">

<img src="assets/icons/icon.png" width="112" alt="LivePool 图标"/>

# LivePool · 直播聚合播放器

**Every stream. One pool. · 万流汇池，一屏看遍**

一款开源的第三方直播聚合播放器，基于 [pure_live](https://github.com/liuchuancong/pure_live) 独立维护：提供 **HarmonyOS NEXT（鸿蒙）原生适配**，同时维护 **Android 与 Windows 桌面端**。

[![License](https://img.shields.io/github/license/YANGYBoom/LivePool?style=flat-square&label=License&color=3b82f6)](LICENSE)
[![Version](https://img.shields.io/badge/version-1.6.0-22d3ee?style=flat-square)](https://github.com/YANGYBoom/LivePool/releases)
[![Platform](https://img.shields.io/badge/platform-HarmonyOS%20NEXT%20%7C%20Android%20%7C%20Windows-0A59F7?style=flat-square)](#-快速开始)
[![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?style=flat-square)](https://flutter.dev)
[![Stars](https://img.shields.io/github/stars/YANGYBoom/LivePool?style=flat-square&logo=github&label=Stars)](https://github.com/YANGYBoom/LivePool/stargazers)
[![Issues](https://img.shields.io/github/issues/YANGYBoom/LivePool?style=flat-square&label=Issues)](https://github.com/YANGYBoom/LivePool/issues)
[![Last commit](https://img.shields.io/github/last-commit/YANGYBoom/LivePool?style=flat-square&label=Last%20commit)](https://github.com/YANGYBoom/LivePool/commits/main)

[功能亮点](#-功能亮点) · [界面预览](#-界面预览) · [快速开始](#-快速开始) · [鸿蒙适配](#️-鸿蒙端适配要点) · [已知限制](#️-已知限制) · [协议与致谢](#-协议与致谢)

</div>

![LivePool 横幅](docs/screenshots/readme/banner.png)

## ✨ 功能亮点

| 模块 | 说明 |
| --- | --- |
| 📺 **多平台聚合** | 内置 33 个直播平台适配器与 IPTV：哔哩哔哩、斗鱼、虎牙、抖音、快手、YouTube、Twitch、TikTok、AcFun、小红书、网易 CC、YY、SOOP、CHZZK 等，一个首页看遍全网热门直播 |
| 💬 **实时弹幕互动** | 弹幕列表、醒目留言、屏蔽词与相似度过滤、弹幕字号 / 速度 / 透明度 / 描边样式；支持本地字幕与本地昵称、头衔、体验币、礼物等本地互动 |
| 🎨 **主题与统一页面设计** | 统一的页面布局由主题模式驱动：跟随系统 / 浅色 / 深色三种明暗外观；主题外观、主题色与 Monet 动态取色、壁纸 / 动态壁纸 / 渐变背景；支持跟随系统字号，桌面图标与启动图统一为一套新版水滴视觉 |
| 🧭 **底部导航栏** | 经典（ArkUI 原生 HDS 沉浸光感底栏）/ 极简文字 / 细胶囊 / 液态玻璃四种样式，底部间距统一对齐系统导航条 |
| 📡 **多协议播放** | 鸿蒙端基于系统 AVPlayer 硬解 + Flutter 外接纹理出画：直播支持 HLS / HTTP-FLV，点播支持 HTTP(S) / HLS / DASH；弱网自动回退线路或降低清晰度 |
| 🪟 **小窗与多画面** | 应用内小窗、系统画中画；鸿蒙与 Android 退到后台自动进入系统小窗；支持 1+3 / 2×2 / 3×3 九宫格多画面同时观看，九宫格自动使用低清晰度控制内存 |
| 🔔 **发现与关注** | 首页热门推荐、分区网格与分类、全平台聚合搜索、关注列表（已开播 / 录播 / 暂未开播分组）与开播提醒；首次安装默认只启用 6 个热门平台 |
| 🧰 **实用设置** | 自定义网络代理、缓存与数据管理、历史记录、本地备份与 WebDAV 恢复、设置分级与搜索、播放器内核与解码参数、屏幕比例与亮度性能 |
| 🌱 **开源可扩展** | AGPL-3.0 协议开源，鸿蒙适配依赖本地 vendor fork 随仓库分发，一条命令即可构建 HAP |

## 📱 界面预览

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/readme/home_night.jpeg" width="230" alt="首页 · 统一页面设计（深色）"/><br/><sub><b>首页</b> · 统一页面设计（深色）</sub></td>
    <td align="center"><img src="docs/screenshots/readme/player_light.jpeg" width="230" alt="直播间 · 浅色"/><br/><sub><b>直播间</b> · 弹幕与画质线路</sub></td>
    <td align="center"><img src="docs/screenshots/readme/settings_light.jpeg" width="230" alt="设置"/><br/><sub><b>设置</b> · 主题 / 视频 / 播放器内核</sub></td>
  </tr>
</table>

> 截图取自 HarmonyOS 模拟器与真机，实际界面以真机为准。首页 / 分区 / 我的已合并为同一套页面设计，浅色与深色由主题模式驱动，统一后的浅色 / 深色真机截图将在验证后补齐。

## 🚀 快速开始

### 下载安装

前往 [Releases](https://github.com/YANGYBoom/LivePool/releases) 下载最新版本 HAP（当前为 `LivePool-1.6.0-unsigned.hap`，对应 tag `v1.6.0-build.11`）。

> [!IMPORTANT]
> 发布包**未签名**，`hdc install` 会直接拒绝，需要用自己的发布证书签名后再安装。

<details>
<summary>展开：自行签名并安装</summary>

```bash
# 1. 签名（hap-sign-tool 在 DevEco SDK 的 toolchains/lib 下）
java -jar "$DEVECO_SDK_HOME/default/openharmony/toolchains/lib/hap-sign-tool.jar" sign-app \
  -mode localSign \
  -keyAlias "<alias>" -keyPwd "<keyPwd>" \
  -keystoreFile "<release.p12>" -keystorePwd "<storePwd>" \
  -appCertFile "<release.cer>" -profileFile "<release.p7b>" \
  -inFile LivePool-1.6.0-unsigned.hap -outFile LivePool-1.6.0.hap

# 2. 安装并启动
hdc install -r LivePool-1.6.0.hap
hdc shell aa start -b com.livepool.live_pool -a EntryAbility
```

没有发布证书的话，用 DevEco Studio 打开 `ohos/` 工程，在 `Project Structure → Signing Configs` 勾选自动签名（debug 证书），再执行 `bash tool/build_hap.sh` 生成 `entry-default-signed.hap` 安装即可。debug 签名仅供开发测试，不能上架应用市场。

</details>

### 从源码构建

<details>
<summary>展开：环境要求与构建命令</summary>

**鸿蒙端环境**：Flutter-OH `flutter_flutter 3.47.7+ohos-0.0.1-canary`（Dart ^3.13）、DevEco Studio / HarmonyOS NEXT SDK、JDK（DevEco 自带 JBR）。

```bash
# 1. 按自己的机器设置路径（详见 tool/env.sh 注释）
export FLUTTER_OHOS_ROOT="/path/to/flutter_ohos"
export DEVECO_SDK_HOME="/path/to/DevEco Studio/sdk"
export JAVA_HOME="/path/to/DevEco Studio/jbr"

# 2. 一条命令构建 release HAP（上传 Release 必须使用 release 模式）
BUILD_MODE=release bash tool/build_hap.sh
# 签名产物：build/ohos/hap/entry-default-signed.hap
# 未签名包：ohos/entry/build/default/outputs/default/entry-default-unsigned.hap
# 仅供本地调试可用 debug 包（默认模式，体积约 280MB，不可用于发布）：bash tool/build_hap.sh
```

更细的环境说明、构建细节与已验证范围见 [README_HARMONYOS.md](README_HARMONYOS.md)，完整打包 / 导出 / 签名流程见 [docs/03-鸿蒙打包与签名.md](docs/03-鸿蒙打包与签名.md)。

**Android / Windows 端**：仓库同样包含 Android 与 Windows 的源码与构建脚本，本地构建、测试与发布流程见 [docs/04-本地构建与发布.md](docs/04-本地构建与发布.md)。

</details>

## 🛠️ 鸿蒙端适配要点

上游支持 Android / TV / Windows / Linux / macOS / iOS，唯独没有 HarmonyOS NEXT。本分支在跟进上游 Android / Windows 代码的同时，补齐了鸿蒙端适配。鸿蒙端最大的障碍不是 UI，而是**播放内核**：Flutter-OH 的 native-assets hook 无法命中 `native_bundles.json` 中的 `ohos_arm64` libmpv 产物。本分支改用**系统自带 AVPlayer** 作为播放内核，Dart 业务代码基本沿用上游。

| | 上游（libmpv / media-kit） | 本分支（HarmonyOS NEXT） |
| --- | --- | --- |
| 播放内核 | libmpv / media-kit | 系统 `@ohos.multimedia.media.AVPlayer` |
| 视频渲染 | libmpv 自带输出 | Flutter 外接纹理（`TextureRegistry` → `SurfaceTextureEntry`） |
| 通信方式 | native assets / FFI | `MethodChannel` + `EventChannel` |
| 解码 | 软解为主 | 硬件解码 |
| 包体增量 | +15 MB `libmpv.so` | 0（使用系统能力） |
| 直播协议 | RTMP / HLS / HTTP-FLV 等 | HLS / HTTP-FLV（**不支持 RTMP**） |

<details>
<summary>展开：技术实现细节与踩坑记录</summary>

**1. AVPlayer 播放后端**

新增 `vendor/media_core_avplayer/`，实现 `media_core` 的 `PlayerAdapter` 契约。`PlayerKernel` 在鸿蒙平台只注册 AVPlayer 后端，`backendIdOfEngine` 把 `mediaKit` 引擎映射到 AVPlayer；状态机为 `prepared → playing`，`onOpen` 等待 `prepared` 后再返回，避免黑屏。

> 一个实际的坑：纹理几何（`setTextureBufferSize`）如果等 AVPlayer 开始送帧之后再设置，会让在途 buffer 失效导致永久黑屏。修复方式是把几何设置挪到 `create()` 阶段（无帧在途），`onVideoSize()` 只记录尺寸。

**2. 底部导航与统一页面设计**

经典设计的底部导航由 ArkTS 组件 `GlassNavBar` 叠在 Flutter 画面之上：

- 材质使用官方 `@kit.UIDesignKit` 的 `HdsTabs` + `barFloatingStyle.systemMaterialEffect`（`IMMERSIVE` + `EXQUISITE`）；
- `HdsTabs` 只承担页签栏，`TabContent` 为空 `Stack` 并设置 `hitTestBehavior(HitTestMode.None)`，触摸继续落到下层 Flutter；
- 栏目清单、选中项、显隐由 Dart 侧经 `MethodChannel`（`livepool/glass_nav`）下推，点击事件沿同一通道回传；
- `FlutterPage` 使用 `XComponentType.TEXTURE` 合成：SURFACE 型 `XComponent` 是独立原生图层，会盖住底栏。

极简文字、细胶囊与液态玻璃三种样式由 Flutter 统一绘制，底部间距与经典底栏保持一致。原「夜场放映厅」与「经典设计」已合并为唯一一套页面设计：沿用夜场布局骨架（大标题、纯文字平台页签、封面渐变直播卡、我的页 bento 卡片），背景、卡片、边框与强调色跟随主题模式的浅色 / 深色自动适配，不再有独立的页面设计切换。桌面图标与启动图统一为一套新版水滴视觉：原生侧统一使用水滴图标，`LaunchOverlay` 只保留深炭底 + 水滴标启动覆盖层，并让启动层与系统启动窗口对齐，避免双启动图。Dart 侧桥接在 `lib/core/platform/glass_nav_bar.dart`，列表页在末尾补 `GlassNavBar.contentInset` 让内容可滚到胶囊下方。

**3. 画中画与后台小窗**

鸿蒙端由 `PipBridge` 接入系统画中画：应用内按钮与「上滑退后台」走同一套行为，退到后台自动进入系统小窗；小窗回到前台后重新开流并对齐直播最新画面。应用级「固定静音」同步锁定到原生流与网页直播间，网页房间由 ArkWeb 内核静音兜底。Android 端退到后台同样自动缩为系统小窗，网页直播间在小窗与主界面之间复用同一个 WebView。

**4. 本地 vendor fork**

为保证 clone 后能构建出一致的结果，几个打了鸿蒙补丁的依赖随仓库一起分发：

```
vendor/
  media_core/          播放内核（鸿蒙适配）
  media_core_avplayer/ 新增的 AVPlayer 后端
  media_kit/           native assets hook 适配
  flutter_inappwebview/ cookie manager 等鸿蒙补丁
  flutter_packages/    path_provider / shared_preferences 的鸿蒙实现
```

每个 vendored 组件保留自己的 LICENSE。

**5. 应用壳与构建**

`ohos/` 是标准的 Flutter-OH 工程：`EntryAbility extends FlutterAbility`，ArkTS 页面 `Index.ets` 用 `FlutterPage({viewId})` 承载 Dart UI，返回键通过 `eventHub` / `SystemBackBridge` 转发。`tool/env.sh` 用 `${VAR:-默认值}` 覆盖 SDK 路径，`tool/build_hap.sh` 清理宿主注入的 `NODE_OPTIONS` 与 sandbox shim 后一条命令出 HAP。

</details>

## ✅ 已验证

真机与 HarmonyOS 模拟器（HarmonyOS 7.0 / API 26 基线）：

- release 与 debug HAP 覆盖安装、冷启动正常，启动阶段无白屏
- 首页热门列表、分区网格与续页、关注列表、搜索、设置分级与搜索正常
- 桌面图标与启动图全模式统一为一套；四种底部导航样式与系统导航条间距一致
- 系统画中画与退到后台自动小窗、悬浮小窗关闭、回前台对齐直播进度；固定静音在原生流与网页直播间均生效
- 直播全屏可强制横屏，退出全屏回竖屏；系统返回键可退出全屏并恢复底栏
- 播放页点击画面呼出控制栏，约 8 秒后自动隐藏
- 弱网起播显示封面 +「正在缓冲…」，播稳后无缝揭开；中途卡顿按播放位置前进自愈，失败按线路 / 清晰度自动回退
- B 站 HTTP-FLV 直播流可播放，外接纹理正常出画，弹幕叠加正常；多画面与 3×3 九宫格接入 AVPlayer 渲染

## ⚠️ 已知限制

> [!WARNING]
> 以下限制主要针对鸿蒙端；Android / Windows 端可用的能力在对应条目中单独说明。

| 限制 | 说明 |
| --- | --- |
| RTMP 直播 | 鸿蒙 AVPlayer 不支持，直播仅支持 HLS / HTTP-FLV；如确需 RTMP 只能另接 libmpv 后端 |
| FFmpeg 录制与转码 | 鸿蒙端无 FFmpegKit 原生运行库，录制、转码与录制中心暂不可用（Android / Windows 端可用） |
| IPTV / EPG | 鸿蒙端启动时跳过本地数据库初始化，IPTV / EPG 暂不可用（Android / Windows 端可用） |
| 起播等待 | 未从物理上消除起播等待，当前用封面与转圈遮蔽；码率自适应（弱网降清晰度 / 切 CDN）尚未实现 |
| 安装包签名 | Release 只提供未签名 HAP，需要自行签名后安装 |
| 插件覆盖 | 部分 `connectivity_plus` 等插件缺少鸿蒙原生实现，当前用超时兜底，不阻塞链路 |
| 诊断日志 | 代码中保留了少量 `nativeTrace` 诊断日志，稳定后会统一移除 |
| 形态覆盖 | 鸿蒙端目前主要面向手机形态，平板 / 2in1 与 TV 形态暂未适配 |

## ❓ 常见问题

<details>
<summary><b>LivePool 和上游 pure_live 是什么关系？</b></summary>
<br/>
LivePool 是 [liuchuancong/pure_live](https://github.com/liuchuancong/pure_live) 的独立维护分支：重点提供 HarmonyOS NEXT 平台适配，同时维护 Android 与 Windows 桌面端，按 AGPL-3.0 协议开源。上游完整的站点清单、功能说明与平台兼容性请见 <a href="https://github.com/liuchuancong/pure_live#readme">上游 README</a>。本项目为独立维护分支，与上游作者无隶属或背书关系。
</details>

<details>
<summary><b>「夜场放映厅」和「经典设计」去哪了？</b></summary>
<br/>
两套页面设计已合并为唯一一套：布局沿用「夜场放映厅」骨架，配色随主题模式在浅色与深色之间切换。在「我的 → 主题定制 → 主题模式」中选择跟随系统 / 浅色 / 深色即可，主题外观、主题色、Monet 动态取色与背景设置在所有模式下都可用。桌面图标与启动图也统一为一套新版水滴视觉，不再随主题切换。
</details>

<details>
<summary><b>为什么鸿蒙端的播放内核不用 libmpv？</b></summary>
<br/>
Flutter-OH 的 native-assets hook 无法识别 Ohos target，上游 <code>native_bundles.json</code> 中 <code>ohos_arm64</code> 的 libmpv 产物不会被命中；因此鸿蒙端改用系统 AVPlayer + Flutter 外接纹理出画，同时省去了约 15 MB 的 so 体积。Android / Windows 端仍使用 libmpv / media-kit。
</details>

<details>
<summary><b>可以安装到 Android 或 Windows 吗？</b></summary>
<br/>
可以。仓库包含 Android 与 Windows 的源码、本地构建与发布脚本，流程见 <a href="docs/04-本地构建与发布.md">docs/04-本地构建与发布.md</a>；目前 GitHub Releases 主要提供鸿蒙版 HAP。Linux / macOS / iOS 等其余平台可参考上游 <a href="https://github.com/liuchuancong/pure_live">pure_live</a>。
</details>

## 🤝 参与贡献

- 发现 Bug 或有功能建议：欢迎提交 [Issue](https://github.com/YANGYBoom/LivePool/issues)
- 贡献代码前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)
- 安全问题请按 [SECURITY.md](SECURITY.md) 私下反馈，不要直接公开 Issue
- 鸿蒙版各版本改动见 [RELEASE_NOTES_OHOS.md](RELEASE_NOTES_OHOS.md)，上游版本历史见 [RELEASE_NOTES.md](RELEASE_NOTES.md)

## 📄 协议与致谢

本项目派生自 [liuchuancong/pure_live](https://github.com/liuchuancong/pure_live)，按 **GNU Affero General Public License v3.0** 开源：

- 原版权归上游作者所有，鸿蒙端与分支改动同样在 AGPL-3.0 框架下发布，详见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)
- 感谢上游作者提供优秀的开源基础，以及所有 vendored 组件作者的贡献
- 本项目为独立维护分支，与上游作者无隶属或背书关系；仅供学习与技术交流，请遵守当地法律法规，仅使用合法授权的直播源