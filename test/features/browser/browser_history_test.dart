import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/features/browser/browser_history.dart';
import 'package:livepool/features/browser/browser_history_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  group('历史地址规范化', () {
    test('只保留 http(s) 页面并去掉片段', () {
      expect(normalizeBrowserHistoryUrl('https://example.com/a#top'), 'https://example.com/a');
      expect(normalizeBrowserHistoryUrl(' http://example.com '), 'http://example.com');
      expect(normalizeBrowserHistoryUrl('https://example.com/?q=1#h'), 'https://example.com/?q=1');
    });

    test('非网页地址和空值不记录', () {
      expect(normalizeBrowserHistoryUrl(null), isNull);
      expect(normalizeBrowserHistoryUrl(''), isNull);
      expect(normalizeBrowserHistoryUrl('mailto:hi@example.com'), isNull);
      expect(normalizeBrowserHistoryUrl('javascript:alert(1)'), isNull);
    });
  });

  group('历史记录写入', () {
    final visitedAt = DateTime(2026, 12, 14, 10, 30);

    test('新访问排在最前，标题为空时用域名兜底', () {
      final next = recordBrowserHistory(const [], title: '  ', url: 'https://example.com/page', visitedAt: visitedAt);

      expect(next, hasLength(1));
      expect(next.first.title, 'example.com');
      expect(next.first.url, 'https://example.com/page');
      expect(next.first.visitedAt, visitedAt);
    });

    test('重复访问同一地址只保留最新一条并移到顶部', () {
      final initial = recordBrowserHistory(
        const [],
        title: '旧标题',
        url: 'https://example.com/page#top',
        visitedAt: visitedAt,
      );
      final next = recordBrowserHistory(
        initial,
        title: '新标题',
        url: 'https://example.com/page',
        visitedAt: visitedAt.add(const Duration(minutes: 5)),
      );

      expect(next, hasLength(1));
      expect(next.first.title, '新标题');
      expect(next.first.visitedAt, visitedAt.add(const Duration(minutes: 5)));
    });

    test('超出上限时丢弃最旧的记录', () {
      final next = recordBrowserHistory(
        [BrowserHistoryEntry(title: '旧', url: 'https://old.com', visitedAt: visitedAt)],
        title: '新',
        url: 'https://new.com',
        visitedAt: visitedAt,
        limit: 1,
      );

      expect(next.map((entry) => entry.url).toList(), ['https://new.com']);
    });

    test('无效地址不会改动已有记录', () {
      final current = [BrowserHistoryEntry(title: '已有', url: 'https://example.com', visitedAt: visitedAt)];
      final next = recordBrowserHistory(current, title: null, url: 'about:blank', visitedAt: visitedAt);

      expect(next.map((entry) => entry.url).toList(), ['https://example.com']);
    });

    test('JSON 往返保留标题、地址与时间', () {
      final entry = BrowserHistoryEntry(title: '示例', url: 'https://example.com', visitedAt: visitedAt);

      final restored = BrowserHistoryEntry.fromJson(entry.toJson());

      expect(restored.title, entry.title);
      expect(restored.url, entry.url);
      expect(restored.visitedAt, entry.visitedAt);
    });
  });

  group('历史时间展示', () {
    test('同年只显示月日与时间，跨年补年份', () {
      expect(formatBrowserHistoryTime(DateTime(2026, 12, 14, 9, 5), now: DateTime(2026, 12, 14, 10)), '12-14 09:05');
      expect(
        formatBrowserHistoryTime(DateTime(2025, 1, 2, 23, 59), now: DateTime(2026, 12, 14, 10)),
        '2025-01-02 23:59',
      );
    });
  });

  group('历史控制器', () {
    test('记录、搜索、删除与清空', () {
      final controller = BrowserHistoryController();
      controller.clear();
      controller.record(title: '谷歌', url: 'https://www.google.com');
      controller.record(title: '必应', url: 'https://m.bing.com');

      expect(controller.entries.v.map((entry) => entry.title).toList(), ['必应', '谷歌']);
      expect(controller.filter('goog').map((entry) => entry.title).toList(), ['谷歌']);

      controller.remove(controller.entries.v.first);
      expect(controller.entries.v.map((entry) => entry.url).toList(), ['https://www.google.com']);

      controller.clear();
      expect(controller.entries.v, isEmpty);
    });
  });
}
