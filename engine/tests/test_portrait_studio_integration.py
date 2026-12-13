"""Synthetic end-to-end proof, plus optional approved public image acceptance."""
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import portrait_studio
from masks_v2 import _FACE_OVAL


class PortraitStudioIntegrationTests(unittest.TestCase):
    def test_preview_writes_only_to_session_and_preserves_original(self):
        face=np.ones((478,2),np.float32)*60
        theta=np.linspace(0,2*np.pi,len(_FACE_OVAL),endpoint=False)
        face[_FACE_OVAL]=np.stack((64+31*np.cos(theta),62+34*np.sin(theta)),axis=1)
        y,x=np.mgrid[:130,:150]
        image=np.stack([174+13*np.sin(x/7)+((x+y)%2)*9,
                        115+8*np.sin(x/10),90+np.sin(x/7)*5],axis=-1).astype(np.uint8)
        with tempfile.TemporaryDirectory() as folder:
            home=Path(folder)
            src=home/"synthetic.png"
            Image.fromarray(image).save(src)
            before=src.read_bytes()
            class Engine:
                def render_full_png(self,*args): return dict(path=src)
            engine=Engine()
            engine.folder=home
            with patch('masks_v2.portrait_landmarks',return_value=[face]):
                result=portrait_studio.process(engine,dict(id='synthetic',zones={'smooth':.90}))
            output=Path(result["path"])
            with Image.open(output) as photo:
                actual=np.array(photo)
            self.assertEqual(before,src.read_bytes())
            self.assertEqual(output.parent,home)
            np.testing.assert_array_equal(actual[:18],image[:18])
            np.testing.assert_array_equal(actual[:,:15],image[:,:15])
            self.assertGreater(np.count_nonzero(np.any(actual!=image,axis=-1)),150)

    @unittest.skipUnless(os.getenv("SUITONE_PUBLIC_PORTRAIT"), "未指定用于验收的公开人像")
    def test_real_public_portrait(self):
        path=Path(os.environ["SUITONE_PUBLIC_PORTRAIT"])
        supplied=path.read_bytes()
        with tempfile.TemporaryDirectory() as folder:
            engine=SimpleNamespace(folder=Path(folder),render_full_png=lambda *args:{"path":str(path)})
            expected={"id":"public","zones":{"smooth":.64,"under_eye":.2},"shape":{"slim":.38}}
            result=portrait_studio.process(engine,expected)
            with Image.open(path) as reference, Image.open(result["path"]) as candidate:
                a,b=np.asarray(reference.convert("RGB")),np.asarray(candidate.convert("RGB"))
            self.assertEqual(a.shape,b.shape)
            self.assertEqual(path.read_bytes(),supplied)
            self.assertGreater(np.count_nonzero(np.any(a!=b,axis=-1)),100)
            # Guard the artificial remap region and frame perimeter independently from debug metadata.
            np.testing.assert_array_equal(a[:3],b[:3])
            np.testing.assert_array_equal(a[:,:3],b[:,:3])
            np.testing.assert_array_equal(a[:,-3:],b[:,-3:])
            output=os.getenv("SUITONE_PHASE3_EVIDENCE")
            if output:
                Image.fromarray(b).save(Path(output)/"phase3-public-portrait.png")
