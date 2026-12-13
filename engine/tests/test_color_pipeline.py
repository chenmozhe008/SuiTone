from hashlib import sha256
import json
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from cube_store import import_cube, list_cubes, resolve_cube
from grade import (bradford_matrix, color_density_lab, linear_balance, grade_array, rgb2lab, lab2rgb, _lin, _M)
from lut import base_lut, read_cube, write_cube, tetrahedral
from render import render_full
from service import parameters
from smart import neutral, suggest


def context(rgb):
    mask = np.zeros(rgb.shape[:2], dtype=rgb.dtype)
    image = Image.fromarray(np.rint(rgb*255).astype(np.uint8))
    return SimpleNamespace(image=image, rgb=rgb, lab=rgb2lab(rgb), water=mask, sky=mask, skin=mask,
                           land=mask, person=mask, dehazed=None)


class ColorPipelineTests(unittest.TestCase):
    def test_old_project_with_no_version_matches_old_lab_pixels(self):
        rgb = np.random.default_rng(42).uniform(.2, .7, (42, 55, 3))
        ctx = context(rgb)
        old = neutral()
        for field in ('white_balance_version', 'color_density', 'highlight_roll_off', 'lut_id','lut_strength'):
            old.pop(field)
        old.update(temperature=.42, tint=-.21)
        old = parameters(old)
        self.assertEqual(old['white_balance_version'], 1)
        result = grade_array(ctx.image, analysis=ctx, **old)
        lab = rgb2lab(rgb)
        mid = .3+.7*np.clip(1-np.abs(lab[...,0]-50)/50,0,1)
        lab[...,1] += -.21*7*mid
        lab[...,2] += .42*10*mid
        reference = lab2rgb(lab)
        np.testing.assert_array_equal(np.rint(result*65535), np.rint(reference*65535))
        cold = grade_array(ctx.image, analysis=ctx, **dict(old, white_balance_version=2))
        self.assertGreater(np.mean(np.abs(cold-result)), .002)
        neutral_old = grade_array(ctx.image, analysis=ctx, **neutral())
        neutral_new = grade_array(ctx.image, analysis=ctx, **dict(neutral(),white_balance_version=2))
        np.testing.assert_array_equal(neutral_old,neutral_new)

    def test_bradford_whitepoints_and_tint_preserve_linear_luminance(self):
        for temp, target in ((1,[.96422,1,.82521]), (-1,[.95256,1,1.41410])):
            np.testing.assert_allclose(_M @ bradford_matrix(temp,0) @ np.ones(3), target, atol=1e-10)
        for temp in (-2.5, 0, 2.5):
            for tint in (-2.5, .32, 2.5):
                xyz = _M @ bradford_matrix(temp, tint) @ np.ones(3)
                self.assertAlmostEqual(xyz[1], 1)
        samples = np.array([[[0.,0.,0.],[.2,.2,.2],[.5,.5,.5]]])
        rgb = linear_balance(samples,0,.5,0,0,0)
        self.assertEqual(rgb[0,0].sum(),0)
        self.assertGreater(rgb[0,1,0], rgb[0,1,1])
        self.assertGreater(rgb[0,1,2], rgb[0,1,1])
        ratios = _lin(rgb)[0,1:]/_lin(samples)[0,1:]
        np.testing.assert_allclose(ratios[0],ratios[1],atol=.00001)

    def test_filmic_preserves_highlight_steps_and_color_ratios(self):
        ramp = np.linspace(.2,1,1024)[None,:,None] * np.array([1.,.8,.5])
        hard = linear_balance(ramp, 0, 0, 1., 0., 0.)
        soft = linear_balance(ramp, 0, 0, 1., .7, 0.)
        self.assertGreater((hard[...,0] > .9999).sum(), 200)
        self.assertTrue(np.all(np.diff(soft[0,:,0]) > 0))
        np.testing.assert_allclose(soft[:,:120], hard[:,:120], atol=1e-6)
        balanced = _lin(soft)
        np.testing.assert_allclose(balanced[...,0]/balanced[...,1],
                                   _lin(ramp)[...,0]/_lin(ramp)[...,1],atol=.00001)
        self.assertGreater(len(np.unique(np.rint(soft[0,-200:,0]*65535))), 160)

    def test_pigment_protects_gray_and_restrains_extreme_chroma(self):
        raw = np.array([[[50.,0.,0.], [50.,2.,1.], [54.,89.,43.], [55.,0.,-49.], [65.,14.,20.]]])
        out = color_density_lab(raw, .9)
        np.testing.assert_array_equal(raw[:,:2],out[:,:2])
        self.assertLess(out[0,2,0],50.)
        self.assertLess(out[0,2,1],89.)
        self.assertGreater(out[0,4,0],64.)
        self.assertAlmostEqual(out[0,2,1]/out[0,2,2],89/43)
        self.assertTrue(np.isfinite(out).all())

    def test_schema_rejects_malformed_ids_and_values(self):
        for key, value in [('lut_id','/etc/path.cube'),('lut_id',None),('lut_id','A'*64),
                           ('lut_strength',np.nan),('white_balance_version',True),('white_balance_version',3),
                           ('white_balance_version',1.4),('color_density',-1),('highlight_roll_off',1.0001)]:
            with self.subTest(key=key,value=value),self.assertRaises(ValueError):
                parameters({key:value})

    def test_persistent_cube_is_independent_of_source_and_fails_closed_on_tampering(self):
        with TemporaryDirectory() as tmp,patch.dict(os.environ,HOME=tmp):
            source = Path(tmp)/'晨光.cube'
            axes = np.stack(np.meshgrid(*[[0.,1.]]*3,indexing='ij'),-1)
            write_cube(axes[...,::-1], source)
            original = source.read_bytes()
            item = import_cube(str(source))
            self.assertEqual(item['id'],sha256(original).hexdigest())
            self.assertEqual(item['name'],'晨光')
            self.assertEqual(import_cube(str(source)),item)
            self.assertEqual(list_cubes(),[item])
            source.unlink()
            np.testing.assert_array_equal(resolve_cube(item['id']).table, axes[...,::-1])
            path = Path(tmp)/'Library/Application Support/SuiTone/LUTs'/(item['id']+'.cube')
            old = path.stat()
            path.write_bytes(original.replace(b'1',b'0',1))
            os.utime(path,ns=(old.st_atime_ns,old.st_mtime_ns))
            with self.assertRaises(ValueError): resolve_cube(item['id'])
            path.unlink()
            path.symlink_to(Path(tmp)/'missing.cube')
            with self.assertRaises(ValueError): resolve_cube(item['id'])
            with self.assertRaises(ValueError): import_cube(str(path))
            source.write_bytes(b'bad data')
            with self.assertRaises(ValueError): import_cube(str(source))
            self.assertEqual(source.read_bytes(),b'bad data')
            self.assertEqual(list_cubes(),[])

    def test_cube_in_preview_and_banded_16bit_and_sidecar(self):
        with TemporaryDirectory() as tmp,patch.dict(os.environ,HOME=tmp):
            source = Path(tmp)/'inverse.cube'
            grid = np.stack(np.meshgrid(*[[0.,1.]]*3,indexing='ij'),-1)
            write_cube(grid[...,::-1],source)
            item = import_cube(str(source))
            p = dict(neutral(), lut_id=item['id'], lut_strength=.65,
                     white_balance_version=2, temperature=.1, color_density=.22,
                     highlight_roll_off=.4, tint=.04, exposure=.2)
            rgb = np.random.default_rng(2).uniform(.23,.70,(120,64,3)).astype('f4')
            ctx = context(rgb)
            full = grade_array(ctx.image, analysis=ctx, **p)
            plain = grade_array(ctx.image, analysis=ctx, **dict(p,lut_strength=0.))
            np.testing.assert_allclose(full, plain*.35+plain[...,::-1]*.65,atol=1e-5)
            disabled = grade_array(ctx.image,analysis=ctx,**dict(p,enabled={**p['enabled'],'color':False}))
            reference = grade_array(ctx.image,analysis=ctx,**dict(neutral(),exposure=.2,highlight_roll_off=.4))
            np.testing.assert_array_equal(disabled,reference)
            result = render_full(ctx.image, p, ctx, pixels=rgb, depth=16, band=19)
            np.testing.assert_allclose(result,np.rint(full*65535),atol=1)
            self.assertGreater(len(np.unique(result[...,1])),1000)
            exported = Path(tmp)/'export.cube'
            write_cube(base_lut(p), exported)
            replay = tetrahedral(read_cube(exported), rgb)
            np.testing.assert_allclose(replay,full,atol=.004)
            self.assertTrue(np.isfinite(replay).all())

    def test_public_photo_variants(self):
        src = os.environ.get('SUITONE_PHASE1_PUBLIC')
        dst = os.environ.get('SUITONE_PHASE2_PROOFS')
        if not (src and dst): return
        from analysis import Analysis
        from grade import grade
        source = Path(src)
        digest = sha256(source.read_bytes()).hexdigest()
        folder = Path(dst)
        with Image.open(source) as photo:
            image = photo.convert('RGB')
        ctx = Analysis(image)
        metrics = {}
        selected = ['neutral_editorial_skin','linen_portrait','event_conference','daylight_200','portrait_open_shade']
        for name in selected:
            params = suggest(ctx, name)['params']
            result = grade(image,analysis=ctx,**params)
            result.save(folder/(name+'.png'))
            data = np.asarray(result, dtype=np.float64)
            raw = np.asarray(image, dtype=np.float64)
            self.assertTrue(np.isfinite(data).all())
            clipped = np.min(data,axis=2)>=254
            initial = np.min(raw,axis=2)>=254
            newly = (clipped & ~initial).mean()
            delta = np.mean(np.abs(data-raw))
            self.assertLess(newly,.03)
            self.assertGreater(delta,1.)
            skin = ctx.skin>.70
            metrics[name] = dict(new_white_fraction=float(newly), mean_delta=float(delta),
                                 clipped_channels=float((data>=254).mean()),
                                 skin_pixels=int(skin.sum()),
                                 mean_skin_delta=(np.round((data[skin]-raw[skin]).mean(axis=0),2).tolist()
                                                  if np.any(skin) else None))
        self.assertEqual(sha256(source.read_bytes()).hexdigest(),digest)
        (folder/'astro-metrics.json').write_text(json.dumps(dict(source=digest,results=metrics),indent=2))
