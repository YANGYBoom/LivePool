import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/domains/live/presentation/areas/area_cover_validator.dart';
import 'package:livepool/domains/live/presentation/areas/area_pic_mapper.dart';

void main() {
  group('分类封面自适应映射', () {
    test('精确与同义叫法命中同一张图', () {
      expect(AreaPicMapper.matchCurated('跳舞'), AreaPicMapper.matchCurated('舞蹈'));
      expect(AreaPicMapper.matchCurated('脱口秀'), AreaPicMapper.matchCurated('相声'));
      expect(AreaPicMapper.matchCurated('音乐'), AreaPicMapper.matchCurated('唱歌'));
      expect(AreaPicMapper.matchCurated('跳舞'), isNotEmpty);
    });

    test('带修饰的板块名也能命中', () {
      expect(AreaPicMapper.matchCurated('舞蹈直播'), AreaPicMapper.matchCurated('跳舞'));
      expect(AreaPicMapper.matchCurated('音乐台'), AreaPicMapper.matchCurated('音乐'));
      expect(AreaPicMapper.matchCurated('户外探险'), AreaPicMapper.matchCurated('户外'));
    });

    test('常见板块都有精选封面', () {
      for (final name in [
        '热门',
        '颜值',
        '星秀',
        '才艺',
        '美食',
        '二次元',
        '体育',
        '科技',
        '旅游',
        '购物',
        '棋牌',
        '交友',
        '一起看',
        '宠物',
        '闲聊',
        '电台',
      ]) {
        expect(AreaPicMapper.matchCurated(name), isNotEmpty, reason: '缺少 $name 的精选封面');
      }
    });

    test('无关名称不硬套图，交给后续兜底', () {
      expect(AreaPicMapper.matchCurated('qwrtzxcv'), isEmpty);
      expect(AreaPicMapper.matchCurated(''), isEmpty);
      expect(AreaPicMapper.matchCurated(null), isEmpty);
    });

    test('精选合集清单去重且可用', () {
      final list = AreaPicMapper.curatedCollections;
      expect(list.length, greaterThan(30));
      expect(list.map((e) => e.label).toSet(), hasLength(list.length));
      expect(list.map((e) => e.cover).toSet(), hasLength(list.length));
      expect(list.every((e) => e.cover.startsWith('builtin:') || e.cover.startsWith('http')), isTrue);
    });

    test('补齐的常见游戏与生活板块也有封面', () {
      for (final name in ['王者荣耀', '英雄联盟', '和平精英', '原神', '我的世界', '炉石传说', '赛车', '健身', '绘画', '摄影', '军事', '财经']) {
        expect(AreaPicMapper.matchCurated(name), isNotEmpty, reason: '缺少 $name 的精选封面');
      }
      expect(AreaPicMapper.matchCurated('王者荣耀'), isNot(AreaPicMapper.matchCurated('英雄联盟')));
      expect(AreaPicMapper.matchCurated('交友'), isNot(AreaPicMapper.matchCurated('交友互动')));
    });

    test('开启一键替换的平台优先使用精选合集封面', () {
      const original = 'https://example.com/xiaoxinxin-pink.png';
      final url = AreaPicMapper.resolveCover(platform: 'angel_xiaoxinxin', areaName: '音乐', areaPic: original);
      expect(url, AreaPicMapper.matchCurated('音乐'));
      expect(url, isNot(original));
    });

    test('未开启一键替换的平台保留平台封面', () {
      const original = 'https://example.com/douyu-cover.png';
      expect(AreaPicMapper.resolveCover(platform: 'douyu', areaName: '音乐', areaPic: original), original);
    });
  });

  group('板块封面校验', () {
    test('失效封面换成精选映射里的同类封面', () async {
      final area = LiveArea(
        platform: 'angel_huajiao',
        areaId: 'dance',
        areaName: '跳舞',
        areaPic: 'https://invalid.invalid/cover.png',
      );
      final changed = await AreaCoverValidator.sanitize([area]);
      expect(changed, isTrue);
      expect(area.areaPic, AreaPicMapper.matchCurated('跳舞'));
    });

    test('没有封面的板块不受影响', () async {
      final area = LiveArea(platform: 'angel_huajiao', areaId: 'talk', areaName: '脱口秀', areaPic: '');
      expect(await AreaCoverValidator.sanitize([area]), isFalse);
      expect(area.areaPic, isEmpty);
    });

    test('能下载但尺寸过小的封面判为坏图', () async {
      final server = await _serveBytes(base64Decode(_onePixelPng));
      addTearDown(() => server.close(force: true));
      final area = LiveArea(
        platform: 'angel_test',
        areaId: 'dance',
        areaName: '跳舞',
        areaPic: 'http://127.0.0.1:${server.port}/tiny.png',
      );
      expect(await AreaCoverValidator.sanitize([area]), isTrue);
      expect(area.areaPic, AreaPicMapper.matchCurated('跳舞'));
    });

    test('能下载但已损坏的文件判为坏图', () async {
      final server = await _serveBytes(Uint8List(1500));
      addTearDown(() => server.close(force: true));
      final area = LiveArea(
        platform: 'angel_test',
        areaId: 'talk',
        areaName: '脱口秀',
        areaPic: 'http://127.0.0.1:${server.port}/broken.png',
      );
      expect(await AreaCoverValidator.sanitize([area]), isTrue);
      expect(area.areaPic, AreaPicMapper.matchCurated('脱口秀'));
    });

    test('正常尺寸的封面保留原图', () async {
      final bytes = await File('assets/images/twitch.png').readAsBytes();
      final server = await _serveBytes(bytes);
      addTearDown(() => server.close(force: true));
      final url = 'http://127.0.0.1:${server.port}/ok.png';
      final area = LiveArea(platform: 'angel_test', areaId: 'ok', areaName: '跳舞', areaPic: url);
      expect(await AreaCoverValidator.sanitize([area]), isFalse);
      expect(area.areaPic, url);
    });
  });
}

const String _onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

Future<HttpServer> _serveBytes(List<int> body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    request.response.headers.contentType = ContentType('image', 'png');
    request.response.add(body);
    await request.response.close();
  });
  return server;
}
