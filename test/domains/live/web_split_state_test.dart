import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_split_controller.dart';

/// 小心心 PK 房的分屏状态解析。
///
/// 这段逻辑的存在意义是把「网页报了什么」收敛成「界面能安全渲染什么」：
/// 网页的 PK 状态在人数、时序上都不稳定，任何一条消息都不能把用户已经选好的
/// 全屏视角打掉，也不能让界面进入越界索引。
void main() {
  group('parseSplitSnapshot', () {
    test('两人 PK：格子名与顺序原样带出，未全屏', () {
      final SplitSnapshot? snapshot = parseSplitSnapshot(
        '{"count":2,"names":["UU禧","小福气_舞"],"focused":-1,"audio":"idle"}',
      );

      expect(snapshot, isNotNull);
      expect(snapshot!.names, <String>['UU禧', '小福气_舞']);
      expect(snapshot.focused, -1);
      expect(snapshot.audio, SplitAudioMode.idle);
    });

    test('全屏选中第 1 格且声音分得开', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B"],"focused":1,"audio":"isolated"}',
      )!;

      expect(snapshot.focused, 1);
      expect(snapshot.audio, SplitAudioMode.isolated);
    });

    test('索引越界要收敛成未全屏，不能让界面高亮一个不存在的格子', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B"],"focused":5,"audio":"isolated"}',
      )!;

      expect(snapshot.focused, -1);
      // 声音状态照实保留：退出全屏是画面的决定，不连坐音频可用性。
      expect(snapshot.audio, SplitAudioMode.isolated);
    });

    test('人数变少到 0 时一切归零', () {
      final SplitSnapshot snapshot = parseSplitSnapshot('{"names":[],"focused":0,"audio":"idle"}')!;

      expect(snapshot.names, isEmpty);
      expect(snapshot.focused, -1);
    });

    test('坏 JSON / 非对象一律返回 null，调用方保持现状', () {
      expect(parseSplitSnapshot('not json'), isNull);
      expect(parseSplitSnapshot(''), isNull);
      expect(parseSplitSnapshot('[1,2]'), isNull);
      expect(parseSplitSnapshot('"text"'), isNull);
    });

    test('缺字段时退化为「无格子、未全屏、不干预声音」', () {
      final SplitSnapshot snapshot = parseSplitSnapshot('{}')!;

      expect(snapshot.names, isEmpty);
      expect(snapshot.focused, -1);
      expect(snapshot.audio, SplitAudioMode.idle);
    });

    test('未知的 audio 值退化为 idle，不猜', () {
      expect(parseSplitSnapshot('{"names":["A","B"],"audio":"whatever"}')!.audio, SplitAudioMode.idle);
    });

    test('三种声音可控度都要能被识别', () {
      expect(
        parseSplitSnapshot('{"names":["A","B"],"audio":"isolated"}')!.audio,
        SplitAudioMode.isolated,
      );
      expect(parseSplitSnapshot('{"names":["A","B"],"audio":"merged"}')!.audio, SplitAudioMode.merged);
      expect(
        parseSplitSnapshot('{"names":["A","B"],"audio":"pending"}')!.audio,
        SplitAudioMode.pending,
      );
    });

    test('主播名两端空白被裁掉，null 退化成空串（界面显示占位）', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["  A  ",null,"B\\n"],"focused":-1,"audio":"idle"}',
      )!;

      expect(snapshot.names, <String>['A', '', 'B']);
    });

    test('三人连麦同样按索引工作，不写死左右两格', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B","C"],"focused":2,"audio":"isolated"}',
      )!;

      expect(snapshot.names.length, 3);
      expect(snapshot.focused, 2);
    });

    test('画面比例按原值带出：竖屏主播 9:16', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["林曦_紫禁"],"focused":-1,"audio":"idle","aspect":0.5625}',
      )!;

      expect(snapshot.aspectRatio, closeTo(0.5625, 0.0001));
    });

    test('横屏主播 16:9 同样原样带出，不被当成竖屏', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B"],"aspect":1.7778}',
      )!;

      expect(snapshot.aspectRatio, closeTo(16 / 9, 0.001));
    });

    test('没报 aspect（老页面或刚进房）时为零，交给调用方用默认值', () {
      expect(parseSplitSnapshot('{"names":["A"]}')!.aspectRatio, 0);
      expect(parseSplitSnapshot('{"names":["A"]}')!.aspectRatio, 0);
    });

    test('荒谬比例一律收敛为「不知道」，不拿它去算布局', () {
      // 0 / 负数 / NaN / 极端长宽：用来算视频区高度会得到零高或千像素高的框。
      for (final String raw in <String>[
        '{"aspect":0}',
        '{"aspect":-1.2}',
        '{"aspect":0.05}',
        '{"aspect":40}',
        '{"aspect":"0.56"}', // 字符串不是数字，不能猜
      ]) {
        expect(parseSplitSnapshot(raw)!.aspectRatio, 0, reason: raw);
      }
    });

    test('比例在闭区间边界上仍算有效，不误伤 1:1 的 PK 拼图', () {
      expect(parseSplitSnapshot('{"aspect":1}')!.aspectRatio, 1);
      expect(parseSplitSnapshot('{"aspect":0.2}')!.aspectRatio, 0.2);
      expect(parseSplitSnapshot('{"aspect":5}')!.aspectRatio, 5);
    });

    test('分屏布局原样带出：四分屏 grid 与左1右N onePlusN 都要能区分', () {
      final SplitSnapshot grid = parseSplitSnapshot(
        '{"names":["A","B","C","D"],"layout":"grid"}',
      )!;
      final SplitSnapshot onePlusN = parseSplitSnapshot(
        '{"names":["A","B","C","D"],"layout":"onePlusN"}',
      )!;

      expect(grid.layout, 'grid');
      expect(onePlusN.layout, 'onePlusN');
      expect(grid.hasSplit, isTrue);
      expect(onePlusN.hasSplit, isTrue);
    });

    test('小窗叠层 overlay 不提供 PK 分屏入口：格子不对应混流里的真实分区', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B","C","D"],"layout":"overlay"}',
      )!;

      expect(snapshot.layout, 'overlay');
      expect(snapshot.hasSplit, isFalse);
    });

    test('缺 layout 的旧上报照常显示入口，不退化', () {
      expect(parseSplitSnapshot('{"names":["A","B"]}')!.hasSplit, isTrue);
    });
  });

  group('WebSplitController', () {
    test('比例变化单独也能触发通知：人数不变、只有比例变', () {
      final WebSplitController controller = WebSplitController();
      int notified = 0;
      controller.addListener(() => notified += 1);

      controller.applyRawState('{"names":["A","B"],"focused":-1,"audio":"idle","aspect":1.7778}');
      expect(notified, 1);

      // PK 从横屏主播换到竖屏主播：格子数、名字、全屏索引全都不变。
      // 漏掉比例比较的话这里会被当成「没变化」，视频区就卡在旧比例的高度上。
      controller.applyRawState('{"names":["A","B"],"focused":-1,"audio":"idle","aspect":0.5625}');
      expect(notified, 2);
      expect(controller.aspectRatio, closeTo(0.5625, 0.0001));

      controller.applyRawState('{"names":["A","B"],"focused":-1,"audio":"idle","aspect":0.5625}');
      expect(notified, 2, reason: '同一份状态重复上报不该刷新界面');

      controller.dispose();
    });

    test('布局切换即使人数、名字、比例都不变也要通知', () {
      final WebSplitController controller = WebSplitController();
      int notified = 0;
      controller.addListener(() => notified += 1);

      controller.applyRawState('{"names":["A","B","C","D"],"focused":-1,"audio":"idle","layout":"grid"}');
      expect(notified, 1);
      // 同一批人，从 2x2 切到左1右N：只换布局也要让界面重新评估入口。
      controller.applyRawState('{"names":["A","B","C","D"],"focused":-1,"audio":"idle","layout":"onePlusN"}');
      expect(notified, 2);

      controller.dispose();
    });

    test('reset 只带回比例时也要清理，不能早退', () {
      final WebSplitController controller = WebSplitController();
      int notified = 0;
      controller.addListener(() => notified += 1);

      // 只报过比例、还没报格子（页面刚起播的瞬间就是这样）。
      controller.applyRawState('{"names":[],"focused":-1,"audio":"idle","aspect":0.5625}');
      expect(controller.aspectRatio, closeTo(0.5625, 0.0001));

      controller.reset();
      expect(controller.aspectRatio, 0);
      expect(notified, greaterThan(0), reason: '留着旧比例会让下一个房间按上个房间的比例算高度');

      controller.dispose();
    });

    test('空快照上 reset 不产生通知，避免无意义刷新', () {
      final WebSplitController controller = WebSplitController();
      int notified = 0;
      controller.addListener(() => notified += 1);

      controller.reset();
      expect(notified, 0);

      controller.dispose();
    });
  });

  group('cells 解析 · 分屏面板按真实排布画缩略图', () {
    test('两人左右分屏：两格位置按顺序原样带出', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B"],"focused":-1,"audio":"idle","cells":['
        '{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0.5,"h":1}]}',
      )!;

      expect(snapshot.cells.length, 2);
      expect(snapshot.cells[0].left, 0);
      expect(snapshot.cells[0].width, closeTo(0.5, 1e-9));
      expect(snapshot.cells[1].left, closeTo(0.5, 1e-9));
      expect(snapshot.cells[1].top, 0);
      expect(snapshot.cells[1].height, 1);
    });

    test('数量与主播名对不上：整份不用，退回按名字平铺', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B","C"],"cells":['
        '{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0.5,"h":1}]}',
      )!;

      expect(snapshot.names.length, 3);
      expect(snapshot.cells, isEmpty);
    });

    test('任意一条坐标缺失、非数字、零面积或越界：整份丢弃，不留半份坐标', () {
      for (final String cells in <String>[
        '[{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0.5}]',
        '[{"x":0,"y":0,"w":0.5,"h":1},{"x":"0.5","y":0,"w":0.5,"h":1}]',
        '[{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0,"h":1}]',
        '[{"x":0,"y":0,"w":0.5,"h":1},{"x":0.7,"y":0,"w":0.5,"h":1}]',
        '[{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0.5,"h":2.5}]',
        '[1,2]',
      ]) {
        final SplitSnapshot snapshot = parseSplitSnapshot('{"names":["A","B"],"cells":$cells}')!;
        expect(snapshot.cells, isEmpty, reason: cells);
        expect(snapshot.hasSplit, isTrue, reason: '坐标不可用不该把分屏入口一起收掉');
      }
    });

    test('容差范围内的轻微越界被夹回画面内，不把整份坐标废掉', () {
      final SplitSnapshot snapshot = parseSplitSnapshot(
        '{"names":["A","B"],"cells":['
        '{"x":-0.01,"y":0,"w":0.51,"h":1.0},{"x":0.5,"y":0,"w":0.52,"h":1}]}',
      )!;

      expect(snapshot.cells.length, 2);
      for (final cell in snapshot.cells) {
        expect(cell.isValid, isTrue);
        expect(cell.left >= 0, isTrue);
        expect(cell.right <= 1.0001, isTrue);
      }
    });
  });

  group('WebSplitController · cells 变化', () {
    test('只有格子位置变化也要通知（名字与人数都没变）', () {
      final WebSplitController controller = WebSplitController();
      int notified = 0;
      controller.addListener(() => notified += 1);

      controller.applyRawState(
        '{"names":["A","B"],"cells":[{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0.5,"h":1}]}',
      );
      expect(notified, 1);
      expect(controller.cells.length, 2);

      controller.applyRawState(
        '{"names":["A","B"],"cells":[{"x":0,"y":0,"w":1,"h":0.5},{"x":0,"y":0.5,"w":1,"h":0.5}]}',
      );
      expect(notified, 2, reason: '左右分屏切上下分屏时面板缩略图必须跟着重排');
      expect(controller.cells.length, 2);
      expect(controller.cells[0].height, closeTo(0.5, 1e-9));

      controller.applyRawState(
        '{"names":["A","B"],"cells":[{"x":0,"y":0,"w":1,"h":0.5},{"x":0,"y":0.5,"w":1,"h":0.5}]}',
      );
      expect(notified, 2);

      controller.dispose();
    });

    test('reset 清掉格子位置', () {
      final WebSplitController controller = WebSplitController();
      controller.applyRawState(
        '{"names":["A","B"],"cells":[{"x":0,"y":0,"w":0.5,"h":1},{"x":0.5,"y":0,"w":0.5,"h":1}]}',
      );
      expect(controller.cells.length, 2);

      controller.reset();
      expect(controller.cells, isEmpty);

      controller.dispose();
    });
  });
}
