import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/index.dart';
import 'package:livepool/domains/live/presentation/areas/area_liveness_controller.dart';

LiveArea _area(String id, {String platform = 'douyu'}) =>
    LiveArea(platform: platform, areaId: id, areaName: 'area $id', areaType: '', typeName: 'type');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AreaLivenessController controller;

  setUp(() {
    controller = AreaLivenessController();
  });

  tearDown(() => controller.onClose());

  test('平台返回空列表才降级', () async {
    controller.roomProbeOverride = (_) async => <LiveRoom>[];
    final area = _area('a');

    expect(controller.stateOf(area), AreaLiveness.unknown);
    await controller.probe(area);

    expect(controller.stateOf(area), AreaLiveness.noLive);
  });

  test('平台返回至少一个房间就是正常状态', () async {
    controller.roomProbeOverride = (_) async => <LiveRoom>[LiveRoom(roomId: 'r1')];
    final area = _area('a');

    await controller.probe(area);

    expect(controller.stateOf(area), AreaLiveness.live);
  });

  test('探测失败不得把卡片降级', () async {
    // 这条是整套降级设计的核心：网络抖动不能变成一屏「暂无直播」。
    controller.roomProbeOverride = (_) async => throw Exception('boom');
    final area = _area('a');

    await controller.probe(area);

    expect(controller.stateOf(area), AreaLiveness.unknown);
  });

  test('超时同样不降级', () async {
    controller.roomProbeOverride = (_) => Future<List<LiveRoom>>.delayed(
      const Duration(milliseconds: 200),
      () => <LiveRoom>[],
    );
    final area = _area('a');

    await controller.probe(area, timeout: const Duration(milliseconds: 10));

    expect(controller.stateOf(area), AreaLiveness.unknown);
  });

  test('已经settle 的结论在新鲜期内不再重复探测', () async {
    var calls = 0;
    controller.roomProbeOverride = (_) async {
      calls++;
      return <LiveRoom>[];
    };
    final area = _area('a');

    await controller.probe(area);
    await controller.probe(area);

    expect(calls, 1);
    expect(controller.needsProbe(area), isFalse);
  });

  test('探测失败后按更短的间隔重试，而不是等满新鲜期', () async {
    var calls = 0;
    controller.roomProbeOverride = (_) async {
      calls++;
      throw Exception('boom');
    };
    final area = _area('a');

    await controller.probe(area);
    expect(calls, 1);

    // 失败刚发生：短时间内不该再打一次。
    expect(controller.needsProbe(area), isFalse);

    // 但也不能冻结整个新鲜期；这里直接验证失败时钟比新鲜期短。
    expect(AreaLivenessController.retryAfter, lessThan(AreaLivenessController.freshFor));
  });

  test('没有身份键的分区不探测', () async {
    var calls = 0;
    controller.roomProbeOverride = (_) async {
      calls++;
      return <LiveRoom>[];
    };
    final anonymous = LiveArea(platform: 'douyu', areaId: '', areaName: 'x');

    await controller.probe(anonymous);

    expect(calls, 0);
    expect(controller.stateOf(anonymous), AreaLiveness.unknown);
  });

  test('聚合平台不探测', () async {
    var calls = 0;
    controller.roomProbeOverride = (_) async {
      calls++;
      return <LiveRoom>[];
    };
    final area = _area('a', platform: 'all');

    await controller.probe(area);

    expect(calls, 0);
  });

  test('并发上限之外的探测直接跳过，不排队', () async {
    final gates = <Completer<List<LiveRoom>>>[];
    controller.roomProbeOverride = (area) {
      final gate = Completer<List<LiveRoom>>();
      gates.add(gate);
      return gate.future;
    };

    // 触发超过上限数量的探测。
    for (var i = 0; i < AreaLivenessController.maxConcurrentProbes + 2; i++) {
      unawaited(controller.probe(_area('a$i')));
    }
    await Future<void>.delayed(Duration.zero);

    expect(controller.inFlightCount, AreaLivenessController.maxConcurrentProbes);
    expect(gates.length, AreaLivenessController.maxConcurrentProbes);

    for (final gate in gates) {
      gate.complete(<LiveRoom>[]);
    }
    await Future<void>.delayed(Duration.zero);
  });

  test('invalidate 清空结论，让下一次构建重新探测', () async {
    controller.roomProbeOverride = (_) async => <LiveRoom>[];
    final area = _area('a');
    await controller.probe(area);
    expect(controller.stateOf(area), AreaLiveness.noLive);

    controller.invalidate();

    expect(controller.stateOf(area), AreaLiveness.unknown);
    expect(controller.needsProbe(area), isTrue);
  });

  test('同一分区在不同平台的结论互相隔离', () async {
    controller.roomProbeOverride = (area) async =>
        area.platform == 'douyu' ? <LiveRoom>[] : <LiveRoom>[LiveRoom(roomId: 'r')];
    final douyu = _area('same', platform: 'douyu');
    final huya = _area('same', platform: 'huya');

    await controller.probe(douyu);
    await controller.probe(huya);

    expect(controller.stateOf(douyu), AreaLiveness.noLive);
    expect(controller.stateOf(huya), AreaLiveness.live);
  });
}