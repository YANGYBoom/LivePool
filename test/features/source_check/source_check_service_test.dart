import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_area.dart';
import 'package:livepool/core/models/live_category.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/core/models/live_room.dart';
import 'package:livepool/domains/live/presentation/source_check/source_check_service.dart';
import 'package:livepool/shared/platforms/live_site.dart';

final class _FakeSite extends LiveSite implements LiveSiteRoomRefresher {
  _FakeSite({
    this.categories = const <LiveCategory>[],
    this.roomsByArea = const <String, List<List<LiveRoom>>>{},
    this.recommendRooms = const <LiveRoom>[],
    this.detailStatus = LiveStatus.offline,
    this.qualities = const <LivePlayQuality>[],
    this.urls = const <String>[],
    this.categoriesFail = false,
    this.categoryRoomsFail = false,
    this.recommendFail = false,
    this.fullDetailFails = false,
  });

  final List<LiveCategory> categories;
  final Map<String, List<List<LiveRoom>>> roomsByArea;
  final List<LiveRoom> recommendRooms;
  final LiveStatus detailStatus;
  final List<LivePlayQuality> qualities;
  final List<String> urls;
  final bool categoriesFail;
  final bool categoryRoomsFail;
  final bool recommendFail;
  final bool fullDetailFails;

  int fullDetailCalls = 0;
  int refreshCalls = 0;

  @override
  Future<List<LiveCategory>> getCategores(int page, int pageSize) async {
    if (categoriesFail) throw StateError('categories failed');
    return categories;
  }

  @override
  Future<List<LiveRoom>> getCategoryRooms(LiveArea category, {int page = 1, int pageSize = 30}) async {
    if (categoryRoomsFail) throw StateError('category rooms failed');
    final List<List<LiveRoom>> pages = roomsByArea[category.areaId] ?? const <List<LiveRoom>>[];
    if (page < 1 || page > pages.length) return <LiveRoom>[];
    return pages[page - 1];
  }

  @override
  Future<List<LiveRoom>> getRecommendRooms({int page = 1, int pageSize = 30}) async {
    if (recommendFail) throw StateError('recommend failed');
    if (page != 1) return <LiveRoom>[];
    return recommendRooms;
  }

  @override
  Future<LiveRoom> getRoomDetail(LiveRoom liveroom) async {
    fullDetailCalls++;
    if (fullDetailFails) throw StateError('detail failed');
    return liveroom.copyWith(liveStatus: detailStatus);
  }

  @override
  Future<LiveRoom> getRoomDetailForRefresh(LiveRoom liveroom) async {
    refreshCalls++;
    return liveroom.copyWith(liveStatus: detailStatus);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({required LiveRoom liveroom}) async => qualities;

  @override
  Future<List<String>> getPlayUrls({required LiveRoom liveroom, required LivePlayQuality quality}) async => urls;
}

final class _HttpFixture {
  _HttpFixture._(this._server, this.url);

  static Future<_HttpFixture> start(List<int> bytes) async {
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    server.listen((HttpRequest request) async {
      request.response.statusCode = HttpStatus.ok;
      request.response.add(bytes);
      await request.response.close();
    });
    final Uri url = Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      path: '/live/stream.flv',
    );
    return _HttpFixture._(server, url);
  }

  final HttpServer _server;
  final Uri url;

  Future<void> close() => _server.close(force: true);
}

LiveRoom _room(String id) =>
    LiveRoom(roomId: id, platform: 'fake', nick: 'nick-$id', title: 'title-$id', liveStatus: LiveStatus.live);

void main() {
  group('enumerate', () {
    test('collects rooms across pages and de-duplicates', () async {
      final LiveArea area = LiveArea(platform: 'fake', areaType: 'x', areaId: 'a1', areaName: 'A');
      final _FakeSite site = _FakeSite(
        categories: <LiveCategory>[
          LiveCategory(id: 'c1', name: 'C', children: <LiveArea>[area]),
        ],
        roomsByArea: <String, List<List<LiveRoom>>>{
          'a1': <List<LiveRoom>>[
            <LiveRoom>[_room('1'), _room('2')],
            <LiveRoom>[_room('2'), _room('3')],
            <LiveRoom>[],
          ],
        },
      );
      final SourceCheckService service = SourceCheckService(pageSize: 2);

      final List<LiveRoom> rooms = await service.enumerate(site);

      expect(rooms.map((LiveRoom r) => r.roomId).toList(), <String>['1', '2', '3']);
    });

    test('stops at maxRooms', () async {
      final LiveArea area = LiveArea(platform: 'fake', areaType: 'x', areaId: 'a1', areaName: 'A');
      final _FakeSite site = _FakeSite(
        categories: <LiveCategory>[
          LiveCategory(id: 'c1', name: 'C', children: <LiveArea>[area]),
        ],
        roomsByArea: <String, List<List<LiveRoom>>>{
          'a1': <List<LiveRoom>>[
            <LiveRoom>[_room('1'), _room('2'), _room('3')],
          ],
        },
      );
      final SourceCheckService service = SourceCheckService(maxRooms: 2);

      final List<LiveRoom> rooms = await service.enumerate(site);

      expect(rooms.length, 2);
    });

    test('falls back to recommend rooms when every category fails', () async {
      final LiveArea area = LiveArea(platform: 'fake', areaType: 'x', areaId: 'a1', areaName: 'A');
      final _FakeSite site = _FakeSite(
        categories: <LiveCategory>[
          LiveCategory(id: 'c1', name: 'C', children: <LiveArea>[area]),
        ],
        categoryRoomsFail: true,
        recommendRooms: <LiveRoom>[_room('9'), _room('10')],
      );
      final SourceCheckService service = SourceCheckService();

      final List<LiveRoom> rooms = await service.enumerate(site);

      expect(rooms.map((LiveRoom r) => r.roomId).toList(), <String>['9', '10']);
    });

    test('throws when both directory and recommend fail', () async {
      final _FakeSite site = _FakeSite(categoriesFail: true, recommendFail: true);
      final SourceCheckService service = SourceCheckService();

      expect(service.enumerate(site), throwsA(isA<SourceCheckEnumerationException>()));
    });
  });

  group('checkRoom', () {
    test('offline room is unplayable with offline reason', () async {
      final _FakeSite site = _FakeSite(detailStatus: LiveStatus.offline);
      final SourceCheckService service = SourceCheckService();
      final SourceCheckTask task = SourceCheckTask(
        platform: 'fake',
        platformName: 'Fake',
        site: site,
        room: _room('1'),
      );

      final SourceCheckRoomResult result = await service.checkRoom(task);

      expect(result.playable, isFalse);
      expect(result.reason, SourceCheckReason.offline);
      // 取画质需要完整详情，不能只走卡片刷新用的轻量接口。
      expect(site.fullDetailCalls, 1);
      expect(site.refreshCalls, 0);
    });

    test('falls back to light refresh when the full detail fails', () async {
      final _FakeSite site = _FakeSite(detailStatus: LiveStatus.offline, fullDetailFails: true);
      final SourceCheckService service = SourceCheckService();
      final SourceCheckTask task = SourceCheckTask(
        platform: 'fake',
        platformName: 'Fake',
        site: site,
        room: _room('1'),
      );

      final SourceCheckRoomResult result = await service.checkRoom(task);

      expect(result.reason, SourceCheckReason.offline);
      expect(site.refreshCalls, 1);
    });

    test('live room without qualities is unplayable', () async {
      final _FakeSite site = _FakeSite(detailStatus: LiveStatus.live);
      final SourceCheckService service = SourceCheckService();
      final SourceCheckTask task = SourceCheckTask(
        platform: 'fake',
        platformName: 'Fake',
        site: site,
        room: _room('1'),
      );

      final SourceCheckRoomResult result = await service.checkRoom(task);

      expect(result.playable, isFalse);
      expect(result.reason, SourceCheckReason.noQuality);
    });

    test('live room whose stream returns FLV bytes is playable', () async {
      final _HttpFixture fixture = await _HttpFixture.start(<int>[0x46, 0x4C, 0x56, 0x01, 0x05, 0x00, 0x00, 0x00]);
      addTearDown(fixture.close);
      final _FakeSite site = _FakeSite(
        detailStatus: LiveStatus.live,
        qualities: <LivePlayQuality>[LivePlayQuality(quality: '原画', sort: 10)],
        urls: <String>[fixture.url.toString()],
      );
      final SourceCheckService service = SourceCheckService(dio: Dio());
      final SourceCheckTask task = SourceCheckTask(
        platform: 'fake',
        platformName: 'Fake',
        site: site,
        room: _room('1'),
      );

      final SourceCheckRoomResult result = await service.checkRoom(task);

      expect(result.playable, isTrue);
      expect(result.qualityLabel, '原画');
    });

    test('live room whose stream returns an HTML error page is unplayable', () async {
      final _HttpFixture fixture = await _HttpFixture.start(Uint8List.fromList('<html>forbidden</html>'.codeUnits));
      addTearDown(fixture.close);
      final _FakeSite site = _FakeSite(
        detailStatus: LiveStatus.live,
        qualities: <LivePlayQuality>[LivePlayQuality(quality: '原画', sort: 10)],
        urls: <String>[fixture.url.toString()],
      );
      final SourceCheckService service = SourceCheckService(dio: Dio());
      final SourceCheckTask task = SourceCheckTask(
        platform: 'fake',
        platformName: 'Fake',
        site: site,
        room: _room('1'),
      );

      final SourceCheckRoomResult result = await service.checkRoom(task);

      expect(result.playable, isFalse);
      expect(result.reason, SourceCheckReason.probeFailed);
    });
  });
}
