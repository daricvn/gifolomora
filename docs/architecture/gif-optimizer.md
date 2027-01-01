# GIF optimizer

`lib/core/services/gif_optimizer.dart` is pure-Dart and cross-platform. It replaces external gifsicle dependency; full pipeline runs in isolate. `lib/core/services/gif/gif_lzw.dart` provides variable-width LZW encoder.

Pipeline: decode raw frame rectangles; composite with explicit disposal handling; train global Octree palette; map colors and compute frame differences; crop frames to changed bounds; write GIF blocks and LZW data. Keep `image` package `decodeGif()` out: raw-frame compositing handles sub-rect frames and disposal correctly.

For transparent-background animations needing pixel erasure, sticker detection uses standalone disposal-2 frames to avoid trails. Other frames use disposal-1 diffing against displayed canvas. Lossy mode allows bounded color differences and ranks candidates by redmean distance for compression.

Options: `colors` 2–256, `lossy` 0–200 (0 is lossless), optional `loopCount` (null preserves source), and `frameDrop` 0/2/3/4. Add dropped-frame duration to prior kept frame; always keep first frame.


## Speed and memory

Raw 8-bit indexed frames use a per-frame RGBA lookup; unsupported layouts use
pixel iteration. Nearest colors use a 32,768-entry `Uint16List`, while lossy
jobs allocate a same-sized nullable candidate cache. Both LZW encoders use a
16,384-slot `Uint32List` phrase dictionary (64 KiB per encoder call). Recheck
indexed layout assumptions when upgrading `image` from 4.8.0.

Windows x64, Dart 3.12 AOT, bundled FFmpeg 6.1.7: one warm-up per
variant, then five timed runs in alternating order within one executable,
including file I/O and isolate startup. Outputs were compared outside timed
blocks. All 16 outputs (three project inputs and five synthetic fixtures at
both presets) matched byte for byte, including repeated runs. Clips were
converted once using the filter in `.plans/gif-optimizer-speed.md`. Banner
standalone baseline ran alongside other checks and showed increased contention;
earlier separate-batch medians were 4514 → 1656 ms.

| Input | Standalone baseline → candidate | Studio baseline → candidate |
| --- | ---: | ---: |
| banner | 11360 → 1918 ms (−83.1%) | 4591 → 1874 ms (−59.2%) |
| smooth-feature | 744 → 256 ms (−65.7%) | 794 → 300 ms (−62.2%) |
| webm-convert-feature | 584 → 240 ms (−58.9%) | 677 → 298 ms (−56.0%) |

Windows process peak working set for the banner benchmark (both presets, six
runs each): baseline 327.8 MiB, candidate 325.6 MiB, sampled every 250 ms.
This includes the whole benchmark process and is not per-isolate allocation.
Android release timing, peak memory, and many-small-rectangle allocation pressure
remain unmeasured.

## Size and playback consistency evaluation

The paired manifest harness captured the working-tree output before encoder
changes, then compared the same 16 source/preset pairs: `assets/banner.gif`,
the two project WebM clips converted once with the FFmpeg filter above, and five
synthetic fixtures. Runs used Dart 3.12 on Windows x64, one warm-up and five
timings. The strict size gate is `5 * candidateBytes < 4 * baselineBytes`.

| Input | Standalone bytes | Studio bytes | Strict wins |
| --- | ---: | ---: | ---: |
| Banner | 2,719,736 → 2,719,736 | 5,333,571 → 5,333,571 | 0/2 |
| Smooth feature | 546,215 → 546,215 | 1,206,444 → 1,206,444 | 0/2 |
| WebM convert feature | 543,948 → 543,948 | 1,382,324 → 1,382,324 | 0/2 |
| Five synthetic fixtures | no default output changes | no default output changes | 0/10 |

Decoded per-channel RMSE, alpha coverage, frame timing, and repeated-loop
playback matched baseline for every default pair. The static fixture grew by
19 bytes at each preset because output now preserves its input loop extension
when optimization leaves one image block. That correction fixes loop metadata;
it does not count as a compression win. The paired run found no qualifying
incremental size reduction.

The stable coverage-aware palette prototype is available only to a benchmark
build with `GIF_STABLE_PALETTE_REFERENCE=true`. Keep that flag off in product
builds. On the banner it made standalone output grow 2.72 MB → 5.98 MB while
reducing RGB RMSE to zero; Studio output grew 5.33 MB → 5.98 MB. It also took
roughly 2.4× longer on Smooth and 3.4× longer on the noisy fixture. Several
video clips showed worse temporal error or unchanged-pixel flicker. The
prototype therefore fails the default quality/size/time gates. The default
encoder retains frozen palette bytes and quality.

The oracle in `tool/gif_quality.py` pairs source hashes and effective options,
parses GIF image rectangles, GCE delays, disposals and loop extensions, checks
Pillow-coalesced playback on the union of frame boundaries, measures spatial
and temporal errors, and physically repeats image/GCE blocks to inspect the
loop seam without resetting the canvas. Sixteen baseline/default pairs replayed
correctly. Interlaced offset-frame decoding and sparse mixed-disposal encoding
remain unverified; no representative failing user GIF was available.
