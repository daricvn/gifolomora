# FFmpeg

`lib/core/services/ffmpeg/` separates command construction (`FfmpegCommand`), backend execution (`FfmpegBackend`), runtime selection (`FfmpegFactory`), and app-facing jobs/progress (`FfmpegService`). Platform selects backend: FFmpegKit community fork on Android/iOS, supervised `gm_shim.dll` worker on Windows, and `dart:io Process` fallback for planned Linux support.

Backend contract covers execute, probe, encoder capability checks, cancel, and dispose. `FfmpegService` owns temp-backed single-tool and composite jobs; command builders include `videoEdit`, `videoEditToGif`, and `gifEdit` for Studio, plus focused GIF operations for standalone tools. Conversion job pool defaults to two workers; Screen Record uses separate workers.

## Windows worker

`FfmpegDllBackend` launches hidden worker mode through `GmWorker`; each operation gets isolated process. Windows Job Object ties worker lifetime to parent. Cancellation signals worker; worker crash cannot corrupt app process. Progress comes from temp file because `-progress pipe:1` is redirected there.

Worker marks readiness just before entering FFmpeg. Transient launch errors and crashes before readiness get one silent retry. A crash after readiness fails the current operation, and export controls retain the input and settings for a manual retry. App messages describe the interruption. Windows exit codes and FFmpeg diagnostics stay in logs. A failed AV1 capability check is left uncached so users can retry it in WebM Converter without resetting the batch.

`scripts/build_ffmpeg_shim.ps1` builds shim and FFmpeg libraries; runtime DLLs sit beside executable and stay uncommitted. FFmpeg uses explicit feature set; missing codec or filter can return normal FFmpeg error. Diagnose failures from full FFmpeg `-report` log; shim log buffer is limited. Enable `drawtext`, codecs, and muxers used by app commands in native build.

The qualified Windows build uses FFmpeg tag `n6.1.7`. To reproduce the SDK and package the matched model build, run the following from the repository root in PowerShell.

~~~powershell
git clone --depth 1 --branch n6.1.7 https://github.com/FFmpeg/FFmpeg.git build/ffmpeg-6.1.7/upstream
.\scripts\build_ffmpeg_shim.ps1 -BuildFFmpeg `
  -FfmpegSrcDir build/ffmpeg-6.1.7/upstream -FfmpegBuildDir build/ffmpeg-6.1.7/install
.\scripts\build_upscale_model.ps1 -Platform windows
~~~

The shim build captures its DLL imports and copies their dependency closure into the Windows assets bundle. Its manifest records the source revision, configuration and DLL hashes. The model build checks the shared libraries against the manifest and verifies the decoder SDK matches. Python 3 generates the model build's HDR transfer tables. Studio uses the normalizer in Windows model builds. The decoder worker checks its loaded FFmpeg release before it parses input.

The Windows model build script verifies the pinned DirectML packages and records their directory in the Windows CMake cache. Subsequent Flutter builds in the same build tree use that directory for both linking and packaging. A classic build omits the model runtime and DirectML files.

## Commands and models

Upscale Image supplies its own job directory to the still-image methods on `FfmpegService`. They leave the current editing job untouched. Input orientation is baked before filtering and autorotation is disabled. Classic enlargement uses bicubic, Lanczos or spline on premultiplied colours and alpha. Sharpen applies a luma unsharp mask and restores the original alpha plane. The output is a single square-pixel frame. Exact encoder checks distinguish missing WebP support from failed probes. The engine decodes the result to verify format and dimensions before export.

Model builds run CPU inference off the UI isolate using `native/upscale/`. The adapter stitches 4× tiles with 32 input pixels of context into a raw RGBA file. FFmpeg resamples the stitched image with Lanczos to the final size. Original-size mode restores source alpha. Model and runtime versions, notices and build variants are listed in [Upscale Image licenses](../upscale-image-licenses.md).

`FfmpegCommand` builds focused GIF operations and composite Studio operations. Video export tries ordered platform encoder candidates; unedited video uses stream-copy. Video-to-GIF uses palette and render passes. Keep argument ordering and intermediate formats aligned with compiled native feature set.

Still-image options carry model strength, one optional luma sharpen pass, output format and codec quality. Model output and oriented-source resize are lossless target-sized layers; native 4× RGBA stays on disk and is removed after resampling. Strength blending and sharpening operate on target pixels off the UI isolate, preserving source alpha and suppressing hidden-color bleed. A zero model strength skips inference. Explicit JPEG uses MJPEG quantizer mapping at 4:4:4; explicit WebP uses the probed `libwebp` encoder and defaults to lossless. Original retains the existing source codec policy and may fall back to PNG when unavailable. Every finished candidate is decoded to verify dimensions and actual format before it is shown or saved.

Preview preflight applies separate working memory estimates of 256 MiB on Android and 512 MiB on Windows. It caps either preview side at 4096 px and the target at 12 Mi pixels. Failure reports that preview exceeds budget while direct processing keeps its own preflight. `UpscalePreviewEngine.prepare` retains oriented source and reusable model layer. `finish` gives each revision a unique encoded candidate path and returns actual extension, byte count, effective settings and fallback reason. Finishing edits reuse prepared layers.

`DrawTextSpec` is absolute-pixel FFmpeg layer model. UI `TextItem` stores normalized placement and style; `FfmpegService` resolves it using media dimensions and font paths. `FontResolver` handles system fonts; `FontRegistry` materializes bundled fonts for FFmpeg and loads Flutter preview families.

Direct shim FFI bindings in `gm_shim_ffi.dart` support opt-in native integration tests. `VideoEncoder.platformCandidates()` owns encoder fallback ordering.
