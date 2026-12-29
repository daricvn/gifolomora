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
