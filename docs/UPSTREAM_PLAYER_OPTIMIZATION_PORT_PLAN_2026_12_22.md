# 上游播放器优化移植评估与执行计划（2026-12-22）

本计划基于对上游两个仓库的只读核查，对照本仓库 `vendor/media_core` 与主程序实际调用路径，按**功能收益**和**可移植难度**排序，给出可直接执行的移植批次与验收项。

## 1. 基线与核查结论

| 对象 | 基线/取证 | 结论 |
| --- | --- | --- |
| 主程序上游 `liuchuancong/pure_live` | `master` 最新 `bb0b1da4cb43f58ccc66a989d815e457dc0141a0`（2026-12-21，releases.json）；最后一个非发布提交 `d09b150df96fc75114f4d8ff42f30ce114b37293`（2026-12-18） | 2026-10-10 之后没有新的播放器优化提交，只有竖屏布局 #927、macOS 窗口修复、iOS 后台音频与每日 releases.json。 |
| 内核上游 `liuchuancong/media_core` | `main` 最新 `70f26a7b65cda935575c08f82594a1424f1aecfa`（2026-12-18） | 播放器优化集中在 2026-11-04 至 11-06 的 `perf/feat` 批次与 2026-12-04 的内核稳定性修复。 |
| 本地 `vendor/media_core` | 含 10 月 17/27 日修复与引擎选项契约，但：`live_playback_sweep.dart:501` 仍是 250ms 轮询；`media_kit` 适配器无直播探测预算表与 `silenceNow`；`PlayerKernel` 无 `_disposed`/初始化超时；`multiview` 仍是串行 `assignAll` | 本地快照约停在 11 月初，**11-04 之后的优化都尚未合入**。 |

主要参考提交（上游 `media_core`）：

- `70797f91`（11-04）：直播输入探测预算与首帧速度
- `1dbf1690`（11-05）：media_kit 错误日志降噪、直播参数写入去重
- `298d8aec`（11-05）：播放池所有权/回收/规划性能
- `021468ca`（11-05）：直播选线验证去轮询、代次围栏、引擎预热
- `65e632df`（11-05）：列表播放切集不等待存储写入
- `bfb5e496`（11-05）：多画面并发填充与时序修复
- `879a6522`（11-05）：ijk 开播选项批量写入
- `e514db6d`（11-06）：断网识别与恢复预算
- `3f3402b9`（12-04）：内核初始化/销毁竞态加固与 `silenceNow`
- `0459e927`（12-04）：直播卡死开播退休与 EOF 恢复

## 2. 总排序

评分口径：

- **功能收益**：对鸿蒙端直播起播/切台/稳定性/多画面的直接改善程度。
- **移植难度**：低＝单文件局部改动；中＝多文件但本地结构可对应；高＝上游基线领先本地较多，需要按思路重写或补齐前置机制。
- **适用端**：`全端` 指内核/直播控制器层，鸿蒙 AVPlayer 与 Android/桌面后端共用；`media_kit 端` 只影响 Android/桌面（鸿蒙使用 `media_core_avplayer`）；`ijk 端` 仅 Android。

| 优先级 | 提交 | 日期 | 优化点 | 功能收益 | 移植难度 | 适用端 | 建议处置 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| P0-1 | `021468ca229edcefebacc42d867bb6e7925dcc6b` | 11-05 | 选线验证去 250ms 轮询、代次围栏、下一引擎预创建 | 高 | 中 | 全端 | 首批移植 |
| P0-2 | `298d8aecbc7c77b3020bb5c49c4cc1c99c5d3d74` | 11-05 | 播放池失败行清理、回收幂等、去除重复 recycle、可见性表按值清理 | 高 | 中 | 全端（含本地播放列表） | 首批移植 |
| P0-3 | `65e632dfd0efe1ed352db438e3391ce69d7410c1` | 11-05 | 列表切集不阻塞在存储写入；`updateItems` 竞态 | 中 | 低-中 | 全端（录像/本地列表） | 随 P0-2 一起 |
| P1-1 | `3f3402b9eb32e52fb8a32e1fb2203a8f29f7b833` | 12-04 | 初始化超时、dispose 竞态、`silenceNow()`、`trackAttachFailed` | 高 | 中-高 | 全端（trackAttach 仅 media_kit） | 拆分移植：先内核部分 |
| P1-2 | `0459e927f73cd86a1887d75c45235255faa688d5` | 12-04 | 卡死开播句柄退休、直播 EOF 进入恢复、`onPlayerStaged` | 高 | 中 | 全端 | 依赖 P1-1 的 `silenceNow` |
| P2-1 | `bfb5e49608ca378b5f6fa3d752dfd1710ae0c86c` | 11-05 | 多画面并发填充、每格操作串行化、预算按持有句柄计 | 高（多画面） | 高 | 全端 | 单独立项、按思路重写 |
| P2-2 | `e514db6d931ba0c3d5299d1dc9eaf59613bb21e7` | 11-06 | 断网识别、恢复预算、位置健康判据 | 高（弱网/长播） | 高 | 全端 | 暂缓，单独立项 |
| P2-3 | `e6ad71d072218f6b51abecd28de854c466026e8a` | 11-05 | 内存报告总计只计算一次 | 低 | 低 | 全端 | 顺手可带 |
| P3-1 | `1dbf16906be71a693a31e404ec301549b6a8b71d` | 11-05 | media_kit 错误日志降噪、侧信道重置、缓冲事件门控 | Android/桌面高；鸿蒙不适用 | 低-中 | media_kit 端 | 非鸿蒙批次 |
| P3-2 | `70797f9170e5256a90d16b0723ab814e560a4892` | 11-04 | 直播探测预算 1MiB/1s、关闭磁盘缓存 | Android/桌面中；鸿蒙不适用 | 低 | media_kit 端 | 参数调优参考，非必须 |
| P3-3 | `e3f9404bb76f55486507c69be999de84a59e6c0f`、`6b9cb24a88adf9263c020ec32b787a3a7e08e865` | 12-04 / 11-23 | media_kit DASH 复合音轨请求头竞态与 watcher 代次 | Android/桌面中（B 站 DASH） | 中 | media_kit 端 | 有复现再排期 |
| P3-4 | `879a652250309005881b2f9310ef469a7e1e99c4` | 11-05 | ijk 开播选项与请求头批量写入 | Android 中低 | 低 | ijk 端 | 可选 |

不纳入本批：`dbaf6dfe`（音乐播放/桌面歌词，本仓库未使用音乐模块）、`b78167b1`（feed 滑动，主程序仅录像页少量使用）、`0b392f8d`/`33ac3921`（ingest 中继原地续签，属于 token 播放链路稳定性，另行评估）、`e16cc31c`（better_player 卡顿恢复）、`6438b137`（fvp 纹理/暂存选项，鸿蒙/Android 不使用）。

## 3. 执行批次

### 批次 A：直播选线与播放池（建议先做）

#### A-1 `021468ca` 直播选线验证提速

**上游改动文件（结构较晚版本）**：`controller/live_playback_controller.dart`、`controller/live_playback_sweep.dart`、`watchdog/live_watchdogs.dart` 及对应测试。

**本地落点**：

- `vendor/media_core/packages/media_core_live/lib/src/live_playback_sweep.dart`
  - `_sweep()`（约 65-97 行）
  - `_nextCandidate()`（约 105-165 行）
  - `_openOn()`（约 231-290 行）
  - `_openOnStaged()`（约 291-420 行）
  - `_verifyPlayback()`（约 449-510 行）
- `vendor/media_core/packages/media_core_live/lib/src/live_playback_controller.dart`（约 121-140 行字段区）
- `vendor/media_core/packages/media_core_live/lib/src/live_watchdogs.dart`（`updateCapabilities`）

**实施步骤**：

1. `_verifyPlayback` 增加 generation 围栏：进入时记录 `generation = _playGeneration`；循环内发现 `_abandoned(generation) && !_supersededBySamePlayback(handle.backendId, source)` 立即抛 `StateError('Playback verification abandoned: ...')`，不再等满 `sourceReadyTimeout`。保留 `_disposed || !_playbackRequested` 的停止判断。
2. 去掉 `Future.delayed(const Duration(milliseconds: 250))`（本地第 501 行）：改为等待 `handle.playbackStream` 的下一事件，同时保留最长 100ms 的兜底重查（可 `firstWhere`/订阅 + `Future.any` + 定时取消），循环截止时间仍为 `until`，并保留位置回退时重新建立基线、视频几何判据与错误文案。
3. `_sweep()` 的 `catch` 中，如果已经 `_abandoned(generation)` 直接 `return`，不要推进 `_nextCandidate()`，也不要调用 `_reportExhausted`，避免被新命令取代的候选污染选线账本。
4. `_nextCandidate()` 中：
   - 在调用 `onEngineFallbackSources` 之前捕获 `generation = _playGeneration`，并在 `await resolver(...)` 后检查：已被取代则释放预创建句柄并返回 `false`，不覆盖 `_sources`/`_engineIndex`。
   - 若配置了 `resolver`，在等待渲染器网络结果之前调用 `kernel.create(preferredBackend: nextEngine)` 预创建下一个引擎播放器，存入 `LivePlaybackController` 新增字段（如 `Future<PlayerHandle>? _engineSwitchPlayer`），由紧随其后的 `_openOnStaged` 消费；若围栏触发或候选失败则 `unawaited(kernel.release(id))` 释放预创建句柄。
   - 注意本地 `_openOnStaged` 目前自行 `await kernel.create(preferredBackend: engine)`，改为优先消费预创建结果，否则保持原创建路径。
5. `LiveWatchdogs.updateCapabilities`：把 `_hasPositionSignal = false; _cancelPositionStall();` 移到 `if (!nowSupported) { ... return; }` 之前，两个方向都重置位置信号（本地对应字段名以实际为准）。
6. 失败清理沿用现有 `stagedErrors`、`watchdogs.resetPositionSignal()`、`_attach(staged)` 与 `kernel.release(previous.id)` 顺序，不要调整提交成功后的释放顺序。

**测试/验收**：

- 移植上游 `live_playback_controller_test.dart` 中与 verify 轮询说明、supersede、下一引擎预热相关断言；至少新增：
  - 候选校验期间被 `switchLine`/`play` 取代时立即结束，不等待完整 `sourceReadyTimeout`（用较长的 `sourceReadyTimeout` 断言耗时明显更短）。
  - 下一引擎切换时 `resolver` 进行中若发生新的 `play`，旧刷新结果不覆盖新线路。
- 根仓库回归：`test/core/player/` 当前没有直播控制器测试，可用 `media_core` 提供的 `package:media_core/testing/fake_player_adapter.dart` 在 `test/core/player/` 增加一条冒烟用例，或按下方“vendor 测试命令”跑通上游测试。

**风险**：等待 `playbackStream` 事件时注意订阅取消与完成态处理，避免泄漏；不要改变 `sourceReadyTimeout` 的原有语义（开播/校验共用的容忍度）。

---

#### A-2 `298d8aec` 播放池正确性与性能

**上游改动文件**：`kernel/handle/player_handle_lifecycle.dart`、`pool/alloc/pool_player_host.dart`、`pool/control/playback_pool_orchestrator.dart`。

**本地落点**：

- `vendor/media_core/packages/media_core/lib/kernel/player_handle_lifecycle.dart`（`recycle()` 约 219-250 行）
- `vendor/media_core/packages/media_core/lib/pool/pool_player_host.dart`（`release()` 约 116-132 行）
- `vendor/media_core/packages/media_core/lib/pool/playback_pool_orchestrator.dart`
  - `setItems()`（约 203-221 行）
  - 活跃项打开（约 495-503 行）
  - `_ensureWarm()`（约 505-557 行）
  - `_releaseAssignment()`（约 678-693 行）

**实施步骤**：

1. `PlayerHandle.recycle()` 幂等化：在 `_invalidateOperations()` 前记录 `hadSource = _currentSource != null`，并计算 `needsReset = hadSource || _backendReady || 当前会话状态非 idle`；无重置需求直接 `return Future.value()`，有 `hadSource` 时才 `_announceSource(null)`。字段名按本地现状适配（本地为 `_playIntent`，会话状态从 `_runtime.session` 读取；若当前快照无直接对应状态，至少保留 `hadSource || _backendReady` 判据并测试二次 recycle 不重复 `close()`/事件）。
2. `KernelPoolPlayerHost.release()` 删除 `await handle.handle.recycle();`，只调用 `kernel.pool.release(handle.handle.id)`。理由：编排器 `_releaseAssignment()` 已 recycle，`PlayerKernel.acquire()` 取出时还会 recycle（本地 `player_kernel.dart:437-467` 已确认），否则每次归还重复关闭引擎。注意多画面 `_releaseCell()` 目前也是先 `handle.recycle()` 再 `_players.release()`，修复后只会 recycle 一次。
3. `PlaybackPoolOrchestrator`：
   - `setItems()` 保存旧 `_sources`，先同步替换新列表，然后按值比较清理 `_ratios` 与 `_reportOrder`：`index >= _sources.length || _sources[index] != previous[index]` 的条目移除；相同位置且 source 值相等的可见性保留。
   - `_releaseAssignment()` 的 `await assignment.handle.pause()` 改为 best-effort（`try/catch` 吞掉非 ready 后端的异常），然后再 recycle/release，避免单个异常把播放器永久遗留在内核池。
   - 活跃项打开路径补 `try/catch`：失败时先 `_assignments.remove(handle.id)` 再 `_host.release(handle)` 并 `rethrow`。
   - `_ensureWarm()` 的 `on TimeoutException` 分支在 `_host.release(handle)` 前补 `_assignments.remove(handle.id)`；其他 warm 失败路径同理核对。
   - 可选顺手（不影响正确性）：`_buildPlan` 中逐项 `_findAssignment(index)` 线性扫描改为预建 `index -> _Assignment` 映射，避免滚动时 O(项数×播放器数)。
4. 不要改变现有可能影响上层的公开 API；本地 `_Assignment` 字段（`openedFor`、`role`）与上游命名略有差异，按本地结构落。

**测试/验收**：

- 移植上游 `pool` 相关测试场景（若有）或新增根测试覆盖：
  - 活跃项 open 失败后 `_assignments` 不保留旧行，后续 reconcile 不会驱动已释放播放器。
  - `_releaseAssignment` 在 `pause()` 抛错时仍完成 recycle/release。
  - 同一播放器归还后再次 acquire 只发生一次引擎 `close()`（用 `FakePlayerAdapter` 调用计数断言）。
  - `setItems` 在列表不变时保留 ratio、列表变化时丢弃旧的 index ratio。
- 真机/桌面回归：连续切换 10 个直播间、录播列表连续切集、多画面进出，观察无“第二个声音/双重播放”、无播放器池数量只增不减。

---

#### A-3 `65e632df` 列表播放切集不等存储

**本地落点**：`vendor/media_core/packages/media_core_list_playback/lib/src/playback_list_controller.dart`
（`updateItems` 约 235-256 行、`_switchTo` 约 396-400 行、`savePosition` 约 329-338 行）

**实施步骤**：

1. `updateItems()`：
   - 对 `_poolItemsSync = _syncPoolItems()` 加 `.catchError` 日志，避免池拒绝初始同步时产生未处理异步错误。
   - 新增 `_sameSources(previous, _items)`（source 按值比较，忽略 id）；列表源完全相同则不重复触发 `setItems`。
   - 保留当前 id 的重新定位逻辑；本地目前没有上游的 `_openChain` 标记，不需要引入 `_lastOpenedIndex = null` 那段，只需确保 `_index` 在列表替换后 clamp 到合法范围后再 `_emit`。
2. `_switchTo(int index)`：同步捕获当前条目的 `item` 与 `player.position`，把 `_store.save(item.id, position)` 以不阻塞的方式启动（`unawaited` + `.catchError` 记录 warning），立即 `await open(index: index)`；`open()` 内部的 `_resume()` 仍按原逻辑读取进度。
3. 不改变 `savePosition()` 对外契约（宿主离开列表仍可 `await savePosition()` 确保落盘）。

**测试/验收**：用一个可控延迟的 `PlaybackProgressStore` 测：切集开始时间不等待 `save()` 完成；`save` 失败不阻断新条目打开；列表刷新不变时不重复调用 `setItems`。

### 批次 B：内核稳定性与直播开播超时

#### B-1 `3f3402b9` 内核初始化/销毁加固（拆分移植）

**本地落点**：

- `vendor/media_core/packages/media_core/lib/adapter/player_adapter.dart`、`adapter/player_adapter_base.dart`
- `vendor/media_core/packages/media_core/lib/kernel/player_kernel.dart`（`create()` 约 291-390 行，`dispose()` 约 866-883 行）
- `vendor/media_core/packages/media_core/lib/kernel/player_handle.dart`（`dispose()` 约 668-700 行）
- `vendor/media_core/packages/media_core/lib/testing/fake_player_adapter.dart`
- `vendor/media_core_avplayer/lib/src/av_player_adapter.dart`（继承 `PlayerAdapterBase`，可选 override）

**实施步骤**：

1. `PlayerAdapter` 增加 `Future<void> silenceNow();`；`PlayerAdapterBase` 提供默认实现 `Future.wait([setVolume(0), pause()])`。只有 `FakePlayerAdapter` 直接 `implements PlayerAdapter`，必须补实现；其余 `avplayer`/`media_kit`/`ijk`/`fvp`/`better_player` 都继承 Base。鸿蒙 AVPlayer 建议 override 为立即静音/暂停的原生路径（若当前只有串行命令，先用默认实现）。
2. `PlayerHandle` 增加 `silenceNow()`：未 dispose 时调用 adapter `silenceNow()` 并加 500ms 超时，失败仅告警不抛出；`dispose()` 中在 `_ladder.suspend()` 之后、取消订阅之前调用 `_silenceNow()`。
3. `PlayerKernel`：
   - 增加 `bool _disposed = false`；`create()` 入口若已 dispose 抛 `StateError('PlayerKernel is disposed')`；`dispose()` 幂等（已 dispose 直接返回并置位）。
   - `await handle.initialize()` 改为 `.timeout(PlayerConstants.initializationTimeout)`（本地 `core/player_constants.dart` 已有 15s 常量）；超时分支后台 `unawaited(handle.dispose())` 并忽略失败，其他异常保持 `await handle.dispose(); rethrow`。
   - `create()` 完成初始化后再次检查 `_disposed`，若是则 `await handle.dispose()` 并抛 `StateError`。
4. `trackAttachFailed` 错误码与“宿主接管、恢复阶梯不自动重开”的部分与 media_kit DASH 复合音轨绑定，可随 P3-3 一起做；本批先不引入新错误码，减少影响面。
5. 可选参考同步修复 `PlayerKernel.release` 中未 await 的 `Future` 错误吞并格式（功能等价，不必强求）。

**测试/验收**：

- 新增/移植根测试或 vendor 测试：
  - dispose 后 `kernel.create()` 抛 `StateError`。
  - `initialize()` 挂起超过超时时 `create()` 在超时后返回错误，且不阻塞后续 `dispose()`。
  - `handle.dispose()` 在队列中有挂起 open 时仍先调用一次 `silenceNow()`（`FakePlayerAdapter.calls` 断言）。
- 检查 `test/` 下所有 fake/mocks 是否实现 `PlayerAdapter`（目前只发现 vendor 内 `FakePlayerAdapter`，主程序测试若不直接实现接口则无需改）。

---

#### B-2 `0459e927` 卡死开播退休与直播 EOF 恢复

**前置**：B-1 的 `silenceNow()`。

**本地落点**：

- `vendor/media_core/packages/media_core_live/lib/src/live_playback_sweep.dart`（`_openOn` 的 `handle.open(source)`、`_openOnStaged`、候选记录）
- `vendor/media_core/packages/media_core_live/lib/src/live_playback_controller.dart`（构造参数、`close()`/`dispose()`/停止路径）
- `vendor/media_core/packages/media_core_live/lib/src/live_playback_pipeline.dart`（`PlayerAdapterCompleted` 分支）
- `vendor/media_core/packages/media_core_live/lib/src/live_watchdogs.dart`（注释同步）

**实施步骤**：

1. `LivePlaybackController` 增加可选回调 `void Function(PlayerHandle handle)? onPlayerStaged;` 与 `Set<PlayerHandle> _stagedCandidates`；在 staged 候选创建后、open 前登记并回调；候选提交或失败释放后移除。`close()`/`dispose()`/停止冲刷路径在 `_playGeneration++` 前后调用 `_silenceStagedCandidates()`：对每个 staged handle 置 `playIntent = false` 并 `unawaited(handle.silenceNow().catchError(...))`。
2. 在 sweep 打开路径外包一层 `_openCandidate(handle, source)`：
   - `timeout = watchdogs.sourceReadyTimeout`；`<=0` 时直接 `await handle.open(source)`。
   - `await handle.open(source).timeout(timeout)`；捕获 `TimeoutException` 时：若 `identical(_handle, handle)` 则取消并清空 `_adapterSub`/`_backendSub`，置 `_handle=null`、`_currentSource=null`，`watchdogs.cancelAll()` 并 `updateCapabilities(null)`；`unawaited(kernel.release(handle.id))` 让清理在后台完成，然后抛出带引擎/线路信息的 `TimeoutException`，让选线推进到下一个候选。
   - 同一引擎换线（`_openOn` 中活跃 handle）与 staged 打开（`_openOnStaged`）都要走这层超时保护；本地现有逻辑 `await handle.open(source)` 分别在这两处。
3. `live_playback_pipeline.dart`：把 `PlayerAdapterCompleted()` 从忽略分支拆出；直播源（`_currentSource?.type == SourceType.live` 且非离线态）收到 EOF 时：
   - 若正在 draining：记录 `_sweepAdapterError = 'live stream ended unexpectedly (EOF)'`；
   - 否则若 `_playbackRequested`：设置恢复原因，触发 `_supersedeQueued`，重置 `_sweepStart = _sourceIndex`，入队 `TaskType.recover`。
   - 本地无 `_offline` 状态，判断条件按本地现有字段（`_disposed`、`_playbackRequested`、`_sweepAdapterError`、`_recoveryCause` 等）适配；点播/本地文件保持忽略 Completed。
4. 相关测试补充（可参考上游 `live_playback_controller_test.dart` 新增的 `sweep opening deadline` 组）：staged/active 打开挂起后在下个引擎成功播放；被取代/关闭时 staged 句柄被静默；直播 EOF 触发恢复入队，点播 EOF 不触发。

### 批次 C（P2：结构性较强，单独立项）

#### C-1 `bfb5e496` 多画面并发与时序修复

**本地现状**：`media_core_multiview` 比上游该提交的基线更简单，没有 per-cell op chain，`assignAll` 是顺序 `await assign`，`_releaseCell` 先 `await` 取消订阅再移除 `_handles`，`_isAtBudget` 使用 `_playingCount >= effectiveMaxCells`。因此上游补丁不能直接套，需要按问题重写：

1. 为每格增加操作串行队列（例如 `Map<int, Future<void>> _cellChains`），`assign/clear/restart/advanceCell/stopCell/pauseCell/resumeCell` 统一经 `_runCellOp(index, action)` 执行；注册运行状态在调用 `action()` 之前完成，避免同步前缀重入自身导致自锁。
2. `_releaseCell` 同步移除 `_handles[index]` 与 `_progressSubscriptions`/`_progress`/`_cellVolumes` 中的条目，再执行 `await` 清理，避免并发 assign 绑定到正在回收的句柄。
3. `assignAll` 改为并发填充：`Future.wait` 对每个索引执行 assign，单格失败只标记该格失败（`cell.status = failed`、记录 failure）不打断其余格子；同时遵守 `effectiveMaxCells` 上限。
4. 预算判断改为统计**持有句柄/非空**的格数（与本地 `_reportMemory` 的 `held` 一致），暂停格也算占用；预算策略关闭新格时按持有句柄拒绝。
5. `_applyAudio()` 等焦点/音频切换逻辑避免每次全量重设所有格子的音量/静音：记录上次应用的 `(volume, muted)` 状态，只更新变化项；焦点切换时只重设 old/new focused 以及受 audioMode 影响的格子。
6. 回归：并发分配 3×3 时总耗时明显短于串行之和（可用测试 fake 注入延迟）；单格 resolve/connect 失败不影响其他格；restart 与 advance 竞态不重复获取句柄；暂停格仍计入预算。

#### C-2 `e514db6d` 断网识别与恢复预算（建议暂缓）

体量大（上游 8 个文件、约 +900 行）：`RecoveryLadder` 需要引入按类型计数的恢复预算、稳定性计时清零；`PlayerKernel`、直播控制器/管线/sweep/看门狗需要新增离线态、网络探测、20 秒宽限后发布 `networkUnavailable`、恢复后带新预算重开原线路。本地 `RecoveryLadder` 文档明确“无预算、无退避”，等于补一个新状态机。建议在 A/B 两批稳定后再单独立项，不作为常规优化批次顺带移植。

#### C-3 `e6ad71d0` 内存报告

`vendor/media_core/packages/media_core_memory/lib/src/memory_registry.dart`：`report()` 先一次遍历汇总 totals 到局部变量再复用，避免重复遍历三遍。零行为变化，可顺手合入并跑内存模块测试。

### 批次 D（P3：非鸿蒙后端，按需）

#### D-1 `1dbf1690` media_kit 适配器降噪与状态隔离

本地落点：`vendor/media_core/packages/media_core_media_kit/lib/src/media_kit_player_adapter.dart`（`onBeforeOpen` 约 387 行，订阅约 782/800 行）。

- 错误识别从 `player.stream.error` 迁到 `player.stream.log` 并保留 mpv 前缀；将 `vd/`、`ad` 解码器日志降级为仅日志，不再让 `_onError` 判引擎失败；保留 `file/stream/cplayer/ffmpeg tcp` 快速失败信号。
- 直播默认参数只在每个播放器首次生效并批量写入（本地直播参数大多由应用 `lib/core/player/kernel/media_kit_live_properties.dart` 通过配置注入，注意“宿主已命名键优先”，不要与宿主表冲突）。
- 每次 open 前重置复合轨 side-channel（`audio-files`/`sub-files`/`audio-delay`/headers/user-agent），避免下一房间继承上一房间外挂轨与凭据。
- 用 `_hasOpened` 门控 `_onBuffering`/`_onCompleted` 事件发布；响度计在解析前做时钟/值门控并提升正则。
- 验证：Android/桌面各测一场长时间直播，确认不再因解码器日志触发换引擎/恢复；双开不同房间不串音频轨。

#### D-2 `70797f91` 直播探测预算

本地应用的 `MediaKitLiveProperties.build()` 已设置 `demuxer-lavf-probesize=2097152`、`analyzeduration=2`、`network-timeout=15`、`cache-on-disk=no`、`hwdec-software-fallback=1`。上游把直播默认改为 **1MiB / 1s** 并在 `onBeforeOpen` 应用（且不改写宿主显式 EngineOption）。建议：

- 不直接照搬适配器默认表；先以可回退配置把应用表试探为 `1048576` / `1`，在 B 站多码率 HLS、虎牙/斗鱼 FLV、音频房上对比首帧耗时与误判率；
- 若验证稳定，再决定是否保留在应用层（推荐留在应用层，避免内核包持有业务默认）。

#### D-3 `e3f9404b`、`6b9cb24a` DASH 复合音轨

本地 `media_kit_player_adapter.dart` 的 `_attachCompositeAudio` 与 `_attachCompositeFlags` 需要：
- 复合源 headers 在第一次 `loadfile` 前一次写入，单轨 header 写入若与复合源相同则跳过；被引擎拒绝的 header 不记入已应用集合。
- 校验轨道 flag 时接受 mpv 的 `yes/no` 字符串（上游原实现只认 `'true'` 导致误删音轨）。
- 6b9cb24a 的 attach generation 机制确保过期 watcher 不回收新轨。
- 仅在 Android/桌面 B 站 DASH 场景验证；鸿蒙 AVPlayer 不受影响。

#### D-4 `879a6522` ijk 选项批量写入

`vendor/media_core/packages/media_core_ijk_player/lib/src/flv_lzc_player_adapter.dart`：把每次 open 串行写入的选项和请求头改为一批提交（首个失败仍使 open 失败），engine options 批量写入并按项返回结果；宿主类别快照每个 player 只写一次。只影响 Android ijk 后端。

## 4. 落地检查清单

- [ ] 批次 A-1：`021468ca` 选线验证围栏/去轮询/引擎预热；测试通过
- [ ] 批次 A-2：`298d8aec` 播放池失败清理/回收幂等/去重复 recycle/可见性清理；测试通过
- [ ] 批次 A-3：`65e632df` 列表切集异步保存/updateItems 去重；测试通过
- [ ] 批次 B-1：`3f3402b9` 内核初始化超时/dispose 竞态/`silenceNow`；测试通过
- [ ] 批次 B-2：`0459e927` 卡死开播退休/EOF 恢复/`onPlayerStaged`；测试通过
- [ ] 批次 C-1：`bfb5e496` 多画面并发与操作串行化（单独立项）
- [ ] 批次 C-2：`e514db6d` 恢复预算/断网识别（待立项）
- [ ] 批次 C-3：`e6ad71d0` 内存报告（可选）
- [ ] 批次 D：`1dbf1690`/`70797f91`/`e3f9404b`+`6b9cb24a`/`879a6522`（非鸿蒙端按需）
- [ ] 每批完成后：受影响测试 + `flutter analyze`（变更文件）+ 相关真机/桌面回归 + 同步文档/提交

## 5. 验证方式

1. **根仓库静态与测试**（在仓库根目录，使用 `.fvmrc` 固定的 Flutter 3.47.5）：
   - `flutter analyze lib test`（或仅变更文件对应路径）
   - `flutter test test/core/player/...`（受影响根测试）
   - Windows/仓库标准入口：`tool/local_ci.ps1 -Scope Focused -TestPath <路径列表>`
2. **vendor 包内单测**（`vendor/media_core` 是独立 Dart workspace，根仓库测试不会自动跑它）：
   - `cd vendor/media_core && flutter test packages/media_core_live/test/live_playback_controller_test.dart`
   - `cd vendor/media_core && flutter test packages/media_core/test/pool/...`（按实际测试文件名）
   - `cd vendor/media_core && flutter test packages/media_core_list_playback/test/playback_list_controller_test.dart`
   - `cd vendor/media_core && flutter test packages/media_core_multiview/test/...`
   - 若 vendor workspace 依赖解析与主工程 lock 有差异，先在 `vendor/media_core` 执行 `flutter pub get`，不要改根 `pubspec.lock` 中无关条目。
3. **根仓库补充回归**：主程序测试可以 `import 'package:media_core/testing/fake_player_adapter.dart'` 等测试替身，在 `test/core/player/` 下为 A/B 批的关键路径加冒烟测试，使 `local_ci.ps1 -Scope Full` 能覆盖到。
4. **设备/手工验收**：
   - 鸿蒙真机：冷启动进直播间首帧、连续切换清晰度/线路、断网 10 秒后恢复、连续切 10+ 房间、小窗/全屏来回切换、退出播放页无残留声音。
   - 录像本地播放页：连续切集、离开再进入续播位置正确。
   - 多画面（若做 C-1）：3×3 同时起播耗时、单格失败不掉整墙、暂停/恢复后预算不漂移。
5. **提交前对照**：遵循 `UPSTREAM_REVIEW_POLICY.md` 做语义台账记录；引入 vendor 代码改动时同步在对应文件注释或批次提交说明中标注上游 SHA，便于后续整体同步时定位。

## 6. 风险与注意事项

- 本地 `vendor/media_core` 是拷入式快照而非上游 git 子模块，上游 10 月中下旬做过目录重构（`lib/src/...`）与 API 演进；本计划所有路径均按本地现有结构给出，**不要直接 `git cherry-pick` 上游提交**，按本文逐项手工适配。
- 修改 `vendor/media_core_*` 属于公共内核代码，会同时影响鸿蒙 AVPlayer、Android/桌面 media_kit/ijk、本地录像播放与多画面；每批改动只带本批文件，避免与当前分支无关改动（如未提交的 `pubspec.lock`）混合提交。
- `0459e927` 的 `onPlayerStaged`、`silenceNow` 涉及页面呈现层绑定时机；主程序 `live_player_facade.dart` 若后续接入 `onPlayerStaged`，需确认不会抢先于首帧渲染做多余重建，默认不接也不影响功能。
- 排序会随验证结果调整：若 A-1/A-2 的 vendor 单测无法在本机运行，至少补根级 `FakePlayerAdapter` 回归，避免只靠人工试播。

## 7. 参考链接

- 主程序上游提交列表：<https://github.com/liuchuancong/pure_live/commits/master>
- 内核上游提交列表：<https://github.com/liuchuancong/media_core/commits/main>
- 关键提交：
  - <https://github.com/liuchuancong/media_core/commit/021468ca229edcefebacc42d867bb6e7925dcc6b>
  - <https://github.com/liuchuancong/media_core/commit/298d8aecbc7c77b3020bb5c49c4cc1c99c5d3d74>
  - <https://github.com/liuchuancong/media_core/commit/65e632dfd0efe1ed352db438e3391ce69d7410c1>
  - <https://github.com/liuchuancong/media_core/commit/3f3402b9eb32e52fb8a32e1fb2203a8f29f7b833>
  - <https://github.com/liuchuancong/media_core/commit/0459e927f73cd86a1887d75c45235255faa688d5>
  - <https://github.com/liuchuancong/media_core/commit/bfb5e49608ca378b5f6fa3d752dfd1710ae0c86c>
  - <https://github.com/liuchuancong/media_core/commit/e514db6d931ba0c3d5299d1dc9eaf59613bb21e7>
  - <https://github.com/liuchuancong/media_core/commit/1dbf16906be71a693a31e404ec301549b6a8b71d>
  - <https://github.com/liuchuancong/media_core/commit/70797f9170e5256a90d16b0723ab814e560a4892>
  - <https://github.com/liuchuancong/media_core/commit/e3f9404bb76f55486507c69be999de84a59e6c0f>
  - <https://github.com/liuchuancong/media_core/commit/6b9cb24a88adf9263c020ec32b787a3a7e08e865>
  - <https://github.com/liuchuancong/media_core/commit/879a652250309005881b2f9310ef469a7e1e99c4>