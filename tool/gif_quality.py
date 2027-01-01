"""Paired playback quality checks for tool/gif_bench.dart manifests."""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageSequence


@dataclass
class Interval:
    start: int
    end: int
    rgba: np.ndarray


def _read_timeline(path: Path) -> tuple[list[Interval], tuple[int, int], tuple[bool, int | None]]:
    """Read Pillow-coalesced displayed frames, applying GIF's 10cs zero-delay policy."""
    frames: list[Interval] = []
    with Image.open(path) as image:
        size = image.size
        loop = ("loop" in image.info, image.info.get("loop"))
        now = 0
        for frame in ImageSequence.Iterator(image):
            duration = int(frame.info.get("duration", 0) or 100)
            if duration <= 0:
                duration = 100
            rgba = np.asarray(frame.convert("RGBA"), dtype=np.uint8).copy()
            if rgba.shape[:2] != (size[1], size[0]):
                raise ValueError(f"invalid frame dimensions in {path}")
            frames.append(Interval(now, now + duration, rgba))
            now += duration
    if not frames:
        raise ValueError(f"no displayed frames in {path}")
    return frames, size, loop


def _read_schedule(path: Path) -> tuple[list[tuple[int, int]], tuple[int, int], tuple[bool, int | None]]:
    schedule = []
    with Image.open(path) as image:
        size = image.size
        loop = ("loop" in image.info, image.info.get("loop"))
        now = 0
        for frame in ImageSequence.Iterator(image):
            duration = int(frame.info.get("duration", 0) or 100)
            duration = duration if duration > 0 else 100
            schedule.append((now, now + duration))
            now += duration
    if not schedule:
        raise ValueError(f"no displayed frames in {path}")
    return schedule, size, loop


def _stream_at(path: Path, schedule: list[tuple[int, int]], starts: list[int]):
    with Image.open(path) as image:
        frames = iter(ImageSequence.Iterator(image))
        current = np.asarray(next(frames).convert("RGBA"), dtype=np.uint8).copy()
        frame_index = 0
        for t in starts:
            while frame_index + 1 < len(schedule) and schedule[frame_index][1] <= t:
                frame_index += 1
                current = np.asarray(next(frames).convert("RGBA"), dtype=np.uint8).copy()
            yield current


def _at(frames: list[Interval], t: int) -> np.ndarray:
    for frame in frames:
        if frame.start <= t < frame.end:
            return frame.rgba
    raise ValueError(f"timeline does not cover {t}ms")


def _parse_gif_blocks(path: Path) -> dict:
    data = path.read_bytes()
    if len(data) < 13 or data[:6] not in (b"GIF87a", b"GIF89a"):
        raise ValueError(f"invalid GIF header: {path}")
    packed = data[10]
    pos = 13
    if packed & 0x80:
        pos += 3 * (1 << ((packed & 7) + 1))
    pending_delay = 0
    pending_disposal = 0
    pending_start = None
    loop = (False, None)
    images = []
    first_frame_start = None
    trailer_offset = None

    def subblocks(offset: int) -> tuple[bytes, int]:
        chunks = []
        while offset < len(data):
            length = data[offset]
            offset += 1
            if length == 0:
                return b"".join(chunks), offset
            if offset + length > len(data):
                raise ValueError(f"truncated GIF sub-block: {path}")
            chunks.append(data[offset : offset + length])
            offset += length
        raise ValueError(f"unterminated GIF sub-blocks: {path}")

    while pos < len(data):
        marker = data[pos]
        marker_offset = pos - 1
        pos += 1
        if marker == 0x3B:
            trailer_offset = marker_offset
            break
        if marker == 0x21:
            if pos >= len(data):
                raise ValueError(f"truncated GIF extension: {path}")
            label = data[pos]
            pos += 1
            if label == 0xF9:
                if pending_start is None:
                    pending_start = marker_offset
                if pos + 6 > len(data) or data[pos] != 4:
                    raise ValueError(f"invalid graphic control extension: {path}")
                control = data[pos + 1]
                pending_disposal = (control >> 2) & 7
                pending_delay = data[pos + 2] | (data[pos + 3] << 8)
                pos += 6
            elif label == 0xFF:
                if pos >= len(data):
                    raise ValueError(f"truncated application extension: {path}")
                app_length = data[pos]
                pos += 1
                app_id = data[pos : pos + app_length]
                pos += app_length
                payload, pos = subblocks(pos)
                if app_id in (b"NETSCAPE2.0", b"ANIMEXTS1.0") and len(payload) >= 3 and payload[0] == 1:
                    loop = (True, payload[1] | (payload[2] << 8))
            else:
                _, pos = subblocks(pos)
            continue
        if marker != 0x2C or pos + 9 > len(data):
            raise ValueError(f"unexpected or truncated GIF block 0x{marker:02x}: {path}")
        left = data[pos] | (data[pos + 1] << 8)
        top = data[pos + 2] | (data[pos + 3] << 8)
        width = data[pos + 4] | (data[pos + 5] << 8)
        height = data[pos + 6] | (data[pos + 7] << 8)
        descriptor = data[pos + 8]
        if first_frame_start is None:
            first_frame_start = pending_start if pending_start is not None else marker_offset
        pos += 9
        if descriptor & 0x80:
            pos += 3 * (1 << ((descriptor & 7) + 1))
        if width <= 0 or height <= 0 or pos >= len(data):
            raise ValueError(f"invalid image dimensions or LZW block: {path}")
        pos += 1  # LZW minimum code size
        _, pos = subblocks(pos)
        images.append({
            "left": left,
            "top": top,
            "width": width,
            "height": height,
            "delay_cs": pending_delay,
            "disposal": pending_disposal,
        })
        pending_delay = 0
        pending_disposal = 0
        pending_start = None
    if not images:
        raise ValueError(f"GIF contains no image blocks: {path}")
    if trailer_offset is None or first_frame_start is None:
        raise ValueError(f"GIF missing image data or trailer: {path}")
    return {
        "loop": loop,
        "images": images,
        "data": data,
        "first_frame_start": first_frame_start,
        "trailer_offset": trailer_offset,
    }


def _displayed_frames(data: bytes) -> list[np.ndarray]:
    frames = []
    with Image.open(io.BytesIO(data)) as image:
        for frame in ImageSequence.Iterator(image):
            frames.append(np.asarray(frame.convert("RGBA"), dtype=np.uint8).copy())
    return frames


def _continuous_replay_matches(raw: dict) -> bool:
    data = raw["data"]
    first = raw["first_frame_start"]
    trailer = raw["trailer_offset"]
    repeated = data[:first] + data[first:trailer] * 2 + data[trailer:]
    frames = _displayed_frames(repeated)
    count = len(raw["images"])
    if len(frames) != count * 2:
        raise ValueError("replayed GIF decoded to unexpected frame count")
    return all(np.array_equal(frames[i], frames[i + count]) for i in range(count))


def _record_transition(
    metrics: dict,
    src_prev: np.ndarray,
    out_prev: np.ndarray,
    src_now: np.ndarray,
    out_now: np.ndarray,
) -> None:
    opaque = (src_prev[..., 3] == 255) & (src_now[..., 3] == 255) & (out_prev[..., 3] == 255) & (out_now[..., 3] == 255)
    source_changed = np.any(src_prev[..., :3] != src_now[..., :3], axis=2)
    residual_prev = out_prev[..., :3].astype(np.int32) - src_prev[..., :3].astype(np.int32)
    residual_now = out_now[..., :3].astype(np.int32) - src_now[..., :3].astype(np.int32)
    residual_delta = residual_now - residual_prev
    squared = np.sum(residual_delta.astype(np.int64) ** 2, axis=2)
    for changed, count_key, sq_key, peak_key in (
        (opaque & ~source_changed, "unchanged_count", "unchanged_sq", "peak_unchanged_rms"),
        (opaque & source_changed, "changed_count", "changed_sq", "peak_changed_rms"),
    ):
        count = int(np.count_nonzero(changed))
        if not count:
            continue
        total = int(squared[changed].sum())
        rms = float(np.sqrt(total / count))
        metrics[count_key] += count
        metrics[sq_key] += total
        metrics[peak_key] = max(float(metrics[peak_key]), rms)
    unchanged = opaque & ~source_changed
    metrics["unchanged_flicker_count"] += int(
        np.count_nonzero(unchanged & np.any(out_prev[..., :3] != out_now[..., :3], axis=2))
    )


def compare(source: Path, output: Path, loop_override: int | None = None, frame_drop: int = 0) -> dict:
    src_schedule, src_size, src_loop = _read_schedule(source)
    original_schedule = src_schedule
    kept = []
    for index, (start, end) in enumerate(original_schedule):
        if frame_drop >= 2 and kept and index % frame_drop == frame_drop - 1:
            kept[-1] = (kept[-1][0], end, kept[-1][2])
        else:
            kept.append((start, end, start))
    src_schedule = [(start, end) for start, end, _ in kept]
    out_schedule, out_size, out_loop = _read_schedule(output)
    raw = _parse_gif_blocks(output)
    expected_loop = (True, loop_override) if loop_override is not None else src_loop
    if src_size != out_size:
        raise ValueError(f"dimension mismatch: {src_size} vs {out_size}")
    if raw["loop"] != out_loop:
        raise ValueError(f"GIF block loop metadata disagrees with Pillow: {raw['loop']} vs {out_loop}")
    if src_schedule[-1][1] != out_schedule[-1][1]:
        raise ValueError(f"duration mismatch: {src_schedule[-1][1]}ms vs {out_schedule[-1][1]}ms")
    raw_duration = sum(frame["delay_cs"] or 10 for frame in raw["images"]) * 10
    if raw_duration != out_schedule[-1][1]:
        raise ValueError(f"raw GCE duration mismatch: {raw_duration}ms vs {out_schedule[-1][1]}ms")
    replay_matches = _continuous_replay_matches(raw) if out_loop[0] else True

    boundaries = sorted(
        {point for interval in src_schedule + out_schedule for point in interval}
    )
    starts = boundaries[:-1]
    source_times = [next(original for start, end, original in kept if start <= t < end) for t in starts]
    source_frames = _stream_at(source, original_schedule, source_times)
    output_frames = _stream_at(output, out_schedule, starts)
    weighted_sq = [0, 0, 0]
    total_weight = 0
    error_histogram = [0] * 256
    interval_rmse: list[tuple[float, int, int]] = []
    alpha_mismatch = 0
    temporal = {
        "unchanged_count": 0,
        "unchanged_flicker_count": 0,
        "unchanged_sq": 0,
        "changed_count": 0,
        "changed_sq": 0,
        "peak_unchanged_rms": 0.0,
        "peak_changed_rms": 0.0,
    }
    first_pair = None
    previous_pair = None
    for start, end, a, b in zip(boundaries, boundaries[1:], source_frames, output_frames):
        if end <= start:
            continue
        if first_pair is None:
            first_pair = (a, b)
        if previous_pair is not None:
            _record_transition(temporal, previous_pair[0], previous_pair[1], a, b)
        previous_pair = (a, b)
        mask = a[..., 3] == 255
        alpha_mismatch += int(np.count_nonzero(a[..., 3] != b[..., 3])) * (end - start)
        if np.any(mask):
            delta = a[..., :3].astype(np.int32) - b[..., :3].astype(np.int32)
            for channel in range(3):
                channel_delta = np.abs(delta[..., channel][mask])
                wide_delta = channel_delta.astype(np.int64)
                weighted_sq[channel] += int(np.dot(wide_delta, wide_delta)) * (end - start)
                counts = np.bincount(channel_delta, minlength=256)
                for value, count in enumerate(counts):
                    error_histogram[value] += int(count) * (end - start)
            sq = np.sum(delta.astype(np.int64) ** 2, axis=2)[mask]
            total_weight += int(sq.size) * (end - start)
            interval_rmse.append((float(np.sqrt(float(sq.mean()))), start, end))
    rmse = [float(np.sqrt(v / total_weight)) if total_weight else 0.0 for v in weighted_sq]
    histogram_total = sum(error_histogram)
    threshold = (histogram_total * 95 + 99) // 100
    accumulated = 0
    p95 = 0
    for value, count in enumerate(error_histogram):
        accumulated += count
        if accumulated >= threshold:
            p95 = value
            break

    if out_loop[0] and first_pair is not None and previous_pair is not None:
        _record_transition(temporal, previous_pair[0], previous_pair[1], first_pair[0], first_pair[1])
    interval_rmse.sort(reverse=True)
    return {
        "duration_ms": src_schedule[-1][1],
        "loop": {"extension_present": src_loop[0], "count": src_loop[1]},
        "loop_matches_source": src_loop == out_loop,
        "loop_matches_expected": expected_loop == out_loop,
        "raw_frames": raw["images"],
        "continuous_replay_matches": replay_matches,
        "alpha_mismatch_pixel_ms": alpha_mismatch,
        "duration_weighted_rgb_rmse_per_channel": rmse,
        "duration_weighted_rgb_p95": p95,
        "temporal_unchanged_rms": float(np.sqrt(temporal["unchanged_sq"] / temporal["unchanged_count"])) if temporal["unchanged_count"] else None,
        "temporal_changed_rms": float(np.sqrt(temporal["changed_sq"] / temporal["changed_count"])) if temporal["changed_count"] else None,
        "peak_unchanged_transition_rms": temporal["peak_unchanged_rms"],
        "peak_changed_transition_rms": temporal["peak_changed_rms"],
        "unchanged_pixel_flicker_fraction": temporal["unchanged_flicker_count"] / temporal["unchanged_count"] if temporal["unchanged_count"] else None,
        "worst_intervals": [
            {"rmse": value, "start_ms": start, "end_ms": end}
            for value, start, end in interval_rmse[:5]
        ],
    }


def _manifest(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value.get("entries"), list):
        raise ValueError(f"{path}: missing entries array")
    return value


def compare_manifests(reference_path: Path, candidate_path: Path) -> int:
    reference, candidate = _manifest(reference_path), _manifest(candidate_path)

    def keyed(manifest: dict, path: Path) -> dict:
        result = {}
        for entry in manifest["entries"]:
            key = (entry.get("source_sha256"), json.dumps(entry.get("options"), sort_keys=True))
            if not key[0] or key in result:
                raise ValueError(f"{path}: missing or duplicate comparison key {key}")
            result[key] = entry
        return result

    left, right = keyed(reference, reference_path), keyed(candidate, candidate_path)
    if not left or not right:
        raise ValueError("manifests contain zero comparisons")
    if left.keys() != right.keys():
        raise ValueError("manifest comparison keys differ")
    failures = 0
    for key in sorted(left):
        a, b = left[key], right[key]
        if a.get("source_sha256") != b.get("source_sha256"):
            raise ValueError("mismatched input hashes")
        src_a = (reference_path.parent / a["source_path"]).resolve()
        src_b = (candidate_path.parent / b["source_path"]).resolve()
        if hashlib.sha256(src_a.read_bytes()).hexdigest() != key[0] or hashlib.sha256(src_b.read_bytes()).hexdigest() != key[0]:
            raise ValueError("staged input hash does not match manifest")
        out_a = (reference_path.parent / a["output_path"]).resolve()
        out_b = (candidate_path.parent / b["output_path"]).resolve()
        loop_override = b.get("options", {}).get("loopCount")
        for entry, output in ((a, out_a), (b, out_b)):
            if output.stat().st_size != entry["output_bytes"]:
                raise ValueError(f"output size does not match manifest: {output}")
        qa = compare(src_a, out_a, a.get("options", {}).get("loopCount"), a.get("options", {}).get("frameDrop", 0))
        qb = compare(src_b, out_b, loop_override, b.get("options", {}).get("frameDrop", 0))
        print(
            f"{a['source_path']} {a['options']}: "
            f"baseline={a['output_bytes']}B candidate={b['output_bytes']}B "
            f"base-rmse={qa['duration_weighted_rgb_rmse_per_channel']} "
            f"candidate-rmse={qb['duration_weighted_rgb_rmse_per_channel']} "
            f"base-flicker={qa['unchanged_pixel_flicker_fraction']} "
            f"candidate-flicker={qb['unchanged_pixel_flicker_fraction']} "
            f"replay={qb['continuous_replay_matches']}"
        )
        if not qb["loop_matches_expected"]:
            print("  FAIL: candidate loop metadata differs from effective options")
            failures += 1
        if not qb["continuous_replay_matches"]:
            print("  FAIL: replay seam changes displayed frames")
            failures += 1
        if qa["alpha_mismatch_pixel_ms"] or qb["alpha_mismatch_pixel_ms"]:
            print("  FAIL: alpha coverage changed")
            failures += 1
        if qa["duration_ms"] != qb["duration_ms"]:
            print("  FAIL: playback duration changed")
            failures += 1
        for metric in (
            "duration_weighted_rgb_rmse_per_channel",
            "duration_weighted_rgb_p95",
            "temporal_unchanged_rms",
            "temporal_changed_rms",
            "peak_unchanged_transition_rms",
            "peak_changed_transition_rms",
            "unchanged_pixel_flicker_fraction",
        ):
            base_value, candidate_value = qa[metric], qb[metric]
            if base_value is None or candidate_value is None:
                continue
            if isinstance(base_value, list):
                worse = any(new > old + 1e-12 for old, new in zip(base_value, candidate_value))
            else:
                worse = candidate_value > base_value + 1e-12
            if worse:
                print(f"  FAIL: candidate {metric} increased")
                failures += 1
        if 5 * int(b["output_bytes"]) >= 4 * int(a["output_bytes"]):
            print("  no strict >20% size win")
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference_manifest", type=Path)
    parser.add_argument("candidate_manifest", type=Path)
    args = parser.parse_args()
    try:
        failures = compare_manifests(args.reference_manifest, args.candidate_manifest)
    except Exception as exc:  # noqa: BLE001: malformed/corrupt benchmark is a failure
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
