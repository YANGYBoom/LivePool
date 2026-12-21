import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/video_player/web_split_controller.dart';

/// PK 分屏入口从内嵌网页底部浮条挪到播放器控制条之后，状态必须能跨组件共享。
///
/// 这里盯住三件事：
/// 1. 页面没报分屏时，控制条不该出现按钮（单主播房间不给假控件）；
/// 2. 页面报了两格以上，状态源立刻可读，控制条才画得出入口；
/// 3. 切换意图要一路走到 delegate —— 控制条自己不碰网页，只发意图。
void main() {
  group('WebSplitController', () {
    test('初始状态没有分屏，控制行不渲染入口', () {
      final split = WebSplitController();
      addTearDown(split.dispose);

      expect(split.hasSplit, isFalse);
      expect(split.isFocused, isFalse);
      expect(split.names, isEmpty);
    });

    test('页面报了两格：状态可读，控制行此时才有入口', () {
      final split = WebSplitController();
      addTearDown(split.dispose);

      split.applyRawState('{"names":["UU禧","小福气_舞"],"focused":-1,"audio":"idle"}');

      expect(split.hasSplit, isTrue);
      expect(split.names, <String>['UU禧', '小福气_舞']);
      expect(split.isFocused, isFalse);
    });

    test('状态真正变化才通知，避免页面每次推送都重建控制条', () {
      final split = WebSplitController();
      addTearDown(split.dispose);
      var notifications = 0;
      split.addListener(() => notifications += 1);

      split.applyRawState('{"names":["A","B"],"focused":-1,"audio":"idle"}');
      expect(notifications, 1);

      // 同样内容再推一次：不重建。
      split.applyRawState('{"names":["A","B"],"focused":-1,"audio":"idle"}');
      expect(notifications, 1);

      // 进了单人视角：这是一个用户可见的变化，必须通知。
      split.applyRawState('{"names":["A","B"],"focused":0,"audio":"merged"}');
      expect(notifications, 2);
      expect(split.focused, 0);
      expect(split.audio, SplitAudioMode.merged);
    });

    test('坏消息不清空已选视角（调用方保持现状）', () {
      final split = WebSplitController();
      addTearDown(split.dispose);

      split.applyRawState('{"names":["A","B"],"focused":1,"audio":"isolated"}');
      expect(split.focused, 1);

      split.applyRawState('not json');
      expect(split.focused, 1, reason: '一条坏消息不该把用户已经选好的视角打掉');
      expect(split.hasSplit, isTrue);
    });

    test('PK 结束后归零：入口跟着消失，不会挂在新房间上', () {
      final split = WebSplitController();
      addTearDown(split.dispose);

      split.applyRawState('{"names":["A","B"],"focused":0,"audio":"idle"}');
      expect(split.hasSplit, isTrue);

      split.applyRawState('{"names":[],"focused":-1,"audio":"idle"}');
      expect(split.hasSplit, isFalse);

      split.applyRawState('{"names":["A","B"],"focused":1,"audio":"idle"}');
      split.reset();
      expect(split.hasSplit, isFalse);
      expect(split.isFocused, isFalse);
    });

    test('切换意图必须走到 delegate —— 控制条自己不碰网页', () {
      final split = WebSplitController();
      addTearDown(split.dispose);
      final delegate = _RecordingDelegate();
      split.delegate = delegate;

      split.toggleSplitFocus(1);

      expect(delegate.requested, <int>[1]);
    });

    test('没有 delegate 时点入口不炸（网页还没加载完）', () {
      final split = WebSplitController();
      addTearDown(split.dispose);

      expect(() => split.toggleSplitFocus(0), returnsNormally);
    });
  });
}

class _RecordingDelegate implements SplitFocusDelegate {
  final List<int> requested = <int>[];

  @override
  void toggleSplitFocus(int index) => requested.add(index);
}