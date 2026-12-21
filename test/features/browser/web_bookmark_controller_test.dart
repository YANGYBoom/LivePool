import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:livepool/core/storage/hive_pref_util.dart';
import 'package:livepool/core/storage/hive_rx.dart';
import 'package:livepool/features/browser/web_bookmark_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox<dynamic>('app_settings', bytes: Uint8List(0));
    await HivePrefUtil.init();
  });

  tearDownAll(() async {
    await Hive.close();
  });

  const html = '''
<DL><p>
<DT><H3>工作</H3>
<DL><p>
<DT><A HREF="https://a.example.com">A</A>
<DT><H3>文档</H3>
<DL><p>
<DT><A HREF="https://b.example.com">B</A>
</DL><p>
</DL><p>
<DT><A HREF="https://c.example.com">C</A>
</DL><p>
''';

  WebBookmarkController freshController() {
    final controller = WebBookmarkController();
    // 控制器共用同一个 Hive 键，每个用例先清空避免互相影响。
    controller.bookmarks.v = [];
    controller.folderOrder.v = [];
    controller.pinnedFolders.v = [];
    return controller;
  }

  test('导入保留文件夹分组', () {
    final controller = freshController();
    controller.importText(html);

    expect(controller.groups, ['工作', '工作/文档']);
    expect(controller.filter(group: '工作/文档').single.title, 'B');
  });

  test('重命名文件夹会同步子文件夹', () {
    final controller = freshController();
    controller.importText(html);

    controller.renameGroup('工作', '项目');

    expect(controller.groups, ['项目', '项目/文档']);
    expect(controller.filter(group: '项目').single.title, 'A');
    expect(controller.filter(group: '项目/文档').single.title, 'B');
  });

  test('删除文件夹会连同子文件夹一起移除', () {
    final controller = freshController();
    controller.importText(html);

    controller.removeGroup('工作');

    expect(controller.bookmarks.v.map((item) => item.title).toList(), ['C']);
  });

  test('编辑网页收藏可修改名称、网址和文件夹', () {
    final controller = freshController();
    controller.importText(html);
    final original = controller.bookmarks.v.firstWhere((item) => item.title == 'A');

    controller.updateBookmark(original.copyWith(title: 'A2', group: '项目/资料'));

    expect(controller.filter(group: '项目/资料').single.title, 'A2');
    expect(controller.groups.contains('工作'), isFalse);
  });

  test('导入同一地址不会重复添加', () {
    final controller = freshController();
    controller.importText(html);
    controller.importText(html);

    expect(controller.bookmarks.v, hasLength(3));
  });

  test('文件夹顺序按拖动结果排列，未记录的排在后面', () {
    final controller = freshController();
    controller.importText(html);

    controller.reorderFolders(['工作/文档', '工作']);

    expect(controller.groups, ['工作/文档', '工作']);
  });

  test('文件夹置顶会排到最前并记录标记', () {
    final controller = freshController();
    controller.importText(html);

    controller.pinFolder('工作/文档', true);

    expect(controller.groups.first, '工作/文档');
    expect(controller.isFolderPinned('工作/文档'), isTrue);
  });

  test('书签置顶移到分组首位，取消置顶保持位置', () {
    final controller = freshController();
    controller.importText(html);
    final target = controller.bookmarks.v.firstWhere((item) => item.title == 'C');

    controller.pinBookmark(target, true);
    expect(controller.filter(group: '').first.title, 'C');
    expect(controller.bookmarks.v.firstWhere((item) => item.id == target.id).pinned, isTrue);

    controller.pinBookmark(target, false);
    expect(controller.filter(group: '').first.title, 'C');
    expect(controller.bookmarks.v.firstWhere((item) => item.id == target.id).pinned, isFalse);
  });

  test('排序与置顶状态可经备份字段往返', () {
    final controller = freshController();
    controller.importText(html);
    controller.reorderFolders(['工作/文档', '工作']);
    controller.pinFolder('工作', true);
    final target = controller.bookmarks.v.firstWhere((item) => item.title == 'C');
    controller.pinBookmark(target, true);

    final json = controller.toJson();
    final restored = freshController()..fromJson(json);

    expect(restored.groups, ['工作', '工作/文档']);
    expect(restored.isFolderPinned('工作'), isTrue);
    expect(restored.bookmarks.v.firstWhere((item) => item.title == 'C').pinned, isTrue);
  });
}
