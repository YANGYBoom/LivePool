import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:livepool/core/models/live_play_quality.dart';
import 'package:livepool/domains/live/domain/playback_recovery_coordinator.dart';
import 'package:livepool/domains/live/domain/playback_recovery_policy.dart';
import 'package:media_core/media_core.dart';

PlaybackRecoveryRequestContext _context() => PlaybackRecoveryRequestContext(
  revision: 1,
  urls: const ['https://cdn.example/a.flv', 'https://cdn.example/b.flv'],
  currentUrl: 'https://cdn.example/a.flv',
  currentLineIndex: 0,
  qualities: [
    LivePlayQuality(quality: '原画', id: 'origin', sort: 3),
    LivePlayQuality(quality: '高清', id: 'hd', sort: 2),
  ],
  currentQuality: 0,
  hasSourceResolver: true,
);

PlaybackRecoveryPolicy _fastPolicy({Duration healthyReset = const Duration(milliseconds: 40)}) =>
    PlaybackRecoveryPolicy(
      retryDelays: const [Duration(milliseconds: 10), Duration(milliseconds: 20)],
      healthyReset: healthyReset,
    );

void main() {
  test('network failure schedules refreshed line, then lower quality, then exhausts once', () async {
    final states = <PlaybackRecoveryState>[];
    final terms = <PlaybackFailureInfo>[];
    final executed = <PlaybackRecoveryTarget>[];
    final coordinator = PlaybackRecoveryCoordinator(
      policy: _fastPolicy(),
      executeTarget: (target, context, generation) async {
        executed.add(target);
        return false;
      },
      onStateChanged: states.add,
      onTerminal: (failure, state) => terms.add(failure),
    );

    const policy = PlaybackRecoveryPolicy();
    final failure = policy.classify(const PlayerFailure.network(), hasSourceResolver: true);
    coordinator.handleFailure(failure, context: _context());
    expect(states.last.phase, PlaybackRecoveryPhase.waiting);
    expect(states.last.attempt, 1);
    expect(states.last.target!.kind, PlaybackRecoveryTargetKind.refreshedLine);
    expect(states.last.delay, const Duration(milliseconds: 10));

    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(executed.map((t) => t.kind), [PlaybackRecoveryTargetKind.refreshedLine]);
    expect(states.last.phase, PlaybackRecoveryPhase.waiting);
    expect(states.last.attempt, 2);
    expect(states.last.target!.kind, PlaybackRecoveryTargetKind.lowerQuality);
    expect(states.last.target!.qualityIndex, 1);

    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(executed.map((t) => t.kind), [
      PlaybackRecoveryTargetKind.refreshedLine,
      PlaybackRecoveryTargetKind.lowerQuality,
    ]);
    expect(states.last.phase, PlaybackRecoveryPhase.exhausted);
    expect(states.last.attempt, 2);
    expect(terms, hasLength(1));
    coordinator.dispose();
  });

  test('successful retry enters healthy reset and clears budget after healthy window', () async {
    final states = <PlaybackRecoveryState>[];
    var executed = 0;
    final coordinator = PlaybackRecoveryCoordinator(
      policy: _fastPolicy(healthyReset: const Duration(milliseconds: 30)),
      executeTarget: (target, context, generation) async {
        executed++;
        return true;
      },
      onStateChanged: states.add,
      onTerminal: (_, _) {},
    );
    const policy = PlaybackRecoveryPolicy();
    coordinator.handleFailure(
      policy.classify(const PlayerFailure.timeout(), hasSourceResolver: true),
      context: _context(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(executed, 1);
    expect(states.last.phase, PlaybackRecoveryPhase.retrying);

    coordinator.markPlaying();
    expect(states.last.phase, PlaybackRecoveryPhase.idle);
    expect(states.last.attempt, 1);

    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(states.last.phase, PlaybackRecoveryPhase.idle);
    expect(states.last.attempt, 0);
    coordinator.dispose();
  });

  test('non-retryable failure terminates immediately without timer', () async {
    final terms = <PlaybackFailureInfo>[];
    var executed = 0;
    final coordinator = PlaybackRecoveryCoordinator(
      policy: _fastPolicy(),
      executeTarget: (_, _, _) async {
        executed++;
        return true;
      },
      onStateChanged: (_) {},
      onTerminal: (failure, state) => terms.add(failure),
    );
    final info = const PlaybackRecoveryPolicy().classify(const PlayerFailure.cancelled(), hasSourceResolver: true);
    coordinator.handleFailure(info, context: _context());
    expect(executed, 0);
    expect(terms, hasLength(1));
    expect(terms.first.kind, PlaybackFailureKind.cancelled);
    coordinator.dispose();
  });

  test('user action cancels waiting and invalidates in-flight target', () async {
    final states = <PlaybackRecoveryState>[];
    final terms = <PlaybackFailureInfo>[];
    final gate = Completer<bool>();
    var executed = 0;
    final coordinator = PlaybackRecoveryCoordinator(
      policy: _fastPolicy(),
      executeTarget: (_, _, _) async {
        executed++;
        return gate.future;
      },
      onStateChanged: states.add,
      onTerminal: (failure, state) => terms.add(failure),
    );
    final info = const PlaybackRecoveryPolicy().classify(const PlayerFailure.network(), hasSourceResolver: true);

    coordinator.handleFailure(info, context: _context());
    coordinator.cancelForUserAction();
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(executed, 0);
    expect(states.last.phase, PlaybackRecoveryPhase.idle);

    coordinator.handleFailure(info, context: _context());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(executed, 1);
    expect(states.last.phase, PlaybackRecoveryPhase.retrying);

    coordinator.cancelForUserAction();
    gate.complete(false);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(terms, isEmpty);
    expect(states.last.phase, PlaybackRecoveryPhase.idle);
    coordinator.dispose();
  });

  test('simulated stream drop after playback auto-recovers without terminal error', () async {
    final states = <PlaybackRecoveryState>[];
    final terms = <PlaybackFailureInfo>[];
    final executed = <PlaybackRecoveryTarget>[];
    final coordinator = PlaybackRecoveryCoordinator(
      policy: _fastPolicy(healthyReset: const Duration(milliseconds: 25)),
      executeTarget: (target, context, generation) async {
        executed.add(target);
        return true;
      },
      onStateChanged: states.add,
      onTerminal: (failure, state) => terms.add(failure),
    );
    final info = const PlaybackRecoveryPolicy().classify(const PlayerFailure.network(), hasSourceResolver: true);

    // 模拟播放稳定后网络突然中断：首个终局失败进入退避等待。
    coordinator.handleFailure(info, context: _context());
    expect(states.last.phase, PlaybackRecoveryPhase.waiting);
    expect(states.last.attempt, 1);
    expect(states.last.target!.kind, PlaybackRecoveryTargetKind.refreshedLine);
    expect(terms, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(executed, hasLength(1));
    expect(states.last.phase, PlaybackRecoveryPhase.retrying);
    expect(terms, isEmpty);

    coordinator.markPlaying();
    expect(states.last.phase, PlaybackRecoveryPhase.idle);
    expect(states.last.attempt, 1);

    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(states.last.attempt, 0);

    // 健康窗口结束后再次断流，应重新从第 1 轮开始且仍无终局错误。
    coordinator.handleFailure(info, context: _context());
    expect(states.last.phase, PlaybackRecoveryPhase.waiting);
    expect(states.last.attempt, 1);
    expect(terms, isEmpty);
    coordinator.dispose();
  });

  test('success then failure inside healthy window keeps consumed budget', () async {
    final states = <PlaybackRecoveryState>[];
    final terms = <PlaybackFailureInfo>[];
    final coordinator = PlaybackRecoveryCoordinator(
      policy: _fastPolicy(healthyReset: const Duration(seconds: 30)),
      executeTarget: (_, _, _) async => true,
      onStateChanged: states.add,
      onTerminal: (failure, state) => terms.add(failure),
    );
    final info = const PlaybackRecoveryPolicy().classify(const PlayerFailure.network(), hasSourceResolver: true);
    coordinator.handleFailure(info, context: _context());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    coordinator.markPlaying();
    expect(states.last.phase, PlaybackRecoveryPhase.idle);

    coordinator.handleFailure(info, context: _context());
    expect(states.last.phase, PlaybackRecoveryPhase.waiting);
    expect(states.last.attempt, 2);
    expect(states.last.target!.kind, PlaybackRecoveryTargetKind.lowerQuality);
    coordinator.dispose();
  });
}
