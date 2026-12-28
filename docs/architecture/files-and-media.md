# Files and media

## Temporary jobs and exports

`TempFileService` creates per-job directories and removes stale jobs at startup. `FfmpegService` keeps successful output in its job directory; caller cleans current job after export or cancellation. `ExportService` uses platform save dialog (or directory picker for WebM batches) and copies output to user-selected location; tools add successful exports to recents.

Export is user-driven: no silent gallery writes. Android `file_picker` may copy selected content into cache; pass filesystem path to FFmpeg, never `content://` URI. Permission handling lives in `core/services/permissions/`.

## Preview and recents

`MediaProbeService` reads media metadata. `MediaPreview` uses reduced FFmpeg samples for generated previews; media_kit handles video playback. `RecentsService` stores up to ten entries for home screen.

## Optimise PNG

At `/optimize-png`, one explicitly selected PNG uses Save As after encoding. Multiple files and all folder selections use one output folder chosen before processing, even when only one file succeeds. Folder scans snapshot matching paths up front. Including subfolders preserves relative directories. Explicit file selections stay flat. Batch name collisions get numbered suffixes.

`PngFileService` uses Windows file pickers or Android Storage Access Framework documents and trees. Each item gets a temporary snapshot. `PngOptimizer` recompresses PNG data in an isolate and can also try an indexed palette with exact alpha. Animated PNGs are reported as unsupported. A candidate must be strictly smaller to win. On ties or growth the service copies the original snapshot. The report shows attempted changes separately and counts savings only for successfully closed outputs.

Per-file limits are 32 MiB of input, 8,388,608 pixels and 64 MiB of inflated scanlines. These are allocation guards. Peak memory on Android still needs device measurement.

The codec keeps lossless compression for interlaced images, 16-bit channels, low-bit-depth grayscale, grayscale or RGB transparency keys, and files with colour profiles or orientation metadata. It also skips indexed colour when the histogram exceeds 300,000 distinct colours or the palette cannot represent every alpha value.

## WebM Converter

`lib/features/webm_converter/` handles batch transcoding outside Video Studio. `WebmConverterController` tracks items and shared VP9/AV1 options. AV1 availability is probed and cached; alpha output forces VP9. `FfmpegCommand.toWebm` owns codec arguments; `ExportService.saveWebmBatch()` writes completed items to one chosen directory with collision-safe names.
