# LivePool · 直播聚合播放器 鸿蒙版更新说明

本文件只记录 HarmonyOS NEXT 分支的版本。上游各平台（Windows / Android / Linux / macOS）的版本说明见 [RELEASE_NOTES.md](RELEASE_NOTES.md)。

## v1.0.2（2026-12-22）

### 新增

- **备份与恢复扩展**：新增「平台显示与授权」「直播平台分区管理」「映射合集」备份项；支持导出和恢复分区显隐规则、封面映射与在线封面风格，并包含 Angel 插件的安装源、启停状态与版本锁定（登录 Cookie 仅在允许导出敏感数据时包含）。
- **映射合集升级**：支持扩展原创封面资源，并可在「映射合集」页面在线切换封面风格。
- **版本历史页焕新**：新增「最新版本」徽章、移动端版本详情弹窗与 Release 页面直达入口。
- **发布脚本**：新增 `tool/commit_and_release.sh`，支持提交暂存区改动、修改版本号、构建 release HAP 并发布 GitHub Release。

### 修复

- **Angel 插件兼容**：修复 Angel 插件宿主对官方平台的兼容问题。
- **PK 分屏识别**：提升虎牙等平台 PK 分屏识别的准确度。

### 验证

- 使用 release 模式构建鸿蒙 HAP（未签名包）。

## v1.0.1（2026-12-22）

### 修复

- **关注列表刷新**：进入关注列表时改为后台静默刷新，仅在下拉刷新时显示进度条。
- **界面与交互细节**：优化部分页面入口的展示逻辑与设置项布局。

### 验证

- 相关定向测试全部通过，改动文件静态分析无问题。
- 使用 release 模式构建鸿蒙 HAP（未签名包）。

## v1.0.0（2026-12-21）

LivePool 独立项目的首个版本：基于 [pure_live](https://github.com/liuchuancong/pure_live) 的 HarmonyOS NEXT 原生移植版。播放内核改为系统 AVPlayer + Flutter 外接纹理出画，包名与版本号统一为 `com.livepool.live_pool` / `1.0.0`。

### 新增

- **鸿蒙原生播放内核**：新增 `vendor/media_core_avplayer/`，调用系统 `@ohos.multimedia.media.AVPlayer` 硬解，通过 Flutter 外接纹理出画。直播支持 HLS / HTTP-FLV，点播支持 HTTP(S) / HLS / DASH。
- **HDS 沉浸底栏**：使用官方 `@kit.UIDesignKit` 的 `HdsTabs` + `barFloatingStyle.systemMaterialEffect`（`IMMERSIVE` + `EXQUISITE`），ArkUI 悬浮胶囊叠在 Flutter 内容之上，背景实时模糊，内容可穿透滚动。
- **多平台聚合与弹幕**：沿用上游 30+ 直播平台适配器，支持首页热门、分区网格、分类 / 游戏 / 主播搜索、关注与开播状态刷新、实时弹幕与弹幕设置。
- **主题与设置**：浅色 / 深色 / 跟随系统、主色与主题外观自定义、壁纸与渐变背景；网络代理、缓存与数据管理、历史记录、备份与恢复、播放器内核与解码参数等设置项。
- **鸿蒙端适配细节**：全屏强制横屏与退出全屏回竖屏、系统返回键处理、弱网起播封面 +「正在缓冲…」遮挡、缓冲中播放键状态修正。

### 变更

- **应用标识统一**：鸿蒙 `bundleName` 与 Android `applicationId` / `namespace` 统一为 `com.livepool.live_pool`，版本号统一为 `1.0.0`。
- **版本历史来源**：关于页的「历史记录」优先读取本仓库的 GitHub Releases；仓库还没有发布 Release 时，回退解析本文件。
- **本地 vendor fork**：为鸿蒙适配的 `media_core`、`media_kit`、`flutter_inappwebview`、`flutter_packages` 随仓库分发，保证克隆后可直接构建。

### 已知限制

- 不支持 RTMP 直播（AVPlayer 限制），直播仅支持 HLS / HTTP-FLV。
- FFmpeg 录制与转码、IPTV / EPG 暂不可用（缺少鸿蒙原生运行库与本地数据库支持）。
- 起播等待通过封面与转圈遮蔽，码率自适应（弱网降清晰度 / 切 CDN）尚未实现。
- 仅适配手机端，未适配 TV 与桌面端；部分 `connectivity_plus` 等插件缺少鸿蒙实现，使用超时兜底。
- Release 提供未签名 HAP，需要自行签名后安装。

### 验证

- Flutter-OH 工程 release / debug HAP 在真机 nova 14 Pro（HarmonyOS 7.0.0.111 / API 26）与 HarmonyOS 模拟器安装、冷启动正常。
- 首页热门、分区网格、关注列表、设置页签切换正常，HDS 沉浸底栏全程在位。
- 直播全屏可强制横屏，退出全屏回竖屏；系统返回键可退出全屏并恢复底栏。
- B 站 HTTP-FLV 直播流可播放，外接纹理正常出画，弹幕叠加正常。
- 弱网起播显示封面 +「正在缓冲…」，播稳后无缝揭开；中途卡顿由中心转圈接管。