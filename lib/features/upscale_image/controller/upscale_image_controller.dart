import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/services/providers.dart';
import '../../../core/services/files/temp_file_service.dart';
import '../model/upscale_models.dart';

final upscaleImageControllerProvider =
    AutoDisposeNotifierProvider<UpscaleImageController, UpscaleState>(
      UpscaleImageController.new,
    );

class UpscalePreviewState {
  const UpscalePreviewState({
    required this.item,
    required this.itemIndex,
    required this.prepared,
    required this.draft,
    required this.revision,
    this.candidate,
    this.refreshing = false,
    this.error,
  });

  final ImageItem item;
  final int itemIndex;
  final PreparedUpscaleImage prepared;
  final UpscaleOptions draft;
  final PreviewRevision revision;
  final VerifiedUpscaleCandidate? candidate;
  final bool refreshing;
  final UpscaleProblem? error;
  bool get stale =>
      refreshing || candidate == null || candidate!.revision != revision;

  UpscalePreviewState copyWith({
    PreparedUpscaleImage? prepared,
    UpscaleOptions? draft,
    PreviewRevision? revision,
    VerifiedUpscaleCandidate? candidate,
    bool clearCandidate = false,
    bool? refreshing,
    UpscaleProblem? error,
    bool clearError = false,
  }) => UpscalePreviewState(
    item: item,
    itemIndex: itemIndex,
    prepared: prepared ?? this.prepared,
    draft: draft ?? this.draft,
    revision: revision ?? this.revision,
    candidate: clearCandidate ? null : candidate ?? this.candidate,
    refreshing: refreshing ?? this.refreshing,
    error: clearError ? null : error ?? this.error,
  );
}

class UpscaleState {
  const UpscaleState({
    this.source = ImageSource.files,
    this.files,
    this.folder,
    this.enhance = false,
    this.original = const UpscaleOptions(
      size: KeepOriginal(),
      method: UpscaleMethod.sharpen,
    ),
    this.enlarged = const UpscaleOptions(),
    this.custom = const FitWithin(
      maxUpscaledLongestEdge,
      maxUpscaledLongestEdge,
    ),
    this.busy = false,
    this.cancelling = false,
    this.completed = 0,
    this.current,
    this.report,
    this.error,
    this.preview,
  });

  final ImageSource source;
  final ImageSelection? files;
  final ImageSelection? folder;
  final bool enhance;
  final UpscaleOptions original;
  final UpscaleOptions enlarged;
  final FitWithin custom;
  final bool busy;
  final bool cancelling;
  final int completed;
  final ImageItem? current;
  final UpscaleReport? report;
  final UpscaleProblem? error;
  final UpscalePreviewState? preview;

  UpscaleOptions get options => enhance ? original : enlarged;
  ImageSelection? get selection => target(source);
  ImageSelection? target(ImageSource mode) =>
      mode == ImageSource.files ? files : folder;
  bool get canRun =>
      !busy &&
      preview == null &&
      options.valid &&
      selection?.items.isNotEmpty == true;
  bool get canPreview =>
      !busy && options.valid && selection?.items.isNotEmpty == true;

  // Run-specific fields and reports expire whenever an input changes.
  UpscaleState _next({
    ImageSelection? selection,
    bool clear = false,
    bool? enhance,
    UpscaleOptions? options,
    bool busy = false,
    bool cancelling = false,
    int completed = 0,
    ImageItem? current,
    UpscaleReport? report,
    UpscaleProblem? error,
    UpscalePreviewState? preview,
    bool clearPreview = false,
  }) => UpscaleState(
    source: selection?.source ?? source,
    files: clear && source == ImageSource.files
        ? null
        : selection?.source == ImageSource.files
        ? selection
        : files,
    folder: clear && source == ImageSource.folder
        ? null
        : selection?.source == ImageSource.folder
        ? selection
        : folder,
    enhance: enhance ?? this.enhance,
    original: options?.enhance == true ? options! : original,
    enlarged: options?.enhance == false ? options! : enlarged,
    custom: options?.size is FitWithin ? options!.size as FitWithin : custom,
    busy: busy,
    cancelling: cancelling,
    current: current,
    completed: completed,
    report: report,
    error: error,
    preview: clearPreview ? null : preview ?? this.preview,
  );
}

class _PreviewSession {
  _PreviewSession({
    required this.item,
    required this.itemIndex,
    required this.jobDir,
    required this.snapshot,
    required this.digest,
    required this.engine,
    required this.temp,
    required this.prepared,
    required this.committedSettings,
    required this.candidate,
  });

  final ImageItem item;
  final int itemIndex;
  final String jobDir;
  final String snapshot;
  final String digest;
  final UpscalePreviewEngine engine;
  final TempFileService temp;
  PreparedUpscaleImage prepared;
  UpscaleOptions committedSettings;
  VerifiedUpscaleCandidate candidate;
  Future<void> queue = Future<void>.value();
  Completer<void>? writeDrain;
  bool closed = false;
  bool engineClosed = false;
}

class UpscaleImageController extends AutoDisposeNotifier<UpscaleState> {
  int _generation = 0;
  int _previewRevision = 0;
  _PreviewSession? _previewSession;
  _PreviewSession? _retainedPreview;

  @override
  UpscaleState build() {
    ref.onDispose(() {
      _generation++;
      _previewRevision++;
      unawaited(_releaseAllPreviewSessions());
    });
    return const UpscaleState();
  }

  Future<void> beginPreview({int itemIndex = 0}) async {
    final start = state;
    final selection = start.selection;
    if (!start.canPreview ||
        start.preview != null ||
        selection == null ||
        itemIndex < 0 ||
        itemIndex >= selection.items.length) {
      return;
    }
    if (start.options.method == UpscaleMethod.model &&
        !ref.read(upscaleModelsEnabledProvider)) {
      state = start._next(error: UpscaleProblem.modelUnavailable);
      return;
    }
    final generation = _generation;
    state = start._next(busy: true, error: null);
    await _releaseActivePreview();
    await _releaseRetainedPreview();
    if (generation != _generation) return;
    final revision = PreviewRevision(++_previewRevision);
    final item = selection.items[itemIndex];
    final files = ref.read(imageFileServiceProvider);
    final temp = ref.read(tempFileServiceProvider);
    String? jobDir;
    UpscalePreviewEngine? engine;
    try {
      jobDir = await temp.createJobDir();
      if (generation != _generation || revision.value != _previewRevision) {
        throw UpscaleProblem.cancelled;
      }
      final snapshot = await files.stage(item, jobDir);
      if (generation != _generation || revision.value != _previewRevision) {
        throw UpscaleProblem.cancelled;
      }
      final factoryEngine = ref.read(upscaleEngineFactoryProvider)();
      if (factoryEngine is! UpscalePreviewEngine) {
        await factoryEngine.close();
        throw UpscaleProblem.processing;
      }
      final previewEngine = factoryEngine as UpscalePreviewEngine;
      engine = previewEngine;
      bool cancelled() =>
          generation != _generation || revision.value != _previewRevision;
      final prepared = await previewEngine.prepare(
        snapshot,
        jobDir,
        start.options,
        cancelled,
      );
      if (prepared.skipped) throw UpscaleProblem.previewSkipped;
      if (cancelled()) throw UpscaleProblem.cancelled;
      final digest = prepared.sourceDigest ?? await _digest(snapshot);
      final candidate = await previewEngine.finish(
        prepared,
        start.options,
        _candidatePath(jobDir, revision, start.options, prepared),
        revision,
        cancelled,
      );
      if (cancelled()) throw UpscaleProblem.cancelled;
      final session = _PreviewSession(
        item: item,
        itemIndex: itemIndex,
        jobDir: jobDir,
        snapshot: snapshot,
        digest: digest,
        engine: previewEngine,
        temp: temp,
        prepared: prepared,
        committedSettings: start.options,
        candidate: candidate,
      );
      _previewSession = session;
      state = start._next(
        preview: UpscalePreviewState(
          item: item,
          itemIndex: itemIndex,
          prepared: prepared,
          draft: start.options,
          revision: revision,
          candidate: candidate,
        ),
      );
    } catch (error) {
      if (generation == _generation && revision.value == _previewRevision) {
        state = start._next(error: _problem(error));
      }
      try {
        await engine?.close();
      } finally {
        if (jobDir != null) await temp.cleanJob(jobDir);
      }
    }
  }

  void setPreviewDraft(UpscaleOptions draft) {
    final preview = state.preview;
    if (preview == null || state.busy || !draft.valid) return;
    if (draft.finishingKey == preview.draft.finishingKey) return;
    final revision = PreviewRevision(++_previewRevision);
    state = state._next(
      preview: preview.copyWith(
        draft: draft,
        revision: revision,
        clearCandidate: true,
        refreshing: false,
        clearError: true,
      ),
    );
  }

  Future<void> refreshPreview() async {
    final session = _previewSession;
    final preview = state.preview;
    if (session == null ||
        preview == null ||
        !preview.stale ||
        preview.refreshing ||
        state.busy) {
      return;
    }
    final requestedRevision = preview.revision;
    final options = preview.draft;
    state = state._next(preview: preview.copyWith(refreshing: true));
    final generation = _generation;
    final queued = session.queue.then((_) async {
      if (generation != _generation ||
          state.preview?.revision != requestedRevision) {
        return;
      }
      try {
        if (options.preparationKey != session.prepared.preparationKey ||
            (options.method == UpscaleMethod.model &&
                options.modelStrength > 0 &&
                !session.prepared.hasModelLayer)) {
          session.prepared = await session.engine.prepare(
            session.snapshot,
            session.jobDir,
            options,
            () =>
                generation != _generation ||
                state.preview?.revision != requestedRevision,
          );
        }
        final candidate = await session.engine.finish(
          session.prepared,
          options,
          _candidatePath(
            session.jobDir,
            requestedRevision,
            options,
            session.prepared,
          ),
          requestedRevision,
          () =>
              generation != _generation ||
              state.preview?.revision != requestedRevision,
        );
        if (generation == _generation &&
            state.preview?.revision == requestedRevision) {
          final previous = session.candidate;
          session.candidate = candidate;
          state = state._next(
            preview: state.preview!.copyWith(
              prepared: session.prepared,
              candidate: candidate,
              refreshing: false,
              clearError: true,
            ),
          );
          await File(
            previous.path,
          ).delete().catchError((_) => File(previous.path));
        } else {
          await File(
            candidate.path,
          ).delete().catchError((_) => File(candidate.path));
        }
      } catch (error) {
        if (generation == _generation &&
            state.preview?.revision == requestedRevision) {
          state = state._next(
            preview: state.preview!.copyWith(
              refreshing: false,
              error: _problem(error),
            ),
          );
        }
      }
    });
    session.queue = queued.catchError((_) {});
    await queued;
  }

  Future<bool> savePreview({
    Future<bool> Function(VerifiedUpscaleCandidate)? confirmFallback,
  }) async {
    final session = _previewSession;
    final preview = state.preview;
    final candidate = preview?.candidate;
    if (state.busy ||
        state.selection?.saveAs != true ||
        session == null ||
        preview == null ||
        candidate == null ||
        preview.stale) {
      return false;
    }
    final generation = _generation;
    final writeDrain = Completer<void>();
    session.writeDrain = writeDrain;
    var savedReviewed = false;
    state = state._next(
      busy: true,
      preview: preview.copyWith(clearError: true),
    );
    try {
      if (candidate.fallback != null &&
          confirmFallback != null &&
          !await confirmFallback(candidate)) {
        if (generation == _generation) state = state._next(busy: false);
        return false;
      }
      if (generation != _generation) return false;
      final name = _outputName(session.item, candidate, preview.draft);
      final saved = await ref
          .read(imageFileServiceProvider)
          .saveAs(
            session.item,
            candidate.path,
            name,
            cancelled: () => generation != _generation,
          );
      if (generation != _generation) return saved != null;
      if (saved == null) {
        state = state._next(busy: false);
        return false;
      }
      state = state._next(clearPreview: true, busy: false, error: null);
      _previewSession = null;
      savedReviewed = true;
      return true;
    } catch (error) {
      if (generation == _generation) {
        state = state._next(
          busy: false,
          preview: state.preview?.copyWith(error: _problem(error)),
        );
      }
      return false;
    } finally {
      if (!writeDrain.isCompleted) writeDrain.complete();
      session.writeDrain = null;
      if (savedReviewed) await _releaseSession(session);
    }
  }

  Future<void> applyPreviewToBatch() async {
    final session = _previewSession;
    final preview = state.preview;
    if (state.busy ||
        state.selection?.saveAs != false ||
        session == null ||
        preview == null ||
        preview.candidate == null ||
        preview.stale) {
      return;
    }
    session.prepared = preview.prepared;
    session.candidate = preview.candidate!;
    session.committedSettings = preview.draft;
    _retainedPreview = session;
    _previewSession = null;
    state = state._next(busy: true, clearPreview: true);
    final generation = _generation;
    final drain = Completer<void>();
    session.writeDrain = drain;
    try {
      await _closePreviewEngine(session);
      final folder = Directory(session.jobDir);
      if (await folder.exists()) {
        await for (final file in folder.list(followLinks: false)) {
          if (file is File && !p.equals(file.path, session.candidate.path)) {
            try {
              await file.delete();
            } on FileSystemException {
              // Job cleanup retries after export or invalidation.
            }
          }
        }
      }
    } on FileSystemException {
      // Keep the verified candidate if scratch enumeration fails.
    } finally {
      drain.complete();
      session.writeDrain = null;
    }
    if (generation != _generation) return;
    state = state._next(
      options: preview.draft,
      clearPreview: true,
      error: null,
    );
  }

  Future<void> discardPreview() async {
    if (state.busy) return;
    final session = _previewSession;
    _previewSession = null;
    _generation++;
    _previewRevision++;
    state = state._next(clearPreview: true, busy: false, error: null);
    if (session != null) await _releaseSession(session);
  }

  String _candidatePath(
    String jobDir,
    PreviewRevision revision,
    UpscaleOptions options,
    PreparedUpscaleImage prepared,
  ) {
    final extension = switch (options.outputFormat) {
      UpscaleOutputFormat.png => 'png',
      UpscaleOutputFormat.jpeg => prepared.hasAlpha ? 'png' : 'jpg',
      UpscaleOutputFormat.webp => 'webp',
      UpscaleOutputFormat.original => prepared.extension,
    };
    return p.join(jobDir, 'revision-${revision.value}.$extension');
  }

  String _outputName(
    ImageItem item,
    VerifiedUpscaleCandidate candidate,
    UpscaleOptions options,
  ) {
    final suffix = options.enhance ? 'enhanced' : 'upscaled';
    return '${p.basenameWithoutExtension(item.name)}-$suffix.${candidate.extension}';
  }

  Future<String> _digest(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  Future<void> _releaseSession(_PreviewSession session) async {
    if (session.closed) return;
    session.closed = true;
    await session.queue.catchError((_) {});
    await session.writeDrain?.future;
    await _closePreviewEngine(session);
    await session.temp.cleanJob(session.jobDir);
  }

  Future<void> _closePreviewEngine(_PreviewSession session) async {
    if (session.engineClosed) return;
    session.engineClosed = true;
    try {
      await session.engine.close();
    } catch (_) {}
  }

  Future<void> _releaseActivePreview() async {
    final session = _previewSession;
    _previewSession = null;
    if (session != null) await _releaseSession(session);
  }

  Future<void> _releaseRetainedPreview() async {
    final session = _retainedPreview;
    _retainedPreview = null;
    if (session != null) await _releaseSession(session);
  }

  Future<void> _releaseAllPreviewSessions() async {
    final active = _previewSession;
    final retained = _retainedPreview;
    _previewSession = null;
    _retainedPreview = null;
    if (active != null) await _releaseSession(active);
    if (retained != null && !identical(active, retained)) {
      await _releaseSession(retained);
    }
  }

  Future<void> pickFiles() =>
      _pick(() => ref.read(imageFileServiceProvider).pickFiles());
  Future<void> pickFolder() =>
      _pick(() => ref.read(imageFileServiceProvider).pickFolder());

  Future<void> selectSource(ImageSource source) async {
    if (state.busy) return;
    final target = state.target(source);
    if (target == null) {
      await (source == ImageSource.files ? pickFiles() : pickFolder());
    } else if (state.source != source) {
      await _invalidatePreview();
      state = state._next(selection: target);
    }
  }

  Future<void> setRecursive(bool recursive) async {
    final selection = state.selection;
    if (selection?.root == null || selection!.recursive == recursive) return;
    await _pick(
      () => ref.read(imageFileServiceProvider).scan(selection.root!, recursive),
    );
  }

  Future<void> _pick(Future<ImageSelection?> Function() pick) async {
    if (state.busy) return;
    final generation = _generation;
    final start = state;
    state = start._next(busy: true);
    try {
      final selection = await pick();
      if (generation == _generation) {
        if (selection != null) await _invalidatePreview();
        if (generation != _generation) return;
        state = state._next(selection: selection);
      }
    } catch (error) {
      if (generation == _generation) {
        state = state._next(error: _problem(error));
      }
    }
  }

  bool drop(List<String> paths) {
    if (state.busy || paths.isEmpty) return false;
    unawaited(_invalidatePreview());
    try {
      final files = ref.read(imageFileServiceProvider);
      final selection = files.fromDroppedPaths(paths);
      final unsupported = paths.any(
        (path) => files.fromDroppedPaths([path]).items.isEmpty,
      );
      state = state._next(
        selection: selection.items.isEmpty ? null : selection,
        error: unsupported ? UpscaleProblem.unsupported : null,
      );
      return unsupported;
    } catch (error) {
      state = state._next(error: _problem(error));
      return false;
    }
  }

  void clear() {
    if (!state.busy) {
      unawaited(_invalidatePreview());
      state = state._next(clear: true);
    }
  }

  void setEnhance(bool value) {
    if (!state.busy && state.enhance != value) {
      unawaited(_invalidatePreview());
      state = state._next(enhance: value);
    }
  }

  void configure({
    UpscaleSize? size,
    UpscaleMethod? method,
    UpscaleModel? model,
  }) {
    if (state.busy) return;
    final current = state.options;
    final options = current.copyWith(
      size: size ?? current.size,
      method: method ?? current.method,
      model: model ?? current.model,
    );
    if (options.enhance != state.enhance ||
        (options.method != UpscaleMethod.model &&
            options.enhance != (options.method == UpscaleMethod.sharpen))) {
      state = state._next(error: UpscaleProblem.invalid);
      return;
    }
    if (options.finishingKey != current.finishingKey) {
      unawaited(_invalidatePreview());
    }
    state = state._next(options: options);
  }

  void configureOptions(UpscaleOptions options) {
    if (state.busy || !options.valid || options.enhance != state.enhance) {
      return;
    }
    if (options.finishingKey != state.options.finishingKey) {
      unawaited(_invalidatePreview());
    }
    state = state._next(options: options, error: null);
  }

  Future<void> _invalidatePreview() async {
    _previewRevision++;
    if (state.preview != null) {
      state = state._next(clearPreview: true, busy: state.busy);
    }
    await _releaseAllPreviewSessions();
  }

  void cancel() {
    if (state.current == null || state.cancelling) return;
    state = state._next(
      busy: true,
      cancelling: true,
      current: state.current,
      completed: state.completed,
    );
  }

  Future<void> run({
    Future<bool> Function(UpscaleOutput)? confirmFallback,
  }) async {
    final start = state;
    if (!start.canRun) return;
    final options = start.options;
    options.validate();
    if (options.method == UpscaleMethod.model &&
        !ref.read(upscaleModelsEnabledProvider)) {
      state = start._next(error: UpscaleProblem.modelUnavailable);
      return;
    }
    final selection = start.selection!;
    final retained = _retainedPreview;
    final generation = _generation;
    bool stale() => generation != _generation;
    bool cancelled() => stale() || state.cancelling;
    final files = ref.read(imageFileServiceProvider);
    final temp = ref.read(tempFileServiceProvider);
    state = start._next(busy: true);
    String? destination;
    UpscaleEngine? engine;
    final results = <UpscaleResult>[];
    var dismissed = false;
    var sourceChanged = false;
    Completer<void>? retainedDrain;
    UpscaleProblem? error;
    try {
      if (!selection.saveAs) {
        destination = await files.pickDestination();
        if (stale() || destination == null) {
          dismissed = true;
          return;
        }
      }
      if (retained != null) {
        retainedDrain = Completer<void>();
        retained.writeDrain = retainedDrain;
        final checkJob = await temp.createJobDir();
        try {
          final snapshot = await files.stage(retained.item, checkJob);
          if (cancelled()) return;
          if (await _digest(snapshot) != retained.digest ||
              options.finishingKey != retained.committedSettings.finishingKey) {
            error = UpscaleProblem.sourceChanged;
            sourceChanged = true;
            return;
          }
        } finally {
          await temp.cleanJob(checkJob);
        }
      }
      engine = ref.read(upscaleEngineFactoryProvider)();
      for (final item in selection.items) {
        if (cancelled()) break;
        state = start._next(
          busy: true,
          current: item,
          completed: results.length,
        );
        String? job;
        UpscaleOutput? output;
        try {
          if (retained != null && retained.item.id == item.id) {
            final candidate = retained.candidate;
            output = UpscaleOutput(
              retained.prepared.plan,
              path: candidate.path,
              extension: candidate.extension,
              actual: candidate.dimensions,
              fallback: candidate.fallback,
              fallbackReason: candidate.fallbackReason,
              outputBytes: candidate.outputBytes,
              effectiveSettings: candidate.effectiveSettings,
              reducedDepth: retained.prepared.reducedDepth,
            );
          } else {
            job = await temp.createJobDir();
            if (cancelled()) break;
            final snapshot = await files.stage(item, job);
            if (cancelled()) break;
            output = await engine.process(snapshot, job, options, cancelled);
          }
          if (cancelled()) break;
          if (output.plan.skipped) {
            results.add(
              UpscaleResult(item, UpscaleStatus.skipped, output: output),
            );
            continue;
          }
          if (selection.saveAs &&
              output.fallback != null &&
              confirmFallback != null) {
            final confirmed = await confirmFallback(output);
            if (cancelled()) break;
            if (!confirmed) {
              dismissed = true;
              break;
            }
          }
          final suffix = options.enhance ? 'enhanced' : 'upscaled';
          final name =
              '${p.basenameWithoutExtension(item.name)}-$suffix.${output.extension!}';
          final saved = selection.saveAs
              ? await files.saveAs(
                  item,
                  output.path!,
                  name,
                  cancelled: cancelled,
                )
              : await files.saveToFolder(
                  destination!,
                  item,
                  output.path!,
                  name,
                );
          if (saved == null) {
            dismissed = !cancelled();
            break;
          }
          results.add(
            UpscaleResult(
              item,
              UpscaleStatus.saved,
              output: output.withoutTemporaryPath(),
              destination: saved,
            ),
          );
        } catch (e) {
          final problem = _problem(e);
          final status = switch (problem) {
            UpscaleProblem.cancelled => UpscaleStatus.cancelled,
            UpscaleProblem.animated ||
            UpscaleProblem.unsupported ||
            UpscaleProblem.tooLarge => UpscaleStatus.unsupported,
            _ => UpscaleStatus.failed,
          };
          results.add(
            UpscaleResult(
              item,
              status,
              output: output?.withoutTemporaryPath(),
              problem: problem,
            ),
          );
          if (status == UpscaleStatus.cancelled) break;
        } finally {
          if (job != null) await temp.cleanJob(job);
        }
      }
    } catch (e) {
      error = _problem(e);
    } finally {
      retainedDrain?.complete();
      try {
        await engine?.close();
      } catch (_) {
        error = UpscaleProblem.processing;
      }
      if (!stale()) {
        if (dismissed || engine == null) {
          state = start._next(error: error);
        } else {
          for (final item in selection.items.skip(results.length)) {
            results.add(UpscaleResult(item, UpscaleStatus.cancelled));
          }
          state = start._next(
            report: UpscaleReport(selection.source, options, results),
            error: error,
          );
        }
        if (!sourceChanged &&
            retained != null &&
            results.any(
              (result) =>
                  result.item.id == retained.item.id &&
                  result.status == UpscaleStatus.saved,
            )) {
          _retainedPreview = null;
          await _releaseSession(retained);
        }
      }
    }
  }

  UpscaleProblem _problem(Object error) =>
      error is UpscaleProblem ? error : UpscaleProblem.access;
}
