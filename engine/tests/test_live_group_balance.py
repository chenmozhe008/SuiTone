from io import BytesIO
from pathlib import Path
import sys
import unittest
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from photo_live_render import _balance_group_faces, _refine_group_landmarks, _scene_map, make_renderer


def scene():
    h,w=360,600
    frame=np.full((h,w,3),[38,62,88],dtype=np.uint8)
    faces=[]
    for i,x in enumerate((60,230,400)):
        y=75
        faces.append(dict(box=[x/w,y/h,(x+128)/w,(y+176)/h],
                          eyes_box=[(x+22)/w,(y+54)/h,(x+105)/w,(y+73)/h],focus=116))
        frame[y:y+176,x:x+128]=([123,87,70] if i==0 else [205,157,125] if i==1 else [92,64,49])
        frame[y+84:y+119,x:x+128]=([173,128,106] if i==0 else [205,157,125] if i==1 else [92,64,49])
    frame[170:178,116:132]=[255,252,241]  # warm bright LED, inside a face box
    frame[190:202,100:111]=[123,87,70]  # shadow test region
    frame[260:320,45:210]=[123,87,70]  # matching clothing outside face box
    return frame,faces


class LiveGroupBalanceTests(unittest.TestCase):
    def test_only_reliable_shaded_face_changes(self):
        original,faces=scene()
        balanced=_balance_group_faces(original,original,faces,1.0,(600,360))
        active=np.any(balanced!=original,axis=2)
        self.assertTrue(active[180:219,90:160].any())
        self.assertFalse(active[:,220:].any())  # bright reference and uniformly dark face unchanged
        self.assertFalse(active[251:,:].any())  # skin-colored clothing not part of operation
        self.assertFalse(active[:75,:].any())
        self.assertFalse(active[170:178,116:132].any())  # preserve brightest pixels
        self.assertTrue(np.all(balanced[active]>=original[active]))
        self.assertLessEqual(int((balanced.astype(int)-original).max()),15)
        mid=_balance_group_faces(original,original,faces,.4,(600,360))
        self.assertLess(np.abs(mid.astype(int)-original).sum(),np.abs(balanced.astype(int)-original).sum())

    def test_zero_one_bad_or_tiny_faces_are_not_edited(self):
        original,faces=scene()
        for b in ([],faces[:1],[faces[0],dict(faces[1],focus=4)], [faces[0],dict(faces[1],eyes_box=None)]):
            self.assertTrue(np.array_equal(_balance_group_faces(original,original,b,1,(600,360)),original))
        self.assertTrue(np.array_equal(_balance_group_faces(original,original,faces,1,(105,80)),original))
        self.assertTrue(np.array_equal(_balance_group_faces(original,original,faces,0,(600,360)),original))

    def test_pair_classification_and_bounded_roi(self):
        from unittest.mock import patch
        original,faces=scene()
        coarse=[{k:v for k,v in face.items() if k!='eyes_box'} for face in faces[:2]]
        self.assertEqual(_scene_map(dict(scene='portrait',faces=coarse),1.55),'group')
        self.assertEqual(_scene_map(dict(scene='stage',faces=coarse),1.55),'stage')
        fake=dict(box=[.215,.215,.785,.785],eyes_box=[.33,.4,.66,.46])
        with patch('cull._faces',return_value=([fake],True)):
            refined=_refine_group_landmarks(Image.fromarray(original),coarse)
        self.assertTrue(all('eyes_box' in f for f in refined))
        with patch('cull._faces',return_value=([fake,fake],True)):
            uncertain=_refine_group_landmarks(Image.fromarray(original),coarse)
        self.assertEqual(uncertain,coarse)

    def test_group_recipe_reaches_the_rendered_image(self):
        original,faces=scene()
        with TemporaryDirectory() as d:
            src=Path(d)/'fixture.png'; Image.fromarray(original).save(src)
            def render(scene_name):
                return make_renderer(classify=lambda *_,**__:dict(scene=scene_name,faces=faces,eyes_checked=True))
            process=render('group')
            before=process(src,dict(group=dict(group_face_balance=0)))
            after=process(src,dict(group=dict(group_face_balance=1)))
            self.assertEqual(after.scene,'group')
            b=np.array(Image.open(BytesIO(before.content)))
            a=np.array(Image.open(BytesIO(after.content)))
            self.assertGreater(a[180:219,90:160].mean(),b[180:219,90:160].mean()+.9)
            self.assertTrue(np.array_equal(a[:,280:],b[:,280:]))
            no_group=render('venue')
            self.assertEqual(no_group(src,{'venue':{'group_face_balance':1}}).content,
                             no_group(src,{'venue':{}}).content)
            self.assertTrue(np.array_equal(np.asarray(Image.open(src)),original))
