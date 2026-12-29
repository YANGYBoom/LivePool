
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { AbilityConstant, Configuration, Want } from '@kit.AbilityKit';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { GlassNavBridge } from '../common/GlassNavBridge';
import { UrlOpenBridge } from '../common/UrlOpenBridge';
import { PlaybackSessionBridge } from '../common/PlaybackSessionBridge';
import { LaunchOverlayBridge } from '../common/LaunchOverlayBridge';
import { SystemBackBridge } from '../common/SystemBackBridge';
import { VideoFilePickerBridge } from '../common/VideoFilePickerBridge';
import { FileImportBridge } from '../common/FileImportBridge';
import { FileSystemBridge } from '../common/FileSystemBridge';
import { DisplayModeBridge } from '../common/DisplayModeBridge';
import { LocalNotificationBridge } from '../common/LocalNotificationBridge';
import { BrandingBridge } from '../common/BrandingBridge';
import { PipBridge } from '../common/PipBridge';
import { SystemFontBridge } from '../common/SystemFontBridge';

export default class EntryAbility extends FlutterAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    LocalNotificationBridge.getInstance().handleLaunchWant(want);
    super.onCreate(want, launchParam);
    BrandingBridge.getInstance().init(this.context);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    LocalNotificationBridge.getInstance().handleNewWant(want);
    super.onNewWant(want, launchParam);
  }

  /**
   * 系统字号（以及深浅色等）变化时，把新的倍率推给 Dart。
   * 引擎的 settings channel 在部分鸿蒙版本上没让 Dart 侧看到更新，
   * 所以这里由原生直接推一份。
   */
  onConfigurationUpdate(newConfig: Configuration): void {
    super.onConfigurationUpdate(newConfig);
    SystemFontBridge.getInstance().notifyChanged();
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    // 沉浸光感底栏的通道必须挂在同一个引擎上，才能和 Flutter 侧的
    // 'livepool/glass_nav' 对上。
    GlassNavBridge.getInstance().attach(flutterEngine)
    // url_launcher 没有鸿蒙实现，外链统一走自己的通道。
    UrlOpenBridge.getInstance().attach(flutterEngine, this.context)
    // 后台播放：长时任务 + AVSession（锁屏/播控中心）。
    PlaybackSessionBridge.getInstance().attach(flutterEngine, this.context)
    // 启动层：Flutter 首帧后由 Dart 侧发 dismiss，撤掉 logo + LivePool 覆盖层。
    LaunchOverlayBridge.getInstance().attach(flutterEngine)
    // 页面设计 ↔ 桌面图标：夜场用新版图标、经典切回旧版备用图标。
    BrandingBridge.getInstance().attach(flutterEngine, this.context)
    // 返回键：Index 的 onBackPress 转发给 Dart，由播放页/路由决定语义。
    SystemBackBridge.getInstance().attach(flutterEngine)
    VideoFilePickerBridge.getInstance().attach(flutterEngine, this.context)
    // 书签/密码导入：系统文件选择器读取文本内容。
    FileImportBridge.getInstance().attach(flutterEngine, this.context)
    // 目录选择、备份写入与打开日志目录：file_picker/open_filex 没有鸿蒙实现。
    FileSystemBridge.getInstance().attach(flutterEngine, this.context)
    // 刷新率/省电策略：读取屏幕信息并向系统提交期望帧率范围。
    DisplayModeBridge.getInstance().attach(flutterEngine)
    // 开播提醒：申请通知权限并发布本地通知。
    LocalNotificationBridge.getInstance().attach(flutterEngine, this.context)
    // 画中画：原生另建 SURFACE + AVPlayer 的渲染道，Flutter 侧只负责下流地址。
    PipBridge.getInstance().attach(flutterEngine, this.context)
    // 系统字号：应用默认忽略系统字号，「跟随系统」开启后由这里提供倍率。
    SystemFontBridge.getInstance().attach(flutterEngine, this.context)
  }
}
