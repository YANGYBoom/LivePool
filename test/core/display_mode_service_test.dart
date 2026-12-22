import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/config/display_mode_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('livepool/display_mode');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    DisplayModeService.info.value = null;
  });

  test('decodes HarmonyOS JSON payload and caches display info', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getDisplayModeInfo') {
        return jsonEncode(<String, dynamic>{
          'enabled': true,
          'currentRefreshRate': 60,
          'maxRefreshRate': 120,
          'preferredRefreshRate': 120,
          'supportedRefreshRates': [60, 90, 120],
          'requestedRefreshRate': 120,
          'displayId': 0,
          'width': 1260,
          'height': 2720,
        });
      }
      return null;
    });

    final info = await DisplayModeService.refreshInfo();

    expect(info, isNotNull);
    expect(info!.enabled, isTrue);
    expect(info.currentRefreshRate, 60);
    expect(info.maxRefreshRate, 120);
    expect(info.supportedRefreshRates, [60, 90, 120]);
    expect(info.requestedRefreshRate, 120);
    expect(info.width, 1260);
    expect(info.height, 2720);
    expect(DisplayModeService.info.value, info);
  });

  test('setHighRefreshRate forwards enabled flag and publishes result', () async {
    Map<Object?, Object?>? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setHighRefreshRate') {
        received = Map<Object?, Object?>.from(call.arguments as Map);
        return jsonEncode(<String, dynamic>{
          'enabled': received!['enabled'],
          'currentRefreshRate': 60,
          'maxRefreshRate': 120,
          'preferredRefreshRate': 120,
          'supportedRefreshRates': [60, 120],
          'requestedRefreshRate': 120,
        });
      }
      return null;
    });

    final info = await DisplayModeService.setHighRefreshRate(true);

    expect(received?['enabled'], isTrue);
    expect(info?.enabled, isTrue);
    expect(DisplayModeService.info.value?.maxRefreshRate, 120);
  });

  test('keeps plain Map payload compatibility with Android', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return <String, dynamic>{
        'enabled': false,
        'currentRefreshRate': 120,
        'maxRefreshRate': 144,
        'preferredRefreshRate': 120,
        'supportedRefreshRates': <double>[60, 120, 144],
      };
    });

    final info = await DisplayModeService.setHighRefreshRate(false);

    expect(info?.enabled, isFalse);
    expect(info?.maxRefreshRate, 144);
    expect(info?.supportedRefreshRates, [60, 120, 144]);
  });
}
