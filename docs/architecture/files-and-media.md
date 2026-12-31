# Files and media

## Temporary jobs and exports

`TempFileService` creates per-job directories and removes stale jobs at startup. `FfmpegService` keeps successful output in its job directory; caller cleans current job after export or cancellation. `ExportService` uses platform save dialog (or directory picker for WebM batches) and copies output to user-selected location; tools add successful exports to recents.

Export is user-driven: no silent gallery writes. Android `file_picker` may copy selected content into cache; pass filesystem path to FFmpeg, never `content://` URI. Permission handling lives in `core/services/permissions/`.

## Preview and recents

`MediaProbeService` reads media metadata. `MediaPreview` uses reduced FFmpeg samples for generated previews; media_kit handles video playback. `RecentsService` stores up to ten entries for home screen.

## Video Studio enhancement

Windows Video Studio offers Enhance Video for light sharpening and Spline resizing. Windows model builds produced by `scripts/build_upscale_model.ps1` also bundle NanoVSR-226k and the matching frame bridge for Enhance Video (AI). Both effects can run in one job. The qualified Windows bundle accepts decodable SDR MP4, MOV, MKV, AVI and WebM, including variable cadence, rotation, anamorphic pixels and interlacing. The model raster fits 854×480 on CPU or 1280×720 on a qualified DirectML adapter, including portrait transposes. The native allowlist matches the tested RTX 4080 Laptop GPU subsystem, revision and driver. Output defaults to the edited original size fitted within 1080p.

Jobs stage the source, scan decoded timestamps, and freeze retained frame ranges before inference. Each cut starts a fresh inference window. Sources with a short edge below 480 pixels use 15 frames per window. The remaining eligible sources use nine. Larger frames use overlapping tiles with one scratch window on disk. Final-size RGB frames stream into the isolated FFmpeg worker with backpressure. Apply and MP4 use AAC for the selected mono or stereo audio track and WebM uses Opus. GIF skips audio and uses one lossless replay at the selected geometry and FPS, capped at 40 retained seconds before speed. Apply adopts the probed MP4, and exports keep the probed final file through the save dialog. Cancellation drains the producer and worker before scratch cleanup.

Windows model builds use the normalizer directly. The decoder child checks its loaded FFmpeg release before opening media and reports stale runtime libraries through the Studio error card. The staged decoder and NanoVSR session run in separate child processes. Preflight freezes the selected stream, playback origin, display geometry, rational cadence and audio spans. The decoder emits selected RGB frames at the model raster. On format changes it drains the old filter graph before starting a new one. NanoVSR starts a fresh window at the corresponding output slot. Each held slot still enters the temporal model. The ten-minute limit applies to retained source time. The first timing scan reads the full source to verify global cadence and has a one-million-frame work limit.

Audible jobs retain the video-only encode through audio verification. At 1× and unchanged volume, packet copy accepts verified zero-based contiguous selections, plus independently decodable ALAC packets across exact trims and cuts. It checks packet timestamps, side data, codec configuration and payload hashes, then compares the remuxed packet sequence. Cuts that need decoder history or miss packet boundaries use timestamp-aligned PCM, with temporary storage bounded by the retained audio spans. The audio mux can retry using the same enhanced video.

The Windows bundle uses the signed upstream `n6.1.7` tag at `64f08760e20e4b48b5278f1cc1f8829f3c198f5c`. Its qualified 10-bit, limited-range BT.2020 PQ and HLG paths scale at the model raster, use packaged transfer tables and FFmpeg tone mapping, and encode BT.709 SDR. Reference fixtures cover 4:2:0 H.264, HEVC, VP9, AV1 and FFV1, plus 4:4:4 FFV1. Unqualified color layouts, Dolby Vision and dynamic HDR metadata return a diagnostic before inference. [FFmpeg releases and signature verification](https://ffmpeg.org/download.html)

The decoder worker has a provisional 768 MiB process memory cap and uses one decode thread. With FFmpeg 6.1.7, 36-frame 4K H.264, HEVC and VP9 fixtures reached 115 MiB, 215 MiB and 80 MiB peak commit respectively, including normalization to 854×480. The HEVC fixture used 10-bit SDR. Reduced decode brought the 1080p MPEG-4 fixture from 39 MiB for timing scan to 33 MiB for normalized RGB. The pipe soak verified all 18,000 RGB writes and the expected final timestamp.

The opt-in `-MeasureDecoder` build counts live software-decoder frame buffers, including references held by filters. The 4K H.264, HEVC and VP9 RGB fixtures held five, six and four surfaces at one thread and six, six and five at two threads. Peak commit across those instrumented runs was 221 MiB. Progressive filters queued one frame and the interlaced fixture queued two. Process commit includes allocations made outside the instrumented decoder callback. One thread preserves memory headroom in the shipped build.

A packaged prototype processed a 300 ms trim of the 844×722 Studio demo on CPU and DirectML and produced an 844×722 MP4. The cold runs took 106 s on CPU during a concurrent suite run and 39.5 s on DirectML. Both measurements include model startup, preprocessing and encoding.

With FFmpeg 6.1.7, a warmed end-to-end 160×90 CFR sample at 30000/1001 fps used a warm-up plus three timed runs per path and device. CPU took a median 2.544 s with normalization, 2.408 s with direct CFR ingest and 2.606 s with a PNG/MOV pre-render. DirectML took 2.916 s, 2.723 s and 3.014 s respectively. Both normalized paths stayed within 10% of direct CFR and finished faster than pre-rendering.

After adding HDR and format transitions, the same sample measured 7.4% above direct CFR on CPU. Three DirectML runs measured 10.2%, 14.9% and 5.3% above direct CFR. These results leave the 10% DirectML target open. The legacy decoder remains a benchmark control because the production path isolates staged-file reads and enforces decoder limits.

In the earlier FFmpeg 6.0 decoder-only comparison on 36 exact-CFR 4K H.264 frames, the timing scan and RGB pass took a median 2.09 s together. Creating, scanning and decoding a PNG/MOV pre-render took 2.43 s and wrote a 2.98 MB intermediate.

The packed model command accepts RGB24 and copies only the real frames’ 4× cores back. The float command remains available for conformance checks. Tile origins and clipped 32-pixel margins are shared by both paths. The model job records peak process commit before closing. DirectML samples local video memory usage and budget inside the model child.

Windows defaults to one model session without prefetch. A qualified profile matches the model, runtime, backend, driver, CPU class, raster, threads and concurrency. Admission accounts for model caps at 125% of measured peak plus mappings, queues and remaining application and codec demand. Battery saver, missing counters and insufficient headroom prevent extra work. DirectML uses one session. Confirmed allocation failure restarts the attempt once with the serial policy. The release profile list remains empty pending qualification.

On an i9-13900HX and allowlisted RTX 4080 Laptop GPU, packaged T9 and T15 workers matched exact RGB on CPU and DirectML for moving 17×13 input with an 11×9 crop, single-frame and short tails, and full windows. The 321×17 moving seam fixture matched over all 11 T9 and 17 T15 output slots. A 64 MiB model-process cap rejected the 192×192 T15 tensor allocation with a confirmed memory status.

For repeated and alternating 192×192 and 160×160 shapes, T9/T15 cold process commit was 32/35 MB on CPU and 120/121 MB on DirectML. Peak commit stabilized at 1,209/1,256 MB on CPU and 1,247/1,528 MB on DirectML across the sampled windows. Two simultaneous CPU workers with 11 threads each stabilized at about 1,207 MB per T9 worker and 1,255 MB per T15 worker. DirectML local usage stabilized at 854/1010 MB against an 11,772 MB budget. The probe exercises model workers alone. Studio admission also needs measurements for the full production shape set and remaining application and codec demand.

A test-only profile admitted two CPU workers and lookahead for a 32×24, 30-frame Studio fixture. Apply, MP4, WebM and Make GIF matched single-worker pre-encode RGB, output duration and audio presence. A separate 480×270 Studio Apply under an injected 64 MiB cap recorded one confirmed memory retry and verified all three output frames on the serial attempt.

On the 160×90 three-frame CPU control, five warmed alternating Studio pairs gave median candidate-to-HEAD ratios of 0.982 for Apply, 0.963 for MP4, 0.966 for WebM and 0.972 for Make GIF. The first HEAD/candidate runs were 1658/1676 ms, 1537/1561 ms, 1575/1591 ms and 1870/2116 ms, respectively. The baseline and candidate ran normalized Studio controller calls through output verification. The short control does not establish the 60-frame speed target.

The first 60-frame 1280×720 DirectML HEAD/candidate runs took 346,868/70,949 ms for Apply, 340,602/66,735 ms for MP4, 335,456/125,490 ms for WebM and 153,339/232,322 ms for Make GIF. Both runs verified backend, output raster, duration and audio presence. The slower cold GIF spent most of its time producing lossless replay, before palette generation. The warmed release-pair medians are the qualification metric.

In a separate 1280×720 DirectML GIF-only comparison with the same current bundle, float transport took 362,012 ms and packed transport took 244,582 ms. RGB hashes and GIF duration matched. Lossless replay finished at 354,547 ms with float transport and 236,676 ms with packed transport. The differing cold and isolated results leave the warmed GIF median open.

The Studio smoke can collect per-frame RGB hashes and timeline checkpoints with `studio-trace` and `studio-trace-serial`. `GM_VIDEO_SMOKE_PROFILE_FILE` lets the smoke exercise a candidate profile through ordinary Studio controller calls. The paired runner keeps first runs separate from warmed alternating runs. [Paired timing script](../../test/native/measure_video_enhancement.ps1)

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
