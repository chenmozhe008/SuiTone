import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from photo_review import bounded_candidates, compare_proxy, describe, safe_exif


class PhotoReviewTests(unittest.TestCase):
    def test_histogram_and_palette(self):
        sample = np.empty((40, 40, 3), dtype=float)
        sample[:30] = [42, 2, -8]
        sample[30:] = [82, 4, 17]
        a = SimpleNamespace(lab=sample, faces=[{"backlit": True}])
        first = describe(a)
        self.assertEqual(first, describe(a))
        self.assertEqual(len(first["luma_bins"]), 16)
        self.assertAlmostEqual(sum(first["luma_bins"]), 1)
        self.assertEqual(first["palette"], [{"lab":[42,2,-8], "share":.75}, {"lab":[82,4,17], "share":.25}])
        self.assertIn("检测到逆光人物", first["diagnosis"])

    def test_no_flag_for_preexisting_dark_and_highlights(self):
        original = np.tile([72., 0, 0], (40, 40, 1))
        original[:4, :, 0] = 100
        original[-4:, :, 0] = 0
        self.assertEqual(compare_proxy(original, original), [])
        after = original.copy()
        after[4:8, :, 0] = 100
        after[10:20, :, 1] = -18
        self.assertIn("新增高光溢出", compare_proxy(original, after))

    def test_local_repair_is_limited(self):
        source = np.tile([51., 0, 0], (40, 40, 1))
        def render(p):
            return np.clip(source + [p['exposure'] * 50, 0, 0], 0, 100)
        candidates = bounded_candidates({'exposure':0}, {'exposure':1}, render)
        self.assertEqual([c['scale'] for c in candidates], [1, .65])
        self.assertTrue(candidates[0]['warnings'])
        self.assertEqual(candidates[1]['warnings'], [])

    def test_missing_photo_metadata_never_guesses(self):
        with tempfile.TemporaryDirectory() as d:
            image_path = Path(d) / 'plain.png'
            Image.new("RGB", (32, 32)).save(image_path)
            self.assertEqual(safe_exif(image_path), {})
            self.assertEqual(safe_exif(Path(d) / 'missing.png'), {})

    def test_review_keeps_color_epoch_and_geometry_discrete(self):
        from service import parameters
        base = parameters({'white_balance_version': 2, 'rotation': 90})
        next_params = dict(base, exposure=1, lut_strength=.8)
        image = np.tile([51., 0, 0], (20, 20, 1))
        def render(p):
            checked = parameters(p)
            return np.clip(image + [checked['exposure'] * 50,0,0], 0, 100)
        chosen = bounded_candidates(base, next_params, render)[-1]
        self.assertEqual(chosen["scale"], .65)
        self.assertIs(type(chosen["params"]['white_balance_version']), int)
        self.assertEqual(chosen["params"]['rotation'], 90)
        self.assertEqual(chosen["params"]['lut_strength'], .8)
