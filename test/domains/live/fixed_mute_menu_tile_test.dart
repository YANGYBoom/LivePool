import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/widgets/button/live_play_menu_button.dart';

/// 播放页右上角菜单里的「固定静音」开关。
///
/// 这一行被塞进一个 disabled 的 `PopupMenuItem` 里（拨开关不关菜单），所以
/// 真正要守住的是：开关自己吃点击、回调带着新值出来、状态跟着 [muted] 走。
void main() {
  Widget host({required bool muted, required ValueChanged<bool> onChanged}) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 220,
            child: FixedMuteMenuTile(muted: muted, onChanged: onChanged),
          ),
        ),
      ),
    );
  }

  testWidgets('点亮开关：回调带 true 回来', (tester) async {
    bool? changed;
    await tester.pumpWidget(host(muted: false, onChanged: (value) => changed = value));

    await tester.tap(find.byKey(const ValueKey('play-fixed-mute-switch')));
    await tester.pump();

    expect(changed, isTrue);
  });

  testWidgets('开着时再点：回调带 false 回来', (tester) async {
    bool? changed;
    await tester.pumpWidget(host(muted: true, onChanged: (value) => changed = value));

    await tester.tap(find.byKey(const ValueKey('play-fixed-mute-switch')));
    await tester.pump();

    expect(changed, isFalse);
  });

  testWidgets('状态由 muted 决定，不自己持状态', (tester) async {
    await tester.pumpWidget(host(muted: false, onChanged: (_) {}));
    expect(tester.widget<Switch>(find.byKey(const ValueKey('play-fixed-mute-switch'))).value, isFalse);

    await tester.pumpWidget(host(muted: true, onChanged: (_) {}));
    await tester.pump();
    expect(tester.widget<Switch>(find.byKey(const ValueKey('play-fixed-mute-switch'))).value, isTrue);
  });
}