import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/files/png_file_service.dart';
import 'package:gifolomora/core/services/files/temp_file_service.dart';
import 'package:gifolomora/core/services/png_optimizer.dart';
import 'package:gifolomora/core/services/providers.dart';
import 'package:gifolomora/features/optimize_png/controller/optimize_png_controller.dart';
import 'package:gifolomora/features/optimize_png/model/png_models.dart';

PngItem _item(int i) => PngItem(id: '$i', handle: '$i', segments: ['$i.png']);

class _Files extends Fake implements PngFileService {
  PngSelection? next = PngSelection.files([_item(0)]);
  String? folder = 'dest';
  String? single = 'saved.png';
  final writes = <String>[];
  final denied = <String>{};
  int picks = 0, saves = 0, folders = 0;
  Completer<void>? gate;

  @override
  Future<PngSelection?> pickFiles() async {
    picks++;
    await gate?.future;
    return next;
  }

  @override
  Future<PngSelection?> pickFolder() async => PngSelection.folder('root', []);

  @override
  Future<PngSelection> scan(String root, bool recursive) async =>
      PngSelection.folder(
        root,
        recursive ? [_item(2)] : [],
        recursive: recursive,
      );

  @override
  Future<String?> pickDestination() async {
    folders++;
    return folder;
  }

  @override
  Future<String> stage(PngItem item, String jobDir) async => item.handle;

  @override
  Future<String?> saveAs(PngItem item, String path) async {
    saves++;
    return single;
  }

  @override
  Future<String> saveToFolder(String root, PngItem item, String path) async {
    if (denied.contains(item.id)) throw PngProblem.access;
    writes.add(path);
    return '$root/${item.name}';
  }
}

class _Jobs extends Fake implements TempFileService {
  int created = 0;
  final cleaned = <String>[];

  @override
  Future<String> createJobDir({String? baseDirOverride}) async =>
      'job${created++}';

  @override
  Future<void> cleanJob(String jobDir) async => cleaned.add(jobDir);
}

class _Codec extends Fake implements PngOptimizer {
  final failures = <String, PngProblem>{};
  final calls = <(String, PngQuality, PngSpeed)>[];
  final started = Completer<void>();
  Completer<void>? gate;
  int active = 0;
  int maxActive = 0;

  @override
  Future<PngCandidate> optimize(
    String snapshot,
    String jobDir,
    PngQuality quality,
    PngSpeed speed,
  ) async {
    calls.add((snapshot, quality, speed));
    active++;
    if (active > maxActive) maxActive = active;
    if (!started.isCompleted) started.complete();
    try {
      await gate?.future;
      if (failures.containsKey(snapshot)) throw failures[snapshot]!;
      return PngCandidate('$snapshot-out', 100, 75);
    } finally {
      active--;
    }
  }
}

void main() {
  late _Files files;
  late _Jobs jobs;
  late _Codec codec;
  late ProviderContainer container;
  late OptimizePngController controller;
  final provider = optimizePngControllerProvider;
  PngState state() => container.read(provider);

  setUp(() {
    files = _Files();
    jobs = _Jobs();
    codec = _Codec();
    container = ProviderContainer(
      overrides: [
        pngFileServiceProvider.overrideWithValue(files),
        tempFileServiceProvider.overrideWithValue(jobs),
        pngOptimizerProvider.overrideWithValue(codec),
      ],
    );
    container.listen(provider, (_, _) {});
    controller = container.read(provider.notifier);
    addTearDown(container.dispose);
  });

  test(
    'duplicate picks ignored and Save As happens only after encoding',
    () async {
      files.gate = Completer();
      final picking = controller.pickFiles();
      await controller.pickFiles();
      expect(files.picks, 1);
      files.gate!.complete();
      await picking;
      files.single = null;
      codec.gate = Completer();
      final running = controller.run();
      await codec.started.future;
      expect(files.saves, 0);
      codec.gate!.complete();
      await running;
      expect(files.saves, 1);
      expect(files.folders, 0);
      expect(state().report, isNull);
      expect(state().selection!.saveAs, isTrue);
      expect(jobs.cleaned, ['job0']);
      files.single = 'picked.png';
      await controller.run();
      expect(state().report!.results.single.destination, 'picked.png');
      controller.setSpeed(PngSpeed.fast);
      expect(state().report, isNull);
      await controller.run();
      expect(codec.calls.last.$3, PngSpeed.fast);
      controller.setQuality(PngQuality.lossless);
      expect(state().report, isNull);
    },
  );

  test(
    'switching preserves recursion, cancelled changes and inactive target',
    () async {
      await controller.selectSource(PngSource.files);
      final picked = state().selection;
      await controller.selectSource(PngSource.folder);
      await controller.setRecursive(true);
      final scanned = state().selection;
      await controller.selectSource(PngSource.files);
      expect(state().selection, same(picked));
      await controller.run();
      expect(state().report, isNotNull);
      await controller.selectSource(PngSource.folder);
      expect(state().selection, same(scanned));
      expect(state().selection!.recursive, isTrue);
      expect(state().report, isNull);
      files.next = null;
      await controller.pickFiles();
      expect(state().selection, same(scanned));
      expect(state().files, same(picked));
      controller.clear();
      expect(state().folder, isNull);
      expect(state().selection, isNull);
      await controller.selectSource(PngSource.files);
      expect(state().selection, same(picked));
    },
  );

  test('empty folder rescans, one match still needs a folder', () async {
    await controller.pickFolder();
    await controller.run();
    expect(files.folders, 0);
    await controller.setRecursive(true);
    files.folder = null;
    await controller.run();
    expect(state().report, isNull);
    expect(state().selection!.recursive, isTrue);
    expect(jobs.created, 0);
    files.folder = 'dir';
    await controller.run();
    expect(files.folders, 2);
    expect(files.saves, 0);
    expect(state().report!.results.single.destination, 'dir/2.png');
    await controller.setRecursive(false);
    expect(state().selection!.items, isEmpty);
    expect(state().report, isNull);
  });

  test(
    'mixed batch keeps one destination, closes jobs, counts actual saves',
    () async {
      files.next = PngSelection.files(List.generate(4, _item));
      codec.failures.addAll({
        '0': PngProblem.animated,
        '2': PngProblem.invalid,
      });
      files.denied.add('1');
      await controller.pickFiles();
      await controller.run();
      expect(files.folders, 1);
      expect(files.saves, 0);
      expect(files.writes, ['3-out']);
      expect(jobs.cleaned, ['job0', 'job1', 'job2', 'job3']);
      final report = state().report!;
      expect(report.count(PngStatus.failed), 2);
      expect(report.count(PngStatus.unsupported), 1);
      expect(report.writtenBytes, 75);
      expect(report.inputBytes, 100);
      expect(report.results[1].candidateBytes, 75);
      expect(report.results[1].writtenBytes, isNull);
    },
  );

  test(
    'cancel finishes current batch file and leaves rerun unrestricted',
    () async {
      files.next = PngSelection.files(List.generate(23, _item));
      await controller.pickFiles();
      codec.gate = Completer();
      final running = controller.run();
      await codec.started.future;
      expect(['0', '1'], contains(state().current!.id));
      await controller.run();
      await controller.pickFolder();
      controller.setQuality(PngQuality.smallest);
      controller.cancel();
      expect(state().cancelling, isTrue);
      codec.gate!.complete();
      await running;
      expect(files.folders, 1);
      expect(state().quality, PngQuality.balanced);
      expect(state().report!.count(PngStatus.cancelled), 21);
      expect(files.writes, containsAll(['0-out', '1-out']));
      expect(jobs.cleaned, ['job0', 'job1']);
      await controller.run();
      expect(state().report!.count(PngStatus.saved), 23);
      expect(jobs.cleaned.length, 25);
    },
  );

  test(
    'batches over two encode two files concurrently and cap at two',
    () async {
      files.next = PngSelection.files(List.generate(5, _item));
      await controller.pickFiles();
      codec.gate = Completer();
      final running = controller.run();
      await codec.started.future;
      await Future<void>.delayed(Duration.zero);
      expect(codec.active, 2);
      expect(codec.maxActive, 2);
      codec.gate!.complete();
      await running;
      expect(codec.maxActive, 2);
      expect(state().report!.count(PngStatus.saved), 5);
      expect(jobs.cleaned, ['job0', 'job1', 'job2', 'job3', 'job4']);
    },
  );

  test('unsupported single never opens Save As', () async {
    codec.failures['0'] = PngProblem.animated;
    await controller.pickFiles();
    await controller.run();
    expect(files.saves, 0);
    expect(state().report!.results.single.error, PngProblem.animated);
    expect(state().report!.savedPercent, isNull);
    expect(jobs.cleaned, ['job0']);
  });

  test(
    'navigation during encoding cleans snapshot without prompting',
    () async {
      await controller.pickFiles();
      codec.gate = Completer();
      final running = controller.run();
      await codec.started.future;
      container.invalidate(provider);
      codec.gate!.complete();
      await running;
      expect(jobs.cleaned, ['job0']);
      expect(files.saves, 0);
      expect(state().selection, isNull);
      await controller.pickFiles();
      expect(state().selection!.saveAs, isTrue);
    },
  );

  test('stale picker cannot replace newer folder selection', () async {
    files.gate = Completer();
    final pending = controller.pickFiles();
    container.invalidate(provider);
    final next = container.read(provider.notifier);
    await next.pickFolder();
    files.gate!.complete();
    await pending;
    expect(state().selection!.source, PngSource.folder);
    next.clear();
    expect(state().selection, isNull);
  });

  test('single cancellation skips Save As and cleans its snapshot', () async {
    await controller.pickFiles();
    codec.gate = Completer();
    final running = controller.run();
    await codec.started.future;
    controller.cancel();
    codec.gate!.complete();
    await running;
    expect(state().report!.cancelled, isTrue);
    expect(files.saves, 0);
    expect(jobs.cleaned, ['job0']);
  });
}
