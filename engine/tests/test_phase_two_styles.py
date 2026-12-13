from pathlib import Path
import hashlib
import sys
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from geometry import color_params
from grade import grade_array
from service import parameters
from smart import STYLES, STYLE_BY_ID, STYLE_CATEGORIES, neutral, suggest
from style_guide import HEADLINE, recommend
from test_style_guide import fake


LEGACY_IDS = """
smart true clean bright soft warm cool vivid airy mono film portra cinema nightfilm neon rich
clearpositive japan cream summer golden autumn bluehour desert moody editorial bleach matte vintage
polaroid ccd sepia silver noir
""".split()


class PhaseTwoStyleTests(unittest.TestCase):
    def test_all_recipes_validate_without_duplicates(self):
        ids = {s['id'] for s in STYLES}
        self.assertEqual(len(ids), len(STYLES))
        self.assertEqual(len({s['title'] for s in STYLES}), len(STYLES))
        self.assertGreaterEqual(len(ids), 65)
        self.assertEqual(set(STYLE_BY_ID), ids)
        self.assertTrue(set(LEGACY_IDS).issubset(ids))
        self.assertEqual(set(STYLE_CATEGORIES), {s['category'] for s in STYLES})
        analysis = fake(luma=55)
        for style in STYLES:
            with self.subTest(look=style['id']):
                preset = parameters(suggest(analysis, style['id'])['params'])
                self.assertIn(style['family'], ('natural', 'creative'))
                if style['id'] not in LEGACY_IDS:
                    self.assertEqual(preset['white_balance_version'], 2)
                    self.assertTrue(0 < preset['color_density'] <= 1 or style['category'] == 'monochrome')
                    self.assertTrue(0 < preset['highlight_roll_off'] <= 1)
                    self.assertTrue(preset['hsl'])
                    self.assertTrue(preset['curves']['luma'])
                elif style['params'].get('temperature') or style['params'].get('tint'):
                    self.assertEqual(preset['white_balance_version'], 1)

    def test_recommendation_is_compact_diverse_and_scene_dependent(self):
        portrait = recommend(fake(person=.5, luma=56))
        coast = recommend(fake(sky=.4, land=.4, luma=56))
        night = recommend(fake(luma=17, shadow_fraction=.6))
        self.assertEqual({p['scene'] for p in (portrait, coast, night)}, {'portrait','landscape','night'})
        for guide in (portrait, coast, night):
            cards = guide['recommended']
            self.assertEqual(len(cards), HEADLINE)
            self.assertEqual(cards[0], 'smart')
            self.assertEqual(len(set(cards)), len(cards))
            self.assertGreaterEqual(len({STYLE_BY_ID[item]['category'] for item in cards[1:]}), 3)
            for family in ('natural','creative'):
                self.assertEqual(len(guide[family]), HEADLINE)
                self.assertTrue(all(STYLE_BY_ID[item]['family'] == family for item in guide[family]))
        self.assertEqual(len({tuple(p['recommended']) for p in (portrait, coast, night)}), 3)
        self.assertTrue(all(STYLE_BY_ID[item]['params'].get('skin_protect', True)
                            for item in portrait['recommended']))

    def test_added_looks_do_not_render_identical_outputs(self):
        # 定值色条＋连续明度梯度，离线验证每个新配方输出不同，不用照片或模型。
        from colorsys import hsv_to_rgb
        hue = np.array([hsv_to_rgb(float(h), .62, .86) for h in np.linspace(0, 1, 48, endpoint=False)])
        grad = np.linspace(.15, 1.15, 28)[:, None, None]
        source = np.clip(np.rint(grad * hue[None, ...] * 255), 1, 254).astype(np.uint8)
        masks = np.zeros(source.shape[:2])
        analysis = fake()
        checksums = set()
        with patch('grade.seg', return_value=(masks, masks)):
            for style in STYLES:
                if style['id'] in LEGACY_IDS: continue
                with self.subTest(look=style['id']):
                    preset = parameters(suggest(analysis, style['id'])['params'])
                    result = grade_array(Image.fromarray(source), **color_params(preset))
                    self.assertTrue(np.all(np.isfinite(result)))
                    digest = hashlib.sha256(np.rint(result * 255).astype(np.uint8).tobytes()).digest()
                    self.assertNotIn(digest, checksums)
                    checksums.add(digest)
