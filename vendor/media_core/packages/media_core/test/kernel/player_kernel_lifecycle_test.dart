import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_core/adapter/player_adapter.dart';
import 'package:media_core/adapter/player_adapter_factory.dart';
import 'package:media_core/adapter/player_adapter_registry.dart';
import 'package:media_core/kernel/player_handle.dart';
import 'package:media_core/kernel/player_kernel.dart';
import 'package:media_core/source/player_source.dart';
import 'package:media_core/testing/fake_player_adapter.dart';

final class _SingleAdapterFactory implements PlayerAdapterFactory {
  _SingleAdapterFactory(this.adapter);

  final FakePlayerAdapter adapter;

  @override
  PlayerAdapter create(String id) => adapter;

  @override
  bool supports(String id) => true;
}

PlayerKernel _kernelWith(FakePlayerAdapter adapter) {
  return PlayerKernel()..registerBackend(
    PlayerAdapterRegistration(
      id: 'fake',
      factory: _SingleAdapterFactory(adapter),
      capabilities: FakePlayerAdapterBehavior.defaultCapabilities,
      priority: 10,
    ),
  );
}

void main() {
  group('PlayerKernel disposal', () {
    test(
      'create throws StateError after dispose, and dispose is idempotent',
      () async {
        final kernel = _kernelWith(FakePlayerAdapter());

        await kernel.dispose();
        await kernel.dispose();

        await expectLater(kernel.create(), throwsStateError);
      },
    );

    test('disposing a handle silences its adapter first', () async {
      final adapter = FakePlayerAdapter();
      final kernel = _kernelWith(adapter);
      final handle = await kernel.create();

      await handle.dispose();

      expect(adapter.silenceCount, 1);

      await kernel.dispose();
    });

    test(
      'a queued open that never returns does not delay silenceNow',
      () async {
        final openGate = Completer<void>();
        final adapter = FakePlayerAdapter(
          behavior: FakePlayerAdapterBehavior(openGate: openGate),
        );
        final kernel = _kernelWith(adapter);
        final handle = await kernel.create();

        final open = handle.open(PlayerSource.unknown());
        final openDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (!adapter.calls.contains('open') &&
            DateTime.now().isBefore(openDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(adapter.calls, contains('open'));

        final dispose = handle.dispose();
        final silenceDeadline = DateTime.now().add(const Duration(seconds: 1));
        while (adapter.silenceCount < 1 &&
            DateTime.now().isBefore(silenceDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(
          adapter.silenceCount,
          1,
          reason: 'dispose must silence before the queue drains',
        );

        openGate.complete();
        await open.catchError((Object _) {});
        await dispose;
        expect(
          adapter.silenceCount,
          1,
          reason: 'dispose must not silence twice',
        );

        await kernel.dispose();
      },
    );
  });

  group('PlayerKernel initialization guard', () {
    test('a failing initialize disposes the handle and rethrows', () async {
      final adapter = FakePlayerAdapter(
        behavior: const FakePlayerAdapterBehavior(failOn: {'initialize'}),
      );
      final kernel = _kernelWith(adapter);

      await expectLater(kernel.create(), throwsA(isA<StateError>()));

      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (adapter.silenceCount < 1 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(adapter.silenceCount, 1);

      await kernel.dispose();
    });

    test(
      'a hung initialize times out and disposes in the background',
      () async {
        final initializeGate = Completer<void>();
        final adapter = FakePlayerAdapter(
          behavior: FakePlayerAdapterBehavior(initializeGate: initializeGate),
        );
        final kernel = _kernelWith(adapter);

        final stopwatch = Stopwatch()..start();
        Object? error;
        try {
          await kernel.create();
        } catch (caught) {
          error = caught;
        }
        stopwatch.stop();

        expect(error, isA<TimeoutException>());
        expect(
          stopwatch.elapsed,
          greaterThanOrEqualTo(const Duration(seconds: 14)),
        );

        // The detached dispose must silence immediately, without waiting for
        // the hung initialize to finish.
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (adapter.silenceCount < 1 && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(adapter.silenceCount, 1);

        initializeGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await kernel.dispose();
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });
}
