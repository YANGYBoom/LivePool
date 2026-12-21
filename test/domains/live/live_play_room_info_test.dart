import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/core/portrait_stream_support.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_content.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/layout/live_play_room_info.dart';

const Key _videoKey = Key('probe-video');
const Key _infoKey = Key('probe-info');
const Key _resolutionKey = Key('probe-resolution');
const Key _danmakuKey = Key('probe-danmaku');

void _useViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Widget _layout({
  Widget? info,
  PortraitLayoutMode mode = PortraitLayoutMode.balanced,
}) {
  return MaterialApp(
    home: Scaffold(
      body: LivePlayNormalLayout(
        video: const AspectRatio(key: _videoKey, aspectRatio: 16 / 9, child: ColoredBox(color: Color(0xFF102030))),
        info: info,
        resolution: const SizedBox(height: 48, key: _resolutionKey),
        danmaku: const SizedBox.expand(key: _danmakuKey, child: ColoredBox(color: Color(0xFF203040))),
        isPortraitSource: false,
        sourceAspectRatio: 16 / 9,
        portraitLayoutMode: mode,
      ),
    ),
  );
}

void main() {
  testWidgets('stacked phone layout shows the info block between video and controls', (tester) async {
    _useViewport(tester, const Size(393, 850));
    await tester.pumpWidget(_layout(info: const SizedBox(height: 80, key: _infoKey)));

    expect(tester.takeException(), isNull);
    final video = tester.getRect(find.byKey(_videoKey));
    final info = tester.getRect(find.byKey(_infoKey));
    final resolution = tester.getRect(find.byKey(_resolutionKey));
    final danmaku = tester.getRect(find.byKey(_danmakuKey));
    expect(info.top, greaterThanOrEqualTo(video.bottom));
    expect(resolution.top, greaterThanOrEqualTo(info.bottom));
    expect(danmaku.top, greaterThanOrEqualTo(resolution.bottom));
    expect(danmaku.height, greaterThan(0));
  });

  testWidgets('信息块必须占满整行宽度，不能被居中', (tester) async {
    // 用户截图里那行标题看着居中，根因是外层 Column 的 crossAxisAlignment
    // 默认 center：信息块内部用 MainAxisSize.min 收缩到内容宽度，比页面窄，
    // 于是整块被水平居中。改成 stretch 之后它应当和视频、控制行同宽同左。
    //
    // 探针必须用 `width: double.infinity`：信息块真实的根节点是 Padding +
    // Column(min)，它在紧约束下才会撑满。换成 `Align` + 定宽 SizedBox 会
    // 得到一个 120 宽的 rect —— 那量到的是探针自己的宽度，不是布局的宽度，
    // 断言会永远失败（这个坑我真踩了一次）。
    _useViewport(tester, const Size(393, 850));
    await tester.pumpWidget(
      _layout(
        info: SizedBox(
          width: double.infinity,
          height: 80,
          child: const ColoredBox(key: _infoKey, color: Color(0xFF102030)),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final video = tester.getRect(find.byKey(_videoKey));
    final info = tester.getRect(find.byKey(_infoKey));
    final resolution = tester.getRect(find.byKey(_resolutionKey));
    // 三者同左、同宽 —— 任何一处偏离都意味着又回到了居中布局。
    expect(info.left, closeTo(video.left, 0.5), reason: '信息块与视频区必须同一条左边线');
    expect(info.width, closeTo(393, 0.5), reason: '信息块必须撑满整行，而不是收缩到内容宽度');
    expect(resolution.left, closeTo(video.left, 0.5));
  });

  testWidgets('compatibility mode reserves room info height without starving the list', (tester) async {
    _useViewport(tester, const Size(393, 500));
    await tester.pumpWidget(
      _layout(
        info: const SizedBox(height: 80, key: _infoKey),
        mode: PortraitLayoutMode.compatibility,
      ),
    );

    expect(tester.takeException(), isNull);
    final video = tester.getRect(find.byKey(_videoKey));
    final info = tester.getRect(find.byKey(_infoKey));
    final danmaku = tester.getRect(find.byKey(_danmakuKey));
    expect(info.top, greaterThanOrEqualTo(video.bottom));
    expect(danmaku.top, greaterThanOrEqualTo(info.bottom));
    expect(danmaku.height, greaterThan(0));
  });

  testWidgets('room info reserve grows with text scale', (tester) async {
    _useViewport(tester, const Size(393, 850));
    await tester.pumpWidget(_layout());

    final element = tester.element(find.byKey(_danmakuKey));
    final normal = LivePlayNormalLayout.livePlayRoomInfoReserve(element);
    expect(normal, greaterThan(0));

    double? scaled;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQuery.of(element).copyWith(textScaler: const TextScaler.linear(2)),
          child: Builder(
            builder: (context) {
              scaled = LivePlayNormalLayout.livePlayRoomInfoReserve(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(scaled, isNotNull);
    expect(scaled!, greaterThan(normal));
  });

  testWidgets('预留高度默认按「没有身份行」算，多留 44dp 会把视频压短', (tester) async {
    // 顶栏已经显示头像、昵称和平台/分区，信息块改传 showIdentity: false，
    // 于是它不再画那一行。如果预留值还按「有身份行」算，视频区会平白
    // 矮掉约 44dp —— 这正是改动后最容易漏掉的一处对齐。
    _useViewport(tester, const Size(393, 850));
    await tester.pumpWidget(_layout());

    final element = tester.element(find.byKey(_danmakuKey));
    final withoutIdentity = LivePlayNormalLayout.livePlayRoomInfoReserve(element);
    final withIdentity = LivePlayNormalLayout.livePlayRoomInfoReserve(element, withIdentity: true);

    expect(withoutIdentity, greaterThan(0));
    expect(
      withIdentity,
      greaterThan(withoutIdentity),
      reason: 'withIdentity 必须真的多算一行；否则调用方传错了也看不出来',
    );
    // 头像行 44 + 间距 8 起步，差额不该小到无关痛痒。
    expect(withIdentity - withoutIdentity, greaterThanOrEqualTo(44));
  });

  group('标题与简介重复时只画一行', () {
    test('虎牙那种一个字段填三处的：判为重复', () {
      // 虎牙详情响应只有 introduction，站点代码把它同时填进 title /
      // introduction / notice。信息块会把同一句印两遍。
      expect(
        isDuplicateRoomIntroduction(title: '蓝莓～唠嗑', introduction: '蓝莓～唠嗑'),
        isTrue,
      );
    });

    test('只差首尾空白和换行：仍然算重复', () {
      expect(
        isDuplicateRoomIntroduction(title: ' 蓝莓～唠嗑 ', introduction: '\n蓝莓～唠嗑\n'),
        isTrue,
      );
    });

    test('内部空白不同：仍然算重复', () {
      expect(
        isDuplicateRoomIntroduction(title: '蓝莓 ～ 唠嗑', introduction: '蓝莓～唠嗑'),
        isTrue,
      );
    });

    test('只有大小写不同：仍然算重复', () {
      expect(
        isDuplicateRoomIntroduction(title: 'Just Chatting', introduction: 'just chatting'),
        isTrue,
      );
    });

    test('真的不一样：不吞', () {
      expect(
        isDuplicateRoomIntroduction(title: '蓝莓～唠嗑', introduction: '今天聊聊最近的转会'),
        isFalse,
      );
    });

    test('简介只是以标题开头：不吞，那是真的补充信息', () {
      expect(
        isDuplicateRoomIntroduction(title: '蓝莓～唠嗑', introduction: '蓝莓～唠嗑 今晚八点开黑'),
        isFalse,
      );
    });

    test('任一侧为空：不算重复（各画各的）', () {
      expect(isDuplicateRoomIntroduction(title: '', introduction: '蓝莓～唠嗑'), isFalse);
      expect(isDuplicateRoomIntroduction(title: '蓝莓～唠嗑', introduction: ''), isFalse);
      expect(isDuplicateRoomIntroduction(title: '   ', introduction: '   '), isFalse);
    });

    test('不可见占位符不参与比较', () {
      // 平台偶尔会在文案里塞 U+200B 之类的零宽字符，肉眼完全一样。
      expect(
        isDuplicateRoomIntroduction(title: '蓝莓～唠嗑', introduction: '蓝莓～唠\u200B嗑'),
        isTrue,
      );
    });
  });

  group('标题/简介被截断时才给「展开」', () {
    // 判据不能靠字数估：中英数字混排每个字符宽度差一倍，估长了会在没截断的
    // 地方冒出一个多余的「展开」，估短了则漏掉真正被省略号吃掉的文字。
    // 这里真的排版一次，量折行数。
    const TextStyle style = TextStyle(fontSize: 16);
    const double narrow = 120;
    const double wide = 2000;
    const TextScaler scaler = TextScaler.noScaling;
    const TextDirection dir = TextDirection.ltr;

    bool overflows({
      required String text,
      required double width,
      required int maxLines,
    }) => roomTextOverflows(
      text: text,
      style: style,
      maxWidth: width,
      maxLines: maxLines,
      textScaler: scaler,
      textDirection: dir,
    );

    test('短文本在宽栏里：不截断，不给按钮', () {
      const String text = '蓝莓';
      expect(overflows(text: text, width: wide, maxLines: 2), isFalse);
      expect(
        shouldOfferRoomInfoExpansion(titleTruncated: false, introductionTruncated: false),
        isFalse,
        reason: '文字全都看得见时，「展开」是个点了没反应的装饰',
      );
    });

    test('长文本在窄栏里、超过两行：判为截断', () {
      // 用户截图里那种简介：一整句战绩罗列。
      const String text = '绝地2019微博杯S3冠军战神；2020PGL冠军、微博杯S5冠军、2020PCL夏季赛冠军';
      expect(overflows(text: text, width: narrow, maxLines: 2), isTrue);
    });

    test('同样的文本放宽栏：不再截断', () {
      const String text = '绝地2019微博杯S3冠军战神；2020PGL冠军、微博杯S5冠军、2020PCL夏季赛冠军';
      expect(
        overflows(text: text, width: wide, maxLines: 20),
        isFalse,
        reason: '宽度足够时不该凭空判成截断，否则侧栏宽窗口里会一直挂着「展开」',
      );
    });

    test('刚好放下时不算截断', () {
      // 边界：两行之内写完。用较短的文本 + 足够宽，确保确实是一行内完成。
      const String text = 'abc';
      expect(overflows(text: text, width: wide, maxLines: 1), isFalse);
    });

    test('空文本不算截断', () {
      expect(overflows(text: '', width: narrow, maxLines: 2), isFalse);
    });

    test('宽度不可用（无限 / 0）：不算截断，也不许谎报', () {
      // 被放进横向滚动容器时约束是无限的。此时宁可少一个按钮，也不要在
      // 文字完整显示时给出一个假的「展开」。
      expect(overflows(text: '很长很长的一段文字', width: double.infinity, maxLines: 2), isFalse);
      expect(overflows(text: '很长很长的一段文字', width: 0, maxLines: 2), isFalse);
    });

    test('标题或简介任一被截断：都要给按钮', () {
      // 只要页面上还有看不见的字，就欠用户一个入口。
      expect(shouldOfferRoomInfoExpansion(titleTruncated: true, introductionTruncated: false), isTrue);
      expect(shouldOfferRoomInfoExpansion(titleTruncated: false, introductionTruncated: true), isTrue);
      expect(shouldOfferRoomInfoExpansion(titleTruncated: true, introductionTruncated: true), isTrue);
    });
  });

  group('「展开 / 收起」按钮真的能看懂全文', () {
    // 这一组测的是用户那句要求的落点：「做一个展开收起的操作按钮，展开之后
    // 查看所有，收起就是省略号显示」。上面那些纯函数只证明了「该不该给」，
    // 证明不了「给了之后点了有用」。
    const Key titleKey = ValueKey('live-play-room-title');
    const Key introKey = ValueKey('live-play-room-introduction');
    const Key toggleKey = ValueKey('live-play-room-info-expand');

    Widget host(Widget child, {double width = 300}) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    );

    // 一个必然被截断的标题：300dp 宽、两行装不下这么多字。
    const String longTitle = '【赛事转播】绝地2019微博杯S3冠军战神 2020PGL冠军 微博杯S5冠军 2020PCL夏季赛冠军 全程高能';

    testWidgets('标题装不下时出现「展开」，且默认是省略号', (tester) async {
      await tester.pumpWidget(host(const RoomInfoTextView(title: longTitle, introduction: '')));

      expect(tester.takeException(), isNull);
      expect(find.byKey(toggleKey), findsOneWidget, reason: '文字被截断却不给入口，用户永远读不到全文');
      expect(find.text('展开'), findsOneWidget);

      final Text title = tester.widget<Text>(find.byKey(titleKey));
      expect(title.maxLines, 2, reason: '收起状态默认两行');
      expect(title.overflow, TextOverflow.ellipsis, reason: '收起时必须是省略号，不能直接裁掉');
    });

    testWidgets('点一下展开：行数上限解除、看到全文，按钮变「收起」', (tester) async {
      await tester.pumpWidget(host(const RoomInfoTextView(title: longTitle, introduction: '')));
      final double collapsedHeight = tester.getSize(find.byKey(titleKey)).height;

      await tester.tap(find.byKey(toggleKey));
      await tester.pumpAndSettle();

      final Text expanded = tester.widget<Text>(find.byKey(titleKey));
      expect(expanded.maxLines, isNull, reason: '展开就是取消行数上限');
      expect(expanded.overflow, TextOverflow.clip, reason: '没有行数上限后不该再有省略号');
      expect(find.text('收起'), findsOneWidget);
      expect(find.text('展开'), findsNothing);
      // 高度必须真的长大 —— 只改 maxLines 而不重排是测不出来的假展开。
      expect(
        tester.getSize(find.byKey(titleKey)).height,
        greaterThan(collapsedHeight),
        reason: '展开后文字块要变高，否则用户看到的还是那两行',
      );
    });

    testWidgets('再点一下收起：回到两行省略号', (tester) async {
      await tester.pumpWidget(host(const RoomInfoTextView(title: longTitle, introduction: '')));
      await tester.tap(find.byKey(toggleKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(toggleKey));
      await tester.pumpAndSettle();

      final Text collapsed = tester.widget<Text>(find.byKey(titleKey));
      expect(collapsed.maxLines, 2);
      expect(collapsed.overflow, TextOverflow.ellipsis);
      expect(find.text('展开'), findsOneWidget);
    });

    testWidgets('文字装得下时不给按钮：多余的按钮是点了没反应的装饰', (tester) async {
      await tester.pumpWidget(host(const RoomInfoTextView(title: '短标题', introduction: '')));

      expect(tester.takeException(), isNull);
      expect(find.byKey(toggleKey), findsNothing);
      expect(find.byKey(titleKey), findsOneWidget);
    });

    testWidgets('只有简介被截断（标题很短）：按钮同样出现，展开后简介看全', (tester) async {
      await tester.pumpWidget(
        host(
          const RoomInfoTextView(
            title: '短标题',
            introduction: '绝地2019微博杯S3冠军战神；2020PGL冠军、微博杯S5冠军、2020PCL夏季赛冠军、2021春季赛亚军',
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byKey(toggleKey), findsOneWidget, reason: '截断的是简介，入口一样欠着');
      // 标题短，收起态就是默认两行，没被省略号吃掉内容（这个断言要在点击
      // 展开之前做：展开后 maxLines 会被置空，那时再断言是没有意义的）。
      expect(tester.widget<Text>(find.byKey(titleKey)).maxLines, 2, reason: '标题短时它本来就不该被截断');
      final double collapsed = tester.getSize(find.byKey(introKey)).height;

      await tester.tap(find.byKey(toggleKey));
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(find.byKey(introKey)).maxLines, isNull);
      expect(tester.getSize(find.byKey(introKey)).height, greaterThan(collapsed));
    });

    testWidgets('文字换了要收回默认的两行，别把上个房间的「已展开」带过来', (tester) async {
      await tester.pumpWidget(host(const RoomInfoTextView(title: longTitle, introduction: '')));
      await tester.tap(find.byKey(toggleKey));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(titleKey)).maxLines, isNull);

      // 换房间 = 换文字。
      const String otherLongTitle = '【新房间】另一个同样很长的标题 用来验证状态会重置 而不是沿用上一个房间的展开';
      await tester.pumpWidget(host(const RoomInfoTextView(title: otherLongTitle, introduction: '')));
      await tester.pumpAndSettle();

      final Text title = tester.widget<Text>(find.byKey(titleKey));
      expect(title.maxLines, 2, reason: '新房间必须回到默认两行');
      expect(title.overflow, TextOverflow.ellipsis);
    });

    testWidgets('大字号下简介只留一行，截断判定跟着变严', (tester) async {
      // 2 倍字号时介绍文案压到一行，把纵向空间让给弹幕列表。
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: host(
            const RoomInfoTextView(title: '标题', introduction: '一句不算特别长但两倍字号下一定会超出一行的简介文案'),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(tester.widget<Text>(find.byKey(introKey)).maxLines, 1);
    });
  });
}
