import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_test/flutter_test.dart';

/// GetX 的 `Obx` 有一个只在运行时才发作的约束：**闭包里必须至少读一个 Rx**。
///
/// 违反时抛的是 `[Get] the improper use of a GetX has been detected`，不是编译错，
/// `flutter analyze` 也一声不响 —— 只有把这个页面真的跑起来才会炸。这次就是这样：
/// 为了让网页上报的画面比例（一个 `ChangeNotifier`）能触发重排，把
/// `AnimatedBuilder` 包进了 `Obx` 里，`Obx` 闭包于是只剩一个返回 `AnimatedBuilder`
/// 的表达式，一个 Rx 都没碰，进房间直接崩。
///
/// `ChangeNotifier` 和 `Obx` 是两套通知机制：要监听前者就用 `AnimatedBuilder`
/// （或 `ListenableBuilder`），要监听后者才用 `Obx`，**不要互相嵌套兜底**。
///
/// 这里用源码扫描当护栏。是启发式的，但足以挡住「顺手多包一层」这类改动：
/// 每个 `Obx(` 之后的一小段窗口内必须出现读 Rx 的痕迹（`.value` / `.v` / `.obs`
/// 之类），否则报错并指出行号，让人自己去看那处闭包到底读没读东西。
const List<String> _rxReadMarkers = <String>[
  '.value',
  '.obs',
  '.v)',
  '.v,',
  '.v ',
  '.v;',
  '.v\n',
  '.length',
  'isAudioOnlyMode',
  'isDummyVideo',
  'videoPresentationRevision',
];

/// 取出 `Obx(` **开括号之后**、属于这个闭包自身的源码片段。
///
/// 早先版本用固定 480 字符窗口，两头都不对：
/// - 太短（320）会在一段注释后截断，把「注释 + 真正的 Rx 读取」误报成空读；
/// - 太长（480）会跨到下一个 `Obx`，把邻居的 `.value` 算成自己的，**漏报**。
/// 漏报比误报危险：护栏会在真正崩溃的那一行上显示绿色。
///
/// `start` 必须是开括号之后的位置（调用方传 `indexOf('Obx(') + 4`）。从 `O`
/// 开始算会让 `(` 把深度先加一层，括号永远提前一位配对，闭包窗口一路吃到后面
/// 的代码 —— 这也会漏报。
///
/// 找不到配对的右括号（源码被截断等）就退回剩余全文 —— 宁可多看一点，
/// 也不静默通过。
String _windowAfter(String source, int start) {
  int depth = 1;
  int i = start;
  while (i < source.length && depth > 0) {
    final String ch = source[i];
    // 跳过字符串字面量与注释，否则引号里的括号会把配对搞乱。
    if (ch == "'" || ch == '"') {
      final String quote = ch;
      i++;
      while (i < source.length && source[i] != quote) {
        if (source[i] == r'\') i++;
        i++;
      }
      i++;
      continue;
    }
    if (ch == '/' && i + 1 < source.length && source[i + 1] == '/') {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
      continue;
    }
    if (ch == '(' || ch == '[' || ch == '{') depth++;
    if (ch == ')' || ch == ']' || ch == '}') depth--;
    i++;
  }
  return _stripComments(source.substring(start, i));
}

/// 抹掉注释，只留下会被执行的代码。
///
/// 括号配对时 `//` 已经被跳过了，但**返回的片段里仍然带着注释原文**。注释里
/// 随手写一句「别读 `.value`」就能让标记表命中，把一个真的空读判成通过 ——
/// 漏报。而这个护栏存在的全部意义就是不要漏报，所以扫描前必须先把注释挖掉。
///
/// **字符串字面量必须原样保留**：Dart 的 `'${controller.x.value}'` 是插值，
/// 花括号里是真实执行的代码。曾经为了「更严」把整个字面量抹成空格，结果
/// `batteryLevel` 那行 `'${...value}'` 被误报成空读 —— 误报会让这个护栏
/// 失去威信，最后被人关掉，那才是真的没人守着。宁可放过 `Text('...value')`
/// 这种字符串里的假命中。
///
/// 只处理 `//` 行注释：命中播放链路的注释全是这一种，`/* */` 里出现引号会让
/// 字面量识别跟着变复杂，不值得为它引入新的漏报面。
String _stripComments(String window) {
  final StringBuffer buffer = StringBuffer();
  int i = 0;
  while (i < window.length) {
    final String ch = window[i];
    if (ch == "'" || ch == '"') {
      final String quote = ch;
      final int begin = i;
      i++;
      while (i < window.length && window[i] != quote) {
        if (window[i] == r'\') i++;
        i++;
      }
      if (i < window.length) i++;
      buffer.write(window.substring(begin, i));
      continue;
    }
    if (ch == '/' && i + 1 < window.length && window[i + 1] == '/') {
      while (i < window.length && window[i] != '\n') {
        i++;
      }
      continue;
    }
    buffer.write(ch);
    i++;
  }
  return buffer.toString();
}

/// 进房就会挂载的文件。护栏只覆盖这一片 —— 全库扫描会被大量「闭包里调一个
/// 自己会读 Rx 的私有方法」的正常写法淹掉，噪声比信号多。
/// 新增的文件只要在这条链路上，就应当补进来。
const List<String> _playbackPathFiles = <String>[
  'lib/domains/live/presentation/playback/widgets/layout/live_play_content.dart',
  'lib/domains/live/presentation/playback/pages/live_play_page.dart',
  'lib/domains/live/presentation/playback/widgets/layout/live_play_room_info.dart',
  'lib/domains/live/presentation/playback/widgets/layout/live_play_header.dart',
  'lib/domains/live/presentation/playback/widgets/layout/live_play_video.dart',
  'lib/domains/live/presentation/playback/widgets/video_player/video_player.dart',
  'lib/domains/live/presentation/playback/widgets/video_player/split_region_picker.dart',
  'lib/domains/live/presentation/playback/widgets/video_player/video_controller_panel.dart',
  'lib/domains/live/presentation/playback/widgets/resolution_selector/resolutions_row.dart',
];

/// 返回「闭包里一个 Rx 都没读到」的行号列表。
List<int> _offendersIn(String path) => offendersInSource(File(path).readAsStringSync());

/// 对一段源码做同样的扫描。抽出来是为了让扫描逻辑本身也能被测 ——
/// 一个只会说「通过」的护栏比没有护栏更糟。
@visibleForTesting
List<int> offendersInSource(String source) {
  final List<int> offenders = <int>[];

  int index = source.indexOf('Obx(');
  while (index >= 0) {
    // 传开括号之后的位置：`Obx(` 的 `(` 属于这个调用自己，不能算进闭包体。
    final String window = _windowAfter(source, index + 4);
    final bool readsRx = _rxReadMarkers.any(window.contains);
    if (!readsRx) offenders.add('\n'.allMatches(source.substring(0, index)).length + 1);
    index = source.indexOf('Obx(', index + 1);
  }
  return offenders;
}

void main() {
  test('播放页里每个 Obx 闭包都真的读了 Rx（否则运行时才崩）', () {
    const String path = 'lib/domains/live/presentation/playback/widgets/layout/live_play_content.dart';
    final List<int> offenders = _offendersIn(path);

    expect(
      offenders,
      isEmpty,
      reason:
          'Obx 闭包没读到任何 Rx，进房间会抛 "[Get] the improper use of a GetX has been detected"。'
          '行号：$offenders。要继续监听 ChangeNotifier，用 AnimatedBuilder / ListenableBuilder，'
          '不要在它外面再套一层 Obx。',
    );
  });

  test('整条进房链路都没有空读的 Obx', () {
    final Map<String, List<int>> byFile = <String, List<int>>{};
    for (final String path in _playbackPathFiles) {
      final File file = File(path);
      // 文件被重命名/合并时应当来这里更新清单，而不是静默跳过。
      expect(file.existsSync(), isTrue, reason: '护栏清单里的文件不存在了：$path');
      final List<int> offenders = _offendersIn(path);
      if (offenders.isNotEmpty) byFile[path] = offenders;
    }

    expect(
      byFile,
      isEmpty,
      reason:
          '这些文件里的 Obx 闭包一个 Rx 都没读到，进房会在运行时抛 '
          '"[Get] the improper use of a GetX has been detected"，整页变红。'
          '要么在闭包里显式读一个 Rx（例如 `settings.portraitRoomOverrides.length`），'
          '要么去掉这层 Obx 改用 AnimatedBuilder。',
    );
  });

  test('视频区只用 AnimatedBuilder 监听 webSplit，不再套 Obx', () {
    const String path = 'lib/domains/live/presentation/playback/widgets/layout/live_play_content.dart';
    final String source = File(path).readAsStringSync();

    // 定位 _buildPlayerSurface 的函数体（到下一个同名缩进级的方法声明前）。
    final int start = source.indexOf('Widget _buildPlayerSurface(');
    expect(start, greaterThan(0), reason: '找不到 _buildPlayerSurface，测试需要跟着代码更新');
    final int end = source.indexOf('Widget _buildPlayerSurfaceBody(', start);
    expect(end, greaterThan(start));
    final String body = source.substring(start, end);

    expect(
      body.contains('AnimatedBuilder'),
      isTrue,
      reason: '必须显式监听 controller.webSplit，否则网页报来 9:16 之后视频区不会重算高度',
    );
    expect(
      body.contains('Obx('),
      isFalse,
      reason: '这里包 Obx 会空读（闭包只返回 AnimatedBuilder），运行时崩溃',
    );
  });

  group('扫描逻辑本身', () {
    test('纯返回一个不读 Rx 的 widget：必须判为空读', () {
      // Dart 的多行字符串会吞掉 `'''` 后紧跟的第一个换行，所以内容从
      // `Widget build() {` 开始，`Obx(` 落在第 2 行。
      const String source = '''
Widget build() {
  return Obx(() {
    return const Text('房间');
  });
}''';
      expect(offendersInSource(source), <int>[2]);
    });

    test('读了 .value：不算空读', () {
      const String source = '''
Widget build() {
  return Obx(() {
    final v = controller.showController.value;
    return Text('\$v');
  });
}''';
      expect(offendersInSource(source), isEmpty);
    });

    test('读了 .v（Hive 扩展）：不算空读', () {
      const String source = '''
Widget build() {
  return Obx(() {
    final v = settings.enableAsmrSleepMode.v;
    return Text('\$v');
  });
}''';
      expect(offendersInSource(source), isEmpty);
    });

    test('注释很长、Rx 读取被推到后面：仍然算读到了', () {
      // 这正是 video_controller_panel 竖屏方向按钮被误报的情形。
      final String source = '''
Widget build() {
  return Obx(() {
    ${'// 解释用的注释。\n    ' * 20}
    settings.portraitRoomOverrides.length;
    return const Text('x');
  });
}''';
      expect(offendersInSource(source), isEmpty, reason: '窗口 480 应当跨过注释块');
    });

    test('一个文件里多个 Obx：只报空读的那个', () {
      const String source = '''
Widget a() => Obx(() => const Text('x'));
Widget b() => Obx(() {
  final v = s.x.value;
  return Text('\$v');
});
Widget c() => Obx(() => const Text('y'));''';
      // 多行字符串吞掉首个换行：a 在第 1 行、c 在第 6 行；b 读了 Rx 不上榜。
      // 这个用例正是为了盯住「窗口吃到邻居」的漏报：一旦 b 被算成空读，
      // 说明括号配对又错了。
      expect(offendersInSource(source), <int>[1, 6]);
    });

    test('注释里写 .value 不算读到 —— 那是漏报', () {
      // 这条来自真实场景：修复空读时手写一句「这里本来读 .value」当解释，
      // 结果护栏立刻变绿，而闭包其实一个 Rx 都没碰。注释要能被挖掉。
      const String source = '''
Widget build() {
  return Obx(() {
    // 以前这里读 controller.x.value，现在改成常量了。
    return const Text('房间');
  });
}''';
      expect(offendersInSource(source), <int>[2], reason: '注释里的 .value 不能当作 Rx 读取');
    });

    test('字符串插值里的读取算读到 —— 那是真的在执行', () {
      // `${...}` 的花括号里是 Dart 代码。曾把整个字面量抹成空格，
      // 结果 batteryLevel 那行 `'${controller.batteryLevel.value}'`
      // 被误报空读。误报会让护栏失去威信。
      const String source = '''
Widget build() {
  return Obx(
    () => Text(
      '\${controller.batteryLevel.value}',
    ),
  );
}''';
      expect(offendersInSource(source), isEmpty);
    });

    test('真正的读取和注释混在一起：以代码为准，判为读到', () {
      const String source = '''
Widget build() {
  return Obx(() {
    // 这段注释解释了为什么必须读 .value
    final v = settings.enableAsmrSleepMode.v;
    return Text('\$v');
  });
}''';
      expect(offendersInSource(source), isEmpty);
    });
  });
}