import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/providers.dart';
import '../model/png_models.dart';

final optimizePngControllerProvider =
    AutoDisposeNotifierProvider<OptimizePngController, PngState>(
      OptimizePngController.new,
    );

class PngState {
  const PngState({
    this.selection,
    this.quality = PngQuality.balanced,
    this.speed = PngSpeed.thorough,
    this.busy = false,
    this.processing = false,
    this.cancelling = false,
    this.completed = 0,
    this.current,
    this.report,
    this.error,
  });

  final PngSelection? selection;
  final PngQuality quality;
  final PngSpeed speed;
  final bool busy;
  final bool processing;
  final bool cancelling;
  final int completed;
  final PngItem? current;
  final PngReport? report;
  final PngProblem? error;

  // Preserve only the user's choices between operations.
  PngState _idle({
    PngSelection? selection,
    PngQuality? quality,
    PngSpeed? speed,
    PngReport? report,
    PngProblem? error,
    bool picking = false,
  }) => PngState(
    selection: selection ?? this.selection,
    quality: quality ?? this.quality,
    speed: speed ?? this.speed,
    busy: picking,
    report: report,
    error: error,
  );

  PngState _progress(PngItem item, int done, {bool cancelling = false}) =>
      PngState(
        selection: selection,
        quality: quality,
        speed: speed,
        busy: true,
        processing: true,
        cancelling: cancelling,
        completed: done,
        current: item,
      );
}

class OptimizePngController extends AutoDisposeNotifier<PngState> {
  // Riverpod can rebuild the same notifier after invalidation.
  int _generation = 0;

  @override
  PngState build() {
    ref.onDispose(() => _generation++);
    return const PngState();
  }

  Future<void> pickFiles() =>
      _pick(() => ref.read(pngFileServiceProvider).pickFiles());

  Future<void> pickFolder() =>
      _pick(() => ref.read(pngFileServiceProvider).pickFolder());

  Future<void> setRecursive(bool recursive) async {
    final selection = state.selection;
    if (selection == null || selection.recursive == recursive) return;
    final root = selection.root;
    if (root == null) return;
    await _pick(() => ref.read(pngFileServiceProvider).scan(root, recursive));
  }

  Future<void> _pick(Future<PngSelection?> Function() pick) async {
    if (state.busy) return;
    final generation = _generation;
    final before = state;
    state = before._idle(picking: true);
    try {
      final selected = await pick();
      if (_generation == generation) {
        state = before._idle(selection: selected);
      }
    } catch (error) {
      if (_generation == generation) {
        state = before._idle(error: _problem(error));
      }
    }
  }

  void clear() {
    if (!state.busy) {
      state = PngState(quality: state.quality, speed: state.speed);
    }
  }

  void setQuality(PngQuality quality) {
    if (!state.busy && quality != state.quality) {
      state = state._idle(quality: quality);
    }
  }

  void setSpeed(PngSpeed speed) {
    if (!state.busy && speed != state.speed) state = state._idle(speed: speed);
  }

  void cancel() {
    if (!state.processing || state.cancelling) return;
    state = state._progress(state.current!, state.completed, cancelling: true);
  }

  Future<void> run() async {
    final start = state;
    final selection = start.selection;
    if (start.busy || selection == null || selection.items.isEmpty) return;
    final generation = _generation;
    bool stale() => generation != _generation;
    final files = ref.read(pngFileServiceProvider);
    final temp = ref.read(tempFileServiceProvider);
    final codec = ref.read(pngOptimizerProvider);
    final results = <PngResult>[];
    String? destination;
    if (!selection.saveAs) {
      state = start._idle(picking: true);
      try {
        destination = await files.pickDestination();
      } catch (error) {
        if (!stale()) state = start._idle(error: _problem(error));
        return;
      }
      if (stale()) return;
      if (destination == null) {
        state = start._idle();
        return;
      }
    }

    for (final item in selection.items) {
      if (stale()) return;
      if (state.cancelling) break;
      state = start._progress(item, results.length);
      String? job;
      PngCandidate? candidate;
      try {
        job = await temp.createJobDir();
        if (stale()) return;
        final snapshot = await files.stage(item, job);
        if (stale()) return;
        candidate = await codec.optimize(
          snapshot,
          job,
          start.quality,
          start.speed,
        );
        if (stale()) return;
        // Finish the current batch item. A cancelled single must not prompt.
        if (selection.saveAs && state.cancelling) break;
        final saved = selection.saveAs
            ? await files.saveAs(item, candidate.path)
            : await files.saveToFolder(destination!, item, candidate.path);
        if (saved != null) results.add(PngResult.saved(item, candidate, saved));
      } catch (error) {
        results.add(
          PngResult.failed(item, _problem(error), candidate: candidate),
        );
      } finally {
        if (job != null) await temp.cleanJob(job);
      }
    }
    if (stale()) return;
    if (results.isEmpty && !state.cancelling) {
      // Dismissing Save As keeps the selection without a completion dialog.
      state = start._idle();
      return;
    }
    results.addAll(
      selection.items.skip(results.length).map(PngResult.cancelled),
    );
    state = start._idle(report: PngReport(results));
  }

  PngProblem _problem(Object error) =>
      error is PngProblem ? error : PngProblem.access;
}
