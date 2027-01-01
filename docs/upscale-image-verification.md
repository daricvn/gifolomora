# Upscale Image verification

## Quality and preview follow-up

Flutter regression suite passed 779 tests and skipped 24 opt-in checks.

The Windows pipeline passed against the existing release DLLs in classic mode (7 passed, 5 model checks skipped) and model mode (12 passed). The JPEG fixture compares quality 70 and 100 against the same lossless target. Quality 100 produced a larger file with lower decoded pixel error. Its preview and direct output matched byte for byte, and the source bytes stayed identical.

Controller tests cover Save As retry, strength edits without preparing the model layer again, batch reuse of the reviewed path, and changed source detection. The comparison uses budgeted full preview images. Images outside the preview budget are rejected before rendering. Viewport crop decoding for those images remains open.

Android live SAF, touch interaction, and release performance remain unverified. ADB listed no devices, and the emulator reported no installed hypervisor driver. Preview latency, peak memory, scratch use and visual checks on installed builds remain open. The package sizes and inference timings below describe the earlier release checks.

## Windows host, 2026-12-29

`flutter analyze --no-pub` reported zero issues. `flutter test --no-pub` passed 758 tests and skipped 23, including opt-in native tests. Separate Windows runs used the release DLLs.

| Local build | Bytes | Package inspection |
| --- | ---: | --- |
| Windows x64 classic MSIX | 74,900,302 | No ONNX weights, adapter or runtime |
| Windows x64 model MSIX | 89,715,201 | Both weights, adapter and pinned runtime |
| Android model release APK | 172,220,466 | Both weights and native libraries for arm64-v8a, armeabi-v7a and x86_64 |

Model support added 14,814,899 bytes to the Windows package. Both model packages matched the [pinned files](upscale-image-licenses.md) byte for byte for the weights and ONNX Runtime. All three archives contained the current FFmpeg, LocalSR and ONNX Runtime notices, including third-party notices.

The Windows model run passed 11 tests. It reopened 92 combinations of source format, size and method across JPEG, PNG, BMP and WebP, including PNG fallback. Checks covered sharpened edge contrast, flat regions, alpha, transparent edges on light and dark backgrounds, and cancellation between tiles. The classic run passed six tests including all 52 classic combinations and Sharpen without weights or runtime.

## Native comparison

### Large images with DirectML

Windows x64 model builds support opaque images across dimensions and aspect
ratios. The adapter uses one fixed-shape session and tiles of up to 512×512
with 32 pixels of context at interior cuts. A 2048×1152 source uses 15 GPU
calls. Keep Original Size preserves global Lanczos resampling and source
alpha after the 4× model output. The CPU path handles transparent sources,
software rendering, and unsupported or unsuccessful GPU execution.

On the RTX 4080 Laptop GPU, both 2048×1152 native checks confirmed 15 DirectML
calls, no CPU calls, exact alpha and a maximum difference of one RGB level
against the tiled CPU reference. Sampled local GPU usage peaked at 1,190 MiB
for Photo M and 671 MiB for Illustration. The 513×321 placement checks,
321×513 forced late-failure checks, and cancellation and transparency
controls passed. An independent ONNX Runtime probe also confirmed GPU node
execution for both models on the Intel UHD adapter at 400×321.

One 2048×1152 photo completed Keep Original Size through verified PNG output
with each model on CPU and GPU. Timings include a first job and one reused
job per backend. Native tests and builds overlapped part of the run, so
these are smoke timings. They do not establish a release median or p95.

| Model | CPU first / reused | DirectML first / reused |
| --- | ---: | ---: |
| Photo M | 189.0 / 152.6 s | 28.5 / 23.9 s |
| Illustration | 61.5 / 61.6 s | 19.4 / 17.1 s |

To compare full release jobs with the same benchmark executable, pass its
path for both `-CpuExe` and `-GpuExe` to
`tool/run_upscale_benchmark.ps1`, along with `-KeepOriginal -InputImage` and
the source path. In this mode the harness uses the explicit CPU entry point
for the baseline.

### 512×512 DirectML qualification

Windows x64 release timing used an i9-13900HX and RTX 4080 Laptop GPU with
driver 610.88. Each model ran 15 alternating CPU and DirectML process pairs
with identical synthetic opaque 512² input. Each process ran a first job and
one job reusing the engine. Timing covers engine creation on first use,
decoding, inference, resampling, 2× PNG encoding and output verification.

| Model and job | CPU median / p95 | DirectML median / p95 | Median reduction |
| --- | ---: | ---: | ---: |
| Photo M first | 5,897 / 7,397 ms | 3,037 / 3,733 ms | 48.5% |
| Photo M reused | 5,600 / 6,037 ms | 2,079 / 2,577 ms | 62.9% |
| Illustration first | 3,621 / 4,150 ms | 2,403 / 3,166 ms | 33.6% |
| Illustration reused | 3,434 / 3,831 ms | 1,858 / 2,219 ms | 45.9% |

Both models passed the >20% gate for the Windows DirectML build on the tested
adapter. The uncompressed runtime and adapter DLLs add 22,602,784 bytes. The
native reference tests cover 511², 512², 513², rectangular inputs and a single
transparent pixel. ONNX Runtime profiling confirmed DirectML graph execution
and one inference call for each model. Injected setup and execution errors
produced byte-identical CPU output, and later jobs did not retry the failed
GPU session.

Release CTest passed 30 CPU and 36 DirectML checks. All 26 ineligible controls
had matching output hashes across builds. Both models stayed within one RGB
level of the CPU reference on a Windows wallpaper photo, the app artwork and
the project's text-feature screenshot. The Windows DirectML pipeline passed
14 checks, including byte-identical preview and direct export for both models.
CPU preview parity passed separately. A classic rebuild contained neither
LocalSR model nor upscale runtime DLLs. The normal DirectML release build
contained the pinned runtime DLLs.

| Model | Sampled peak local GPU memory | Native peak working set | Cancellation after Run started |
| --- | ---: | ---: | ---: |
| Photo M | 1,190 MiB | 379 MiB | 176 ms |
| Illustration | 671 MiB | 371 MiB | 75 ms |

The native memory sample excludes Flutter and the independent CPU reference.
In separate release process runs, peak working set was 441.4 MiB for Photo M
and 432.9 MiB for Illustration. Both were below the 512 MiB Windows preview
budget and the 1.5 GiB direct processing budget. This qualification used
the earlier 8 GiB available local GPU budget requirement.

Build `tool/upscale_benchmark.dart` as the release target for both variants
and save their complete build folders separately. Set `GM_UPSCALE_DIRECTML=OFF`
for the CPU baseline and `GM_UPSCALE_DIRECTML=ON` for the GPU candidate. Run
`tool/run_upscale_benchmark.ps1` with both executable paths and an empty result
directory. It alternates launches and writes the raw timings and percentile
summary. Configure the native test build with `-DGM_UPSCALE_DIRECTML=ON` and
`-DGM_UPSCALE_REQUIRE_GPU=ON` on the qualification host so missing GPU dispatch
fails the placement, fallback and cancellation checks.

### 256×256 optimization qualification, 2026-12-31

The unmodified adapter passed the independent full-frame reference for both
models at 192², 193², 224², 256², 257², 321×197, 256×193 and 193×256.
Maximum and mean RGB errors were zero. Each measurement below used a fresh
process and includes native adapter setup and output writing; it is a single
cold observation, not a release-job benchmark.

| Input | Photo M time / peak working set | Illustration time / peak working set |
| --- | ---: | ---: |
| 192×192 | 491 ms / 98 MiB | 298 ms / 85 MiB |
| 193×193 | 548 ms / 104 MiB | 383 ms / 87 MiB |
| 224×224 | 810 ms / 153 MiB | 466 ms / 88 MiB |
| 256×256 | 992 ms / 157 MiB | 532 ms / 89 MiB |
| 257×257 | 999 ms / 159 MiB | 566 ms / 90 MiB |
| 321×197 | 957 ms / 144 MiB | 506 ms / 88 MiB |
| 256×193 | 730 ms / 112 MiB | 443 ms / 93 MiB |
| 193×256 | 734 ms / 112 MiB | 437 ms / 94 MiB |

An experimental single-pass adapter also passed all 16 reference checks.
It is not enabled: full release-app jobs, at least 15 alternating pairs per
model and size, cancellation delay and peak memory have not been measured.
The optional Windows pipeline timing probe runs under `flutter test`, not a
release application, and cannot establish the shipping performance gate.

One Windows x64 run used a synthetic 321×197 input and 1284×788 output. The test compared tiled RGB against a full-frame FP32 pass after conversion to integer samples. Allowed maximum error was 2 and mean error was 0.01. Peak working set covers the native test process up to the reference pass. Timings cover tiled inference only.

| Model | Time | Peak working set | Max error | Mean error |
| --- | ---: | ---: | ---: | ---: |
| Photo M | 1,249 ms | 144 MiB | 0 | 0 |
| Illustration | 768 ms | 87 MiB | 0 | 0 |

Separate pipeline tests returned both models to 321×197 with exact source alpha.

## Repeat checks in PowerShell

Use the repository's FFmpeg DLLs and Visual Studio CMake tools. Run the pipeline tests immediately after each build because the next build replaces the release directory.

```powershell
flutter analyze --no-pub
flutter test --no-pub
cmake -S test/native/upscale -B build/check_tiles -G "Visual Studio 16 2019" -A x64
cmake --build build/check_tiles --config Release
Push-Location build/check_tiles
try { ctest -V -C Release } finally { Pop-Location }

.\scripts\build_upscale_model.ps1 -Platform windows
$dir = (Resolve-Path build/windows/x64/runner/Release).Path
$env:Path = "$dir;$env:Path"
$env:GM_SHIM_DLL_PATH = Join-Path $dir 'gm_shim.dll'
$env:UPSCALE_NATIVE_DLL_PATH = Join-Path $dir 'gm_upscale.dll'
$env:UPSCALE_ORT_DLL_PATH = Join-Path $dir 'onnxruntime.dll'
flutter test --no-pub test/features/upscale_image/windows_pipeline_test.dart --dart-define=UPSCALE_MODEL_RUNTIME=true
dart run msix:create --build-windows false --sign-msix false --install-certificate false --output-name gifolomora-model

.\scripts\build_classic.ps1 -Platform windows
flutter test --no-pub test/features/upscale_image/windows_pipeline_test.dart --dart-define=UPSCALE_MODEL_RUNTIME=false
dart run msix:create --build-windows false --sign-msix false --install-certificate false --output-name gifolomora-classic
```

The Android release build disabled incremental Kotlin compilation because the project and dependency cache were on different drives. The picker plugins compile against SDK 36. Minimum Android API remains 24.

```powershell
Push-Location android
try {
  .\gradlew.bat :app:assembleRelease --max-workers=2 '-Pkotlin.incremental=false' '-PupscaleModelRuntime=true' '-Ptarget-platform=android-arm,android-arm64,android-x64'
} finally { Pop-Location }
```

## Before distribution

MSIX packages were unsigned. The APK used the existing debug signing configuration. No Android device or emulator was available. Clean installation, installed-app offline checks, Android SAF and FFmpeg execution, and Android latency and memory measurements remain open. Check photographic detail, text and transparent graphics on target devices. Verify [corresponding GPL source](upscale-image-licenses.md#ffmpeg-source) for each download before publishing.
