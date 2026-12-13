import os
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image, ImageDraw

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import layer_workflow as work


class LayerWorkflowTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.generated = self.root / 'generated'
        self.generated.mkdir()
        self.engine = SimpleNamespace(generated_dir=self.generated, folder=self.root)
        bg = Image.new('RGBA', (48, 40), (40, 50, 60, 255))
        fg = Image.new('RGBA', bg.size)
        ImageDraw.Draw(fg).rectangle((12, 8, 23, 19), fill=(190, 130, 90, 255))
        self.bg = self.generated / 'bg.png'
        self.fg = self.generated / 'fg.png'
        bg.save(self.bg)
        fg.save(self.fg)

    def compose(self, *layers, shadow=False):
        result = work.compose(self.engine, {'layers': list(layers), 'shadow': shadow})
        with Image.open(result['path']) as picture:
            return picture.copy(), result['bounds']

    def test_soft_edges_do_not_make_the_handle_fill_the_frame(self):
        alpha = Image.new('L', (40,40))
        ImageDraw.Draw(alpha).rectangle((10,10,29,29), fill=225)
        alpha.putpixel((0,0), 1)
        self.assertEqual(work._bounds(alpha), [.25,.25,.75,.75])
        self.assertEqual(alpha.getpixel((0,0)), 1)
        hidden = {'path': str(self.bg), 'visible': False}
        foreground = {'path': str(self.fg)}
        lit, _ = self.compose(hidden, foreground, shadow=True)
        plain, _ = self.compose(foreground)
        self.assertEqual(lit.tobytes(), plain.tobytes())

    def test_only_foreground_connected_to_the_person_is_combined(self):
        person = np.zeros((100,100), dtype=np.float32)
        person[15:95, 15:60] = 1
        person[14,20] = .38
        foreground = person.copy()
        foreground[46:75,60:79] = 1
        foreground[55,79] = .61
        foreground[20:32,72:90] = 1
        matte = work._held_foreground(person, foreground)
        self.assertEqual(matte[65,70], 1)
        self.assertAlmostEqual(matte[14,20], .38)
        self.assertAlmostEqual(matte[55,79], .61)
        self.assertEqual(matte[25,76], 0)
        self.assertTrue(np.array_equal(work._held_foreground(person, np.ones_like(person)), person))
        self.assertTrue(np.array_equal(work._held_foreground(person, np.zeros_like(person)), person))
        self.assertTrue(np.array_equal(work._held_foreground(person, None), person))

    def test_translation_scaling_and_visibility(self):
        original, bounds = self.compose({'path': str(self.bg)}, {'path': str(self.fg)})
        moved, _ = self.compose({'path': str(self.bg)}, {'path': str(self.fg), 'x': .25})
        self.assertEqual(bounds[1], [.25, .2, .5, .5])
        self.assertEqual(original.getpixel((18, 13)), moved.getpixel((30, 13)))
        self.assertEqual(moved.getpixel((18, 13)), (40, 50, 60, 255))
        zoomed, _ = self.compose({'path': str(self.fg), 'scale': 2})
        self.assertEqual(zoomed.getpixel((18, 13)), (190, 130, 90, 255))
        self.assertGreater(zoomed.getpixel((8, 13))[3], 240)
        empty, _ = self.compose({'path': str(self.fg), 'visible': False})
        self.assertIsNone(empty.getchannel('A').getbbox())

    def test_shadow_is_local_and_grade_preserves_alpha_and_background(self):
        bg, fg = {'path': str(self.bg)}, {'path': str(self.fg)}
        original, _ = self.compose(bg, fg)
        shadow, _ = self.compose(bg, fg, shadow=True)
        self.assertLess(shadow.getpixel((18, 20))[0], original.getpixel((18, 20))[0])
        with patch('analysis.Analysis'), patch('grade.grade', return_value=Image.new('RGB', original.size, (225,150,120))) as grade:
            edited, _ = self.compose(bg, {**fg, 'params': {'exposure': .7}})
            grade.assert_called_once()
            self.assertEqual(edited.getpixel((18, 13)), (225,150,120,255))
            self.assertEqual(edited.getpixel((3, 4)), original.getpixel((3, 4)))
            cutout, _ = self.compose({**fg, 'params': {'exposure': .7}})
            self.assertEqual(cutout.getpixel((3, 4))[3], 0)

    def test_adopt_generated_keeps_alpha_and_replay_matches_rgb_preview(self):
        from service import Asset, Engine, replay_operations

        source = Asset('base', self.bg, self.bg, self.bg, self.bg, ())
        self.engine.asset = lambda key: source
        self.engine.assets = {}
        response = Engine.adopt_generated(self.engine, 'base', str(self.fg))
        with Image.open(response['stored']) as stored, Image.open(response['source']) as preview:
            self.assertEqual(stored.mode, 'RGBA')
            self.assertEqual(stored.getpixel((0, 0))[3], 0)
            self.assertEqual(preview.mode, 'RGB')
            self.assertEqual(preview.getpixel((0, 0)), (128, 128, 128))
            self.assertEqual(preview.getpixel((14, 11)), (190, 130, 90))
            replayed, _ = replay_operations(self.engine.assets[response['id']])
            self.assertEqual(replayed.tobytes(), preview.tobytes())

        original_rgb = self.generated / 'opaque-rgb.png'
        Image.new('RGB', (48, 40), (39, 66, 112)).save(original_rgb)
        response = Engine.adopt_generated(self.engine, 'base', str(original_rgb))
        with Image.open(response['stored']) as stored:
            self.assertEqual(stored.mode, 'RGB')
            self.assertEqual(stored.getpixel((0, 0)), (39, 66, 112))

    def test_path_and_canvas_checks(self):
        outside = self.root / 'outside.png'
        Image.new('RGBA', (48,40), 'white').save(outside)
        alias = self.generated / 'alias.png'
        alias.symlink_to(outside)
        small = self.generated / 'small.png'
        Image.new('RGBA', (6, 4), 'white').save(small)
        for path in (alias, outside):
            with self.assertRaises(ValueError):
                self.compose({'path': str(path)})
        nested = self.generated / 'nb3-layers-public'
        nested.mkdir()
        layer = nested / '0.png'
        Image.new('RGBA', (48, 40), 'white').save(layer)
        self.assertEqual(self.compose({'path': str(layer)})[0].getpixel((0,0)), (255,255,255,255))
        redirect = self.generated / 'nb3-layers-redirect'
        redirect.symlink_to(self.root, target_is_directory=True)
        with self.assertRaises(ValueError):
            self.compose({'path': str(redirect / outside.name)})
        with self.assertRaisesRegex(ValueError, '尺寸'):
            self.compose({'path': str(self.bg)}, {'path': str(small)})
        with self.assertRaises(ValueError):
            self.compose({'path': str(self.bg), 'scale': 0.1})

    def test_split_preserves_soft_mask_and_uses_binary_fill_mask(self):
        fake_model = self.root / 'lama'
        fake_model.touch()
        self.engine.render_full_png = lambda *args: {'path': str(self.bg)}
        alpha = np.zeros((40, 48), np.float32)
        alpha[5:20, 5:14] = .6
        alpha[5:20, 14] = .2
        def fill(image, *, mask, win):
            self.assertEqual(mask.getpixel((14,10)), 255)
            self.assertEqual(mask.getpixel((0,0)), 0)
            return Image.new('RGB', image.size, (12,13,14)), mask
        with patch('inpaint.MP', str(fake_model)), patch('inpaint.remove', side_effect=fill):
            with patch('masks_v2.vision_masks_and_faces', return_value=(None, alpha, None)):
                out = work.split(self.engine, {'id': 'asset'})
            with patch('masks_v2.vision_masks_and_faces', return_value=(None, None, None)):
                with self.assertRaisesRegex(ValueError, '没有识别到'):
                    work.split(self.engine, {'id': 'asset'})
        with Image.open(out['paths'][0]) as background, Image.open(out['paths'][1]) as subject:
            self.assertEqual(background.getpixel((14, 10)), (12,13,14,255))
            self.assertEqual(subject.getpixel((14, 10))[3], 51)
            self.assertEqual(subject.getpixel((0, 0))[3], 0)

    @unittest.skipUnless(os.environ.get('SUITONE_PHASE1_PUBLIC'), '需指定授权公开人像样片')
    def test_real_vision_lama_on_public_sample(self):
        sample = Path(os.environ['SUITONE_PHASE1_PUBLIC'])
        probe = self.root / 'portrait.png'
        with Image.open(sample) as frame:
            from PIL import ImageOps
            image = ImageOps.exif_transpose(frame).convert('RGB')
        image.thumbnail((1000, 1000), Image.Resampling.LANCZOS)
        image.save(probe)
        self.engine.render_full_png = lambda *args: {'path': str(probe)}
        out = work.split(self.engine, {'id': 'public-portrait'})
        with Image.open(out['paths'][0]) as background, Image.open(out['paths'][1]) as subject:
            alpha = np.asarray(subject.getchannel('A'))
            self.assertEqual(background.size, image.size)
            self.assertTrue(np.any((alpha > 5) & (alpha < 250)))
            self.assertTrue(np.any(alpha > 250))
            self.assertGreater(np.mean(np.abs(np.asarray(background.convert('RGB'), dtype=float) -
                                              np.asarray(image, dtype=float))[alpha > 250]), 2)
        moved, _ = self.compose({'path': out['paths'][0]}, {'path': out['paths'][1], 'x': .15})
        self.assertEqual(moved.size, image.size)
        # 只在固定的公开宇航员图上诊断手持头盔；不约束其他真实素材的空间位置。
        from hashlib import sha256
        if sha256(sample.read_bytes()).hexdigest() == '88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5':
            from masks_v2 import vision_masks_and_faces
            person, subject, _ = vision_masks_and_faces(image)
            self.assertGreater(int(alpha[425,400]), 240, '手持头盔未和宇航员一起分离')
            print('头盔中心：人像',person[425,400] if person is not None else '-',
                  '前景',subject[425,400] if subject is not None else '-',
                  '合成遮罩',alpha[425,400],
                  '区域比', np.mean(person>.5) if person is not None else '-',
                  np.mean(subject>.5) if subject is not None else '-')

        bg, fg = ({'path': p} for p in out['paths'])
        tuned = {**fg, 'params': {'exposure': .25, 'temperature': .1}}
        original, _ = self.compose(bg, fg)
        adjusted, _ = self.compose(bg, tuned)
        isolated, _ = self.compose(tuned)
        self.assertTrue(np.array_equal(np.asarray(isolated.getchannel('A')), alpha))
        self.assertGreater(np.count_nonzero(alpha == 0), 100)
        diff = np.any(np.asarray(original) != np.asarray(adjusted), axis=-1)
        altered_bg = np.count_nonzero(diff & (alpha == 0))
        altered_fg = np.count_nonzero(diff & (alpha > 250))
        print(f"公开样片：全透明区 {np.count_nonzero(alpha == 0)}，误改 {altered_bg}，主体变化 {altered_fg}，透明通道逐像素一致")
        self.assertEqual(altered_bg, 0)
        self.assertGreater(altered_fg, 100)
