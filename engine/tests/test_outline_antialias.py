import os
import sys
import unittest

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from service import antialiased_outline


class OutlineAntialiasTests(unittest.TestCase):
    """选区和区域轮廓的白线以前用二值膨胀画，边缘一圈台阶；改成距离场后要平滑过渡。"""

    @staticmethod
    def circle(radius=80, size=(300, 400)):
        inside = np.zeros(size, np.uint8)
        yy, xx = np.mgrid[0:size[0], 0:size[1]]
        inside[((yy - size[0] / 2) ** 2 + (xx - size[1] / 2) ** 2) < radius ** 2] = 1
        return inside

    def test_ring_edge_has_smooth_transition(self):
        rgba = antialiased_outline(self.circle(), 4, (0, 215, 230, 80))
        row = rgba[150, 280:296, 3].astype(int)
        # 台阶式的旧画法在这里只会出现 0 和 255；现在每一步都落在中间。
        steps = np.abs(np.diff(row))
        self.assertLessEqual(int(steps.max()), 130, f'透明度跳变太大：{row.tolist()}')

    def test_line_is_centered_on_the_boundary(self):
        # 半径 80 的圆，右边界在 x=280：白线应骑在边界上，两侧各占一半。
        rgba = antialiased_outline(self.circle(), 4, (0, 215, 230, 80))
        row = rgba[150, :, 3].astype(int)
        bright = [x for x, a in enumerate(row) if a > 200 and x > 240]  # 只看右边界这一条
        self.assertTrue(bright, '边界上没有白线')
        center = (min(bright) + max(bright)) / 2
        self.assertLessEqual(abs(center - 280), 2, f'白线中心偏离边界 {center - 280:+.1f}px')

    def test_far_away_pixels_stay_transparent(self):
        rgba = antialiased_outline(self.circle(), 4, (0, 215, 230, 80))
        self.assertEqual(int(rgba[10, 10, 3]), 0, '离选区很远的地方必须全透明')
        self.assertEqual(int(rgba[290, 390, 3]), 0)

    def test_outline_without_fill_keeps_photo_visible(self):
        rgba = antialiased_outline(self.circle(), 4)
        inside_alpha = int(rgba[150, 200, 3])
        self.assertEqual(inside_alpha, 0, '不带填充时，区域内部不该有任何颜色')

    def test_fill_fades_out_at_the_edge(self):
        rgba = antialiased_outline(self.circle(), 4, (0, 215, 230, 80))
        deep = rgba[150, 160]   # 圆心附近：填充全强度
        self.assertEqual(int(deep[3]), 80)
        just_outside = rgba[150, 282]  # 边界外：可以有黑描边，但不能是青色填充
        self.assertTrue(just_outside[0] == just_outside[1] == just_outside[2],
                        f'边界外混进了填充色：{tuple(just_outside)}')

    def test_transparent_fill_uses_straight_alpha(self):
        rgba = antialiased_outline(self.circle(), 4, (0, 215, 230, 80))
        self.assertEqual(tuple(rgba[150, 200]), (0, 215, 230, 80))


if __name__ == '__main__':
    unittest.main()

