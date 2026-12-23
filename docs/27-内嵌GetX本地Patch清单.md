# 内嵌 GetX 本地 Patch 清单

> 范围：`lib/get/`（随源码内嵌的 GetX 副本）。
> 对照基线：pub.dev `get 4.6.6` 源码（仅作差异核对参考，本仓库未依赖 pub 包）。
> 记录日期：2026-01-22（01-22 #11 内嵌 GetX 治理）。
>
> 说明：`lib/get/` 不是上游包的原样拷贝，且包含比“改导入路径”更深的导航/状态管理定制。升级或替换前必须先阅读本清单，逐项确认可迁移性，禁止直接整目录覆盖。

## 1. 规模与结构

- `lib/get/` 共 99 个 Dart 文件，约 720 KB。
- 相对 `get 4.6.6`：新增本地文件 22 个，移除上游文件 38 个，其余文件存在导入路径调整或实现差异。
- 顶层只保留状态管理、依赖注入、路由、响应式（Rx）与工具扩展，不包含网络请求模块。
- 无独立版本号、无上游 `CHANGELOG`；版本基线只能通过本清单和差异比对追溯。

## 2. 本地 Patch 分类

### 2.1 包导入与目录适配（全量）

- 所有 Dart 文件将 `package:get/...` 改为 `package:livepool/get/...`。
- 入口 `lib/get/get.dart` 仅导出本地保留下来的模块。
- `get_utils/src/platform/platform_stub.dart` 为非 `dart:io` 平台提供桩实现，移除上游 `platform_web.dart`，适配移动端及鸿蒙构建。
- `get_utils/src/extensions/int_extensions.dart`、`get_utils/src/equality/equality.dart` 为本地补充文件。

### 2.2 模块裁剪

- 移除整个 `get_connect/` 与 `get_connect.dart`，项目网络层统一使用自有 HTTP/代理实现，不依赖 GetConnect。
- 移除上游 `get_navigation/src/nav2/`、`root/root_controller.dart`、`root/parse_route.dart`、`root/get_cupertino_app.dart`，导航实现改为本地扁平结构。
- 移除未使用的 `get_instance/src/get_instance.dart`、`get_rx/src/rx_stream/get_stream.dart`、`get_state_manager/src/rx_flutter/rx_disposable.dart`、`get_state_manager/src/simple/mixin_state.dart`。

### 2.3 路由与导航定制（重点）

本地导航不是上游 Nav2 的直接副本，主要集中在以下文件：

| 文件 | 本地改动 |
| --- | --- |
| `get_navigation/src/root/get_root.dart` | 自建 `GetRoot` / `GetRootState` 树与全局控制器，`GetRoot.of(context)` 提供配置；包含 `testMode` 状态切换。 |
| `get_navigation/src/root/get_material_app.dart` | `GetMaterialApp` 接入本地 `GetRoot`，保留应用主题、路由与测试入口。 |
| `get_navigation/src/extension_navigation.dart` | 重写 `Get.to/off/back/dialog/bottomSheet/snackbar` 等导航入口；`Get.nestedKey` 返回本地 `GetDelegate`；导航测试通过 `GetTestMode` 拦截；对话框按钮改用本地 `AppTextStyles`。 |
| `get_navigation/src/routes/get_router_delegate.dart` | 本地 `GetDelegate` 与路由委托实现，负责页面栈、参数解析、嵌套导航键与返回处理。 |
| `get_navigation/src/routes/router_outlet.dart` | 本地嵌套路由出口实现，兼容 `BackButtonDispatcher`。 |
| `get_navigation/src/routes/new_path_route.dart` | 本地页面路由实现与 `PageSettings` 适配。 |
| `get_navigation/src/routes/page_settings.dart`、`parse_route.dart`、`modules.dart`、`get_navigation_interface.dart`、`get_navigator.dart`、`get_information_parser.dart`、`route_report.dart`、`index.dart` | 本地路由模型、解析器、模块与记录器补齐。 |
| `get_navigation/src/routes/url_strategy/` | 仅保留 io/stub 策略，去除 Web 专用实现。 |
| `get_navigation/src/routes/test_kit.dart` | 新增 `GetTestMode`（`active`、`arguments`、`parameters`），供 Widget 测试在没有完整 `GetRoot` 时模拟导航。 |

配套改动文件：`get_navigation/src/routes/default_route.dart`、`get_route.dart`、`get_transition_mixin.dart`、`route_middleware.dart`、`observers/route_observer.dart`、`transitions_type.dart`、`get_navigation.dart`。

### 2.4 状态管理与加载态定制

| 文件 | 本地改动 |
| --- | --- |
| `get_state_manager/src/rx_flutter/rx_notifier.dart` | 本地 `StateMixin<T>` 使用 `GetStatus<T>`（`SuccessStatus<T>`、`ErrorStatus<T,S>`、loading/empty）替代上游 `RxStatus`；提供 `setSuccess`、`setError`、`setLoading`、`setEmpty`、`futurize`；通过 `reportRead()` 上报依赖。 |
| `get_state_manager/src/simple/list_notifier.dart` | 配套本地 `reportRead()` / `refresh()` 通知机制，并保留手动 `update` 语义。 |
| `get_state_manager/src/simple/get_state.dart`、`get_controllers.dart`、`get_view.dart`、`get_widget_cache.dart`、`simple_builder.dart`、`mixin_builder.dart` | `GetBuilder` / `GetView` / `GetWidget` / `GetX` 生命周期与刷新逻辑适配本地 `GetStatus` 和控制器的注册/释放策略；`mixin_builder.dart` 为本地新增。 |
| `get_utils/src/equality/equality.dart` | 自带 `Equality` / `DeepCollectionEquality` 实现，避免依赖 `equatable` / 外部 `collection` 源码；`rx_notifier.dart` 引用该文件。 |

### 2.5 响应式（Rx）核心

- `get_rx/src/rx_types/rx_core/rx_impl.dart`、`rx_interface.dart`、`rx_num.dart`、`rx_string.dart`：本地精简的 `Rx` 实现，报警/监听路径经过改写。
- `get_rx/src/rx_types/rx_iterables/rx_list.dart`、`rx_map.dart`、`rx_set.dart`：列表/映射/集合的可观察实现及更新通知逻辑为本地版本。
- `get_rx/src/rx_stream/mini_stream.dart`、`rx_stream.dart`、`rx_workers/`、`debouncer.dart`：本地精简的流与 `ever/debounce` 等 Worker 实现；项目关注刷新、窗口尺寸、缓存刷新等均依赖这些 API。

### 2.6 依赖注入与工具扩展

- `get_instance/src/extension_instance.dart`、`bindings_interface.dart`、`lifecycle.dart`：本地 `Get.put/find/delete`、Bindings 与生命周期回调实现；应用启动装配和备份恢复大量使用 `Get.find<T>()` / `Get.put(...)`。
- `get_utils/src/get_utils/get_utils.dart`、`context_extensions.dart`、`double_extensions.dart`、`dynamic_extensions.dart`、`string_extensions.dart`、`export.dart`：本地工具函数集合，含 `firstWhereOrNull`、上下文/尺寸/字符串扩展等。
- `get_utils/src/widgets/optimized_listview.dart`：本地新增 `OptimizedListView`，基于 `CustomScrollView + SliverChildBuilderDelegate`，带 `ValueKey` 查找。
- `get_navigation/src/snackbar/snackbar.dart`、`snackbar_controller.dart`：`GetSnackBar` 增加 `hitTestBehavior`，使用 `AppTextStyles` 统一标题/正文样式；队列与状态行为为本地版本。
- `get_navigation/src/bottomsheet/bottomsheet.dart`、`dialog/dialog_route.dart`：底部弹层与对话框路由适配本地主题和样式。

### 2.7 其他已核对差异

- `get_core/src/flutter_engine.dart`：本地新增的 `Engine.instance`（`WidgetsFlutterBinding.ensureInitialized()`）轻量封装。
- `get_core/src/typedefs.dart`：本地类型别名补充。
- `get_common/get_reset.dart`：重置逻辑与本地注册/导航结构配套。
- `get_rx/src/rx_types/rx_types.dart`、`get_state_manager/get_state_manager.dart`、`get_navigation/get_navigation.dart` 及各顶层导出：按本地裁剪后的文件集合调整。

## 3. 维护规则

1. **不直接覆盖**：升级 GetX 时先在临时目录对比基线，逐项移植“路由/状态管理/Rx/DI/主题样式/测试钩子”改动，确认后整体替换并运行全量受影响测试。
2. **新增改动必须登记**：凡修改 `lib/get/` 的行为或公开接口，在本清单追加“日期 + 文件 + 原因 + 影响面”。
3. **优先收窄依赖**：新功能优先通过应用层封装调用 GetX，不继续扩大 `lib/get/` 与 `AppTextStyles`、业务 UI 的耦合；`snackbar.dart` / `extension_navigation.dart` 的主题依赖视为已知技术债。
4. **验证范围**：涉及 `lib/get/` 的改动至少运行 `flutter analyze lib/get`、架构校验、导航/弹幕/播放/设置相关 Widget 测试；发版日附 Release HAP 构建验证。
5. **后续退出路径**：如果未来要改回 pub 依赖，按“导航 → 状态管理 → Rx → DI”顺序拆分替换；先迁移 `Get.to / Get.dialog / GetSnackBar` 和 `Get.find`，最后移除 `lib/get/`，不要在未完成迁移前同时切换架构。

## 4. 复核命令

```bash
# 对比当前内嵌副本与参考基线（需自行准备 get 4.6.6 源码目录）
diff -rq /path/to/get-4.6.6/lib lib/get
git log --oneline -- lib/get
```

> 本清单由 01-22 #11 任务整理，作为后续升级与治理的追溯依据。