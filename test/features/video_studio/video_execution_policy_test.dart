import 'package:flutter_test/flutter_test.dart';
import 'package:gifolomora/core/services/upscale/video_execution_policy.dart';
import 'package:gifolomora/core/services/upscale/video_model_runner.dart';

void main() {
  const hardware = (cpuClass: 'test', physicalCores: 8, logicalCores: 16);
  const cpu = (
    modelHash: 'T15',
    runtimeHash: 'ORT',
    device: VideoModelDevice.cpu,
    gpuDriver: '',
    width: 480,
    height: 270,
    hardware: hardware,
    intraOpThreads: 3,
    sessions: 2,
    lookahead: true,
  );
  const gpu = (
    modelHash: 'T9',
    runtimeHash: 'ORT/DML',
    device: VideoModelDevice.gpu,
    gpuDriver: 'test-driver',
    width: 1280,
    height: 720,
    hardware: hardware,
    intraOpThreads: 0,
    sessions: 1,
    lookahead: true,
  );
  const healthy = (
    availableRam: 1200,
    remainingCommit: 1000,
    batterySaver: false,
  );
  VideoExecutionHeadroom? snapshot;

  VideoExecutionPolicy qualify(
    VideoExecutionProfileKey key, {
    VideoExecutionProfileKey? measuredKey,
    double ratio = 0.75,
  }) => VideoExecutionPolicy.qualify(
    key: key,
    profiles: [
      VideoExecutionProfile(
        key: measuredKey ?? key,
        peakCommitBytes: 161,
        remainingDemandBytes: 80,
        gpuDemandBytes: 100,
        timeRatioToBestSerial: ratio,
      ),
    ],
    headroom: () => snapshot,
  );

  setUp(() => snapshot = healthy);

  test('admits qualified CPU workers and drains extras on low commit', () {
    final policy = qualify(cpu);
    expect(policy.sessions, 2);
    expect(policy.processMemoryLimit, 202);
    expect(policy.intraOpThreads, 3);
    expect(policy.canContinue(workers: 2, lookahead: true), isTrue);
    snapshot = (availableRam: 1200, remainingCommit: 960, batterySaver: false);
    expect(policy.canContinue(workers: 2, lookahead: false), isFalse);
    expect(policy.canContinue(workers: 1, lookahead: false), isTrue);
    expect(qualify(cpu).sessions, 1);
  });

  test(
    'stays serial on missing counters, battery saver or unknown profile',
    () {
      expect(qualify(cpu, measuredKey: gpu).lookahead, isFalse);
      expect(qualify(cpu, ratio: 1).lookahead, isFalse);
      snapshot = (
        availableRam: 1200,
        remainingCommit: 1000,
        batterySaver: true,
      );
      expect(qualify(cpu).lookahead, isFalse);
      snapshot = null;
      expect(qualify(cpu).lookahead, isFalse);
    },
  );

  test('DirectML lookahead requires current GPU headroom', () {
    final policy = qualify(gpu);
    expect(policy.sessions, 1);
    expect(policy.canContinue(workers: 1, lookahead: true), isFalse);
    expect(
      policy.canContinue(
        workers: 1,
        lookahead: true,
        gpuMemory: (usage: 901, budget: 1000),
      ),
      isFalse,
    );
    expect(
      policy.canContinue(
        workers: 1,
        lookahead: true,
        gpuMemory: (usage: 900, budget: 1000),
      ),
      isTrue,
    );
  });
}
