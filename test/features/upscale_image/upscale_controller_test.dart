import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/image_file_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/features/upscale_image/controller/upscale_image_controller.dart';
import 'package:gifolomora/features/upscale_image/model/upscale_models.dart';

ImageItem _item(String name) =>
    ImageItem(id: name, handle: name, segments: [name]);

class _Files extends Fake implements ImageFileService {
  final events = <String>[];
  String? destination = 'out';
  String? saveAsResult = 'provider.png';
  Completer<void>? writing;
  final startedWrite = Completer<void>();
  bool failWrite = false;
  List<String> names = ['photo.webp'];
  ImageSelection? filesResult;
  ImageSelection? folderResult;
  final savedPaths = <String>[];

  @override
  Future<ImageSelection?> pickFiles() async =>
      filesResult ?? ImageSelection.files(names.map(_item).toList());

  @override
  Future<ImageSelection?> pickFolder() async =>
      folderResult ?? scan('in', false);

  @override
  Future<ImageSelection> scan(String root, bool recursive) async =>
      ImageSelection.folder(
        root,
        names.map(_item).toList(),
        recursive: recursive,
      );

  @override
  Future<String?> pickDestination() async {
    events.add('folder');
    return destination;
  }

  @override
  Future<String> stage(ImageItem item, String jobDir) async {
    events.add('stage ${item.name}');
    return item.handle;
  }

  @override
  Future<String?> saveAs(
    ImageItem item,
    String path,
    String outputName, {
    bool Function()? cancelled,
  }) async {
    events.add('picker $outputName');
    if (saveAsResult != null) savedPaths.add(path);
    return saveAsResult;
  }

  @override
  Future<String> saveToFolder(
    String root,
    ImageItem item,
    String path,
    String outputName,
  ) async {
    events.add('write $outputName');
    savedPaths.add(path);
    if (!startedWrite.isCompleted) startedWrite.complete();
    await writing?.future;
    if (failWrite) throw UpscaleProblem.access;
    return '$root/$outputName';
  }
}

class _Jobs extends Fake implements TempFileService {
  int created = 0;
  final cleaned = <String>[];
  @override
  Future<String> createJobDir({String? baseDirOverride}) async =>
      'job${++created}';
  @override
  Future<void> cleanJob(String jobDir) async => cleaned.add(jobDir);
}

class _Engine implements UpscaleEngine {
  int closed = 0;
  Completer<void>? working;
  final started = Completer<void>();
  final options = <UpscaleOptions>[];

  @override
  Future<UpscaleOutput> process(
    String input,
    String jobDir,
    UpscaleOptions config,
    bool Function() cancelled,
  ) async {
    options.add(config);
    if (!started.isCompleted) started.complete();
    await working?.future;
    if (cancelled()) throw UpscaleProblem.cancelled;
    if (input == 'bad.jpg') throw UpscaleProblem.invalid;
    if (input == 'animated.png') throw UpscaleProblem.animated;
    if (input == 'model.png') throw UpscaleProblem.modelUnavailable;
    final source = input == 'large.png'
        ? const ImageSize(2481, 200)
        : const ImageSize(321, 197);
    final plan = resolveUpscale(source, config.size);
    if (plan.skipped) return UpscaleOutput(plan);
    return UpscaleOutput(
      plan,
      path: '$jobDir/result.png',
      actual: plan.target,
      extension: 'png',
      fallback: input.endsWith('.webp') ? UpscaleFallback.encoder : null,
    );
  }

  @override
  Future<void> close() async => closed++;
}

class _PreviewEngine implements UpscaleEngine, UpscalePreviewEngine {
  int closed = 0;
  int preparedCount = 0;
  int finishedCount = 0;
  int processedCount = 0;
  final startedFinish = Completer<void>();
  Completer<void>? finishGate;

  @override
  Future<PreparedUpscaleImage> prepare(
    String input,
    String ownerPath,
    UpscaleOptions options,
    bool Function() cancelled,
  ) async {
    preparedCount++;
    if (cancelled()) throw UpscaleProblem.cancelled;
    const source = ImageSize(321, 197);
    final plan = resolveUpscale(source, options.size);
    return PreparedUpscaleImage(
      ownerPath: ownerPath,
      sourcePath: input,
      plan: plan,
      sourceSize: source,
      targetSize: plan.target,
      extension: 'png',
      hasAlpha: false,
      reducedDepth: false,
      preparationKey: options.preparationKey,
      method: options.method,
      model: options.model,
      sourceDigest: await File(input).exists() ? null : 'fixture-digest',
      modelLayerPath:
          options.method == UpscaleMethod.model && options.modelStrength > 0
          ? '$ownerPath/model.png'
          : null,
    );
  }

  @override
  Future<VerifiedUpscaleCandidate> finish(
    PreparedUpscaleImage prepared,
    UpscaleOptions options,
    String outputPath,
    PreviewRevision revision,
    bool Function() cancelled,
  ) async {
    finishedCount++;
    if (!startedFinish.isCompleted) startedFinish.complete();
    await finishGate?.future;
    if (cancelled()) throw UpscaleProblem.cancelled;
    return VerifiedUpscaleCandidate(
      path: outputPath,
      revision: revision,
      dimensions: prepared.targetSize,
      effectiveSettings: options,
      extension: 'png',
      outputBytes: 1234,
    );
  }

  @override
  Future<UpscaleOutput> process(
    String input,
    String jobDir,
    UpscaleOptions options,
    bool Function() cancelled,
  ) async {
    processedCount++;
    final plan = resolveUpscale(const ImageSize(321, 197), options.size);
    return UpscaleOutput(
      plan,
      path: '$jobDir/direct.png',
      extension: 'png',
      actual: plan.target,
      outputBytes: 1234,
      effectiveSettings: options,
    );
  }

  @override
  Future<void> close() async => closed++;
}

void main() {
  late _Files files;
  late _Jobs jobs;
  late _Engine engine;
  late UpscaleEngine Function() engineFactory;
  late ProviderContainer container;
  late UpscaleImageController ctrl;
  UpscaleState read() => container.read(upscaleImageControllerProvider);

  setUp(() {
    files = _Files();
    jobs = _Jobs();
    engine = _Engine();
    engineFactory = () => engine;
    container = ProviderContainer(
      overrides: [
        imageFileServiceProvider.overrideWithValue(files),
        tempFileServiceProvider.overrideWithValue(jobs),
        upscaleEngineFactoryProvider.overrideWithValue(() => engineFactory()),
        upscaleModelsEnabledProvider.overrideWithValue(true),
      ],
    );
    container.listen(upscaleImageControllerProvider, (_, _) {});
    ctrl = container.read(upscaleImageControllerProvider.notifier);
    addTearDown(container.dispose);
  });

  test(
    'size modes retain independent models and ignore invalid hidden bounds',
    () async {
      await ctrl.pickFiles();
      expect(read().options.method, UpscaleMethod.lanczos);
      expect((read().options.size as Multiply).factor, 2);
      ctrl.configure(
        size: const FitWithin(2049, 1),
        method: UpscaleMethod.model,
        model: UpscaleModel.illustration,
      );
      await ctrl.run();
      expect(files.events, isEmpty);
      ctrl.setEnhance(true);
      expect(read().options.method, UpscaleMethod.sharpen);
      expect(read().options.model, UpscaleModel.photoM);
      await ctrl.run(
        confirmFallback: (output) async {
          expect(output.fallback, UpscaleFallback.encoder);
          expect(files.events, ['stage photo.webp']);
          return true;
        },
      );
      expect(files.events.last, 'picker photo-enhanced.png');
      expect(read().report!.results.single.destination, 'provider.png');
      ctrl.configure(method: UpscaleMethod.lanczos);
      expect(read().error, UpscaleProblem.invalid);
      expect(read().report, isNull);
      ctrl.setEnhance(false);
      expect(read().options.model, UpscaleModel.illustration);
      expect(read().canRun, isFalse);
    },
  );

  test(
    'mixed batch continues in order, cleans each job, reruns enhancement above 2K',
    () async {
      files.names = ['bad.jpg', 'animated.png', 'large.png', 'photo.webp'];
      await ctrl.pickFiles();
      await ctrl.run();
      expect(files.events.first, 'folder');
      expect(files.events.last, 'write photo-upscaled.png');
      expect(read().report!.results.map((r) => r.status), [
        UpscaleStatus.failed,
        UpscaleStatus.unsupported,
        UpscaleStatus.skipped,
        UpscaleStatus.saved,
      ]);
      expect(jobs.cleaned, ['job1', 'job2', 'job3', 'job4']);
      ctrl.setEnhance(true);
      expect(read().report, isNull);
      await ctrl.run();
      expect(read().report!.count(UpscaleStatus.saved), 2);
      expect(
        read().report!.results[2].output!.actual,
        const ImageSize(2481, 200),
      );
      expect(engine.closed, 2);
      expect(jobs.cleaned.length, jobs.created);
    },
  );

  test(
    'folder with one skipped image prompts once, cancellation of both pickers leaves selection',
    () async {
      files.names = ['large.png'];
      await ctrl.pickFolder();
      await ctrl.setRecursive(true);
      expect(read().selection!.recursive, isTrue);
      files.destination = null;
      await ctrl.run();
      expect(files.events, ['folder']);
      expect(read().report, isNull);
      files.destination = 'out';
      await ctrl.run();
      expect(files.events, ['folder', 'folder', 'stage large.png']);
      expect(read().report!.results.single.status, UpscaleStatus.skipped);
      files.names = ['x.jpg'];
      await ctrl.pickFiles();
      files.saveAsResult = null;
      await ctrl.run();
      expect(read().report, isNull);
      expect(read().selection!.items.single.name, 'x.jpg');
      expect(jobs.cleaned.length, 2);
    },
  );

  test(
    'cancel between tiles prevents saving, duplicate runs and changes ignored',
    () async {
      files.names = ['x.png', 'y.png'];
      await ctrl.pickFolder();
      ctrl.configure(method: UpscaleMethod.model);
      engine.working = Completer<void>();
      final run = ctrl.run();
      await engine.started.future;
      await ctrl.run();
      ctrl.clear();
      ctrl.setEnhance(true);
      ctrl.cancel();
      engine.working!.complete();
      await run;
      expect(files.events, ['folder', 'stage x.png']);
      expect(read().report!.count(UpscaleStatus.cancelled), 2);
      expect(read().enhance, isFalse);
      expect(jobs.cleaned, ['job1']);
      expect(engine.closed, 1);
    },
  );

  test(
    'cancel during write keeps closed result and stops scheduling',
    () async {
      files.names = ['x.png', 'y.png'];
      await ctrl.pickFiles();
      files.writing = Completer<void>();
      final run = ctrl.run();
      await files.startedWrite.future;
      ctrl.cancel();
      expect(jobs.cleaned, isEmpty);
      files.writing!.complete();
      await run;
      expect(read().report!.results.map((r) => r.status), [
        UpscaleStatus.saved,
        UpscaleStatus.cancelled,
      ]);
      expect(jobs.cleaned, ['job1']);
    },
  );

  test('failed close is not counted as a save', () async {
    files.failWrite = true;
    await ctrl.pickFolder();
    await ctrl.run();
    expect(read().report!.results.single.status, UpscaleStatus.failed);
    expect(jobs.cleaned, ['job1']);
  });

  test('discarded screen drains engine without new prompts', () async {
    await ctrl.pickFiles();
    engine.working = Completer<void>();
    final run = ctrl.run();
    await engine.started.future;
    container.invalidate(upscaleImageControllerProvider);
    engine.working!.complete();
    await run;
    expect(files.events, ['stage photo.webp']);
    expect(read().report, isNull);
    expect(engine.closed, 1);
    expect(jobs.cleaned, ['job1']);
  });

  test(
    'model failure remains visible and never changes selected method',
    () async {
      files.names = ['model.png'];
      await ctrl.pickFiles();
      ctrl.configure(method: UpscaleMethod.model);
      await ctrl.run();
      expect(
        read().report!.results.single.problem,
        UpscaleProblem.modelUnavailable,
      );
      expect(read().options.method, UpscaleMethod.model);
      expect(files.events, ['stage model.png']);
    },
  );

  test(
    'preview keeps verified candidate for Save retry and cleans on success',
    () async {
      final previews = <_PreviewEngine>[];
      engineFactory = () {
        final preview = _PreviewEngine();
        previews.add(preview);
        return preview;
      };
      await ctrl.pickFiles();
      await ctrl.beginPreview();
      final candidate = read().preview!.candidate!;
      files.saveAsResult = null;
      expect(await ctrl.savePreview(), isFalse);
      expect(read().preview!.candidate!.path, candidate.path);
      expect(previews.single.closed, 0);
      expect(jobs.cleaned, isEmpty);

      files.saveAsResult = 'photo-upscaled.png';
      expect(await ctrl.savePreview(), isTrue);
      expect(files.savedPaths, [candidate.path]);
      expect(read().preview, isNull);
      expect(previews.single.closed, 1);
      expect(jobs.cleaned, ['job1']);
    },
  );

  test(
    'preview slider refresh reuses prepared layer and changes revision',
    () async {
      final previews = <_PreviewEngine>[];
      engineFactory = () {
        final preview = _PreviewEngine();
        previews.add(preview);
        return preview;
      };
      await ctrl.pickFiles();
      ctrl.configure(method: UpscaleMethod.model);
      await ctrl.beginPreview();
      final first = read().preview!;
      ctrl.setPreviewDraft(first.draft.copyWith(modelStrength: 75));
      expect(read().preview!.stale, isTrue);
      await ctrl.refreshPreview();
      final refreshed = read().preview!;
      expect(refreshed.stale, isFalse);
      expect(refreshed.revision, isNot(first.revision));
      expect(previews.single.preparedCount, 1);
      expect(previews.single.finishedCount, 2);
    },
  );

  test(
    'batch Apply reuses reviewed bytes after digest and settings match',
    () async {
      final previews = <_PreviewEngine>[];
      engineFactory = () {
        final preview = _PreviewEngine();
        previews.add(preview);
        return preview;
      };
      final root = await Directory.systemTemp.createTemp('upscale-preview-');
      addTearDown(() => root.delete(recursive: true));
      final source = File('${root.path}/photo.png')
        ..writeAsBytesSync([1, 2, 3]);
      files.folderResult = ImageSelection.folder('input', [
        ImageItem(id: 'photo-id', handle: source.path, segments: ['photo.png']),
      ]);
      await ctrl.pickFolder();
      await ctrl.beginPreview();
      final candidatePath = read().preview!.candidate!.path;
      await ctrl.applyPreviewToBatch();
      await ctrl.run();

      expect(files.savedPaths, [candidatePath]);
      expect(previews[1].processedCount, 0);
      expect(read().report!.results.single.status, UpscaleStatus.saved);
      expect(previews.first.closed, 1);
      expect(jobs.cleaned, ['job2', 'job1']);
    },
  );

  test('batch review flags changed source before writing', () async {
    final previews = <_PreviewEngine>[];
    engineFactory = () {
      final preview = _PreviewEngine();
      previews.add(preview);
      return preview;
    };
    final root = await Directory.systemTemp.createTemp('upscale-preview-');
    addTearDown(() => root.delete(recursive: true));
    final source = File('${root.path}/photo.png')..writeAsBytesSync([1, 2, 3]);
    files.folderResult = ImageSelection.folder('input', [
      ImageItem(id: 'photo-id', handle: source.path, segments: ['photo.png']),
    ]);
    await ctrl.pickFolder();
    await ctrl.beginPreview();
    await ctrl.applyPreviewToBatch();
    source.writeAsBytesSync([3, 2, 1]);
    await ctrl.run();

    expect(read().error, UpscaleProblem.sourceChanged);
    expect(files.savedPaths, isEmpty);
    expect(read().report, isNull);
  });
}
