# LivePool 文档

本目录只保留当前仍维护的入口与专题参考。上游 pure_live 的历史批次审计、候选报告、阶段更新和 3.x 验收归档已于 2026-12-22 清理；需要追溯旧证据时请从 Git 历史检索，不再把日期化审计副本放回当前文档树。

## 开发与验证

- [Agent 工作流](AGENT_WORKFLOW.md)：任务路由、快速 Issue lane、文档所有权与验证入口。
- [`AGENTS.md`](../AGENTS.md)：仓库级执行、验证、同步和设备边界。
- [`BUILD_POLICY.md`](../BUILD_POLICY.md)：资源预算、缓存、重型任务与签名规则。
- [`MAINTENANCE_POLICY.md`](../MAINTENANCE_POLICY.md)：缺陷来源分类、修复边界与回归要求。
- [`UPSTREAM_REVIEW_POLICY.md`](../UPSTREAM_REVIEW_POLICY.md)：只读比较和获准入站变更的审查要求。
- [鸿蒙 HAP 构建与导出](HARMONYOS_HAP_BUILD_EXPORT.md)：打包、导出与签名流程。
- [本地构建、测试与发布](BUILD_AND_RELEASE.md)：固定工具链和本地入口。
- [共享 Android 实机轮转](ANDROID_DEVICE_TEST_ROTATION.md)：设备租约、守卫、收尾和证据规则。
- [验收流程](ACCEPTANCE_FLOW.md)：四级门禁、真机租约规则与记录方式。
- [双端功能测试清单](TEST_CHECKLIST.md)：Android / Windows 全部可见功能的检查点与验证方式。
- [完整客户端测试计划](FULL_CLIENT_TEST_PLAN_2026_08_28.md)：用户可见功能、界面、操作和测试方法目录。
- [每日优化计划表](DAILY_OPTIMIZATION_PLAN.md)：当前按天执行的优化任务、版本变更节点与进度记录。
- [Bug 根因分析模板](BUG_TRIAGE_TEMPLATE.md)
- [上游同步审计模板](UPSTREAM_AUDIT_TEMPLATE.md)

## 产品与平台参考

- [平台接口与兼容性](PLATFORM_COMPATIBILITY.md)：目录、搜索、弹幕、人数和能力边界。
- [全平台端到端探针](PLATFORM_PROBE_2026_09_25.md)：各平台从目录到真实媒体的逐站结论与复现命令。
- [平台扩展审计](PLATFORM_EXPANSION_AUDIT_2026_09_07.md)：已注册平台、参考项目差距和未注册分组。
- [网络代理链路](NETWORK_PROXY_AUDIT_3_1_0.md)：API、媒体、图片和 WebSocket 的代理所有权。
- [关注刷新设计](FAVORITE_REFRESH_DESIGN.md)：刷新、并发、快照和失败语义。
- [录制参考审计](RECORDER_REFERENCE_AUDIT_3_1_0.md)：录制架构、参考项目和已知边界。
- [WebDAV](WEBDAV.md)：配置、目录和同步使用说明。
- [Android / Windows 性能验证](PERFORMANCE.md)：帧、CPU、GPU、内存和资源回落采样方法。
- [Windows 数据目录与升级](WINDOWS_DATA_AND_UPGRADE.md)：便携/安装版数据、迁移与回滚。
- [依赖与接口审计](DEPENDENCY_AUDIT.md)：锁定依赖、更新边界和接口探针。