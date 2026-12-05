"""第 1 层调色引擎底座测试：放宽上限、八色 HSL、三路色轮、清晰度、人像肤色控制、分条无接缝。"""
import sys
import unittest
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from grade import grade_array, rgb2lab, HSL_BANDS
from smart import neutral, apply_operations
from service import parameters
from render import render_full


class _StubAnalysis:
    def __init__(self, image, skin=None):
        self.image = image
        self.rgb = np.asarray(image, np.float64) / 255.
        self.lab = rgb2lab(self.rgb)
        h, w = self.rgb.shape[:2]
        z = np.zeros((h, w), np.float64)
        self.water = z.copy()
        self.sky = z.copy()
        self.land = np.ones((h, w), np.float64)
        self.person = z.copy() if skin is None else (skin > 0).astype(np.float64)
        self.skin = z.copy() if skin is None else skin.astype(np.float64)
        self.dehazed = None
        self.indoor_share = 0.0

    def region(self, name):
        return getattr(self, name)

    def summary(self):
        return {
            'water': dict(area=0., confidence=0., available=False),
            'sky': dict(area=0., confidence=0., available=False),
            'land': dict(area=1., confidence=1., available=True),
            'person': dict(area=float((self.person > .5).mean()), confidence=1., available=bool(self.person.any())),
        }


def _color_blocks(w=120, h=60):
    """三块纯色 + 一块中性灰：绿、蓝、红、灰。"""
    arr = np.zeros((h, w, 3), np.uint8)
    arr[:, 0:30] = [50, 175, 65]     # green
    arr[:, 30:60] = [45, 110, 210]   # blue
    arr[:, 60:90] = [205, 55, 55]    # red
    arr[:, 90:120] = [130, 130, 130] # neutral gray
    return Image.fromarray(arr)


class ColorEngineV2Tests(unittest.TestCase):
    def test_widened_limits_produce_stronger_visible_changes(self):
        img = Image.fromarray(np.full((64, 64, 3), [128, 128, 128], np.uint8))
        an = _StubAnalysis(img)
        p1 = neutral(); p1['temperature'] = 1.0
        p2 = neutral(); p2['temperature'] = 2.5
        b1 = rgb2lab(grade_array(img, analysis=an, **p1))[..., 2].mean()
        b2 = rgb2lab(grade_array(img, analysis=an, **p2))[..., 2].mean()
        self.assertGreater(b2, b1 * 2.0)

        # 对比度放宽到 4.0（旧范围 0..2 不变）
        grad = np.tile(np.linspace(30, 225, 64, dtype=np.uint8)[None, :], (64, 1))
        g_img = Image.fromarray(np.stack([grad, grad, grad], -1))
        g_an = _StubAnalysis(g_img)
        c2 = neutral(); c2['contrast'] = 2.0
        c4 = neutral(); c4['contrast'] = 4.0
        l2 = rgb2lab(grade_array(g_img, analysis=g_an, **c2))[..., 0]
        l4 = rgb2lab(grade_array(g_img, analysis=g_an, **c4))[..., 0]
        self.assertGreater(np.percentile(l4, 95) - np.percentile(l4, 5),
                           np.percentile(l2, 95) - np.percentile(l2, 5))

    def test_hsl_targets_only_matching_hue_and_spares_neutral_gray(self):
        img = _color_blocks()
        an = _StubAnalysis(img)
        base = rgb2lab(grade_array(img, analysis=an, **neutral()))
        p = neutral()
        p['hsl'] = {'green': {'h': 0.8, 's': -0.5, 'l': -0.4}}
        out = rgb2lab(grade_array(img, analysis=an, **p))
        green_de = np.linalg.norm(out[:, 5:25] - base[:, 5:25], axis=-1).mean()
        blue_de = np.linalg.norm(out[:, 35:55] - base[:, 35:55], axis=-1).mean()
        gray_de = np.linalg.norm(out[:, 95:115] - base[:, 95:115], axis=-1).mean()
        self.assertGreater(green_de, 8.0)
        self.assertLess(blue_de, 0.5)
        self.assertLess(gray_de, 0.1)

    def test_midtone_wheel_tints_midtones(self):
        img = Image.fromarray(np.full((48, 48, 3), [128, 128, 128], np.uint8))
        an = _StubAnalysis(img)
        p = neutral()
        p['midtone_hue'] = 60.0
        p['midtone_chroma'] = 15.0
        out = rgb2lab(grade_array(img, analysis=an, **p))
        self.assertGreater(out[..., 2].mean(), 8.0)

    def test_clarity_enhances_local_contrast_and_tiled_export_has_no_seam(self):
        rng = np.random.default_rng(7)
        y, x = np.mgrid[0:180, 0:120]
        pattern = (120 + 30 * np.sin(x / 6.0) * np.cos(y / 6.0) + rng.normal(0, 4, (180, 120))).clip(20, 235).astype(np.uint8)
        img = Image.fromarray(np.stack([pattern, pattern, pattern], -1))
        an = _StubAnalysis(img)
        p = neutral(); p['clarity'] = 0.8
        base = rgb2lab(grade_array(img, analysis=an, **neutral()))[..., 0]
        out = rgb2lab(grade_array(img, analysis=an, **p))[..., 0]
        self.assertGreater(out.std(), base.std() * 1.15)
        # 分条渲染（band=64）在接缝处应无跳变
        tiled = np.asarray(render_full(img, p, an, band=64), np.float32)
        seam_diff = np.abs(tiled[64] - tiled[63]).mean()
        interior_diff = np.abs(tiled[60] - tiled[59]).mean()
        self.assertLess(seam_diff, interior_diff * 2.5 + 3.0)

    def test_targeted_mix_uses_pre_hsl_color_at_transformed_position(self):
        from types import SimpleNamespace
        from service import Engine
        pixels = np.zeros((56, 96, 3), dtype=np.uint8)
        pixels[:, :32] = [230, 35, 35]
        pixels[:, 32:64] = [34, 90, 226]
        pixels[:, 64:] = [120, 120, 120]
        image = Image.fromarray(pixels)
        context = _StubAnalysis(image)
        engine = SimpleNamespace(quality_analysis=lambda *_: (context, True))
        # 已有混色不能让第二次点击锁到另一条色带。
        params = dict(neutral(), hsl={'red': {'h': 1}})
        def pick(raw, x, y):
            return Engine.sample_hsl(engine, 'photo', raw, x, y)['band']

        self.assertEqual(pick(params, .15, .5), 'red')
        self.assertEqual(pick(params, .5, .5), 'blue')
        self.assertIsNone(pick(params, .85, .5))
        self.assertEqual(pick(dict(params, flip='h'), .85, .5), 'red')
        self.assertEqual(pick(dict(params, rotation=90), .5, .15), 'red')
        self.assertEqual(pick(dict(params, crop=[1/3, 0, 1/3, 1]), .15, .5), 'blue')

    def test_tone_curves_validate_channels_and_keep_diagonal_neutral(self):
        img = _color_blocks()
        an = _StubAnalysis(img)
        p = neutral()
        base = grade_array(img, analysis=an, **p)
        diagonal = [[0., 0.], [.4, .4], [1., 1.]]
        unchanged = grade_array(img, analysis=an, **dict(p, curves={'luma': diagonal, 'red': diagonal}))
        np.testing.assert_array_equal(base, unchanged)
        for name in ('luma', 'red', 'green', 'blue'):
            curve = parameters(dict(p, curves={name: [[0., 0.], [.5, .72], [1., 1.]]}))
            self.assertGreater(np.abs(grade_array(img, analysis=an, **curve) - base).mean(), .007)
        for malformed in ({'unknown': diagonal}, {'luma': [[0., 0.], [.6, .7], [.5, .5], [1., 1.]]}):
            with self.assertRaises(ValueError):
                parameters(dict(p, curves=malformed))

    def test_sharpening_is_pixel_local_and_has_no_tile_seams(self):
        y, x = np.indices((288, 420))
        luma = np.uint8(110 + 28*np.sin(x/2.2) + 24*np.sin(y/2.2))
        img = Image.fromarray(np.repeat(luma[..., None], 3, axis=2))
        an = _StubAnalysis(img)
        p = dict(neutral(), sharpen_amount=1.25, sharpen_radius=3., sharpen_detail=.25)
        base = grade_array(img, analysis=an, **neutral())
        sharp = grade_array(img, analysis=an, **p)
        self.assertGreater(np.abs(sharp - base).mean(), .002)
        self.assertLess(np.abs(grade_array(img, analysis=an, **dict(p, sharpen_mask=1.)) - base).mean(),
                        np.abs(sharp - base).mean())
        rendered = np.asarray(render_full(img, p, an, band=64), float) / 255
        self.assertLess(np.max(np.abs(rendered - sharp)), .005)

    def test_portrait_skin_controls_stay_inside_skin_mask(self):
        arr = np.full((80, 80, 3), [90, 90, 90], np.uint8)
        # 左侧放一块偏黄偏暗的肤色
        arr[:, :40] = [155, 130, 82]
        img = Image.fromarray(arr)
        skin = np.zeros((80, 80), np.float64)
        skin[:, :40] = 1.0
        an = _StubAnalysis(img, skin=skin)
        base = rgb2lab(grade_array(img, analysis=an, **neutral()))
        p = neutral()
        p['face_light'] = 0.7
        p['skin_deyellow'] = 0.8
        p['skin_rosy'] = 0.4
        out = rgb2lab(grade_array(img, analysis=an, **p))
        # 肤色变亮、去黄(b* 降)、红润(a* 升)
        self.assertGreater(out[:, 5:35, 0].mean(), base[:, 5:35, 0].mean() + 3.0)
        self.assertLess(out[:, 5:35, 2].mean(), base[:, 5:35, 2].mean() - 2.0)
        self.assertGreater(out[:, 5:35, 1].mean(), base[:, 5:35, 1].mean() + 1.0)
        # 背景（右侧）像素几乎不动
        bg_de = np.linalg.norm(out[:, 45:75] - base[:, 45:75], axis=-1).mean()
        self.assertLess(bg_de, 0.2)
        deyellow = rgb2lab(grade_array(img, analysis=an, **dict(neutral(), skin_deyellow=.35)))
        np.testing.assert_array_equal(deyellow[:, 40:], base[:, 40:])
        self.assertLess(deyellow[:, :40, 2].mean(), base[:, :40, 2].mean() - 1)

    def test_face_light_keeps_other_skin_and_survives_followup(self):
        img = Image.new('RGB', (80, 80), (155, 130, 82))
        an = _StubAnalysis(img, skin=np.ones((80, 80)))
        an.face_light_mask = np.zeros((80, 80))
        an.face_light_mask[10:30, 10:30] = 1
        p = neutral()
        base = grade_array(img, analysis=an, **p)
        p['face_light'] = .7
        out = grade_array(img, analysis=an, **p)
        np.testing.assert_allclose(out[35:], base[35:], atol=1e-7)
        self.assertGreater(out[15:25, 15:25].mean(), base[15:25, 15:25].mean())
        p['face_light'] = .25
        followup, _ = apply_operations(p, [dict(parameter='temperature', mode='add', value=.2)], an)
        self.assertEqual(followup['face_light'], .25)

    def test_dialogue_preset_keeps_local_settings_until_explicitly_changed(self):
        from types import SimpleNamespace
        from assistant import validate_plan
        img = _color_blocks()
        analysis = _StubAnalysis(img)
        analysis.face_light_mask = np.ones(analysis.skin.shape)
        engine = SimpleNamespace(analysis=lambda key: (analysis, True))
        selection = 'selection-0123456789ab'
        params = dict(neutral(), face_light=.35, crop=[.1, .12, .8, .7], rotation=90,
                      manual_masks={selection: {'box': [.1, .2, .6, .7]}},
                      local={selection: {'exposure': .18, 'feather': .5}})
        targets = [dict(id='photo', params=params)]
        action = dict(id='photo', preset='rich', adjustments=[], operations=[])
        plan = dict(reply='风格预览', selection='none', actions=[action])
        styled = validate_plan(plan, targets, engine)['changes'][0]['params']
        for name in ['crop', 'rotation', 'face_light', 'manual_masks', 'local']:
            self.assertEqual(styled[name], params[name])
        self.assertNotEqual(styled['contrast'], params['contrast'])

        plan['actions'] = []
        plan['variants'] = [dict(action, title='风格预览')]
        self.assertEqual(validate_plan(plan, targets, engine)['variants'][0]['params'], styled)

        plan['variants'] = []
        plan['actions'] = [dict(action, preset='keep', adjustments=[
            dict(parameter='face_light', mode='set', value=.2)])]
        self.assertEqual(validate_plan(plan, targets, engine)['changes'][0]['params']['face_light'], .2)

        analysis.face_light_mask.fill(0)
        rejected = validate_plan(plan, targets, engine)['changes'][0]
        self.assertEqual(rejected['params']['face_light'], .35)
        self.assertIn('没有识别到可单独补光的脸', rejected['notes'][0])

    def test_small_face_crop_maps_back_once_and_rejects_other_faces(self):
        from masks_v2 import _FACE_OVAL, _refine_face_landmarks
        image = Image.new('RGB', (400, 300))
        calls = []
        def points(x, y):
            return np.tile([x, y], (478, 1))

        def detect(view):
            calls.append(view.size)
            if len(calls) <= 2:
                return []
            x, y = view.width // 2, view.height // 2
            side_profile = points(x, y)
            side_profile[1] = [x - 23, y + 5]
            side_profile[_FACE_OVAL[0]] = [x - 17, y - 15]
            side_profile[_FACE_OVAL[1]] = [x + 17, y + 15]
            return [points(0, 0), side_profile]

        box = (.1, .1, .2, .2)
        found = _refine_face_landmarks(image, detect, [box, box])
        self.assertEqual(len(calls), 3)
        self.assertEqual(len(found), 1)
        np.testing.assert_allclose(found[0][_FACE_OVAL].mean(axis=0), [60, 45], atol=1)

    def test_apply_operations_supports_hsl_and_new_parameters(self):
        img = _color_blocks()
        an = _StubAnalysis(img)
        ops = [
            dict(parameter='clarity', mode='set', value=0.4),
            dict(parameter='hsl_green_s', mode='set', value=-0.3),
            dict(parameter='hsl_blue_l', mode='set', value=-0.2),
            dict(parameter='face_light', mode='set', value=0.5),
            dict(parameter='skin_deyellow', mode='set', value=0.6),
            dict(parameter='midtone_chroma', mode='set', value=8.0),
        ]
        p, notes = apply_operations(neutral(), ops, an)
        self.assertAlmostEqual(p['clarity'], 0.4)
        self.assertAlmostEqual(p['hsl']['green']['s'], -0.3)
        self.assertAlmostEqual(p['hsl']['blue']['l'], -0.2)
        self.assertAlmostEqual(p['face_light'], 0.5)
        self.assertAlmostEqual(p['skin_deyellow'], 0.6)
        self.assertAlmostEqual(p['midtone_chroma'], 8.0)
        self.assertEqual(len(notes), 6)

    def test_subject_and_background_local_goals_and_compare_include_skin(self):
        import tuning
        arr = np.full((80, 80, 3), [135, 135, 135], np.uint8)
        arr[:, :40] = [155, 130, 82]
        img = Image.fromarray(arr)
        skin = np.zeros((80, 80), np.float64); skin[:, :40] = 1.0
        an = _StubAnalysis(img, skin=skin)
        an.subject = skin.copy()
        an.background = 1.0 - an.subject
        an.subject_summary = lambda: dict(area=0.5, confidence=1.0, available=True)
        p, notes, unmet = tuning.apply_goals(
            neutral(),
            [dict(metric='brightness', region='background', direction='down', level='slight')],
            an,
        )
        self.assertFalse(unmet, unmet)
        self.assertLess(p['local']['background']['exposure'], 0)
        measured = tuning.compare(an, neutral(), an, p)
        self.assertIn('background', measured)
        self.assertIn('subject', measured)
        self.assertIn('skin', measured)
        self.assertLess(measured['background']['brightness'], -2.0)

    def test_classify_batch_fit_flags_night_vs_day_mismatch(self):
        from smart import classify_batch_fit
        day_img = Image.fromarray(np.full((64, 64, 3), [165, 165, 165], np.uint8))
        same_day = Image.fromarray(np.full((64, 64, 3), [145, 145, 145], np.uint8))
        night_img = Image.fromarray(np.full((64, 64, 3), [25, 25, 30], np.uint8))
        src = _StubAnalysis(day_img)
        t_same = _StubAnalysis(same_day)
        t_night = _StubAnalysis(night_img)
        out = classify_batch_fit(src, [('same', t_same), ('night', t_night)])
        self.assertTrue(out[0]['fit'])
        self.assertFalse(out[1]['fit'])
        self.assertIn('光线', out[1]['reason'])


if __name__ == '__main__':
    unittest.main()
