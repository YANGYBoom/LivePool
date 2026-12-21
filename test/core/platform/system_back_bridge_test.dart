import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/platform/system_back_bridge.dart';
import 'package:livepool/get/get.dart';

Future<void> _pumpRoot(WidgetTester tester) async {
  await tester.pumpWidget(const GetMaterialApp(home: Scaffold(body: Text('home'))));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _disposeRoot(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('展示态返回处理优先消费返回键，且不触发页面级返回处理', (tester) async {
    final calls = <String>[];
    Future<bool> presentation() async {
      calls.add('presentation');
      return true;
    }

    Future<bool> page() async {
      calls.add('page');
      return true;
    }

    SystemBackBridge.addPresentationHandler(presentation);
    SystemBackBridge.addHandler(page);
    addTearDown(() {
      SystemBackBridge.removePresentationHandler(presentation);
      SystemBackBridge.removeHandler(page);
    });

    await _pumpRoot(tester);
    await tester.runAsync(() => SystemBackBridge.handle());
    await _disposeRoot(tester);

    expect(calls, ['presentation']);
  });

  testWidgets('展示态返回处理返回 false 时继续交给页面级返回处理', (tester) async {
    final calls = <String>[];
    Future<bool> presentation() async {
      calls.add('presentation');
      return false;
    }

    Future<bool> page() async {
      calls.add('page');
      return true;
    }

    SystemBackBridge.addPresentationHandler(presentation);
    SystemBackBridge.addHandler(page);
    addTearDown(() {
      SystemBackBridge.removePresentationHandler(presentation);
      SystemBackBridge.removeHandler(page);
    });

    await _pumpRoot(tester);
    await tester.runAsync(() => SystemBackBridge.handle());
    await _disposeRoot(tester);

    expect(calls, ['presentation', 'page']);
  });

  testWidgets('移除展示态返回处理后不再被调用', (tester) async {
    var called = 0;
    Future<bool> presentation() async {
      called++;
      return true;
    }

    SystemBackBridge.addPresentationHandler(presentation);
    SystemBackBridge.removePresentationHandler(presentation);

    await _pumpRoot(tester);
    await tester.runAsync(() => SystemBackBridge.handle());
    await _disposeRoot(tester);

    expect(called, 0);
  });
}
