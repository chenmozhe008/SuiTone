"""区域可用性要看画面本身：太空照里的「地面」是把地球亮边认成了山。"""
import sys
import unittest
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from analysis import Analysis


LABELS = {0: 'wall', 1: 'mountain', 2: 'sky', 3: 'water',
          4: 'person', 5: 'grass', 6: 'sea', 7: 'land'}


def probabilities(shape, layers):
    """按 {类别: 覆盖区域} 造一张假的概率图，没点到的像素归 wall。"""
    h, w = shape
    p = np.zeros((len(LABELS), h, w), np.float32)
    p[0] = 1.
    for name, where in layers.items():
        index = next(i for i, label in LABELS.items() if label == name)
        p[(slice(None),) + where] = 0.
        p[(index,) + where] = 1.
    p /= p.sum(0)
    return p, LABELS


class RegionSceneTests(unittest.TestCase):
    def analyse(self, size, layers):
        image = Image.new('RGB', size, (128, 128, 128))
        p, labels = probabilities((size[1], size[0]), layers)
        return Analysis(image, probability_result=(p, labels))

    def test_space_photo_offers_no_ground(self):
        # 黑底当成墙，地球亮边当成山——真实的「2001 望向太空」就是这样。
        space = self.analyse((200, 120), {'mountain': (slice(0, 6), slice(120, 180))})
        summary = space.summary()
        self.assertGreater(space.indoor_share, .7)
        self.assertFalse(summary['land']['available'])
        self.assertFalse(summary['water']['available'])

    def test_real_landscape_keeps_sky_and_ground(self):
        photo = self.analyse((200, 120), {'sky': (slice(0, 50), slice(None)),
                                          'grass': (slice(70, 120), slice(None))})
        summary = photo.summary()
        self.assertLess(photo.indoor_share, .7)
        self.assertTrue(summary['sky']['available'])
        self.assertTrue(summary['land']['available'])

    def test_a_bit_of_wall_does_not_close_the_ground(self):
        # 墙面没占到七成：地面照旧给出来，别把正常的近景一起关掉。
        photo = self.analyse((200, 120), {'grass': (slice(80, 120), slice(None))})
        self.assertLess(photo.indoor_share, .7)
        self.assertTrue(photo.summary()['land']['available'])

    def test_person_is_never_gated_by_the_room(self):
        photo = self.analyse((200, 120), {'person': (slice(30, 110), slice(60, 140))})
        self.assertGreater(photo.indoor_share, .7)
        self.assertTrue(photo.summary()['person']['available'])

    def test_room_can_include_a_substantial_landscape_or_water(self):
        for region in ('grass', 'water'):
            with self.subTest(region=region):
                photo = self.analyse((200, 120), {region: (slice(20, 40), slice(20, 120))})
                self.assertGreater(photo.indoor_share, .7)
                self.assertTrue(photo.summary()['land' if region == 'grass' else 'water']['available'])


if __name__ == '__main__':
    unittest.main()
