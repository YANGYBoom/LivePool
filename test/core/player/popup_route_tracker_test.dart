import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/player/presentation/popup_route_tracker.dart';

void main() {
  group('shouldShowHomeGlassNavBar', () {
    test('shows the bar only when home is uncovered and no popup is open', () {
      expect(shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: 0), isTrue);
      expect(shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: 0, browserShowingWebsite: true), isFalse);
      expect(shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: 1), isFalse);
      expect(shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: 3), isFalse);
      expect(shouldShowHomeGlassNavBar(homeCovered: true, openPopupCount: 0), isFalse);
      expect(shouldShowHomeGlassNavBar(homeCovered: true, openPopupCount: 1), isFalse);
    });

    testWidgets('popup push/pop tracking hides then restores the home bar', (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          navigatorObservers: [PopupRouteTracker.instance],
          home: const Scaffold(body: Text('home')),
        ),
      );
      expect(PopupRouteTracker.openPopups.value, 0);
      expect(shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: PopupRouteTracker.openPopups.value), isTrue);

      final firstPopup = showDialog<void>(
        context: navigatorKey.currentContext!,
        builder: (context) => const AlertDialog(title: Text('first')),
      );
      await tester.pumpAndSettle();
      expect(PopupRouteTracker.openPopups.value, 1);
      expect(
        shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: PopupRouteTracker.openPopups.value),
        isFalse,
      );

      final secondPopup = showModalBottomSheet<void>(
        context: navigatorKey.currentContext!,
        builder: (context) => const SizedBox(height: 120, child: Text('second')),
      );
      await tester.pumpAndSettle();
      expect(PopupRouteTracker.openPopups.value, 2);

      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await secondPopup;
      expect(PopupRouteTracker.openPopups.value, 1);
      expect(
        shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: PopupRouteTracker.openPopups.value),
        isFalse,
      );

      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      await firstPopup;
      expect(PopupRouteTracker.openPopups.value, 0);
      expect(shouldShowHomeGlassNavBar(homeCovered: false, openPopupCount: PopupRouteTracker.openPopups.value), isTrue);
    });
  });
}
