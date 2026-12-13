"""从「原图 → 调好的图」学一个 3D LUT（.cube），给达芬奇/剪映/PS 一键套用。

原理：把成对像素按原图颜色落进 33³ 的格子，每格取调后颜色的平均；没样本的格子
用相邻格子逐步扩散补齐，最后轻微平滑。LUT 只能表达「同一个颜色 → 同一个颜色」，
所以分区（水和天颜色接近却调法不同）、去雾这类空间操作只能近似；报告里给出误差。
用法：
  python lut.py fit  out.cube  原图1 调后1 [原图2 调后2 ...]
  python lut.py apply in.cube 图片 输出
"""
from dataclasses import dataclass
from io import StringIO
import math
import re
import sys
import numpy as np
from PIL import Image

N=33
def base_lut(params):
    """把可移植的全局颜色变化烘焙到 33³。跳过根据空间或内容分析决定的节点。"""
    from types import SimpleNamespace
    from grade import grade_array, rgb2lab

    grid = np.stack(np.meshgrid(*[np.linspace(0, 1, N)]*3, indexing='ij'), -1)
    rgb = grid.reshape(-1, N, 3)
    lab = rgb2lab(rgb)
    # 对比节点只保留全局曲线，不对相邻格点做局部增强。
    enabled = {**params.get('enabled', {}), 'dehaze': False, 'levels': False, 'water': False,
               'sky': False, 'land': False, 'match': False, 'portrait': False}
    mask = np.zeros(rgb.shape[:2], dtype=rgb.dtype)
    context = SimpleNamespace(rgb=rgb, lab=lab, global_fields=True, water=mask, sky=mask,
                              sky_blurred=mask, global_curve_only=True, level_points=[(0., 1.)]*3)
    p = dict(params, enabled=enabled, auto_dehaze=False, dehaze_amt=0., texture=0.,
             regions={}, local={}, skin_match=None, sharpen_amount=0., clarity=0.)
    return grade_array(None, analysis=context, **p).reshape(grid.shape)


def _pairs(src,dst,long=1200):
    a=Image.open(src).convert('RGB'); b=Image.open(dst).convert('RGB')
    if a.size!=b.size: a=a.resize(b.size,Image.LANCZOS)
    s=long/max(b.size)
    if s<1: a=a.resize((int(a.width*s),int(a.height*s)),Image.BOX); b=b.resize(a.size,Image.BOX)
    return np.asarray(a,np.float64).reshape(-1,3)/255, np.asarray(b,np.float64).reshape(-1,3)/255
def fit(pairs):
    S=np.zeros((N,N,N,3)); C=np.zeros((N,N,N))
    for x,y in pairs:
        i=np.clip(np.rint(x*(N-1)).astype(int),0,N-1)
        np.add.at(S,(i[:,0],i[:,1],i[:,2]),y); np.add.at(C,(i[:,0],i[:,1],i[:,2]),1)
    filled=C>=3; L=np.where(filled[...,None],S/np.maximum(C,1)[...,None],0)
    g=np.stack(np.meshgrid(*[np.linspace(0,1,N)]*3,indexing='ij'),-1)
    # empty cells: start from identity offset of nearest filled neighbours (diffuse the *offset*, not the colour)
    off=np.where(filled[...,None],L-g,0.0); known=filled.copy()
    for _ in range(200):
        if known.all(): break
        acc=np.zeros_like(off); cnt=np.zeros(known.shape)
        for ax in range(3):
            for d in (1,-1):
                acc+=np.roll(off*known[...,None],d,ax); cnt+=np.roll(known,d,ax)
        new=(~known)&(cnt>0); off[new]=acc[new]/cnt[new][:,None]; known|=new
    # light smoothing of the offset field (keeps transitions free of steps)
    for _ in range(2):
        sm=off.copy()
        for ax in range(3): sm+=np.roll(off,1,ax)+np.roll(off,-1,ax)
        off=sm/7
    return np.clip(g+off,0,1), filled.mean()
@dataclass(frozen=True, eq=False)
class Cube:
    size: int
    domain_min: tuple
    domain_max: tuple
    table: np.ndarray
    title: str | None = None

    @property
    def shape(self):
        return self.table.shape

    def __array__(self, dtype=None, copy=None):
        return np.array(self.table, dtype=dtype, copy=True) if copy else np.asarray(self.table, dtype=dtype)


_MAX_CUBE_BYTES = 16 * 1024 * 1024
_MAX_SAMPLE = float(np.finfo(np.float32).max)  # 调色和分带渲染包含 32 位浮点路径。
_DECIMAL = re.compile(r'[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\Z')


def _triple(words, line):
    if len(words) != 3 or any(not _DECIMAL.fullmatch(w) for w in words):
        raise ValueError(f'.cube 第 {line} 行应为 3 个十进制数')
    result = tuple(float(w) for w in words)
    if not all(math.isfinite(v) and abs(v) <= _MAX_SAMPLE for v in result):
        raise ValueError(f'.cube 第 {line} 行含非有限数值，或超出浮点范围')
    return result


def _domain(low, high):
    if len(low) != 3 or len(high) != 3 or any(
            not math.isfinite(a) or not math.isfinite(b) or max(abs(a),abs(b)) > _MAX_SAMPLE or b <= a or not math.isfinite(b-a)
            for a, b in zip(low, high)):
        raise ValueError('.cube 颜色域上限必须大于下限')


def parse_cube(data: bytes) -> Cube:
    """Parse a 3D-only .cube. File order is red fastest; internal indexing is [r,g,b]."""
    if not isinstance(data, bytes) or not data or len(data) > _MAX_CUBE_BYTES:
        raise ValueError('.cube 文件为空或大于 16 MiB')
    try:
        decoded = data.decode('utf-8-sig')
    except UnicodeDecodeError as exc:
        raise ValueError('.cube 应为 UTF-8 文本') from exc
    size = count = 0
    table = None
    title = None
    low, high = (0.,)*3, (1.,)*3
    seen = set()
    headers = {'TITLE', 'LUT_3D_SIZE', 'DOMAIN_MIN', 'DOMAIN_MAX', 'LUT_3D_INPUT_RANGE'}
    for i, raw in enumerate(StringIO(decoded, newline=None), 1):
        raw = raw.strip()
        if not raw or raw.startswith('#'):
            continue
        words = raw.split('#', 1)[0].split()
        key = words[0]
        if key in headers:
            if count or key in seen:
                raise ValueError(f'.cube 第 {i} 行的头部重复或在颜色数据之后')
            # Resolve 的两端点与 Iridas 的三通道上下限等价；不能让后一条悄悄覆盖前一条。
            if ((key == 'LUT_3D_INPUT_RANGE' and seen.intersection({'DOMAIN_MIN', 'DOMAIN_MAX'})) or
                    (key in ('DOMAIN_MIN', 'DOMAIN_MAX') and 'LUT_3D_INPUT_RANGE' in seen)):
                raise ValueError('.cube 不能混合两种输入范围声明')
            seen.add(key)
            if key == 'TITLE':
                match = re.fullmatch(r'TITLE\s+"([^"\\\x00-\x1f]*)"\s*(?:#.*)?', raw)
                if not match:
                    raise ValueError(f'.cube 第 {i} 行需要带双引号的标题')
                title = match[1]
            elif key == 'LUT_3D_SIZE':
                if len(words) != 2 or not re.fullmatch(r'[0-9]{1,2}', words[1]):
                    raise ValueError('.cube 需要合法三维尺寸')
                size = int(words[1])
                if not 2 <= size <= 65:
                    raise ValueError('.cube 三维尺寸须为 2–65')
                table = np.empty((size**3, 3), dtype=np.float64)
            elif key == 'LUT_3D_INPUT_RANGE':
                if len(words) != 3:
                    raise ValueError('.cube 输入范围需要两个端点')
                start, end, _ = _triple([*words[1:], '0'], i)
                low, high = (start,) * 3, (end,) * 3
            elif key == 'DOMAIN_MIN':
                low = _triple(words[1:], i)
            else:
                high = _triple(words[1:], i)
        else:
            if not size or count >= size**3:
                raise ValueError(f'.cube 第 {i} 行无有效三维尺寸或数据行过多')
            table[count] = _triple(words, i)
            count += 1
    if not size or count != size**3:
        raise ValueError('.cube 颜色数据行数与三维尺寸不符')
    _domain(low, high)
    table = table.reshape(size, size, size, 3).transpose(2, 1, 0, 3)
    table.setflags(write=False)
    return Cube(size, low, high, table, title)


def _check_table(table):
    n = table.shape[0] if table.ndim == 4 else 0
    if not 2 <= n <= 65 or table.shape != (n,n,n,3) or not np.isfinite(table).all() or np.any(np.abs(table) > _MAX_SAMPLE):
        raise ValueError('3D LUT 的网格或数值不正确')
    return n


def write_cube(L,path,title=None):
    cube = L if isinstance(L, Cube) else None
    table = np.asarray(L, dtype=np.float64)
    n = _check_table(table)
    low, high = (cube.domain_min, cube.domain_max) if cube else ((0.,)*3, (1.,)*3)
    _domain(low, high)
    if title is None:
        title = cube.title if cube else 'photo-edit'
    if title is not None and not re.fullmatch(r'[^"\\\x00-\x1f]*', title):
        raise ValueError('.cube 标题含无效字符')
    with open(path,'w', encoding='utf-8', newline='\n') as f:
        if title is not None:
            f.write(f'TITLE "{title}"\n')
        f.write(f'LUT_3D_SIZE {n}\n')
        for label, value in (('DOMAIN_MIN', low), ('DOMAIN_MAX', high)):
            f.write(label + ' ' + ' '.join(format(x, '.17g') for x in value) + '\n')
        # Seventeen significant digits preserve float64; shorten to preserve the 16 MiB limit
        # even for a worst-case 65³ table with signed, scientific-notation values.
        precision = '.17g' if n <= 60 else '.12g'
        for b in range(n):
            for g in range(n):
                f.writelines(' '.join(format(x, precision) for x in row)+'\n' for row in table[:,g,b])


def read_cube(path):
    with open(path, 'rb') as handle:
        return parse_cube(handle.read(_MAX_CUBE_BYTES + 1))


def tetrahedral(cube: Cube, rgb):
    """Select the four vertices by descending fractional R/G/B, treating RGB as normalized."""
    rgb = np.asarray(rgb)
    if rgb.ndim < 1 or rgb.shape[-1] != 3 or rgb.dtype not in (np.float32, np.float64):
        raise ValueError('LUT 输入应为浮点 RGB')
    if cube.table.shape != (cube.size,)*3 + (3,):
        raise ValueError('LUT 网格尺寸不正确')
    low, high = np.asarray(cube.domain_min), np.asarray(cube.domain_max)
    _domain(low, high)
    out = np.empty(rgb.shape, dtype=rgb.dtype)
    dst = out.reshape(-1,3)
    # .flat slice also bounds memory for non-contiguous image/strip views.
    for start in range(0, len(dst), 32768):
        stop = min(start+32768, len(dst))
        block = rgb.flat[start*3:stop*3].reshape(-1,3)
        if not np.isfinite(block).all():
            raise ValueError('LUT 输入含非有限数值')
        pos = (np.clip(block, low, high)-low)/(high-low)*(cube.size-1)
        idx = np.minimum(pos.astype(np.intp), cube.size-2)
        frac = pos-idx
        order = np.argsort(-frac, axis=1, kind='stable')
        weights = np.take_along_axis(frac, order, axis=1)
        # Increments walk 000 -> largest axis -> largest+middle -> 111.
        row = np.arange(stop-start)
        base = tuple(idx.T)
        v0 = cube.table[base]
        nxt = idx.copy()
        nxt[row, order[:,0]] += 1
        v1 = cube.table[tuple(nxt.T)]
        nxt[row, order[:,1]] += 1
        v2 = cube.table[tuple(nxt.T)]
        v3 = cube.table[tuple((idx+1).T)]
        a,b,c = weights.T
        dst[start:stop] = ((1-a[:,None])*v0+(a-b)[:,None]*v1
                           +(b-c)[:,None]*v2+c[:,None]*v3)
    return out


def apply(L,img):
    if not isinstance(L, Cube):
        table = np.asarray(L, dtype=np.float64)
        L = Cube(_check_table(table), (0.,)*3, (1.,)*3, table)
    rgb = np.asarray(img.convert('RGB'), np.float64)/255
    return Image.fromarray((np.clip(tetrahedral(L, rgb),0,1)*255+0.5).astype(np.uint8))
if __name__=='__main__':
    if sys.argv[1]=='fit':
        ps=[_pairs(sys.argv[i],sys.argv[i+1]) for i in range(3,len(sys.argv),2)]
        L,cov=fit(ps); write_cube(L,sys.argv[2]); print(f'coverage {cov:.1%}')
    else:
        apply(read_cube(sys.argv[2]),Image.open(sys.argv[3])).save(sys.argv[4],quality=93)
