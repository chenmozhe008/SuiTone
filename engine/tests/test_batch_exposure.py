"""批量曝光：真实导入、并发回填、编辑保护和失败状态。合成图，不联网。"""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from service import Engine
from smart import neutral
import tuning


class BatchExposureTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.engine = Engine(self.root)
        self.params = dict(neutral(), white_balance_version=2)
        self.reference = dict(id=self.shot(0), params=self.params, job='test-22')

    def shot(self, ev):
        path = self.root / f'sample-{ev}.png'
        linear = np.linspace(.04, .31, 240)[None, :] * (2 ** ev)
        gray = np.uint8((1.055 * linear ** (1 / 2.4) - .055) * 255 + .5)
        Image.fromarray(np.tile(gray, (160, 1))).convert('RGB').save(path)
        return self.engine.import_one(path).id

    def test_22_linear_exposures_are_correct_in_input_order_and_skip_segmentation(self):
        evs = [i / 11 for i in range(-11, 12) if i]
        items = [dict(id=self.shot(ev), params=self.params) for ev in evs]
        with patch.object(self.engine, 'analysis', side_effect=AssertionError('不应触发语义分割')):
            results = self.engine.match_exposure(self.reference, items)['results']
        self.assertEqual([r['id'] for r in results], [item['id'] for item in items])
        self.assertEqual(self.engine.progress, dict(job='test-22', done=22, total=22, name='sample-1.0.png'))
        for result, ev in zip(results, evs):
            self.assertAlmostEqual(result['exposure'], -ev, delta=.065)
            self.assertEqual((result['tint'], result['temperature']), (0., 0.))
        self.assertEqual(self.params['exposure'], 0.)

    def test_same_asset_in_multiple_edits_does_not_reuse_a_previous_result(self):
        base = self.reference['id']
        items = [dict(id=base, params=dict(self.params, light=value)) for value in (.2, 0, -.2)]
        a, b, c = self.engine.match_exposure(self.reference, items)['results']
        self.assertLess(a['exposure'], 0)
        self.assertEqual(b['exposure'], 0)
        self.assertGreater(c['exposure'], 0)

    def test_missing_target_isolated_in_partial_mode_strict_mode_does_not_succeed(self):
        keys = [self.shot(ev) for ev in (-.5, .5, 1)]
        items = [dict(id=key, params=self.params) for key in keys]
        self.engine.asset(keys[1]).path.rename(self.root / 'moved.png')
        response = self.engine.match_exposure(self.reference, items, allow_partial=True)
        self.assertEqual([r['id'] for r in response['results']], keys[::2])
        self.assertEqual([r['id'] for r in response['failed']], [keys[1]])
        self.assertEqual(self.engine.progress['done'], 3)
        with self.assertRaises(FileNotFoundError):
            self.engine.match_exposure(dict(self.reference, job='retry'), items)
        self.assertEqual(self.engine.progress['job'], 'retry')
        self.assertEqual(self.engine.progress['done'], 2)

    def test_region_and_face_edits_still_require_real_masks(self):
        for patch_params in (dict(local={'sky': {'exposure': .1}}), dict(face_light=.4),
                             dict(group_face_balance=.2), dict(skin_spot_fade=.3),
                             dict(auto_dehaze=True), dict(enabled={'sky': True})):
            self.assertFalse(tuning.can_meter_globally(dict(self.params, **patch_params)))
        key = self.shot(-.5)
        items = [dict(id=key, params=dict(self.params, face_light=.4))]
        with patch.object(self.engine, 'analysis', side_effect=ValueError('遮罩不可用')) as analysis:
            with self.assertRaisesRegex(ValueError, '遮罩不可用'):
                self.engine.match_exposure(self.reference, items)
            analysis.assert_called_once_with(key)

    def test_scene_correction_keeps_older_one_dimensional_contract(self):
        key = self.shot(-1)
        reference = dict(self.reference, correction='scene')
        metrics = lambda k: dict(median=80 if k == key else 130, highlight=.2)
        with patch.object(self.engine, 'scene_metrics', side_effect=metrics):
            result = self.engine.match_exposure(reference, [dict(id=key, params=self.params)])
        self.assertEqual(result['results'], [dict(id=key, exposure=.1)])

    def test_thin_highlights_survive_even_when_coarse_meter_averages_them_out(self):
        rgb = np.full((320, 480, 3), 96, dtype=np.uint8)
        rgb[:, ::48] = 195  # 2% 的窄高光在 80px 预估时和背景平均，不能因此放过溢出。
        path = self.root / 'thin.png'
        Image.fromarray(rgb).save(path)
        key = self.engine.import_one(path).id
        detail = tuning._meter_context(rgb.astype(np.float32) / 255.)
        base = tuning.render_lab(detail, self.params)
        unsafe = tuning.render_lab(detail, dict(self.params, exposure=1.2))
        self.assertEqual(tuning._guard(base, unsafe, None), 'highlight')
        with patch.object(self.engine, 'analysis', side_effect=AssertionError('不应触发语义分割')):
            result = self.engine.match_exposure(self.reference, [dict(id=key, params=self.params)])['results'][0]
        self.assertGreater(result['exposure'], .1)
        del result['id']
        after = tuning.render_lab(detail, dict(self.params, **result))
        self.assertIsNone(tuning._guard(base, after, None))

    def test_raw_meter_uses_float_pixels_not_8bit_preview(self):
        path = self.root / 'raw.npy'
        np.save(path, np.full((47, 28, 3), .123456, dtype=np.float32))
        proxy = tuning.metering_proxy(self.root / 'unused.png', path)
        self.assertEqual(proxy.rgb.shape, (47, 28, 3))
        self.assertAlmostEqual(float(proxy.rgb.mean()), .123456, places=6)
