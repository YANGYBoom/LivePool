import 'dart:async';

import 'package:flutter/services.dart';
import 'package:livepool/core/perf/trace_log.dart';
import 'package:livepool/core/platform/platform_utils.dart';

/// 鸿蒙系统画中画（PiP）桥。
///
/// 对应原生 `ohos/entry/src/main/ets/common/PipBridge.ets`。鸿蒙的 PiP 只能承载
/// `XComponentType.SURFACE` 的画面，而应用里的视频走 Flutter 纹理，所以原生侧
/// 会另建一条「隐藏 SURFACE + 独立 AVPlayer」的渲染道：
/// - [isSupported]：系统是否开启画中画能力（`PiPWindow.isPiPEnabled`）；
/// - [start]：建窗并把当前流地址交给原生播放器，成功后 Flutter 播放器应暂停；
/// - [stop]：关窗并释放原生播放器，然后由调用方重连复原；
/// - [onStateChange]：小窗被系统关掉（用户点关闭、播放失败）时回调，`active=false`。
class PipBridge {
  PipBridge._();

  static const MethodChannel _channel = MethodChannel('livepool/pip');

  static final StreamController<bool> _stateController = StreamController<bool>.broadcast();

  /// 小窗是否由「用户主动关闭 / 系统回收」结束；进入小窗本身不在此流里，
  /// 因为调用方已经知道 [start] 成功了。
  static Stream<bool> get onStateChange => _stateController.stream;

  static bool _handlerBound = false;

  static void _ensureHandler() {
    if (_handlerBound) return;
    _handlerBound = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'onStateChange') return null;
      final Map<Object?, Object?> args = (call.arguments as Map<Object?, Object?>?) ?? const {};
      final bool active = args['active'] == true;
      final String reason = args['reason'] is String ? args['reason'] as String : '';
      plTrace('[pip] channel onStateChange active=$active reason=$reason');
      if (!_stateController.isClosed) _stateController.add(active);
      return null;
    });
  }

  static Future<bool> isSupported() async {
    if (!PlatformUtils.isOhos) return false;
    _ensureHandler();
    try {
      final bool? supported = await _channel.invokeMethod<bool>('isSupported');
      return supported ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 小窗起窗。`width` / `height` 只用来告诉系统首帧比例。
  ///
  /// `muted` 是应用级「固定静音」的当前状态：小窗里是另一条原生 AVPlayer，
  /// 不带上这个开关它会按默认音量出声，回到应用内才又静下来。
  ///
  /// 返回 `null` 表示成功；否则是失败原因（`unsupported` / `empty-url` 等）。
  static Future<String?> start({
    required String url,
    required String title,
    required int width,
    required int height,
    bool muted = false,
  }) async {
    if (!PlatformUtils.isOhos) return 'unsupported';
    _ensureHandler();
    try {
      final Map<Object?, Object?>? payload = await _channel.invokeMapMethod<Object?, Object?>(
        'start',
        <String, dynamic>{'url': url, 'title': title, 'width': width, 'height': height, 'muted': muted},
      );
      if (payload == null) return 'no-payload';
      if (payload['started'] == true) return null;
      final Object? reason = payload['reason'];
      return reason is String && reason.isNotEmpty ? reason : 'start-failed';
    } on PlatformException catch (error) {
      return error.code.isEmpty ? 'platform-error' : error.code;
    }
  }

  /// 前台预备小窗：把控制器与系统「切后台自动起窗」先备好。
  ///
  /// 鸿蒙的 `startPiP()` 必须在应用还在前台时调用，应用已经退到后台再起窗会
  /// 直接失败（1300013），所以后台入口走系统自动起窗：这里只备份，等系统在
  /// 切后台那一拍自己起窗，原生再用 `onStateChange(active: true)` 告知。
  static Future<String?> prepare({
    required String url,
    required int width,
    required int height,
    bool muted = false,
  }) async {
    if (!PlatformUtils.isOhos) return 'unsupported';
    _ensureHandler();
    try {
      final Map<Object?, Object?>? payload = await _channel.invokeMapMethod<Object?, Object?>(
        'prepare',
        <String, dynamic>{'url': url, 'width': width, 'height': height, 'muted': muted},
      );
      if (payload == null) return 'no-payload';
      if (payload['started'] == true) return null;
      final Object? reason = payload['reason'];
      return reason is String && reason.isNotEmpty ? reason : 'prepare-failed';
    } on PlatformException catch (error) {
      return error.code.isEmpty ? 'platform-error' : error.code;
    }
  }

  static Future<void> stop() async {
    if (!PlatformUtils.isOhos) return;
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {
      // 关窗失败不影响 Flutter 侧复原：原生在小窗消失时会自己释放播放器。
    }
  }

  /// 小窗已在出画时同步「固定静音」：开关翻转不能等到下次起窗才生效。
  static Future<void> setMuted(bool muted) async {
    if (!PlatformUtils.isOhos) return;
    try {
      await _channel.invokeMethod<bool>('setMuted', <String, dynamic>{'muted': muted});
    } catch (_) {
      // 小窗没建起来时这条通道没有接收方，忽略即可。
    }
  }
}
