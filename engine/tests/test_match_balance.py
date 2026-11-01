"""参考图匹配的分区平衡：整张打底、区域只补残差，避免一块一块地染色。"""
import unittest
from types import SimpleNamespace

import numpy as np
from PIL import Image

from analysis import Analysis
from grade import rgb2lab
from match import apply_regions, match, region_weight
from smart import neutral


def make_context(image, regions=None):
    context = Analysis.__new__(Analysis)
    context.image = image
    context.rgb = np.asarray(image, np.float64) / 255
    context.lab = rgb2lab(context.rgb)
    context.dehazed = None
    for name in ('water', 'sky', 'land', 'person', 'skin'):
        setattr(context, name, np.zeros(context.rgb.shape[:2]))
    for name, mask in (regions or {}).items():
        setattr(context, name, mask(context.rgb.shape[:2]))
    return context


def split_sky_land(shape):
    h, w = shape
    sky = np.zeros(shape)
    sky[: h // 2] = 1.
    land = np.zeros(shape)
    land[h // 2 :] = 1.
    return sky, land


class MatchBalanceTests(unittest.TestCase):
    def setUp(self):
        # 上半天空偏亮偏蓝，下半土地偏暗偏黄。
        self.image = Image.new('RGB', (80, 80), (120, 140, 168))
        self.image.paste(Image.new('RGB', (80, 40), (96, 78, 52)), (0, 40))
        sky, land = split_sky_land((80, 80))
        self.target = make_context(self.image, {'sky': lambda s: sky, 'land': lambda s: land})

    def reference_of(self, image):
        # 参考图也得是 Analysis：真跑语义分割的合成图会被判成「没有可用区域」。
        sky, land = split_sky_land((80, 80))
        return make_context(image, {'sky': lambda s: sky, 'land': lambda s: land})

    def warm_reference(self, gain):
        return self.reference_of(self.image.point(lambda v: min(255, int(v * gain))))

    def test_every_region_shares_one_hue_shift(self):
        """「所有区域」必须共用整张色偏，否则天空往蓝、地面往黄，接缝就跳。"""
        reference = self.warm_reference(1.12)
        result = match(self.target, [reference], neutral(), None, None)['params']
        regions = result['regions']
        sky = np.array(regions['sky']['mean']) - np.array(regions['sky']['source_mean'])
        land = np.array(regions['land']['mean']) - np.array(regions['land']['source_mean'])
        np.testing.assert_allclose(sky[1:], land[1:], atol=1e-6)
        self.assertGreater(np.hypot(*sky[1:]), 0)

    def test_explicit_region_keeps_its_own_hue_residual(self):
        """用户明确「只学天空」时，允许这块带自己的色相，不受整张统一约束。"""
        reference = self.warm_reference(1.12)
        result = match(self.target, [reference], neutral(), 'sky', None)['params']
        self.assertIn('sky', result['regions'])
        self.assertNotIn('land', result['regions'])

    def test_dark_reference_does_not_crush_midtones(self):
        """参考是夜景时，不能把白天的天空压到接近全黑。"""
        dark = self.reference_of(Image.new('RGB', (80, 80), (18, 20, 34)))
        result = match(self.target, [dark], neutral(), None, None)['params']
        for region in result['regions'].values():
            self.assertTrue(all(0 <= v <= 100 for v in region['luma_y']))

    def test_overlapping_regions_do_not_double_apply(self):
        """两块 mask 重叠时按权重归一，颜色不能叠加冲过头。"""
        shape = (80, 80)
        both = np.ones(shape)
        context = make_context(self.image, {'sky': lambda s: both, 'land': lambda s: both})
        lab = context.lab
        params = {
            'sky': dict(mean=[60., 20., 30.], source_mean=[60., 0., 0.], chroma_scale=[1., 1.],
                        luma_x=[0., 100.], luma_y=[0., 100.], reference_luma_mean=60., strength=1.),
            'land': dict(mean=[60., 20., 30.], source_mean=[60., 0., 0.], chroma_scale=[1., 1.],
                         luma_x=[0., 100.], luma_y=[0., 100.], reference_luma_mean=60., strength=1.),
        }
        graded = apply_regions(lab, context, params, 1.)
        # 同一处被两块覆盖，结果应等于「只加一次 20」而不是 40。
        self.assertAlmostEqual(float(graded[..., 1].mean() - lab[..., 1].mean()), 20., places=3)

    def test_weight_backs_off_when_reference_differs(self):
        small = region_weight({'area': .05, 'confidence': .72}, np.array([25., 20., 20.]), False)
        large = region_weight({'area': .4, 'confidence': .98}, np.array([2., 1., 1.]), False)
        self.assertLess(small, large)
        self.assertLessEqual(small, .4)


if __name__ == '__main__':
    unittest.main()
