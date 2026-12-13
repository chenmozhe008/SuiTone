import sys
from pathlib import Path
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import cull
from cull_v2 import expression, scene_feature, similarity, similar_people, strong_quality_hints


class CullV2Tests(unittest.TestCase):
    def test_expression_not_inferred_for_side_or_unavailable(self):
        eyes=np.eye(4)
        smile=expression({"jawOpen":.24,"mouthSmileLeft":.62,"mouthSmileRight":.58},eyes,.09)
        speech=expression({"jawOpen":.77,"mouthSmileLeft":.05,"mouthSmileRight":.09},eyes,.09)
        self.assertIn("自然微笑",smile["tags"])
        self.assertIn("发言张嘴",speech["tags"])
        self.assertGreater(smile["score"],speech["score"])
        self.assertIsNone(expression({"jawOpen":.77},None,.1))
        eyes[0,2]=1.6
        self.assertIsNone(expression({"jawOpen":.77},eyes,.1))

    def test_color_and_structure_separate_false_burst(self):
        a=np.zeros((72,72,3),np.uint8)
        a[:,::3]=(220,35,26)
        same=a.copy()
        other=np.zeros_like(a);other[::3,:]=(28,60,215)
        x,y,z=map(scene_feature,[a,same,other])
        self.assertGreater(similarity(x,y),.99)
        self.assertLess(similarity(x,z),.86)
        rows=[dict(bits=[0]*256,time=i,scene_feature=f) for i,f in enumerate([x,y,z])]
        self.assertEqual(cull.groups(rows),[0,0,None])
        rows[1]["time"]=240
        self.assertEqual(cull.groups(rows),[None,None,None])

    def test_visual_hints_are_optional_and_faces_not_auto_rejected(self):
        uniform=np.ones((65,65),np.uint8)*8
        self.assertEqual(strong_quality_hints(uniform,[]),["画面几乎无细节"])
        self.assertEqual(strong_quality_hints(uniform,[{}]),[])
        with patch('masks_v2.vision_cull_signals',return_value=None),patch('cull._faces',return_value=([],False)):
            m=cull.analyze(Image.fromarray(uniform))
        self.assertEqual(len(m['scene_feature']),112)
        self.assertEqual(m['quality_hints'],["画面几乎无细节"])

    def test_people_groups_are_anonymous_and_do_not_merge_in_same_frame(self):
        a=[0.]*120;b=a.copy();a[3]=1;b[9]=1
        items=[{"faces":[{"appearance":a},{"appearance":a},{"appearance":b}]},
               {"faces":[{"appearance":b}]}]
        self.assertEqual(similar_people(items),[[{"photo":0,"face":2},{"photo":1,"face":0}]])
        self.assertEqual(similar_people([{'faces':[{'appearance':[None]}]}]),[])


if __name__ == "__main__":
    unittest.main()
