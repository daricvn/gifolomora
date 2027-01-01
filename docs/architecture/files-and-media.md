# Files and media

## Temporary jobs and exports

`TempFileService` creates per-job directories and removes stale jobs at startup. `FfmpegService` keeps successful output in its job directory; caller cleans current job after export or cancellation. `ExportService` uses a save dialog on Windows and Android Storage Access Framework for single-file exports; Android streams the output to a document URI. Destinations carry their type and display name for recents. WebM batches use a separate directory picker. Tools add successful exports to recents.

Export is user-driven: no silent gallery writes. Android `file_picker` may copy selected content into cache; pass filesystem path to FFmpeg, never `content://` URI. Permission handling lives in `core/services/permissions/`.

## Preview and recents

`MediaProbeService` reads media metadata. `MediaPreview` uses reduced FFmpeg samples for generated previews; media_kit handles video playback. `RecentsService` stores up to ten entries for home screen.

## Upscale Image

`ImageFileService` shares Windows file dialogs and the Android `png_documents` channel with the `PngFileService` adapter. The still-image picker accepts JPEG, PNG, WebP and BMP. Scans snapshot matching paths before export and preserve relative folders when recursion is enabled. Files picked individually stay flat. Every item gets a private staged copy capped at 32 MiB. Inspection checks the container, animation markers, oriented dimensions, working memory estimate and temporary storage before pixel processing.

One explicit file opens Save As after verification. Batches and folder selections request one output directory before processing. Output names use `-enhanced` or `-upscaled` followed by the actual encoded extension. Collisions get numbered suffixes. Android validates the provider-assigned extension and reports the display name after closing the stream. The report distinguishes skipped items, unsupported input, failures, cancellations and completed saves.

Preview stages one private snapshot and writes no user-facing file until Save. Batch Apply keeps its job-owned candidate without putting its path in the report. Export stages the selected item again and compares SHA-256 plus effective settings before reuse; a changed source stops export and asks for a new review. Save As dismissal or write failure leaves the candidate available for retry. Before either save path, `ImageFileService` checks the encoded signature against the requested extension; Android derives SAF MIME from that extension and validates the provider-assigned filename.

`resolveUpscale` uses display dimensions and rounds each side once. Enlargement fits a box or multiplies by 2, 3 or 4, constrained to a longest edge of 2048 px. A scale of one or less skips the item. Original-size enhancement always processes the image at its oriented size, subject to processing limits.

## Optimise PNG

At `/optimize-png`, one explicitly selected PNG uses Save As after encoding. Multiple files and all folder selections use one output folder chosen before processing, even when only one file succeeds. Folder scans snapshot matching paths up front. Including subfolders preserves relative directories. Explicit file selections stay flat. Batch name collisions get numbered suffixes.

`PngFileService` uses Windows file pickers or Android Storage Access Framework documents and trees. Each item gets a temporary snapshot. `PngOptimizer` recompresses PNG data in an isolate and can also try an indexed palette with exact alpha. Animated PNGs are reported as unsupported. A candidate must be strictly smaller to win. On ties or growth the service copies the original snapshot. The report shows attempted changes separately and counts savings only for successfully closed outputs.

The optimizer computes the exact rebuilt PNG length from retained chunks and compressed IDAT size before assembling output. Ties and growth keep the source snapshot without allocating a rebuilt PNG; attempted byte counts remain exact. Lossless still recompresses at the selected speed level and preserves decoded samples.

Per-file limits are 32 MiB of input, 8,388,608 pixels and 64 MiB of inflated scanlines. These are allocation guards. Peak memory on Android still needs device measurement.

Balanced and Smallest can try indexed colour for untagged images and for 8-bit RGB or RGBA with one sRGB chunk (intent 0–3). An accompanying gAMA must equal 45455. The indexed encoder preserves validated sRGB, gAMA and pHYs chunks before PLTE and counts their bytes when comparing candidates.

Balanced allows 256 palette entries and Smallest allows 128. If all distinct RGBA colours fit, the optimizer maps them directly without quantization. Opaque palettes omit tRNS. For larger histograms the standard median cut assigns at least one entry to each alpha value.

Smallest + Thorough first tries 88 entries for eligible opaque RGB8 and RGBA8 images with 129–32,768 distinct colours. Each split maximizes the reduction in frequency-weighted squared RGB error with channel weights 3, 4 and 2. Up to three rounds of nearest-colour assignment and rounded mean updates refine the palette. Accept it only when mean absolute channel error is at most 0.75 and root mean square channel error is at most 1.2. The largest absolute channel error per pixel must stay within 5 for at least 99% of pixels and within 32 everywhere. If the work or error limits fail, use the existing 128-entry median cut.

When the 88-entry palette passes, Smallest + Thorough can continue splitting to 103 entries under a 3× work limit. Diffuse small RGB errors through flat regions, then accept the 103-entry PNG only when it is within 3% of the 88-entry size, mean absolute error is within 2%, root mean square error within 3%, and 99th-percentile and maximum channel errors do not increase. If that candidate exceeds the size cap, try the same selective dithering with 88 entries. Use either dithered result only when its encoded size meets the cap and the same error limits.

For opaque RGB8 and RGBA8 images with 32,769–100,000 distinct colours, keep the existing 128-entry median-cut PNG as the baseline. Try a 144-entry variance palette with adjacent-index preference and error diffusion restricted to flat 3×3 regions. Stop palette splitting at four million estimated visits. Select the dithered candidate only when it stays within 3% of baseline size, no RGB MAE, RMSE, p99 or maximum error increases, and at least one improves. Other alpha patterns and larger histograms keep the existing path. On `2025-10-19_118866669.png`, output grew from 426,113 to 434,793 bytes relative to the previous Smallest output, while RGB MAE fell from 2.106 to 1.909. Five warmed runs measured a 1,018 ms median versus 521 ms for the 128-entry fallback. TinyPNG remains smaller in RGB error at 1.502 and larger at 536,548 bytes.

For eligible RGB8 and RGBA8 inputs, pixel extraction consumes filtered rows in place. The encoder inflates the original IDAT again under the same size bound for lossless comparison. Use the 88-entry size or high-colour 128-entry baseline size, including metadata, to decide whether indexed colour wins against the original and lossless candidates. Skip level-9 lossless compression only when that size is less than half both the source and the level-6 lossless rebuild. This Smallest + Thorough shortcut trades a possible missed lossless win for lower processing time.

Balanced + Thorough retains its full level-9 lossless comparison. A deferred level-6 trial produced identical output sizes and RGB metrics but increased median time on `app.png` from 319 ms to 364 ms and on `banner.png` from 432 ms to 444 ms, so the shortcut was rejected for Balanced.

For Smallest + Thorough's 128-entry median cut, keep the assigned indices fixed. Within each alpha group, choose each palette channel to minimize frequency-weighted absolute error, using squared error to break ties. Neither error may increase for that slot and channel. Cap individual channel differences at the group's previous maximum. Only the palette RGB values change, so the compressed index data, transparency and file size stay identical.

Balanced partitions boxes of 8,192 or more distinct colours using a weighted channel histogram. It refines each alpha group separately using channel medians weighted by pixel count, constrained so the group's worst channel error cannot exceed its initial value. Fast allows three rounds of reassignment by absolute RGB distance and Thorough allows six. Search budgets of 240,000 and 480,000 respectively are shared proportionally across groups. A partial round samples evenly across distinct colours. Unchanged assignments stop refinement early.

If the resulting mean absolute RGB channel error exceeds 12 on the 0–255 scale, Balanced keeps the lossless candidate. This protects gradients where preserving many alpha levels leaves too few palette entries for colour. Smallest's standard median cut skips Balanced refinement and this quality check.

Standalone gamma, malformed or conflicting colour tags, other colour profiles and orientation metadata keep the lossless path. The same applies to interlaced images, 16-bit channels, low-bit-depth grayscale and grayscale or RGB transparency keys. The codec skips indexed colour when the histogram exceeds 300,000 distinct colours or the palette cannot represent every alpha value.

## WebM Converter

`lib/features/webm_converter/` handles batch transcoding outside Video Studio. `WebmConverterController` tracks items and shared VP9/AV1 options. AV1 availability is probed and cached; alpha output forces VP9. `FfmpegCommand.toWebm` owns codec arguments; `ExportService.saveWebmBatch()` writes completed items to one chosen directory with collision-safe names.
