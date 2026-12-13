from itertools import permutations
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np
from PIL import Image

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lut import Cube, apply, parse_cube, read_cube, tetrahedral, write_cube


class CubeInterpolationTests(unittest.TestCase):
    def test_red_first_and_vertices(self):
        rows = '\n'.join(f' {r} {g} {b} # sample' for b in range(2) for g in range(2) for r in range(2))
        cube = parse_cube(('\ufeff# header\r\nTITLE "test # one" # comment\r\n' +
                           'LUT_3D_SIZE 2\r\n' + rows).encode())
        self.assertEqual(cube.title, 'test # one')
        axis = np.stack(np.meshgrid(*[[0.,1.]]*3, indexing='ij'), -1)
        np.testing.assert_array_equal(cube.table, axis)
        np.testing.assert_array_equal(tetrahedral(cube, axis), axis)
        self.assertEqual(tetrahedral(cube, axis.astype('f4')).dtype, np.float32)

    def test_all_six_tetrahedra_and_not_trilinear(self):
        a = np.array([0, .02, .05, .19, .31, .59, .71, 1.]).reshape(2,2,2)
        cube = Cube(2, (0.,)*3, (1.,)*3, np.repeat(a[..., None], 3, axis=-1))
        points = np.array(list(permutations([.1, .4, .8])))
        # Vertices reached by descending fractional order.
        vertex_pairs = [(.02,.19),(.05,.19),(.02,.59),(.05,.71),(.31,.59),(.31,.71)]
        expected = np.array([.4*v1+.3*v2+.1 for v1,v2 in vertex_pairs])
        result = tetrahedral(cube, points)
        np.testing.assert_allclose(result[:,0], expected, atol=1e-15)
        trilinear = sum(a[index] * np.prod(np.where(index,points[0],1-points[0]))
                        for index in np.ndindex(2,2,2))
        self.assertGreater(abs(trilinear-result[0,0]), .01)

    def test_nonstandard_domain_boundaries_and_dtype(self):
        text = 'LUT_3D_SIZE 2\nDOMAIN_MIN 0.25 -1 0\nDOMAIN_MAX 0.75 1 10\n'
        text += '\n'.join(f'{r*2} {g*2} {b*2}' for b in range(2) for g in range(2) for r in range(2))
        cube = parse_cube(text.encode())
        points = np.array([[[0.,0.,1.],[1.,1.,0.]]], np.float32)[:,::-1]
        result = tetrahedral(cube, points)
        np.testing.assert_allclose(result, [[[2.,2.,0.],[0.,1.,.2]]], atol=1e-7)
        self.assertEqual(result.dtype, points.dtype)
        self.assertEqual(apply(cube, Image.new('RGB', (4,3))).size, (4,3))

    def test_resolve_input_range_is_not_ignored_or_mixed_with_other_domains(self):
        rows = '\n'.join(f'{r} {g} {b}' for b in range(2) for g in range(2) for r in range(2))
        size = 'LUT_3D_SIZE 2\n'
        interval = 'LUT_3D_INPUT_RANGE -1.0 1.0 # common three-channel range\n'
        cube = parse_cube((size+interval+rows).encode())
        value = tetrahedral(cube, np.array([[0.,1.,-1.]], dtype=np.float32))
        np.testing.assert_array_equal(value, [[.5,1.,0.]])
        for header in (interval+'DOMAIN_MIN -1 -1 -1\n', 'DOMAIN_MAX 1 1 1\n'+interval,
                       'LUT_3D_INPUT_RANGE 0\n', 'LUT_3D_INPUT_RANGE 1 .5\n',
                       'LUT_3D_INPUT_RANGE 0 1 2\n', interval*2):
            with self.subTest(header=header), self.assertRaises(ValueError):
                parse_cube((size+header+rows).encode())
        with self.assertRaises(ValueError):
            parse_cube((size+rows.replace('0', '1e100',1)).encode())

    def test_roundtrip_dynamic_size_and_path(self):
        table = np.random.default_rng(3).uniform(-.5,2., size=(4,4,4,3))
        cube = Cube(4, (-1.,)*3, (2.,)*3, table, '中性 # 风格')
        with TemporaryDirectory() as folder:
            path = Path(folder)/'roundtrip.cube'
            write_cube(cube, path)
            read = read_cube(path)
            self.assertEqual((read.size, read.title, read.domain_max), (4,cube.title,cube.domain_max))
            np.testing.assert_array_equal(np.asarray(read), table)
            write_cube(table, path)
            self.assertEqual(read_cube(path).shape, (4,4,4,3))

    def test_invalid_data_is_rejected(self):
        rows = '0 0 0\n'*8
        data = ['LUT_3D_SIZE 2\n'+rows+'0 0 0', 'LUT_3D_SIZE 2\n'+rows[:-6],
                'LUT_3D_SIZE 1\n'+rows, 'LUT_3D_SIZE 66\n'+rows,
                'LUT_1D_SIZE 2\n'+rows, 'LUT_3D_SIZE 2\nDOMAIN_MAX 1 0 1\n'+rows,
                'LUT_3D_SIZE 2\nDOMAIN_MIN 1e999 0 0\n'+rows,
                'LUT_3D_SIZE 2\n'+rows.replace('0', 'NaN', 1),
                'LUT_3D_SIZE 2\n'+rows.replace('0', '1_2', 1),
                'LUT_3D_SIZE 2\n'+rows+'TITLE "late"\n',
                'LUT_3D_SIZE 2\nLUT_3D_SIZE 2\n'+rows,
                'TITLE no-quotes\nLUT_3D_SIZE 2\n'+rows]
        for item in data:
            with self.subTest(item=item), self.assertRaises(ValueError):
                parse_cube(item.encode())
        with self.assertRaises(ValueError):
            parse_cube(b' '*(16*1024*1024+1))
