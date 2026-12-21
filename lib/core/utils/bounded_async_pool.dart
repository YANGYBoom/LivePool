import 'dart:math' as math;

/// Maps [items] with a bounded worker pool.
///
/// Unlike fixed `Future.wait` batches, a worker immediately takes the next
/// item after finishing. One slow endpoint therefore occupies only one worker
/// instead of blocking every request in the following batch.
///
/// [onResult] fires as each item completes, before `Future.wait` returns. It
/// lets a caller publish partial results instead of holding everything back
/// until the slowest request settles — a single timing-out endpoint used to
/// make the whole pass look stuck.
Future<List<R?>> boundedAsyncMap<T, R>(
  Iterable<T> items, {
  required int maxConcurrent,
  required Future<R?> Function(T item) task,
  bool Function()? shouldCancel,
  void Function(R? result)? onResult,
}) async {
  final source = List<T>.of(items, growable: false);
  if (source.isEmpty) return <R?>[];

  final results = List<R?>.filled(source.length, null, growable: false);
  final workerCount = math.min(math.max(1, maxConcurrent), source.length);
  var nextIndex = 0;

  Future<void> worker() async {
    while (true) {
      if (shouldCancel?.call() == true) return;
      final index = nextIndex++;
      if (index >= source.length) return;
      final result = await task(source[index]);
      results[index] = result;
      // A cancelled pass stops delivering: the caller is already tearing its
      // snapshot down, and a late arrival would merge into the wrong one.
      if (shouldCancel?.call() == true) return;
      onResult?.call(result);
    }
  }

  await Future.wait(List<Future<void>>.generate(workerCount, (_) => worker()));
  return results;
}
