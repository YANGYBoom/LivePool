import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/app_settings_controller.dart';
import 'package:livepool/core/config/danmaku_settings_controller.dart';
import 'package:livepool/core/config/volume_settings_controller.dart';
import 'package:livepool/core/config/settings_service.dart';
import 'package:livepool/core/config/theme_settings_controller.dart';
import 'package:livepool/core/config/room_card_settings_controller.dart';
import 'package:livepool/core/config/player_settings_controller.dart';
import 'package:livepool/core/config/font_settings_controller.dart';
import 'package:livepool/core/config/refresh_config_controller.dart';
import 'package:livepool/core/config/page_settings_controller.dart';
import 'package:livepool/core/config/cache_controller.dart';
import 'package:livepool/core/config/proxy_settings_controller.dart';
import 'package:livepool/core/config/exit_settings_controller.dart';
import 'package:livepool/core/config/log_controller.dart';
import 'package:livepool/core/config/window_size_controller.dart';
import 'package:livepool/core/config/startup_controller.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:hive_ce/hive.dart';

import 'dart:typed_data';

import 'package:livepool/get/get.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/domain/playback_source_interceptor.dart';
import 'package:livepool/domains/live/presentation/multiview/models/multiview_models.dart';
import 'package:livepool/domains/live/presentation/multiview/multiview_controller.dart';
import 'package:livepool/shared/platforms/live_site.dart';
import 'package:media_core/media_core.dart';
import 'package:media_core_multiview/media_core_multiview.dart' as wall;

final class _FakeHandle implements PoolPlayerHandle {
  _FakeHandle(this.id);

  @override
  final String id;

  final StreamController<PlayerTransportState> _states = StreamController<PlayerTransportState>.broadcast();

  PlayerSource? openedSource;

  @override
  bool isDisposed = false;

  @override
  Stream<PlayerTransportState> get playbackStream => _states.stream;

  void emitPosition(Duration position) {
    _states.add(PlayerTransportState.initial().copyWith(position: position));
  }

  @override
  Future<void> open(PlayerSource source, {bool autoPlay = false}) async {
    openedSource = source;
    emitPosition(Duration.zero);
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> recycle() async {}

  @override
  Future<void> setVolume(double value) async {}

  @override
  Future<void> setMute(bool value) async {}
}

final class _FakePlayerHost implements PoolPlayerHost {
  final List<_FakeHandle> handles = <_FakeHandle>[];
  int _acquireCount = 0;

  _FakeHandle get lastHandle => handles.last;

  @override
  Future<PoolPlayerHandle> acquire() async {
    final handle = _FakeHandle('player-${++_acquireCount}');
    handles.add(handle);
    return handle;
  }

  @override
  Future<void> release(PoolPlayerHandle handle) async {}

  @override
  Future<void> disposeHandle(PoolPlayerHandle handle) async {}
}

final class _FakeInterceptor implements PlaybackSourceInterceptor {
  _FakeInterceptor(this.id);

  final int id;
  final List<PlaybackSourceInterception> requests = <PlaybackSourceInterception>[];
  int releaseCalls = 0;
  int closeCalls = 0;

  @override
  Future<List<PlayerSource>> intercept(PlaybackSourceInterception request) async {
    requests.add(request);
    final primary = request.sources.first;
    final rewritten = Uri.parse('http://127.0.0.1:${7000 + id}/${requests.length}.m3u8');
    return <PlayerSource>[primary.copyWith(uri: rewritten, headers: SourceHeaders.empty)];
  }

  @override
  Future<void> release() async {
    releaseCalls++;
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

const _hlsFacts = (format: LiveStreamFormat.hls, codec: null, unresolvedChildren: true);

MultiviewStreamResolver _resolverFor() {
  return (room, {required preferLowest}) async {
    final first = 'https://cdn.douyu.example/${room.roomId}/master.m3u8';
    final second = 'https://cdn.douyu.example/${room.roomId}/backup.m3u8';
    return MultiviewStreamSource(
      url: first,
      headers: const <String, String>{'Referer': 'https://www.douyu.com/'},
      lines: <String>[first, second],
      streamFacts: <String, LiveStreamFacts>{first: _hlsFacts, second: _hlsFacts},
    );
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Box<dynamic> box;
  late _FakePlayerHost host;
  late wall.MultiviewController wallController;
  late List<_FakeInterceptor> interceptors;
  late MultiviewController controller;

  setUpAll(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  setUp(() {
    Get.reset(clearRouteBindings: false);
    Get.testMode = true;
    Get.put(SettingsService(), permanent: true);
    Get.put(AppSettingsController(), permanent: true);
    Get.put(DanmakuSettingsController(), permanent: true);
    Get.put(VolumeSettingsController(), permanent: true);
    Get.put(ThemeSettingsController(), permanent: true);
    Get.put(RoomCardSettingsController(), permanent: true);
    Get.put(PlayerSettingsController(), permanent: true);
    Get.put(FontSettingsController(), permanent: true);
    Get.put(RefreshConfigController(), permanent: true);
    Get.put(PageSettingsController(), permanent: true);
    Get.put(CacheController(), permanent: true);
    Get.put(ProxySettingsController(), permanent: true);
    Get.put(ExitSettingsController(), permanent: true);
    Get.put(LogController(), permanent: true);
    Get.put(WindowSizeController(), permanent: true);
    Get.put(StartupController(), permanent: true);
    host = _FakePlayerHost();
    wallController = wall.MultiviewController(players: host);
    interceptors = <_FakeInterceptor>[];
    controller = MultiviewController(
      streamResolver: _resolverFor(),
      wallController: wallController,
      cellInterceptorFactory: () {
        final created = _FakeInterceptor(interceptors.length + 1);
        interceptors.add(created);
        return created;
      },
      roomVolumeLoader: (_) => 1.0,
      roomVolumeSaver: (_, _) async {},
      wallVideoResolver: (_, _) => null,
    );
  });

  tearDown(() {
    controller.onClose();
    Get.reset(clearRouteBindings: false);
  });

  test('手机端默认开放 3×3 九宫格并同步底层网格容量', () async {
    expect(MultiviewLayout.nine.capacity, 9);
    expect(MultiviewLayout.nine.rows, 3);
    expect(MultiviewLayout.nine.columns, 3);
    expect(controller.maxCellCount, MultiviewController.maxCells);
    await controller.setAudioFocus(0);

    await controller.setLayout(MultiviewLayout.nine);

    expect(controller.layout.value, MultiviewLayout.nine);
    expect(controller.cells, hasLength(9));
    expect(wallController.config.layout, wall.MultiviewLayout.nine);
    expect(wallController.cells, hasLength(9));
  });

  test('多画面起播经本地中继改写地址并透传线路事实', () async {
    await controller.assignRoom(0, LiveRoom(platform: 'douyu', roomId: '1001', title: 'A', status: true));

    expect(interceptors, hasLength(1));
    final interceptor = interceptors.single;
    final request = interceptor.requests.single;
    expect(request.sources.single.uri.toString(), 'https://cdn.douyu.example/1001/master.m3u8');
    expect(request.streamFacts['https://cdn.douyu.example/1001/master.m3u8'], _hlsFacts);
    expect(host.lastHandle.openedSource?.uri.toString(), 'http://127.0.0.1:7001/1.m3u8');
    expect(host.lastHandle.openedSource?.headers?.values, isEmpty);
    expect(controller.cells[0].lines, hasLength(2));
  });

  test('多画面切线路复用本格拦截器并重新生成本地地址', () async {
    await controller.assignRoom(0, LiveRoom(platform: 'douyu', roomId: '1001', title: 'A', status: true));
    await controller.setCellLine(0, 1);

    expect(interceptors, hasLength(1));
    final interceptor = interceptors.single;
    expect(interceptor.requests, hasLength(2));
    expect(interceptor.requests.last.sources.single.uri.toString(), 'https://cdn.douyu.example/1001/backup.m3u8');
    expect(host.lastHandle.openedSource?.uri.toString(), 'http://127.0.0.1:7001/2.m3u8');
  });

  test('四路多画面各自持有独立中继与本地地址', () async {
    for (var i = 0; i < 4; i++) {
      await controller.assignRoom(
        i,
        LiveRoom(platform: 'douyu', roomId: '${1000 + i}', title: 'room-$i', status: true),
      );
    }

    expect(interceptors, hasLength(4));
    expect(interceptors.map((item) => item.requests.length), everyElement(1));
    expect(host.handles, hasLength(4));
    final opened = host.handles.map((handle) => handle.openedSource!.uri.toString()).toList();
    expect(opened.toSet(), <String>{
      'http://127.0.0.1:7001/1.m3u8',
      'http://127.0.0.1:7002/1.m3u8',
      'http://127.0.0.1:7003/1.m3u8',
      'http://127.0.0.1:7004/1.m3u8',
    });
  });

  test('移除格子时释放并关闭该格中继', () async {
    await controller.assignRoom(0, LiveRoom(platform: 'douyu', roomId: '1001', title: 'A', status: true));
    final interceptor = interceptors.single;

    controller.removeCell(0);
    await Future<void>.delayed(Duration.zero);

    expect(interceptor.releaseCalls, 1);
    expect(interceptor.closeCalls, 1);
  });
}
