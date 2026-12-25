import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/domains/live/presentation/playback/pages/live_play_page.dart';

void main() {
  group('pipShrinksAppWindow', () {
    test('Android 系统小窗会缩小应用窗口，页面要切小窗版布局', () {
      expect(pipShrinksAppWindow(isOhos: false), isTrue);
    });

    test('鸿蒙小窗是另开的系统窗口，页面保持正常布局', () {
      // 真机回归：鸿蒙上点播放页小窗按钮曾出现「整页黑底 + 小窗画面」。
      expect(pipShrinksAppWindow(isOhos: true), isFalse);
    });
  });
}