import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_resolver.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';

LiveArea _area(String id, {String platform = 'stripchat'}) =>
    LiveArea(platform: platform, areaType: '', areaId: id, areaName: 'tag-$id');

void main() {
  setUp(() {
    AreaCoverResolver.instance.reset();
    AreaCoverResolver.instance.clearFailures();
  });

  test('同一分区同时只发一次插件请求', () async {
    int calls = 0;
    final Completer<String?> gate = Completer<String?>();
    final AreaCoverResolver resolver = AreaCoverResolver(
      loader: (String platform, LiveArea area) {
        calls++;
        return gate.future;
      },
    );

    final LiveArea area = _area('dedupe');
    final Future<String?> first = resolver.resolve('stripchat', area);
    final Future<String?> second = resolver.resolve('stripchat', area);
    gate.complete('https://img.example.com/a.jpg');

    expect(await first, 'https://img.example.com/a.jpg');
    expect(await second, 'https://img.example.com/a.jpg');
    expect(calls, 1);
    resolver.reset();
  });

  test('卡片被回收（调用方不再关心结果）时封面仍写入缓存', () async {
    int calls = 0;
    final AreaCoverResolver resolver = AreaCoverResolver(
      loader: (String platform, LiveArea area) async {
        calls++;
        return 'https://img.example.com/cached.jpg';
      },
    );

    // 模拟网格滚动：拿到 Future 的卡片立刻被销毁，没有人 await 它。
    unawaited(resolver.resolve('stripchat', _area('recycled')));
    await pumpEventQueue();

    expect(AreaPicMapper.getAutoCover('stripchat', 'recycled'), 'https://img.example.com/cached.jpg');
    // 滚回来时直接命中缓存，不再请求插件。
    expect(await resolver.resolve('stripchat', _area('recycled')), 'https://img.example.com/cached.jpg');
    expect(calls, 1);
    resolver.reset();
  });

  test('失败的分区在 TTL 内不再重试，避免滚动一次打一轮超时', () async {
    int calls = 0;
    final AreaCoverResolver resolver = AreaCoverResolver(
      loader: (String platform, LiveArea area) async {
        calls++;
        throw StateError('plugin offline');
      },
      failureTtl: const Duration(minutes: 5),
    );

    expect(await resolver.resolve('stripchat', _area('failing')), isNull);
    expect(await resolver.resolve('stripchat', _area('failing')), isNull);
    expect(calls, 1);

    resolver.clearFailures();
    expect(await resolver.resolve('stripchat', _area('failing')), isNull);
    expect(calls, 2);
    resolver.reset();
  });

  test('并发请求不超过上限', () async {
    int active = 0;
    int peak = 0;
    final AreaCoverResolver resolver = AreaCoverResolver(
      loader: (String platform, LiveArea area) async {
        active++;
        peak = active > peak ? active : peak;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        return 'https://img.example.com/${area.areaId}.jpg';
      },
      maxConcurrent: 3,
    );

    final List<String?> covers = await Future.wait(<Future<String?>>[
      for (int i = 0; i < 9; i++) resolver.resolve('stripchat', _area('c$i')),
    ]);

    expect(covers.whereType<String>().length, 9);
    expect(peak, lessThanOrEqualTo(3));
    resolver.reset();
  });

  test('空结果按失败处理，不写入缓存', () async {
    final AreaCoverResolver resolver = AreaCoverResolver(loader: (String platform, LiveArea area) async => '');

    expect(await resolver.resolve('stripchat', _area('empty')), isNull);
    expect(AreaPicMapper.getAutoCover('stripchat', 'empty'), isNull);
    resolver.reset();
  });
}