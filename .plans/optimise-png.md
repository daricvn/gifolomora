# Optimise PNG

## Goal and scope

Add an offline **Optimise PNG** tool for Windows and Android. Accept one or more PNG files or one folder. Offer **Include subfolders** for folders, off by default. Preserve relative directories when enabled. Give users control over visual quality and processing time. Keep dimensions and transparency intact.

Use **Save As** for one explicitly selected file. Ask once for an **output folder** for multiple files or any folder input, even one containing a single PNG. Write the original bytes if compression ties or grows the file. Finish with a savings dialog and per-file comparisons.

Keep existing GIF routes, exports and settings compatible. Exclude resizing, format conversion, online services, in-place edits and animation optimisation. Report APNG explicitly so no animation gets flattened.

## Findings

- [GIF picker](../lib/features/optimize/view/optimize_screen.dart#L82) takes the first GIF. [OptimizeController](../lib/features/optimize/controller/optimize_controller.dart#L107) calls `optimizeGif` and `saveGif`. [WebM state](../lib/features/webm_converter/controller/webm_converter_controller.dart#L127) infers batch mode from count and [caps input at 20](../lib/features/webm_converter/controller/webm_converter_controller.dart#L179). Neither rule fits folder jobs.
- [FileDropZone](../lib/features/_shared/widgets/file_drop_zone.dart#L38) returns local files only. [ExportService](../lib/core/services/files/export_service.dart#L66) hardcodes WebM names and returns one directory. [Locked file_picker 8.3.7](../pubspec.lock#L323) requires bytes on Android save and converts selected trees to paths (`file_picker_io.dart:148`, `FilePickerDelegate.java:145–148`). [MainActivity](../android/app/src/main/kotlin/com/antigravity/gifolomora/MainActivity.kt#L11) already registers a Flutter channel.
- [Locked image 4.8.0](../pubspec.lock#L527) writes indexed PNG transparency from four-channel palettes (`png_encoder.dart:219–244`). Its octree produces RGB only (`octree_quantizer.dart:41`). [GifOptimizer](../lib/core/services/gif_optimizer.dart#L78) isolates CPU work with a dedicated entry point. [TempFileService](../lib/core/services/files/temp_file_service.dart#L36) creates unique job directories and [cleans them](../lib/core/services/files/temp_file_service.dart#L73).
- [Tool catalog](../lib/features/home/data/tool_catalog.dart#L123) and [router](../lib/router/app_router.dart#L71) own separate entries. [Wide home layout](../lib/features/home/view/home_screen.dart#L95) assumes three rows. A seventh refine tool creates a fourth row. [Catalog tests](../test/unit/home/tool_catalog_test.dart#L10) expect nine tools and [layout tests](../test/home_layout_test.dart#L47) require aligned sections and visible last card at 844×390.

## Steps

1. **Define selection and results first.** Add immutable models under `lib/features/optimize_png/model/`. Store source kind, root handle, recursion flag, stable item ID, display name, safe relative path segments and source handle. Freeze destination mode at run start, before decoding or filtering failures. Track input, best candidate and successfully written byte counts separately, plus actual destination, status and error. Test explicit single, multi with one success, folder with one match and empty folder in `test/features/optimize_png/`.

   | Candidate vs input | Bytes to write | Detail after successful write |
   | --- | --- | --- |
   | Smaller | Candidate | Green “25% smaller” |
   | Equal | Original | Red “0% change · Original copied” |
   | Larger | Original | Red “8% larger · Original copied” |

   Compare exact bytes before rounding. Compute attempted change from `100 × (candidate − input) / input`. Label tiny nonzero changes “<0.1% smaller/larger”. Sum only successful writes. Show total input → written, bytes saved and `100 × Σ(input − written) / Σinput`. Test 1,000 → 750 and 100 → 108 together. Expect 850 bytes written, 250 saved, 22.7% overall. Show failures separately and omit percentages for invalid inputs or empty totals.

2. **Build the codec after step 1, in parallel with step 3.** Add `lib/core/services/png_optimizer.dart` and PNG helpers under `lib/core/services/png/`. Run one source at a time in `Isolate.run` with job-local paths and plain options. Validate signature, chunk bounds, CRCs, dimensions and decoded size before large allocations. Reject corrupt files and detect `acTL` before decoding. Follow [PNG specification §14.2](https://www.w3.org/TR/png-3/) for metadata and chunk ordering. Declare [archive](../pubspec.lock#L28) directly in `pubspec.yaml` for `getCrc32`, run `flutter pub get` and review the lockfile.

   - **Lossless** recompresses the joined IDAT stream with bounded inflation, retaining filtered scanlines, bit depth, palette, transparency and rendering metadata. Rebuild IDAT lengths and CRCs. **Fast** uses zlib level 6 and **Thorough** uses 9. Default to Thorough.
   - **Balanced** (default) and **Smallest** also try indexed colour with up to 256 and 128 entries respectively. Explain potential colour changes. Use `package:image` for decoding and encoding. Group colours by exact alpha, reserve one entry per alpha value and distribute remaining entries by frequency. Use weighted median cut within each group, then map pixels to their nearest same-alpha colour. Emit an RGBA palette with `tRNS` for transparent images. Apply the selected zlib level to both candidates.
   - Keep only the lossless candidate when alpha cannot fit, for 16-bit sources or when colour profile or orientation cannot safely transfer. Otherwise select the smallest valid candidate, preferring lossless on ties. Compare against the same source snapshot used for encoding and copy from that snapshot for ties or growth.
   - In `test/unit/core/services/png_optimizer_test.dart`, decode outputs and check real reduction on a compressible fixture, exact lossless pixels, alpha ramps, indexed transparency, gradients, grayscale, 16-bit, colour tags, truncated data, excessive dimensions and APNG. Verify fallback copies match the original byte-for-byte.

3. **Implement selection and writing after step 1.** Add an injectable `PngFileService` in `lib/core/services/files/` and register it and the codec in [providers.dart](../lib/core/services/providers.dart#L24). Keep existing GIF and WebM methods unchanged.

   - Windows uses `file_picker` for multi-select, folders and Save As with a suggested `<stem>-optimised.png`. On Android add `PngDocuments.kt` beside `MainActivity.kt`. Use [Storage Access Framework](https://developer.android.com/training/data-storage/shared/documents-files) document, tree and create-document intents. Keep URI handles, launch pickers on the UI thread and stream via `ContentResolver` off-thread. Stage only the current item in app cache. Handle cancellation and activity teardown without leaving pending calls.
   - Snapshot matches before writing. Filter `.png` case-insensitively, deduplicate by source identity, sort folder results by relative path and skip links or revisited directories. Rescan on toggle. Surface inaccessible folders and empty scans. Keep explicit multi-file output flat. Mirror nested folders under the chosen root when recursion is enabled. Reject traversal, preserve originals and suffix batch collisions with ` (1)`, ` (2)` before the extension. Never overwrite inputs, including when roots coincide. Clean up partial files created by this run only.
   - Test with temporary directories and fake document handles. Cover duplicate names, uppercase extensions, mixed files, both recursion states, nested destinations, same-folder export, denied writes and cancelled pickers. Verify actual saved names and bytes.

4. **Orchestrate after steps 2–3.** Add a manual Riverpod controller in `lib/features/optimize_png/controller/optimize_png_controller.dart`. Guard scanning, picking and processing against duplicate starts and stale completions. Freeze settings and source list. Pick batch destination once before processing. For single input, prepare the winning bytes before opening Save As. Picker cancellation keeps the selection and produces no completion popup.

   Process sequentially without WebM’s item cap. Report current file and completed count. Continue past item errors. Count success only after closing the output. Cancel at item boundaries, retain saved files and label partial runs as cancelled. Clean each job in `finally`, including on navigation or save failure. Invalidate results on input or option changes. Use [gated and sequenced fakes](../test/features/webm_converter/webm_converter_controller_test.dart#L15) to test picker call counts, mixed outcomes, cancellation, cleanup and reruns.

5. **Wire the page and dialog.** Start UI against step 1 models while services are built. Bind to step 4 before integration. Add `view/optimize_png_screen.dart` and `widgets/png_results_dialog.dart` under `lib/features/optimize_png/`. Use existing glass scaffold and controls. Show file and folder actions, folder-only recursion toggle, selection count/list, quality and speed choices with plain-language hints, destination-aware action, progress and Cancel. Disable processing for empty scans.

   Show one scrollable dialog per completed run, including single-file and all-failed runs. Show totals, counts and lazy rows with relative name, input → actual written size, attempted percentage and explicit outcome from step 1. Pair colour with text. Distinguish failed, unsupported and cancelled items. Test rebuilds, long paths, narrow screens, both red cases and mixed results.

   Add `optimize_png` at `/optimize-png` beside GIF in the catalog and router. Label existing tool **Optimise GIF** to disambiguate. Derive wide section heights from actual row counts, compact short landscape cards as needed and retain portrait scrolling. Update catalog count to ten and test both routes. Localise [all six ARBs](../lib/l10n/) including `app_jp.arb`, run `flutter gen-l10n` and commit generated classes with the feature.

6. **Verify integration after step 5.** Update `docs/architecture/application.md` and `docs/architecture/files-and-media.md` with the route, destination rule and copy policy. Run focused PNG, catalog and home layout tests, then `flutter analyze` and `flutter test`. On Windows and Android exercise single, multiple, one-match folder and recursive folder exports. Reopen outputs, compare transparency on light and dark backgrounds, check original hashes, reconcile popup totals against disk and verify cancellation leaves no partial outputs.

## Risks and open questions

- Large images can exhaust memory even in an isolate. Measure peak memory on Android and set tested limits for compressed bytes, pixels and inflated scanlines. Report over-limit items individually.
- Android document providers vary in folder access, naming and write support. Verify local and cloud-backed trees on device, including revoked access and duplicate names. Report provider failures without claiming savings.
