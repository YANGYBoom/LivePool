# LivePool · 直播聚合播放器 鸿蒙版更新说明

本文件只记录 HarmonyOS NEXT 移植分支的版本。上游各平台（Windows / Android / Linux / macOS）的版本说明见 [RELEASE_NOTES.md](RELEASE_NOTES.md)。

## v1.2.0（2026-11-30）

把「设置」提升为底栏固定页签，并集中修掉播放链路上的三个体验问题：起播卡顿、全屏返回丢页面、控制栏停留过短。

### 新增

- **底栏末位新增「设置」页签**：`HomeMenu.settings` 固定排在最后一位，图标用 `sys.symbol.gearshape` / `gearshape_fill`；5 项时胶囊宽度由 252vp 放宽到 300vp，单项仍是 60vp。
  - 它是固定栏目：不参与「导航显示设置」里的显隐开关与拖动排序，`normalizeMenuIds` 每次归一化都会把它钉回末位；`toggleMenuVisibility` 对它的调用直接忽略。
- **关于 / 历史记录 / 备份与恢复 全部并入设置页**：历史记录放进「数据管理」，备份与恢复沿用「备份管理」，关于单独成组。
- **设置页新增「加入社区」**：Telegram 频道订阅、Telegram 群、QQ 群（点开弹二维码，附「打开链接」按钮跳 `qm.qq.com`）。
- **设置页新增「赞赏支持」**：点开弹赞赏码（微信 / 支付宝）。
- 中英文案各补 15 条，二维码素材放在 `assets/images/community/`。
- **起播遮挡层**：进入直播间先用房间封面 + 「正在缓冲…」盖住画面，连续干净播放 1.2 s 后才淡出揭开；换台、换清晰度会重新盖上，15 s 兜底。中途卡顿由中心转圈接管，不再出现「播一下冻住」的画面。
- **缓冲指示**：`buffering` 状态在画面中心显示转圈，320 ms 延迟亮起，短暂自愈不会闪一下。

### 修复

- **进直播间「播一下 → 停几秒 → 再播」**：根因是 AVPlayer 在 `prepared` 时只缓存 0.5~1.6 s 就起播，弱网下 0.2~2 s 内必然欠载，而恢复播放要等缓存重新涨到 4.4~5.5 s（`CACHED_DURATION` 实测，四次一致）。`setPlaybackStrategy` 的 `preferredBufferDurationForPlaying` 改不动这个恢复门槛；`prepared` 之后先预灌再 `play()` 也不可取——未播放时播放器会停止预取（1.7 s 内缓存停在 1133 ms）。因此改在 UI 层遮蔽这段等待：起播阶段显示封面与「正在缓冲…」，播稳后再揭开。原生侧同时把缓冲策略纠正为官方语义（`preferredBufferDuration` 是**缓冲区上限 MB**、`preferredBufferDurationForPlaying` 才是**秒级水位线**），并打开 `showFirstFrameOnPrepare`。
- **全屏后返回跳到首页、底栏页签消失**：ArkUI 的 `onBackPress()` 原来只发一个内部事件（`EVENT_BACK_PRESS`，且没人监听）并 `return true`，返回键被原生层吞掉，引擎的 popRoute 直接把直播间路由弹掉，既跳过「退出全屏 / 退出小窗」的语义，也让底栏失去了恢复可见性的时机。新增 `SystemBackBridge`（通道 `livepool/system_back`）把返回键原样交给 Dart，在 `system_back_bridge.dart` 里按「播放页展示态 → 弹层 → pop 路由 → 退出应用」四级处理；底栏侧让首页壳在首帧无条件重推一次可见性，并清空原生去重缓存（`GlassNavBar.resetCache()`）。
- **播放页点屏幕控制栏立刻消失**：自动隐藏时间 5 s → 8 s，并加 1.5 s「刚亮起」宽限期，区分「叫出控制栏」与「收回控制栏」——进页面时自动亮起的控制栏，用户第一下点击不再被当成第二次点击直接收起。
- **缓冲中播放键误显示为「播放」**：改用传输态（`isTransportPlaying`，含缓冲）判断，缓冲时仍显示暂停图标，避免用户误点把流停掉。

### 变更

- **左上角菜单收缩为桌面端专用**：四项入口搬走后菜单里只剩 Windows 的「新窗口播放」，鸿蒙端不再渲染这个按钮，页面标题不再留出空白的 leading 位。
- 设置页列表底部补 `GlassNavBar.contentInset`，最后一张卡不会被悬浮胶囊压住。
- **构建脚本**：`build_now.cmd profile trace` 会附加 `--dart-define=PL_TRACE=true` 出诊断包，不带第二个参数则出干净包。
- **项目图标**：README 与应用内「关于」页改用当前应用图标（绿色 P 形播放标）。

### 验证

真机 nova 14 Pro（HarmonyOS 7.0.0.111 / API 26）：

- 底栏 5 项常驻，「设置」在最后且选中态正确；设置页可滚到底、卡片不被胶囊遮挡；三个社区链接可跳转，两个二维码弹窗显示完整。
- 弱网（下载速率在 0.5~2.8× 码率之间波动）进直播间：起播仍会缓冲数秒，但全程是封面 + 转圈，播稳后无缝揭开；中途卡顿由中心转圈接管。
- 全屏按系统返回键：`[back] handle route=/live_play` → `[back] fullscreen=true` → `[presentation] exit requested`，停在竖屏播放页；再按一次返回回首页，`[nav] immersive=false` → `LivePoolGlassNav: setVisible=on`，五个页签恢复。
- 播放页点击画面：控制栏 1 s 清晰、7 s 开始淡出、10 s 完全消失。

### 已知限制

- 本次发布**未签名 HAP**，需要用自己的发布证书与 Profile 重新签名后安装。
- 起播那几秒的物理等待没有消除，只是被封面与转圈遮蔽；真正消掉需要码率自适应（弱网自动降一档清晰度或切 CDN 线路），尚未实现。
- 不支持 RTMP（AVPlayer 限制）。
- 仅适配手机，未适配 TV / 桌面端。

## v1.1.0（2026-11-22）

把底部导航换成官方 HDS 沉浸光感材质，补齐应用外壳的品牌化与启动体验。

### 新增

- **官方 HDS 沉浸光感悬浮底栏**：改用 `@kit.UIDesignKit` 的 `HdsTabs` + `barFloatingStyle.systemMaterialEffect`，材质档位 `MaterialType.IMMERSIVE` + `MaterialLevel.EXQUISITE`（设备不支持时自动降级到 `SMOOTH`）。底栏是浮在内容之上的全圆角胶囊，背景实时模糊，选中项用实心图标加淡高光。
  - 之前手调 `uiMaterial.ImmersiveMaterial` + `systemMaterial()` 的写法拿不到材质流光与按压点光源，已整体替换。SDK 里 `systemMaterialEffect` 只挂在两个宿主上（`TitleBarStyleOptions`、`HdsTabsFloatingStyle`），手调半透明色块无法等效。
  - `module.json5` 增加 `ohos.arkui.UIMaterial.state: enable`，避免系统按算力档位或省电策略把材质降级成纯色块。
- **四个栏目全页常驻底栏**：热门 / 分区 / 关注 / 录制中心任何一页都有底栏，选中态跟随页面。
- **底部沉浸**：内容可以滚到胶囊底下穿过，玻璃才有东西可折射；各列表在末尾补足留白，「回到顶部」悬浮按钮抬到胶囊之上。
- **应用图标与名称**：图标换成新的「纯净直播」图，应用名统一为 `LivePool`（含 `zh_CN` / `en_US` 本地化）。
- **启动阶段不再有白屏与 logo**：启动窗口图标改为全透明占位、背景改为应用底色 `#101418`，点开直接落在首页。

### 修复

- **点全屏不横屏**：Flutter-OH 的 `decodeOrientations` 是位掩码，传左右两个方向只会得到「跟随系统自动旋转」；改成只传 `landscapeLeft` 拿强制 `LANDSCAPE`。同时 `PlatformUtils.isMobile` 补上 ohos，全屏判定不再落到 unsupported 分支并被吞掉。
- **切页签后底栏被画面盖住**：SURFACE 型 `XComponent` 是独立原生图层，Flutter 重新布局后会压到 ArkUI 之上。`FlutterPage` 改用 `XComponentType.TEXTURE`，走 ArkUI 渲染树，层序稳定。
- **桌面应用名显示为 `livepool`**：中文环境取的是 `zh_CN/element/string.json`，此前只改了 `base`。三个语言目录已统一。

### 变更

- **底部导航默认顺序改为 热门 → 分区 → 关注 → 录制中心**，冷启动固定落在热门。旧安装只有在仍是旧默认排列时才迁移，用户自己拖过的顺序不动。
- **SDK 基线提到 API 26**（`compatibleSdkVersion` / `targetSdkVersion` 均为 `26.0.0`），HDS 沉浸材质要求 API 26。

### 验证

真机 nova 14 Pro（HarmonyOS 7.0.0.111 / API 26）：四个页签逐页确认底栏在位、选中态正确、切页与滚动正常，Flutter 触摸未被 `HdsTabs` 拦截（空 `TabContent` 加 `HitTestMode.None` 穿透）；胶囊把身后的封面真实模糊成色块，带圆角高光边缘。

### 已知限制

- debug 签名 HAP，仅用于开发测试，不能上架应用市场。
- 不支持 RTMP（AVPlayer 限制）。
- 仅适配手机，未适配 TV / 桌面端。

## v1.0.0（2026-11-21）

首个可安装版本：AVPlayer 播放内核 + Flutter 外接纹理出画，release（AOT）单文件 HAP，68.4 MB。
