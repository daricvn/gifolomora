# Files and media

## Temporary jobs and exports

`TempFileService` creates per-job directories and removes stale jobs at startup. `FfmpegService` keeps successful output in its job directory; caller cleans current job after export or cancellation. `ExportService` uses platform save dialog (or directory picker for WebM batches) and copies output to user-selected location; tools add successful exports to recents.

Export is user-driven: no silent gallery writes. Android `file_picker` may copy selected content into cache; pass filesystem path to FFmpeg, never `content://` URI. Permission handling lives in `core/services/permissions/`.

## Preview and recents

`MediaProbeService` reads media metadata. `MediaPreview` uses reduced FFmpeg samples for generated previews; media_kit handles video playback. `RecentsService` stores up to ten entries for home screen.

## WebM Converter

`lib/features/webm_converter/` handles batch transcoding outside Video Studio. `WebmConverterController` tracks items and shared VP9/AV1 options. AV1 availability is probed and cached; alpha output forces VP9. `FfmpegCommand.toWebm` owns codec arguments; `ExportService.saveWebmBatch()` writes completed items to one chosen directory with collision-safe names.
