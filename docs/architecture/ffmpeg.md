# FFmpeg

`lib/core/services/ffmpeg/` separates command construction (`FfmpegCommand`), backend execution (`FfmpegBackend`), runtime selection (`FfmpegFactory`), and app-facing jobs/progress (`FfmpegService`). Platform selects backend: FFmpegKit community fork on Android/iOS, supervised `gm_shim.dll` worker on Windows, and `dart:io Process` fallback for planned Linux support.

Backend contract covers execute, probe, encoder capability checks, cancel, and dispose. `FfmpegService` owns temp-backed single-tool and composite jobs; command builders include `videoEdit`, `videoEditToGif`, and `gifEdit` for Studio, plus focused GIF operations for standalone tools. Conversion job pool defaults to two workers; Screen Record uses separate workers.

## Windows worker

`FfmpegDllBackend` launches hidden worker mode through `GmWorker`; each operation gets isolated process. Windows Job Object ties worker lifetime to parent. Cancellation signals worker; worker crash cannot corrupt app process. Progress comes from temp file because `-progress pipe:1` is redirected there.

Worker marks readiness just before entering FFmpeg. Transient launch errors and crashes before readiness get one silent retry. A crash after readiness fails the current operation, and export controls retain the input and settings for a manual retry. App messages describe the interruption. Windows exit codes and FFmpeg diagnostics stay in logs. A failed AV1 capability check is left uncached so users can retry it in WebM Converter without resetting the batch.

`scripts/build_ffmpeg_shim.ps1` builds shim and FFmpeg libraries; runtime DLLs sit beside executable and stay uncommitted. FFmpeg uses explicit feature set; missing codec or filter can return normal FFmpeg error. Diagnose failures from full FFmpeg `-report` log; shim log buffer is limited. Enable `drawtext`, codecs, and muxers used by app commands in native build.

## Commands and models

`FfmpegCommand` builds focused GIF operations and composite Studio operations. Video export tries ordered platform encoder candidates; unedited video uses stream-copy. Video-to-GIF uses palette and render passes. Keep argument ordering and intermediate formats aligned with compiled native feature set.

`DrawTextSpec` is absolute-pixel FFmpeg layer model. UI `TextItem` stores normalized placement and style; `FfmpegService` resolves it using media dimensions and font paths. `FontResolver` handles system fonts; `FontRegistry` materializes bundled fonts for FFmpeg and loads Flutter preview families.

Direct shim FFI bindings in `gm_shim_ffi.dart` support opt-in native integration tests. `VideoEncoder.platformCandidates()` owns encoder fallback ordering.
