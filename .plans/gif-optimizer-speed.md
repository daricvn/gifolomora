## Goal and scope

Reduce median wall time for `GifOptimizer.optimize` by **more than 15%** at both shipped presets. Require byte-for-byte equality with current optimized GIFs for identical inputs and options. Preserve existing compression, image quality, playback, progress and export behavior. Leave UI, presets, dependencies and PNG code unchanged.

## Findings

- Video Studio applies optimization after GIF edits and forwards loop count and progress (`lib/features/video_studio/controller/video_studio_controller.dart:85–89,1462–1472,1707,1746`). Standalone Optimize preserves source looping (`lib/features/optimize/controller/optimize_controller.dart:14–17,114–120`). Both call `lib/core/services/ffmpeg/ffmpeg_service.dart:238–269`. Images to GIF shares this path (`lib/features/images_to_gif/controller/images_to_gif_controller.dart:248`).
- `lib/core/services/gif_optimizer.dart:106–177` composites indexed rectangles through per-pixel channel getters. Lines 222–250 and 281–314 cache nearest indices and lossy candidates in maps with only 32,768 possible keys. Both LZW encoders use maps for 20-bit phrase keys and 12-bit codes (`lib/core/services/gif/gif_lzw.dart:59–99,177–258`). [Go’s LZW writer](https://go.dev/src/compress/lzw/writer.go) demonstrates packed entries and linear probing.
- Windows x64, Dart 3.12.0 AOT, optimizer at `1bf35a7`. Compare baseline with all three changes below in one temporary executable. Alternate order, discard one warm-up per variant, take five-run medians including file I/O and isolate startup. Exclude clip conversion, Studio edits and saving. Both presets keep all frames and disable local palettes.

| Input | Standalone 128 colors / lossy 40, ms | Studio 246 colors / lossy 15, ms |
| --- | ---: | ---: |
| `assets/banner.gif` | 4,611 → 1,711 (−62.9%) | 4,596 → 1,881 (−59.1%) |
| `smooth-feature.webm` converted to GIF | 733 → 249 (−66.1%) | 773 → 287 (−62.9%) |
| `webm-convert-feature.webm` converted to GIF | 577 → 232 (−59.7%) | 663 → 289 (−56.4%) |

All 16 preset/input pairs including five synthetic fixtures produced identical bytes. Synthetic medians fell 31.7–67.9%. A separate 30-case comparison covering frame dropping, local palettes, lossy 0/80 and a transparent moving sticker also matched byte for byte.

Exclude these trials from implementation.

- Earlier LZW clears at 512, 1,024 or 2,048 codes, keeping the smallest encoding per frame, saved at most 5.1% across the 16 pairs. [Gifsicle](https://www.lcdf.org/gifsicle/man.html) also documents the cost of trying multiple encodings.
- Adapting `lib/core/services/png/png_palette_refinement.dart:8–89` to duration-weighted displayed indices kept size fixed. On standalone Smooth, RGB channel MAE fell 8.28 → 6.86, but 99th-percentile worst-channel error rose 32 → 34. No other case cleared 15% MAE reduction. [Pairwise palette merging](https://docs.lib.purdue.edu/dissertations/AAI9420772/) to 63/127 opaque colors saved at most 7.2% across the two converted clips and raised Studio WebM Convert MAE from 2.58 to 3.04.

## Steps

1. **Capture baseline first.** Extend `tool/gif_bench.dart:17–46` to accept external GIFs, both presets, warm-ups, five timings and separate baseline/candidate output directories. Follow `tool/png_bench.dart:17–28`. Compile with `dart compile exe`. Use the five existing fixtures, banner and both clips under `web/gifolomora-intro-web/src/assets/`. Generate each input once with bundled FFmpeg 6.1.7 using `trim=duration=3,fps=12,scale=400:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=sierra2_4a`. Confirm repeated baseline bytes match. Compare files outside timed blocks.
2. **Speed up compositing and mapping.** In `lib/core/services/gif_optimizer.dart`, read each raw frame’s one-byte indices via `toUint8List()`. Build a 256-entry RGBA lookup from its own palette. Walk rows at descriptor offsets and skip zero alpha. Retain iterator fallback for unsupported layouts. Preserve disposal, snapshots and dropped-frame timing. Replace nearest map with `Uint16List(32768)` storing index + 1, zero for misses. Use a fixed nullable candidate list of the same length, allocated only for lossy jobs. Preserve first-hit cache behavior, ranking and exact budget checks. Compare baseline files and run `flutter test test/unit/core/services/gif_optimizer_test.dart`.
3. **Replace both phrase dictionaries.** After step 1, parallel with step 2, add a private helper in `lib/core/services/gif/gif_lzw.dart`. Use 16,384 zeroed `Uint32List` slots holding `(key << 12) | code`. Start at `((key * 2654435761) >> 18) & 16383`, probe linearly with wraparound, overwrite matching keys and clear on existing resets. Keep width transitions, code emission, transparency and chosen indices unchanged. Extend `test/unit/core/services/gif_lzw_test.dart:72–122,179–209` with collisions, key zero, high-bit entries, repeated clears and exact baseline bytes for both encoders. Run that suite.
4. **Verify combined result.** Add differential cases to `test/unit/core/services/gif_optimizer_test.dart:243–450` for local input palettes, disposal 3, cropped rectangles, transparent stickers and merged frames. Run both GIF suites, `flutter test test/features/video_studio/video_studio_controller_test.dart` and `flutter analyze`. Repeat step 1 with alternating execution order. Require identical output for every case and >15% median time reduction on each of the three project inputs at both presets. Record results and memory measurements in `docs/architecture/gif-optimizer.md`.

## Risks and open questions

- Windows measurements cover the combined prototype. Measure release Android time and peak memory separately. Each dictionary allocates 64 KiB and the candidate list reserves 32,768 references. Check allocation pressure on many small rectangles before considering buffer reuse.
- Equality preserves existing output quirks. Keep raw-frame decoding and existing handling of interlaced sub-rectangles (`lib/core/services/gif_optimizer.dart:95–106`). Recheck the indexed layout when upgrading `image` from 4.8.0.
