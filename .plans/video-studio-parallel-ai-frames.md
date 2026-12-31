## Goal and scope

Reduce median Windows Enhance Video (AI) time by **>20%** for Apply, MP4, WebM and Make GIF. Preserve RGB, timing, model, raster, device overrides and GPU allowlist. Exclude Android, new controls and production grid changes.

## Findings

- `lib/core/services/upscale/video_enhancement_pipeline.dart:106–167,216–311` uses 128² cores, 32px clipped context and one scratch window. Both [NanoVSR](https://huggingface.co/filippawlicki/nanovsr) graphs pinned in `scripts/export_nanovsr.py:13–17` have eight recurrent 3×3 convolutions per direction per step. Spatial dependence can extend beyond 32px.
- Local CPU probe, 321×32 planar RGB8 from NumPy `default_rng(7)`, core width 128→216. T9/T15 changed 13/47 channel values by one level. Repeating 128 was identical. Seam visibility remains untested.
- `windows/runner/ffmpeg_worker_host.cpp:291–298` caps only decoder commit. [ORT arenas retain allocations](https://onnxruntime.ai/docs/get-started/with-c.html). Repeating 192² T9 raised Python probe [peak process commit](https://learn.microsoft.com/en-us/windows/win32/api/psapi/ns-psapi-process_memory_counters) from 1,405 to 1,934 MiB with unchanged 64.55 MiB tensor I/O. Measure packaged workers separately.
- `lib/core/services/ffmpeg/gm_worker.dart:327–365,597–605,691–729` permits one write and one outstanding request per worker. Replies expire on reuse. [DirectML](https://onnxruntime.ai/docs/execution-providers/DirectML-ExecutionProvider.html) requires serialized Run per session.

## Steps

1. **Capture baseline.** Extend `test/native/video_enhancement_worker_smoke.dart` and `windows_video_enhancement_job.dart`. Archive release bundle built with `./scripts/build_upscale_model.ps1 -Platform windows -FlutterArgs @('--release','--target=test/native/video_enhancement_worker_smoke.dart')`. Start fresh Studio state per action. Time normalized controller calls through verified output before save dialog, including startup and retries. Trace stages and hash pre-encode RGB separately.

   Verify backend, raster, slot count, timestamps and audio match across repeats.

2. **Keep context fixed.** In `video_enhancement_pipeline.dart` extract immutable tile descriptors from existing loop. Preserve threshold, origins, margins, edge clipping and 4× crop. Schedule by descriptor, scatter by coordinates. In `video_model_runner.dart` and `ffmpeg_worker_main.cpp` retain op 6 command 1 as reference. Add command 2 carrying validated dimensions, core offsets/extents, real count and RGB24. Reuse child float buffers, repeat last frame to T, reject nonfinite core output, clamp and round in double. Copy only real packed cores before reuse.

   Verify exact RGB against serial on same backend for T9/T15, tails, odd edges and motion crossing seams in packaged smoke.

3. **[P] Measure memory.** Extend `ffmpeg_worker_host.cpp` and `native/upscale/video_model_runner.cpp`. Read each model job’s [PeakProcessMemoryUsed](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-jobobject_extended_limit_information) before close. Sample [DXGI usage and budget](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_4/ns-dxgi1_4-dxgi_query_video_memory_info) inside GPU child. Profile cold, repeated and alternating edge/interior shapes through steady state, including simultaneous workers. Key profiles by model/runtime, backend/driver, shape set, CPU class, threads and concurrency.

   Reject unbounded growth. Inject low commit, missing counters and GPU pressure in native smoke.

4. **Gate parallelism.** Add `video_execution_policy.dart`. Default to one session without lookahead. For qualified profiles start with per-worker `JOB_OBJECT_LIMIT_PROCESS_MEMORY` at 1.25× measured peak. Require summed caps plus mappings, queues and remaining app/codec demand ≤ half [available RAM or remaining commit, whichever is smaller](https://learn.microsoft.com/en-us/windows/win32/api/psapi/ns-psapi-performance_information). Recheck incremental demand each window. Drain extras on pressure. Keep DirectML single-session. Disable lookahead when GPU headroom falls below measured demand. On ≥8 physical cores trial two CPU children with `SetIntraOpNumThreads(floor((cores−2)/2))` via versioned startup options. Enable only if faster than best single session.

   Verify forced CPU skips GPU. Unknown profiles, battery saver or failed admission stay serial.

5. **Overlap bounded work.** In `prepared_video_inference.dart`, `video_enhancement_pipeline.dart` and `video_frame_writer.dart` keep one replay reader. Allow two windows total including prefetch. Split same-band tiles or independent untiled windows across idle sessions. Reuse up to two resize isolates. Bound pending results to two frames, write oldest first. On error or cancellation stop dispatch, settle tasks, close workers and discard partial output. Retry confirmed memory failure once serially unless cancelled. Preserve full GPU-loss restart on CPU.

   Test reversed completion, blocked writes, cuts, holds, format changes, worker failure and cancellation. Assert ordered output and cleanup. Keep generic Run error 2 distinct from confirmed allocation failure.

6. **Qualify defaults.** Run `flutter analyze`, `flutter test` and five warmed alternating release pairs per action on 60-frame CPU 480×270/854×480 and DirectML 1280×720 fixtures. Record cold runs separately in `docs/architecture/files-and-media.md`. Rebuild normal Windows model release. Exercise Studio → Resize → Enhance Video (AI) across supported containers, VFR, portrait, anamorphic, interlaced, PQ/HLG, Spline, cuts, speed and audio paths.

   Require median paired time ratio <0.80 per primary case, exact RGB and unchanged A/V sync. Reject >5% regression on short or low-memory controls.
