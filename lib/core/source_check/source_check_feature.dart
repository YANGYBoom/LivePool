/// 直播源检测功能的总开关。
///
/// 目前先整体隐藏：设置/工具箱入口、房间卡片角标、列表筛选条，以及启动后的
/// 后台静默检测都不再出现。重新上线只需把 [enabled] 改回 `true`。
class SourceCheckFeature {
  SourceCheckFeature._();

  static const bool enabled = false;
}
