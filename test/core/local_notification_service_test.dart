import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/platform/local_notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(LocalNotificationService.channel, null);
  });

  test('decodes HarmonyOS permission and publish JSON payloads', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(LocalNotificationService.channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'isNotificationEnabled':
          return jsonEncode({'enabled': true});
        case 'requestNotificationPermission':
          return jsonEncode({'enabled': true});
        case 'showNotification':
          return jsonEncode({'ok': true});
      }
      return null;
    });

    final status = await LocalNotificationService.isNotificationEnabled();
    final requested = await LocalNotificationService.requestNotificationPermission();
    final sent = await LocalNotificationService.show(
      id: 42,
      title: '开播提醒测试',
      text: '通知正文',
      payload: {'roomId': '100', 'platform': 'douyu'},
    );

    expect(status.enabled, isTrue);
    expect(requested.enabled, isTrue);
    expect(sent.ok, isTrue);
    expect(calls.last.arguments['id'], 42);
    expect(calls.last.arguments['title'], '开播提醒测试');
    expect(jsonDecode(calls.last.arguments['payload'] as String), {'roomId': '100', 'platform': 'douyu'});
  });

  test('opens the system notification settings page through the bridge', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(LocalNotificationService.channel, (call) async {
      calls.add(call);
      return jsonEncode({'ok': true});
    });

    final opened = await LocalNotificationService.openNotificationSettings();

    expect(opened.ok, isTrue);
    expect(calls.single.method, 'openNotificationSettings');
  });

  test('reports failure when the settings page cannot be opened', () async {
    messenger.setMockMethodCallHandler(
      LocalNotificationService.channel,
      (call) async => jsonEncode({'ok': false, 'error': '1600003'}),
    );

    final opened = await LocalNotificationService.openNotificationSettings();

    expect(opened.ok, isFalse);
    expect(opened.error, '1600003');
  });

  test('surfaces native failure without throwing', () async {
    messenger.setMockMethodCallHandler(LocalNotificationService.channel, (call) async {
      return jsonEncode({'ok': false, 'error': 'notification disabled'});
    });

    final result = await LocalNotificationService.show(title: 't', text: 'x');

    expect(result.ok, isFalse);
    expect(result.error, 'notification disabled');
  });

  test('returns unsupported when bridge is missing', () async {
    final status = await LocalNotificationService.isNotificationEnabled();
    final sent = await LocalNotificationService.show(title: 't', text: 'x');

    expect(status.enabled, isFalse);
    expect(status.error, 'unsupported platform');
    expect(sent.ok, isFalse);
    expect(sent.error, 'unsupported platform');
  });

  test('reads cold-start notification payload and forwards warm taps', () async {
    final payload = jsonEncode({'type': 'room', 'platform': 'douyu', 'roomId': '9999', 'nick': '若若', 'title': '测试直播'});
    messenger.setMockMethodCallHandler(LocalNotificationService.channel, (call) async {
      if (call.method == 'takePendingNotificationPayload') return payload;
      return null;
    });

    await LocalNotificationService.initialize();
    final launchTap = LocalNotificationService.takeLaunchTap();

    expect(launchTap, isNotNull);
    expect(launchTap!.hasRoom, isTrue);
    expect(launchTap.toLiveRoom()?.identityKey, 'douyu:9999');
    expect(LocalNotificationService.takeLaunchTap(), isNull);

    final warmTap = LocalNotificationService.taps.first;
    await messenger.handlePlatformMessage(
      LocalNotificationService.channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('notificationTapped', payload)),
      (_) {},
    );
    final received = await warmTap;
    expect(received.roomId, '9999');
    expect(received.nick, '若若');
  });
}
