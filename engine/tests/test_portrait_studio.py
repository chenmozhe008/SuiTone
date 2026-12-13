import sys
from pathlib import Path
import unittest

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from portrait_studio import frequency_retouch, inverse_mls_similarity, retouch_zones, warp_subject


class PortraitStudioTests(unittest.TestCase):
    def test_skin_keeps_checkerboard_detail_and_background(self):
        yy,xx=np.mgrid[:97,:97]
        broad=5*np.sin(xx/8)+3*np.cos(yy/6)
        detail=((xx+yy)%2)*5-2.5
        src=np.stack([62.+broad+detail, np.full_like(broad,12), np.full_like(broad,19)],axis=-1)
        mask=np.zeros(xx.shape,np.float32)
        mask[6:-6,6:-6]=1
        dst=frequency_retouch(src,mask,.85,radius=2.)
        np.testing.assert_array_equal(dst[mask==0],src[mask==0])
        self.assertGreater(np.max(np.abs(dst[...,0]-src[...,0])),.4)
        old=np.diff(src[12:-12,12:-12,0],axis=1)
        new=np.diff(dst[12:-12,12:-12,0],axis=1)
        self.assertGreater(float(np.mean(np.abs(new)) / np.mean(np.abs(old))),.95)

    def test_retouch_localizes_teeth_shine_and_eye(self):
        src=np.full((40,50,3),62.,dtype=np.float64)
        src[...,1]=6;src[...,2]=15
        src[20:26,10:16,0]=86
        skin=np.zeros(src.shape[:2]);skin[20:26,10:16]=1
        teeth=np.zeros_like(skin);teeth[13:15,17:21]=1
        eye=np.zeros_like(skin);eye[6:8,13:17]=1
        dst=retouch_zones(src,dict(shine=skin,teeth=teeth,eye=eye),dict(shine=.7,teeth=.8,eye=.5))
        union=(skin+teeth+eye)>0
        np.testing.assert_array_equal(dst[~union],src[~union])
        self.assertLess(dst[23,13,0],src[23,13,0])
        self.assertLess(dst[14,19,2],src[14,19,2])
        self.assertGreater(dst[7,15,0],src[7,15,0])

    def test_mls_inverse_translation_and_control_points(self):
        p=np.array([[0.,0.],[20.,0.],[0.,20.],[20.,20.]])
        moved=p+[3,4]
        q=np.array([[1.,1.],[7.,9.],[20,19.],[23.,24.]])
        np.testing.assert_allclose(inverse_mls_similarity(p,moved,q),q-[3,4],atol=1e-10)

    def test_warp_has_exact_background_and_nonzero_subject_change(self):
        yy,xx=np.mgrid[:80,:100]
        a=np.stack([np.where(xx%7==0,255,0),np.uint8(2*yy),np.uint8(xx)],axis=-1).astype(np.uint8)
        mask=np.zeros((80,100),dtype=float);mask[18:61,29:76]=1
        orig=np.array([[38.,27.],[61.,27.],[37.,49.],[61.,50.]])
        new=orig.copy();new[:,0]+=[3,-4,3,-4]
        out=warp_subject(a,mask,orig,new)
        np.testing.assert_array_equal(out[mask==0],a[mask==0])
        np.testing.assert_array_equal(out[:,7],a[:,7])
        self.assertTrue(np.any(out[mask==1]!=a[mask==1]))

    def test_missing_zones_does_not_guess_features(self):
        lab=np.ones((24,24,3),np.float64)*35
        np.testing.assert_array_equal(retouch_zones(lab,{},dict(teeth=.8,eye=.6)),lab)
        with self.assertRaises(ValueError): retouch_zones(lab,{},{"unknown":1})


if __name__ == "__main__":
    unittest.main()
