import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';

/// 分区兜底封面的落盘：插件平台的分区几乎没有 icon，每张卡片都要问一次插件。
/// 不落盘就会「每次重进 App 都重新取一遍分区图标」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Box<dynamic> box;

  setUp(() async {
    box = await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
    AreaPicMapper.resetAutoCoversForTesting();
  });

  tearDown(() async {
    AreaPicMapper.resetAutoCoversForTesting();
    await box.clear();
    await box.close();
  });

  test('冷启动后兜底封面还在，不需要再请求插件', () async {
    AreaPicMapper.setAutoCover('xiaoya', 'xy_123', 'https://cdn.example.com/a.jpg');
    await AreaPicMapper.flushAutoCovers();

    // 模拟重启：内存清空后从本地设置读回。
    AreaPicMapper.resetAutoCoversForTesting();
    expect(AreaPicMapper.getAutoCover('xiaoya', 'xy_123'), 'https://cdn.example.com/a.jpg');
  });

  test('按平台 + 分区区分，不串封面', () async {
    AreaPicMapper.setAutoCover('xiaoya', 'xy_1', 'https://cdn.example.com/1.jpg');
    AreaPicMapper.setAutoCover('stripchat', 'xy_1', 'https://cdn.example.com/2.jpg');
    await AreaPicMapper.flushAutoCovers();

    AreaPicMapper.resetAutoCoversForTesting();
    expect(AreaPicMapper.getAutoCover('xiaoya', 'xy_1'), 'https://cdn.example.com/1.jpg');
    expect(AreaPicMapper.getAutoCover('stripchat', 'xy_1'), 'https://cdn.example.com/2.jpg');
    expect(AreaPicMapper.getAutoCover('xiaoya', 'xy_2'), isNull);
  });

  test('本地内容是坏 JSON 时安静降级', () async {
    await box.put(AreaPicMapper.autoCoverPrefKey, '{not-json');
    AreaPicMapper.resetAutoCoversForTesting();
    expect(AreaPicMapper.getAutoCover('xiaoya', 'xy_1'), isNull);
  });
}