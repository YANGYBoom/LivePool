part of 'multiview_controller.dart';

/// Assigning rooms to cells, the decode budget that keeps the wall
/// inside the device's limits, and per-cell danmaku sessions.
extension MultiviewControllerCells on MultiviewController {
  // ---------------------------------------------------------------------------
  // Per-cell operation queue
  // ---------------------------------------------------------------------------

  /// Serializes every operation on [index].
  ///
  /// The chain entry is registered before [action] can run, so operations
  /// called from inside an action (or synchronously right after dispatch)
  /// queue behind it instead of racing or self-locking.
  Future<T> _runCellOp<T>(int index, Future<T> Function() action) {
    final previous = _cellChains[index] ?? Future<void>.value();
    final result = Completer<T>();
    late final Future<void> chain;
    chain = previous.then((_) async {
      try {
        result.complete(await action());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    }).whenComplete(() {
      if (identical(_cellChains[index], chain)) {
        _cellChains.remove(index);
      }
    });
    _cellChains[index] = chain;
    return result.future;
  }

  // ---------------------------------------------------------------------------
  // Cells
  // ---------------------------------------------------------------------------

  /// Assigns [source] to [index] and starts it.
  Future<void> assign(
    int index,
    MultiviewCellSource source, {
    List<MultiviewCellSource>? playlist,
  }) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<void>(
      index,
      () => _assignCell(index, source, playlist: playlist),
    );
  }

  /// Body of [assign]; runs already inside [index]'s operation chain.
  Future<void> _assignCell(
    int index,
    MultiviewCellSource source, {
    List<MultiviewCellSource>? playlist,
  }) async {
    final cell = _cells[index];

    if (_config.budgetPolicy == MultiviewBudgetPolicy.refuseNewCells &&
        _isAtBudget &&
        !_isCellHeld(index)) {
      _log.warning(
        'refusing a new cell: at the decode budget',
        fields: <String, Object?>{
          'index': index,
          'roomId': source.roomId,
          'playing': _playingCount,
          'held': _heldCount,
          'budget': _config.effectiveMaxCells,
        },
      );
      throw StateError(
        'The wall is at its decode budget (${_config.effectiveMaxCells} cells); '
        'refusing to add another under MultiviewBudgetPolicy.refuseNewCells.',
      );
    }

    _log.info(
      'assigning a cell',
      fields: <String, Object?>{
        'index': index,
        'roomId': source.roomId,
        'uri': source.source.uri,
        'isLive': source.isLive,
        'playlistSize': playlist?.length,
      },
    );

    if (playlist != null && playlist.length > 1) {
      _playlists[index] = List<MultiviewCellSource>.unmodifiable(playlist);
    } else {
      _playlists.remove(index);
    }

    cell.source = source;
    cell.failure = null;
    cell.restarts = 0;
    await _openCell(cell);
    await _applyAudio();
    _emit();
  }

  /// Fills the wall from [sources], one per cell, in order.
  ///
  /// Cells fill concurrently so one slow or failing room does not hold up the
  /// rest of the wall. A failing cell is marked failed with its failure
  /// recorded; the other cells are still assigned.
  Future<void> assignAll(List<MultiviewCellSource> sources) async {
    _ensureNotDisposed();
    final limit = sources.length < _config.effectiveMaxCells
        ? sources.length
        : _config.effectiveMaxCells;
    await Future.wait(<Future<void>>[
      for (var index = 0; index < limit; index++)
        _assignAllCell(index, sources[index]),
    ]);
  }

  Future<void> _assignAllCell(int index, MultiviewCellSource source) async {
    try {
      await assign(index, source);
    } catch (error, stackTrace) {
      final cell = _cells[index];
      cell.failure ??= MultiviewCellFailure(
        kind: MultiviewCellFailureKind.startFailure,
        message: error.toString(),
        attempt: cell.restarts + 1,
        cause: error,
      );
      cell.status = MultiviewCellStatus.failed;
      _log.error(
        'cell failed while filling the wall',
        error: error,
        stackTrace: stackTrace,
        fields: <String, Object?>{'index': index, 'roomId': source.roomId},
      );
      _emit();
    }
  }

  /// Advances [index] to the next source in its playlist, if it has one.
  ///
  /// A failed or ended cell with a playlist moves on instead of retrying the
  /// same dead room — which is what makes a wall usable as a monitor: the list
  /// keeps cycling through the rooms that are live.
  Future<bool> advanceCell(int index) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<bool>(index, () => _advanceCell(index));
  }

  Future<bool> _advanceCell(int index) async {
    final playlist = _playlists[index];
    final current = _cells[index].source;
    if (playlist == null || playlist.isEmpty || current == null) {
      return false;
    }

    final position = playlist.indexWhere(
      (candidate) => candidate.roomId == current.roomId,
    );
    final next = playlist[(position + 1) % playlist.length];
    _log.debug(
      'advancing to the next room in the playlist',
      fields: <String, Object?>{
        'index': index,
        'from': current.roomId,
        'to': next.roomId,
        'playlistSize': playlist.length,
      },
    );
    await _assignCell(index, next, playlist: playlist);
    return true;
  }

  /// Clears [index]: stops it and gives its player back.
  Future<void> clear(int index) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<void>(index, () async {
      final cell = _cells[index];
      cell.source = null;
      cell.qualityLabel = null;
      cell.failure = null;
      cell.restarts = 0;
      cell.status = MultiviewCellStatus.empty;
      _playlists.remove(index);
      await _releaseCell(index);
      _emit();
    });
  }

  /// Clears every cell.
  Future<void> clearAll() async {
    _ensureNotDisposed();
    for (var index = 0; index < _cells.length; index++) {
      await clear(index);
    }
    _audioIndex = null;
    _emit();
  }

  /// Starts [index] again from its current source.
  Future<void> restartCell(int index) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<void>(index, () async {
      final cell = _cells[index];
      if (cell.source == null) {
        return;
      }
      await _releaseCell(index);
      await _openCell(cell);
      _emit();
    });
  }

  /// Stops [index] but keeps its room assigned.
  Future<void> stopCell(int index) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<void>(index, () async {
      final handle = _handles[index];
      if (handle != null) {
        await handle.pause();
      }
      _cells[index].status = MultiviewCellStatus.empty;
      _emit();
    });
  }

  /// Pauses [index]; the stall watchdog skips paused cells.
  Future<void> pauseCell(int index) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<void>(index, () async {
      final handle = _handles[index];
      final cell = _cells[index];
      if (handle == null || !cell.isPlaying) {
        return;
      }
      await handle.pause();
      cell.status = MultiviewCellStatus.paused;
      _emit();
    });
  }

  /// Resumes a [MultiviewCellStatus.paused] cell and restarts its stall clock.
  Future<void> resumeCell(int index) async {
    _ensureNotDisposed();
    _cellAt(index);
    return _runCellOp<void>(index, () async {
      final handle = _handles[index];
      final cell = _cells[index];
      if (handle == null || !cell.isPaused) {
        return;
      }
      _progress[index] = (
        position: _progress[index]?.position ?? Duration.zero,
        at: _clock(),
      );
      await handle.play();
      cell.status = MultiviewCellStatus.playing;
      await _applyAudio();
      _emit();
    });
  }

  /// Overrides the audio-mode volume of [index].
  ///
  /// The override survives focus changes and audio re-application until the
  /// cell is cleared or [clearCellVolume] removes it.
  Future<void> setCellVolume(int index, double volume) async {
    _ensureNotDisposed();
    final cell = _cellAt(index);
    if (cell.isEmpty) {
      return;
    }
    final clamped = volume.clamp(0.0, 1.0);
    _cellVolumes[index] = clamped;
    final handle = _handles[index];
    if (handle != null) {
      final muted = clamped <= 0;
      await handle.setVolume(clamped);
      await handle.setMute(muted);
      _appliedAudio[index] = (volume: clamped, muted: muted);
    }
    await _applyAudio();
    _emit();
  }

  /// Removes the manual volume of [index]; the audio mode decides again.
  Future<void> clearCellVolume(int index) async {
    _ensureNotDisposed();
    if (_cellVolumes.remove(index) == null) {
      return;
    }
    await _applyAudio();
    _emit();
  }

  // ---------------------------------------------------------------------------
  // Budget
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Budget
  // ---------------------------------------------------------------------------

  /// Reports device pressure.
  ///
  /// Applied immediately rather than at the next tick: a device in trouble does
  /// not wait two seconds for the wall to notice.
  Future<void> reportPressure(ResourcePressure pressure) async {
    _ensureNotDisposed();
    _pressure = pressure;
    _log.debug(
      'device pressure reported',
      fields: <String, Object?>{
        'hasPressure': pressure.hasPressure,
        'stopPreload': pressure.shouldStopPreload,
        'releaseResources': pressure.shouldReleaseResources,
      },
    );
    await _applyBudget();
    _emit();
  }

  Future<void> _applyBudget() async {
    final crowded =
        _heldCount > _config.effectiveMaxCells || _pressure.hasPressure;
    _budgetExceeded = crowded;
    if (!crowded) {
      return;
    }

    switch (_config.budgetPolicy) {
      case MultiviewBudgetPolicy.keepFocusedOnly:
        final severe =
            _pressure.shouldStopPreload || _pressure.shouldReleaseResources;
        if (!severe && _heldCount <= _config.effectiveMaxCells) {
          return;
        }
        _log.warning(
          'over budget: pausing every cell but the focused one',
          fields: <String, Object?>{
            'playing': _playingCount,
            'held': _heldCount,
            'budget': _config.effectiveMaxCells,
            'severe': severe,
          },
        );
        for (final cell in _cells) {
          if (cell.index == _focusedIndex || !cell.isPlaying) {
            continue;
          }
          await _handles[cell.index]?.pause();
          cell.status = MultiviewCellStatus.empty;
        }
      case MultiviewBudgetPolicy.letPlatformDrop:
      case MultiviewBudgetPolicy.refuseNewCells:
        _log.debug(
          'over budget, policy leaves the cells alone',
          fields: <String, Object?>{
            'policy': _config.budgetPolicy.name,
            'playing': _playingCount,
            'held': _heldCount,
          },
        );
        return;
    }
  }

  bool get _isAtBudget => _heldCount >= _config.effectiveMaxCells;

  /// Whether [index] already occupies a slot: it has a player handle or a
  /// source assigned. Re-assigning such a cell does not add a decoder.
  bool _isCellHeld(int index) =>
      _handles.containsKey(index) ||
      (index >= 0 && index < _cells.length && !_cells[index].isEmpty);

  /// Non-empty cells plus cells still holding a handle (for example after
  /// [stopCell]): paused and stopped-with-player cells still count against the
  /// decode budget. Matches the `held` count reported to memory accounting.
  int get _heldCount {
    var held = 0;
    for (final cell in _cells) {
      if (!cell.isEmpty || _handles.containsKey(cell.index)) {
        held++;
      }
    }
    return held;
  }

  int get _playingCount => _cells.where((cell) => cell.isPlaying).length;

  // ---------------------------------------------------------------------------
  // Danmaku sessions
  // ---------------------------------------------------------------------------

  /// Creates the focused cell's danmaku session on demand.
  ///
  /// Lazily, because most walls never use it and a session per cell that is
  /// never fed is a queue nobody reads.
  DanmakuOverlaySession ensureDanmakuFor(int index) {
    _ensureNotDisposed();
    final cell = _cellAt(index);
    final existing = cell.danmaku;
    if (existing != null) {
      return existing;
    }
    final session = DanmakuOverlaySession();
    cell.danmaku = session;
    return session;
  }
}
