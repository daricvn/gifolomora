import hashlib
import json
import tempfile
import unittest
from pathlib import Path

from PIL import Image

import gif_quality


class GifQualityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.source = self.root / "source.gif"
        self.baseline = self.root / "baseline.gif"
        self.candidate = self.root / "candidate.gif"
        frames = [Image.new("RGBA", (4, 4), (255, 0, 0, 255)) for _ in range(2)]
        frames[1].putpixel((1, 1), (0, 0, 0, 0))
        frames[0].save(self.source, save_all=True, append_images=frames[1:], duration=[100, 100], loop=0, disposal=2)
        frames[0].save(self.baseline, save_all=True, append_images=frames[1:], duration=[100, 100], loop=0, disposal=2)
        # One merged displayed frame with same full playback duration.
        frames[1].save(self.candidate, save_all=True, duration=200, loop=0)
        self.source_hash = hashlib.sha256(self.source.read_bytes()).hexdigest()

    def tearDown(self):
        self.temp.cleanup()

    def manifest(self, path, output, output_bytes=None):
        data = {
            "schema": 1,
            "entries": [{
                "source_sha256": self.source_hash,
                "source_path": "source.gif",
                "options": {"colors": 128, "lossy": 40},
                "output_path": output.name,
                "output_bytes": output.stat().st_size if output_bytes is None else output_bytes,
            }],
        }
        path.write_text(json.dumps(data), encoding="utf-8")
        return path

    def test_identical_manifests_and_playback_pass(self):
        self.candidate.write_bytes(self.baseline.read_bytes())
        baseline_manifest = self.manifest(self.root / "baseline.json", self.baseline)
        candidate_manifest = self.manifest(self.root / "candidate.json", self.candidate)
        self.assertEqual(gif_quality.compare_manifests(baseline_manifest, candidate_manifest), 0)

    def test_stale_size_fails(self):
        manifest = self.manifest(self.root / "stale.json", self.baseline, 1)
        with self.assertRaisesRegex(ValueError, "output size"):
            gif_quality.compare_manifests(manifest, manifest)

    def test_frame_drop_uses_kept_source_frame(self):
        frames = [Image.new("RGB", (2, 2), color) for color in ("red", "blue", "green")]
        frames[0].save(self.source, save_all=True, append_images=frames[1:], duration=[100, 100, 100])
        frames[0].save(self.candidate, save_all=True, append_images=frames[2:], duration=[200, 100])
        result = gif_quality.compare(self.source, self.candidate, frame_drop=2)
        self.assertEqual(result["duration_weighted_rgb_rmse_per_channel"], [0, 0, 0])
        self.assertTrue(result["continuous_replay_matches"])

    def test_identical_frame_merging_preserves_displayed_timeline(self):
        frames = [Image.new("RGBA", (4, 4), (30, 80, 120, 255)) for _ in range(2)]
        frames[0].save(
            self.source, save_all=True, append_images=frames[1:],
            duration=[100, 100], loop=0, disposal=2
        )
        frames[0].save(self.candidate, duration=200, loop=0)
        result = gif_quality.compare(self.source, self.candidate)
        self.assertEqual(result["duration_weighted_rgb_rmse_per_channel"], [0, 0, 0])

    def test_single_frame_pulse_is_detected_as_flicker(self):
        source_frames = [Image.new("RGBA", (8, 8), (40, 40, 40, 255)) for _ in range(3)]
        candidate_frames = [source_frames[0].copy() for _ in range(3)]
        candidate_frames[1].paste((250, 250, 250, 255), (0, 0, 8, 8))
        source_frames[0].save(
            self.source, save_all=True, append_images=source_frames[1:],
            duration=[100, 100, 100], loop=0, disposal=2
        )
        candidate_frames[0].save(
            self.candidate, save_all=True, append_images=candidate_frames[1:],
            duration=[100, 100, 100], loop=0, disposal=2
        )
        result = gif_quality.compare(self.source, self.candidate)
        self.assertGreater(result["unchanged_pixel_flicker_fraction"], 0)

    def test_frozen_fade_increases_changed_transition_error(self):
        source_frames = [Image.new("RGBA", (4, 4), (v, v, v, 255)) for v in (20, 110, 220)]
        frozen_frames = [source_frames[0].copy() for _ in source_frames]
        source_frames[0].save(
            self.source, save_all=True, append_images=source_frames[1:],
            duration=[100, 100, 100], loop=0, disposal=2
        )
        frozen_frames[0].save(
            self.candidate, save_all=True, append_images=frozen_frames[1:],
            duration=[100, 100, 100], loop=0, disposal=2
        )
        result = gif_quality.compare(self.source, self.candidate)
        self.assertGreater(result["temporal_changed_rms"], 0)

    def test_duration_shift_fails(self):
        Image.new("RGBA", (4, 4), (255, 0, 0, 255)).save(
            self.candidate, duration=150, loop=0
        )
        with self.assertRaisesRegex(ValueError, "duration mismatch"):
            gif_quality.compare(self.source, self.candidate)

    def test_loop_extension_mismatch_fails(self):
        Image.new("RGBA", (4, 4), (255, 0, 0, 255)).save(self.candidate, duration=200)
        result = gif_quality.compare(self.source, self.candidate)
        self.assertFalse(result["loop_matches_source"])

    def test_loop_override_is_checked_against_effective_option(self):
        Image.new("RGBA", (4, 4), (255, 0, 0, 255)).save(
            self.candidate, duration=200, loop=3
        )
        result = gif_quality.compare(self.source, self.candidate, loop_override=3)
        self.assertTrue(result["loop_matches_expected"])

    def test_alpha_coverage_change_is_reported(self):
        frames = [Image.new("RGBA", (4, 4), (0, 0, 0, 0)) for _ in range(2)]
        frames[0].save(
            self.candidate,
            save_all=True,
            append_images=frames[1:],
            duration=[100, 100],
            loop=0,
            disposal=2,
        )
        result = gif_quality.compare(self.source, self.candidate)
        self.assertGreater(result["alpha_mismatch_pixel_ms"], 0)

    def test_zero_pairs_fail(self):
        empty = self.root / "empty.json"
        empty.write_text('{"entries": []}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "zero comparisons"):
            gif_quality.compare_manifests(empty, empty)

    def test_duplicate_pair_fails(self):
        manifest = json.loads(self.manifest(self.root / "duplicate.json", self.baseline).read_text())
        manifest["entries"].append(dict(manifest["entries"][0]))
        duplicate = self.root / "duplicate.json"
        duplicate.write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "duplicate"):
            gif_quality.compare_manifests(duplicate, duplicate)


if __name__ == "__main__":
    unittest.main()
