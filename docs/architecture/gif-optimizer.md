# GIF optimizer

`lib/core/services/gif_optimizer.dart` is pure-Dart and cross-platform. It replaces external gifsicle dependency; full pipeline runs in isolate. `lib/core/services/gif/gif_lzw.dart` provides variable-width LZW encoder.

Pipeline: decode raw frame rectangles; composite with explicit disposal handling; train global Octree palette; map colors and compute frame differences; crop frames to changed bounds; write GIF blocks and LZW data. Keep `image` package `decodeGif()` out: raw-frame compositing handles sub-rect frames and disposal correctly.

For transparent-background animations needing pixel erasure, sticker detection uses standalone disposal-2 frames to avoid trails. Other frames use disposal-1 diffing against displayed canvas. Lossy mode allows bounded color differences and ranks candidates by redmean distance for compression.

Options: `colors` 2–256, `lossy` 0–200 (0 is lossless), optional `loopCount` (null preserves source), and `frameDrop` 0/2/3/4. Add dropped-frame duration to prior kept frame; always keep first frame.
