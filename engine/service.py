"""仅监听 loopback 的常驻服务。照片不离开本机；HTTP 需要本次启动的随机凭证。"""
import argparse
from collections import OrderedDict
from copy import copy, deepcopy
from dataclasses import dataclass, field, replace
from datetime import datetime
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
import secrets
import sys
from threading import RLock, Thread
from time import perf_counter
from uuid import uuid4
import numpy as np
from PIL import Image
from analysis import Analysis
from grade import grade, grade_array, quantize, rgb2lab
from image_io import EXTENSIONS, load_image, load_pixels, save_new
from preview_cache import PreviewCache, source_digest, source_identity
import segmentation
from paths import ASSETS

EXPORT_MAX_WORKERS=2
EXPORT_BYTES_PER_PIXEL=60

DEFAULTS = dict(water=[54., -17., -7.], water_var=.6, dehaze_amt=1., sky_hue=-100.,
                autumn=.25, black_white=.5, contrast=1., exposure=0., saturation=1.,
                skin_protect=True, smooth=0., bright=0., face_light=0., skin_deyellow=0., skin_rosy=0.,
                skin_spot_fade=0., group_face_balance=0.,
                portrait_zones={}, portrait_shape={},
                match_strength=1., skin_match=None, enabled={}, regions={},auto_dehaze=True,
                white_balance_version=1,color_density=0.,highlight_roll_off=0.,lut_id='',lut_strength=1.,
                temperature=0.,tint=0.,highlights=0.,shadows=0.,effect_strength=1.,
                shadow_hue=-160.,shadow_chroma=0.,highlight_hue=65.,highlight_chroma=0.,fade=0.,
                midtone_hue=0.,midtone_chroma=0.,color_balance=0.,clarity=0.,hsl={},
                whites=0.,blacks=0.,light=0.,vibrance=0.,texture=0.,curves={},
                sharpen_amount=0.,sharpen_radius=1.,sharpen_detail=.25,sharpen_mask=0.,local={},manual_masks={},
                rotation=0, angle=0., flip='', crop=None, rotation_expanded=False)
LIMITS = dict(water_var=(0, 2), dehaze_amt=(0, 1), sky_hue=(-180, 180), autumn=(0, 1),
              black_white=(0, 1), contrast=(-1, 4), exposure=(-3, 3), saturation=(0, 2),
              smooth=(0, 1), bright=(0, 1), face_light=(-1, 1), skin_deyellow=(0, 1), skin_rosy=(-1, 1),
              skin_spot_fade=(0, 1), group_face_balance=(0, 1),
              match_strength=(0, 1),temperature=(-2.5,2.5),tint=(-2.5,2.5),
              color_density=(0,1),highlight_roll_off=(0,1),
              highlights=(-1,1),shadows=(-1,1),effect_strength=(0,1),
              shadow_hue=(-180,180),shadow_chroma=(0,30),highlight_hue=(-180,180),highlight_chroma=(0,30),fade=(0,1),
              midtone_hue=(-180,180),midtone_chroma=(0,30),color_balance=(-1,1),clarity=(-1,1),
              whites=(-1,1),blacks=(-1,1),light=(-1,1),vibrance=(-1,1),texture=(0,1),
              sharpen_amount=(0,1.5),sharpen_radius=(.5,3),sharpen_detail=(0,1),sharpen_mask=(0,1),
              rotation=(0,270),angle=(-180,180))


def _coordinate(value):
    return isinstance(value,(float,int)) and not isinstance(value,bool) and math.isfinite(value) and 0<=value<=1


def parts_input(parts):
    """多笔选区：每笔是画笔、套索、点选或方框之一，subtract 表示从选区里减掉。"""
    if parts is None:return
    if not isinstance(parts,list) or not 0<len(parts)<=60:raise ValueError('选区笔画数量无效')
    if not any(isinstance(p,dict) and not p.get('subtract') for p in parts):raise ValueError('选区至少要有一笔是添加')
    for part in parts:
        if not isinstance(part,dict) or set(part)-{'box','strokes','radius','polygon','point','subtract','ai_marker','foreground_point'}:raise ValueError('选区笔画格式无效')
        if 'foreground_point' in part and (not isinstance(part['foreground_point'],bool) or part.get('point') is None):
            raise ValueError('点选笔画格式无效')
        if part.get('ai_marker') is not None and not isinstance(part['ai_marker'],bool):raise ValueError('标记格式无效')
        if not isinstance(part.get('subtract',False),bool):raise ValueError('选区笔画格式无效')
        if not any(part.get(k) is not None for k in ('box','strokes','polygon','point')):raise ValueError('选区笔画是空的')
        if part.get('box') is not None:repair_input(part['box'])
        shape_input(part.get('strokes'),part.get('radius'),part.get('polygon'),part.get('point'))


def shape_input(strokes=None,radius=None,polygon=None,point=None):
    """画笔、套索、点选的坐标都是 0–1 比例；限制数量，防止异常请求拖垮修补。"""
    if strokes is not None:
        if not isinstance(strokes,list) or not 0<len(strokes)<=60:raise ValueError('画笔轨迹无效')
        if sum(len(line) for line in strokes if isinstance(line,list))>6000:raise ValueError('画笔轨迹过长，请分几次涂抹')
        for line in strokes:
            if not isinstance(line,list) or not line or not all(isinstance(pt,list) and len(pt)==2 and all(map(_coordinate,pt)) for pt in line):
                raise ValueError('画笔轨迹无效')
        if not isinstance(radius,(int,float)) or isinstance(radius,bool) or not 0<radius<=.2:raise ValueError('笔刷大小无效')
    if polygon is not None and (not isinstance(polygon,list) or not 3<=len(polygon)<=4000 or
                                not all(isinstance(pt,list) and len(pt)==2 and all(map(_coordinate,pt)) for pt in polygon)):
        raise ValueError('套索选区无效')
    if point is not None and (not isinstance(point,list) or len(point)!=2 or not all(map(_coordinate,point))):
        raise ValueError('点选位置无效')


def repair_input(box,classes=None,keep=None):
    if not isinstance(box,list) or len(box)!=4 or not all(_coordinate(x) for x in box):
        raise ValueError('框选坐标无效')
    if box[0]>=box[2] or box[1]>=box[3]: raise ValueError('请先框出要去除的位置')
    for names in [classes,keep]:
        if names is not None and (not isinstance(names,list) or not names or not all(isinstance(n,str) and n and len(n)<80 for n in names)):
            raise ValueError('请先选择要识别的类别')


def checked_geometry(view):
    from geometry import GEOMETRY_KEYS
    if not isinstance(view,dict) or set(view)-set(GEOMETRY_KEYS):
        raise ValueError('选区构图格式无效')
    parameters(view)


def quality_settings(raw=None):
    raw = {} if raw is None else raw
    if not isinstance(raw,dict) or set(raw)-{'denoise','scale'}:raise ValueError('画质设置格式不正确')
    denoise,scale=raw.get('denoise',False),raw.get('scale',1)
    if not isinstance(denoise,bool) or type(scale) is not int or scale not in [1,2,4]:
        raise ValueError('画质设置仅支持降噪与 2 倍、4 倍放大')
    return dict(denoise=denoise,scale=scale)


def parameters(raw):
    p = deepcopy(DEFAULTS)
    if not isinstance(raw, dict) or set(raw)-set(DEFAULTS):
        raise ValueError('调色参数格式不正确')
    p.update(raw)
    if raw and 'auto_dehaze' not in raw:p['auto_dehaze']=False
    def number(value, low, high):
        if not isinstance(value, (int, float)) or isinstance(value, bool) or not math.isfinite(value) or not low <= value <= high:
            raise ValueError('参数超出可用范围')
    for key, limits in LIMITS.items(): number(p[key], *limits)
    if type(p['white_balance_version']) is not int or p['white_balance_version'] not in (1, 2):
        raise ValueError('不支持这个白平衡版本')
    number(p['lut_strength'], 0, 1)
    if p['lut_id'] != '':
        from cube_store import validate_id
        validate_id(p['lut_id'])
    if p['skin_match'] is not None:
        recipe = p['skin_match']
        if not isinstance(recipe,dict) or set(recipe)-{'a_shift','b_shift','strength','geometry'}:
            raise ValueError('肤色匹配参数格式无效')
        number(recipe.get('a_shift'),-12,12)
        number(recipe.get('b_shift'),-12,12)
        number(recipe.get('strength'),0,1)
        if 'geometry' in recipe:
            checked_geometry(recipe['geometry'])
    if not isinstance(p['skin_protect'], bool): raise ValueError('肤色开关格式不正确')
    if not isinstance(p['auto_dehaze'], bool): raise ValueError('场景建议开关格式不正确')
    if not isinstance(p['water'], list) or len(p['water']) != 3: raise ValueError('水色需要三个 Lab 数值')
    for value, limits in zip(p['water'], [(0, 100), (-128, 128), (-128, 128)]): number(value, *limits)
    if not isinstance(p['enabled'], dict) or set(p['enabled'])-{'light','color','levels','dehaze','contrast','water','sky','land','match','portrait'}:
        raise ValueError('未知调色节点')
    if any(not isinstance(v, bool) for v in p['enabled'].values()): raise ValueError('节点开关格式不正确')
    if not isinstance(p['regions'], dict) or set(p['regions'])-{'water','sky','land','person'}:
        raise ValueError('未知匹配区域')
    for region in p['regions'].values():
        if not isinstance(region, dict): raise ValueError('区域参数格式不正确')
        for key, length in [('mean',3),('source_mean',3),('chroma_scale',2)]:
            values = region.get(key)
            if not isinstance(values,list) or len(values)!=length: raise ValueError('区域数值不完整')
            for value in values: number(value,-200,200)
        for value in region['chroma_scale']: number(value,.1,3)
        x, y = region.get('luma_x'), region.get('luma_y')
        if not isinstance(x,list) or not isinstance(y,list) or len(x)!=len(y) or not 2<=len(x)<=16:
            raise ValueError('影调曲线格式不正确')
        for v in x+y: number(v,-100,200)
        if any(b<=a for a,b in zip(x,x[1:])) or any(b<a for a,b in zip(y,y[1:])):
            raise ValueError('影调曲线必须单调递增')
        number(region.get('reference_luma_mean'),0,100)
        number(region.get('strength',1),0,1)
    from grade import LOCAL_FIELDS, HSL_BANDS, HSL_FIELDS
    if not isinstance(p['hsl'], dict) or set(p['hsl']) - set(HSL_BANDS):
        raise ValueError('八色混色参数格式不正确')
    for band, values in p['hsl'].items():
        if not isinstance(values, dict) or set(values) - set(HSL_FIELDS):
            raise ValueError('八色混色通道格式不正确')
        for key, value in values.items():
            number(value, -1, 1)
    if not isinstance(p['curves'], dict) or set(p['curves']) - {'luma','red','green','blue'}:
        raise ValueError('未知曲线通道')
    for points in p['curves'].values():
        if not isinstance(points,list) or not 2 <= len(points) <= 12:
            raise ValueError('曲线需要 2–12 个节点')
        for point in points:
            if not isinstance(point,list) or len(point)!=2:
                raise ValueError('曲线节点格式不正确')
            for value in point:
                number(value,0,1)
        if points[0][0]!=0 or points[-1][0]!=1 or any(a[0]>=b[0] for a,b in zip(points,points[1:])):
            raise ValueError('曲线输入必须从 0 递增至 1')
    if not isinstance(p['manual_masks'],dict) or len(p['manual_masks'])>32:
        raise ValueError('手动选区格式无效')
    for key, selection in p['manual_masks'].items():
        if not isinstance(key,str) or not key.startswith('selection-') or len(key)!=22 or not all(c in '0123456789abcdef' for c in key[10:]):
            raise ValueError('手动选区编号无效')
        if not isinstance(selection,dict) or set(selection)-{'box','strokes','radius','polygon','point','parts','geometry'}:
            raise ValueError('手动选区格式无效')
        if 'geometry' in selection:
            checked_geometry(selection['geometry'])
        repair_input(selection.get('box'))
        shape_input(selection.get('strokes'),selection.get('radius'),selection.get('polygon'),selection.get('point'))
        parts_input(selection.get('parts'))
    if not isinstance(p['local'], dict) or set(p['local'])-({'water','sky','land','person','subject','background'}|set(p['manual_masks'])):
        raise ValueError('未知局部区域')
    for name, values in p['local'].items():
        if not isinstance(values, dict) or set(values)-set(LOCAL_FIELDS):raise ValueError('局部参数格式不正确')
        for key, value in values.items():number(value, *LOCAL_FIELDS[key])
    if not isinstance(p['portrait_zones'], dict) or set(p['portrait_zones']) - {'smooth','spots','under_eye','folds','shine','eye','teeth'}:
        raise ValueError('本机人像精修参数格式不正确')
    clean_zones = {}
    for k, v in p['portrait_zones'].items():
        number(v, 0, 1)
        if float(v) > 1e-4: clean_zones[k] = float(v)
    p['portrait_zones'] = clean_zones
    if not isinstance(p['portrait_shape'], dict) or set(p['portrait_shape']) - {'slim','chin','eye'}:
        raise ValueError('本机人像塑形参数格式不正确')
    clean_shape = {}
    for k, v in p['portrait_shape'].items():
        number(v, 0, 1)
        if float(v) > 1e-4: clean_shape[k] = float(v)
    p['portrait_shape'] = clean_shape
    if p['rotation'] % 90: raise ValueError('旋转角度只能是 90 度的整数倍')
    if p['flip'] not in ('', 'h', 'v'): raise ValueError('翻转方式无效')
    if not isinstance(p['rotation_expanded'], bool): raise ValueError('旋转裁切格式无效')
    crop = p['crop']
    if crop is not None:
        if not isinstance(crop, list) or len(crop) != 4 or not all(_coordinate(x) for x in crop):
            raise ValueError('裁切范围无效')
        if not (0 < crop[2] <= 1 and 0 < crop[3] <= 1) or crop[0] + crop[2] > 1.0001 or crop[1] + crop[3] > 1.0001:
            raise ValueError('裁切范围超出画面')
        p['crop'] = [float(crop[0]), float(crop[1]), float(crop[2]), float(crop[3])]
    return p


@dataclass
class Asset:
    id: str
    path: Path
    image_path: Path
    original_path: Path
    thumbnail: Path
    fingerprint: tuple
    operations: list = field(default_factory=list)
    pixels_path: Path | None = None
    source_identity: tuple | None = None
    source_digest: str | None = None


def _alive(pid):
    try:os.kill(pid,0)
    except ProcessLookupError:return False
    except PermissionError:return True
    return True


def clean_temporary(tmp, cache_limit=500*1024*1024):
    """启动时清理：已退出的会话文件夹整个删掉（还在运行的其他窗口不动）；识别缓存超过上限时从最旧的删。

    清不掉（权限、文件被占用、系统策略拦截）就跳过——清理只是省空间，不能因为它起不来。
    """
    try:
        _clean_temporary(tmp, cache_limit)
    except Exception:
        pass


def _clean_temporary(tmp, cache_limit):
    import shutil
    for folder in tmp.glob('app-session-*'):
        try:pid=int((folder/'owner.pid').read_text())
        except (OSError,ValueError):
            try:pid=int(folder.name.removeprefix('app-session-').split('-',1)[0])
            except ValueError:continue
        if pid > 0 and not _alive(pid):shutil.rmtree(folder,ignore_errors=True)
    files=[]
    for f in (tmp/'app-cache').rglob('*'):
        try:
            if len(f.stem)==64 and all(c in '0123456789abcdef' for c in f.stem) and f.suffix=='.npz' and f.is_file():
                stat=f.stat();files.append((stat.st_mtime,stat.st_size,f))
        except OSError:continue
    files.sort(key=lambda item:item[0])
    total=sum(size for _,size,_ in files)
    for _,size,f in files:
        if total<=cache_limit:break
        try:f.unlink(missing_ok=True);total-=size
        except OSError:continue


def clean_region(inside):
    """自动识别区域描边前整理：合上细缝、去掉零碎小块、填平区域里的小洞（如水面波光），轮廓才不会满是碎圈。"""
    import cv2
    k=max(3,inside.shape[1]//150)|1
    inside=cv2.morphologyEx(inside,cv2.MORPH_CLOSE,np.ones((k,k),np.uint8))
    smallest=inside.size*.002
    for value in (1,0):  # 先去掉孤立的小块，再填平小洞
        target=(inside==value).astype(np.uint8)
        count,labels,stats,_=cv2.connectedComponentsWithStats(target,8)
        for i in range(1,count):
            if stats[i,cv2.CC_STAT_AREA]<smallest:inside[labels==i]=1-value
    return inside


def antialiased_outline(inside,width,fill=None):
    """二值 mask →「半透明填充＋白线＋浅黑描边」的 RGBA 叠加层，线条抗锯齿。

    以前白线用二值膨胀画（dilate-erode），边缘是一圈台阶，叠在照片上看就是毛边；
    改成距离场：到边界的有符号距离决定每像素透明度，白线和描边都在 1px 内平滑过渡，
    缩放显示也不会出锯齿。fill=None 时只画线不填充（区域轮廓用）。"""
    import cv2
    inside_u8=np.ascontiguousarray(inside.astype(np.uint8))
    out_d=cv2.distanceTransform(1-inside_u8,cv2.DIST_L2,5)
    in_d=cv2.distanceTransform(inside_u8,cv2.DIST_L2,5)
    signed=out_d-in_d
    half=max(.6,width/2)
    ring=np.clip(half+.8-np.abs(signed),0,1)
    halo=np.clip(half+2.0-np.abs(signed),0,1)-ring
    # 轻微平滑二值锯齿，保持边缘利落不发虚。
    ring=np.clip(cv2.GaussianBlur(ring,(0,0),sigmaX=0.45)*1.15,0,1)
    halo=cv2.GaussianBlur(halo,(0,0),sigmaX=0.5)
    layers=[]
    if fill is not None:
        # 填充只在区域内、边界内侧半像素淡出；in_d 在区域外是 0，不能用 +0.5，
        # 否则整张画面外圈都蒙上一层半透明的填充。
        layers.append((fill[:3],fill[3]/255*np.clip(in_d-.5,0,1)))
    layers.append(((0,0,0),halo*110/255))
    layers.append(((255,255,255),ring*235/255))
    comp=np.zeros((*inside.shape,4),np.float32)
    for rgb,a in layers:
        alpha=np.clip(a,0,1)[...,None]
        comp[...,:3]=(np.asarray(rgb,np.float32)/255)*alpha+comp[...,:3]*(1-alpha)
        comp[...,3:4]=alpha+comp[...,3:4]*(1-alpha)
    # PNG 使用直通 alpha；上面的叠加过程是预乘色，保存前要还原，避免透明边缘发黑。
    np.divide(comp[...,:3],comp[...,3:4],out=comp[...,:3],where=comp[...,3:4]>0)
    return np.uint8(np.clip(comp*255+.5,0,255))


def _generated_display_image(image):
    """Display and RGB exports share a neutral matte; the stored PNG retains its alpha."""
    if 'A' not in image.getbands() and 'transparency' not in image.info:
        return image.convert('RGB')
    rgba=image.convert('RGBA')
    matte=Image.new('RGB',rgba.size,(128,128,128))
    matte.paste(rgba,mask=rgba.getchannel('A'))
    return matte


def replay_operations(asset,stages=None,keep_depth=False):
    """按原尺寸重放这张照片的编辑操作：移除杂物在原图上重做；换成生成图时直接改用存下的生成图（RAW 浮点像素随之丢弃）。

    传 stages 时把每一步的结果按 (名字, 图) 记下来，导出分层 PSD 用。
    """
    image,pixels=load_pixels(asset.path)
    if stages is not None:stages.append(['原图',pixels if keep_depth and pixels is not None else image.convert('RGB')])
    removed=generated_count=0
    for op in asset.operations:
        if op.get('geometry'):
            import geometry as geometry_module
            image = geometry_module.apply(image, op['geometry'])
            from image_io import transform_rgb_planes
            def transform(rgb):
                return transform_rgb_planes(rgb,lambda plane:geometry_module.apply(plane,op['geometry']))
            pixels = np.clip(transform(pixels),0,1) if keep_depth and pixels is not None else None
            if stages is not None:
                for stage in stages:
                    stage[1]=transform(stage[1]) if isinstance(stage[1],np.ndarray) else geometry_module.apply(stage[1],op['geometry'])
            continue
        if op.get('generated'):
            path=Path(op['generated'])
            if not path.is_file():raise ValueError('找不到 AI 生成版本，可能已被移走：'+str(path))
            with Image.open(path) as generated:image=_generated_display_image(generated)
            pixels=None
            generated_count+=1
            if stages is not None:stages.append(['AI 改图 %d'%generated_count,image])
            continue
        from inpaint import remove
        image,mask=remove(image,**op)
        if pixels is not None: pixels=np.where((np.asarray(mask)>0)[...,None],np.asarray(image,np.float32)/255,pixels)
        removed+=1
        if stages is not None:stages.append(['移除杂物 %d'%removed,pixels if keep_depth and pixels is not None else image])
    return image,pixels


class Engine:
    def __init__(self, root):
        self.root = Path(root).resolve()
        clean_temporary(self.root/'tmp')
        self.folder = self.root/'tmp'/('app-session-'+str(os.getpid())+'-'+uuid4().hex)
        self.folder.mkdir(parents=True)
        (self.folder/'owner.pid').write_text(str(os.getpid()))
        segmentation.cache_dir = self.root/'tmp/app-cache/segmentation'
        self.source_previews = PreviewCache(self.root/'tmp/app-cache/source-preview-hd')
        self.source_previews.prune()
        self.repair_cache_dir = self.root/'tmp/app-cache/repair-v1'
        self.assets = {}
        self.import_locks = tuple(RLock() for _ in range(32))
        self.analyses = OrderedDict()
        self.previews = OrderedDict()
        self.color_previews = OrderedDict()
        self.suggestion_cache = OrderedDict()
        self.quality_analyses = OrderedDict()
        self.progress = dict(done=0,total=0,name='')
        self.lock = RLock()
        from assistant import AssistantBridge
        self.assistant=AssistantBridge(self)
        from ai_recommendation import RecommendationBridge
        self.ai_recommendations=RecommendationBridge(self)
        from image_edit import ImageEditBridge
        self.image_edit=ImageEditBridge(self)
        self.import_hashes={}
        self.cull_metrics=OrderedDict()
        self.cull_lock=RLock()
        # AI 生成的新图要跨会话保存（工程重开、导出都要用），不能放会被清理的会话目录。
        self.generated_dir=Path.home()/'Library/Application Support/SuiTone/generated'

    def scan_paths(self,paths):
        candidates=[];errors=[]
        for raw in paths:
            try:
                path=Path(raw).expanduser().resolve(strict=True)
                candidates.extend(sorted(p for p in path.rglob('*') if p.is_file() and p.suffix.lower() in EXTENSIONS)
                                  if path.is_dir() else [path])
            except (OSError,ValueError) as exc:errors.append(f'无法读取：{Path(raw).name}')
        return dict(paths=list(dict.fromkeys(str(p) for p in candidates if p.suffix.lower() in EXTENSIONS)),errors=errors)

    def import_paths(self, paths):
        scanned=self.scan_paths(paths)
        candidates=[Path(p) for p in scanned['paths']]
        photos, errors = [], scanned['errors']
        def load(path):
            try:
                asset = self.import_one(path)
                with Image.open(asset.image_path) as image:
                    size=image.size
                    small = image.resize((16,16)).convert('L')
                values = np.asarray(small)
                bits = values>values.mean()
                return asset,size,bits
            except Exception as exc:
                return f'{path.name}：{exc}'
        # 非 RAW 图片（JPG/PNG/HEIC/WebP/TIFF）始终走 4 线程并行解码；RAW 仍逐张解码以控峰值内存。
        parallel_exts = {'.jpg', '.jpeg', '.png', '.webp', '.heic', '.heif', '.tif', '.tiff'}
        fast_indices = [i for i, p in enumerate(candidates) if p.suffix.lower() in parallel_exts]
        slow_indices = [i for i, p in enumerate(candidates) if p.suffix.lower() not in parallel_exts]
        loaded = [None] * len(candidates)
        if len(fast_indices) > 1:
            from concurrent.futures import ThreadPoolExecutor
            with ThreadPoolExecutor(max_workers=4) as pool:
                for idx, item in zip(fast_indices, pool.map(load, (candidates[i] for i in fast_indices))):
                    loaded[idx] = item
        else:
            for idx in fast_indices:
                loaded[idx] = load(candidates[idx])
        for idx in slow_indices:
            loaded[idx] = load(candidates[idx])
        for item in loaded:
            if isinstance(item,str):
                errors.append(item);continue
            asset,size,bits=item
            similar=next((previous for previous,previous_bits in self.import_hashes.items()
                          if previous!=asset.id and np.count_nonzero(bits ^ previous_bits)<18),None)
            self.import_hashes[asset.id]=bits
            photos.append(dict(id=asset.id,path=str(asset.path),name=asset.path.name,
                               thumbnail=str(asset.thumbnail),original=str(asset.original_path),
                               width=size[0],height=size[1],similar_to=similar))
        self.source_previews.prune()
        return dict(photos=photos, errors=errors)

    def import_one(self, path):
        stat = path.stat()
        fingerprint = (stat.st_size, stat.st_mtime_ns)
        identity = source_identity(stat)
        key = sha256(str(path).encode()+str(identity or fingerprint).encode()).hexdigest()[:24]
        with self.import_locks[int(key[:2],16) % len(self.import_locks)]:
            if key in self.assets:
                return self.asset(key)
            return self.prepare_import(path, key, fingerprint, identity)

    def prepare_import(self, path, key, fingerprint, identity):
        preview = self.folder/(key+'-source.png')
        thumb = self.folder/(key+'-thumb.jpg')
        candidate_pixels = self.folder/(key+'-pixels.npy')
        entry = self.source_previews.entry(path, identity) if identity is not None else None
        cached = False
        if entry is not None and entry.is_dir():
            # Check that the existing original can still be opened before using its cached image.
            with path.open('rb'):
                cached = self.source_previews.restore(entry, preview, thumb, pixels=candidate_pixels)
        pixels_path = candidate_pixels if (cached and candidate_pixels.is_file()) else None
        digest = self.source_previews.read_digest(entry) if cached else None
        try:
            if not cached:
                preview_edge = max(1200, min(2400, int(os.environ.get('SUITONE_PREVIEW_EDGE', '1800') or 1800)))
                im,pixels = load_pixels(path,long=preview_edge)
                save_new(im, preview)
                im.thumbnail((200,160))
                save_new(im, thumb)
                if pixels is not None:
                    pixels_path=candidate_pixels
                    with pixels_path.open('xb') as handle: np.save(handle,pixels)
            if identity is not None:
                if not cached:
                    digest = source_digest(path)
                if source_identity(path.stat()) != identity:
                    raise ValueError('导入期间原图已改变，请重新导入')
        except Exception:
            for output in (preview, thumb, pixels_path):
                if output is not None:
                    output.unlink(missing_ok=True)
            raise
        if entry is not None and not cached:
            self.source_previews.store(entry, preview, thumb, digest, pixels=pixels_path)
        asset = Asset(key,path,preview,preview,thumb,fingerprint,pixels_path=pixels_path,
                      source_identity=identity,source_digest=digest)
        self.assets[key] = asset
        return asset

    def asset(self, key):
        if key not in self.assets: raise ValueError('照片不在当前会话，请重新导入')
        asset = self.assets[key]
        st = asset.path.stat()
        if asset.source_identity is not None:
            identity = source_identity(st)
            if identity != asset.source_identity:
                # 同一份 JPEG 放回原位后，ctime 或 inode 可能改变。仅在字节一致时沿用已有分析。
                if (st.st_size != asset.fingerprint[0] or asset.source_digest is None
                        or source_digest(asset.path) != asset.source_digest
                        or source_identity(asset.path.stat()) != identity):
                    raise ValueError('源文件已改变，请重新导入，避免使用过期分析')
                asset.source_identity = identity
        elif (st.st_size, st.st_mtime_ns) != asset.fingerprint:
            raise ValueError('源文件已改变，请重新导入，避免使用过期分析')
        return asset

    def analysis(self, key):
        asset = self.asset(key)
        if key in self.analyses:
            self.analyses.move_to_end(key)
            return self.analyses[key], True
        pixels=np.load(asset.pixels_path) if asset.pixels_path else None
        with Image.open(asset.image_path) as im: result=Analysis(im.convert('RGB'),rgb=pixels)
        self.analyses[key] = result
        while len(self.analyses)>3: self.analyses.popitem(last=False)
        return result, False

    def analyze(self, key):
        from match import face_match_mask
        from portrait import facial_spot_correction,group_face_lift
        start=perf_counter(); a, cached=self.analysis(key)
        overlays={}
        for name in ['water','sky','land','person','skin']:
            path=self.folder/(key+'-'+name+'.png')
            if not path.exists(): save_new(a.overlay(name),path)
            overlays[name]=str(path)
        regions = a.summary()
        face_area = float(np.count_nonzero(a.face_light_mask) / a.face_light_mask.size)
        regions['face-light'] = dict(area=face_area, confidence=float(a.face_light_mask.max()), available=face_area > 0)
        skin_mask = face_match_mask(a)
        selected_skin = skin_mask > .65
        regions['skin'] = dict(area=float(selected_skin.mean()), confidence=float(skin_mask.max()),
                               available=np.count_nonzero(selected_skin) >= 32)
        corrections=facial_spot_correction(a)
        spot_area=float((corrections[...,1]>.5).mean()) if corrections is not None else 0.
        regions['face-spots']=dict(area=spot_area, confidence=1. if spot_area else 0., available=spot_area>0)
        lift=group_face_lift(a)
        lift_area=float((lift>.1).mean()) if lift is not None else 0.
        regions['face-balance']=dict(area=lift_area,confidence=1. if lift_area else 0.,available=lift_area>0)
        return dict(regions=regions,overlays=overlays,cache_hit=cached,
                    analysis_ms=(perf_counter()-start)*1000,inference_count=segmentation.inference_count)

    def region_at(self, key, x, y, raw=None):
        """在照片上点一下：优先匹配精准人物/主体（猫、狗、物品不再误报人物），其次天空/水面/陆地/背景。"""
        if not all(_coordinate(v) for v in (x,y)):
            raise ValueError('点选位置无效')
        from geometry import project_mask
        p=parameters(raw or {})
        a,_=self.analysis(key); summary=a.summary()
        scores={}
        for name in ('person','subject','water','sky','land','background'):
            if not summary.get(name,{}).get('available'):continue
            mask=project_mask(a.region(name),p)
            height,width=mask.shape
            scores[name]=float(mask[min(int(y*height),height-1),min(int(x*width),width-1)])
        if scores.get('person',0)>=.5:
            return dict(region='person')
        if scores.get('subject',0)>=.5:
            return dict(region='subject')
        env={k:scores[k] for k in ('water','sky','land') if k in scores}
        best=max(env,key=env.get,default='')
        if best and env[best]>=.5:
            return dict(region=best)
        if scores.get('background',0)>=.5:
            return dict(region='background')
        return dict(region='')

    def local_tone(self,key,command,raw,quality=None):
        """常用本机指令只增减一个已知参数，其他调整原样保留。"""
        from geometry import project_mask
        p=parameters(raw)
        self.asset(key)
        if command in ('face_light','skin_deyellow','fade_skin_spots','balance_group_faces','darken_sky'):
            context,_=self.quality_analysis(key,quality_settings(quality))
            if command in ('face_light','skin_deyellow'):
                mask=project_mask(context.face_light_mask,p)
                if not np.any(mask>.05):
                    action = '补光' if command == 'face_light' else '去黄'
                    return dict(params=p,notes=[f'当前构图里没有识别到可{action}的人脸'])
                if not p['enabled'].get('portrait',True):
                    return dict(params=p,notes=['人像调整已关闭，可先在调整页开启'])
                label, step = ('人脸补光', .15) if command == 'face_light' else ('肤色去黄', .35)
                old = p[command]
                new = min(1, round(old + step, 4))
                p[command] = new
                return dict(params=p,notes=[f'{label} {old:.0%} → {new:.0%}' if new!=old else f'{label}已达到上限'])
            if command=='fade_skin_spots':
                from portrait import has_visible_spots
                if not has_visible_spots(context,p):
                    return dict(params=p,notes=['当前构图里没有识别到可淡化的小红点'])
                if not p['enabled'].get('portrait',True):
                    return dict(params=p,notes=['人像调整已关闭，可先在调整页开启'])
                old=p['skin_spot_fade']
                new=min(1,round(old+.35,4))
                p['skin_spot_fade']=new
                return dict(params=p,notes=[f'淡化小红点 {old:.0%} → {new:.0%}' if new!=old else '淡化小红点已达到上限'])
            if command=='balance_group_faces':
                from portrait import has_visible_group_lift
                if not has_visible_group_lift(context,p):
                    return dict(params=p,notes=['当前构图里没有可单独均衡的暗脸'])
                if not p['enabled'].get('portrait',True):
                    return dict(params=p,notes=['人像调整已关闭，可先在调整页开启'])
                old=p['group_face_balance']
                new=min(1,round(old+.35,4))
                p['group_face_balance']=new
                return dict(params=p,notes=[f'合影暗脸均衡 {old:.0%} → {new:.0%}' if new!=old else '暗脸均衡已达到上限'])
            mask=project_mask(context.sky,p)
            if (mask>.6).mean()<.005:
                return dict(params=p,notes=['当前构图里没有识别到可单独调暗的天空'])
            sky=dict(p['local'].get('sky',{}))
            old=sky.get('exposure',0.)
            new=max(-1,round(old-.15,4))
            if new!=old:p['local']=dict(p['local'],sky=dict(sky,exposure=new))
            return dict(params=p,notes=[f'天空局部曝光 {old:+.0%} → {new:+.0%}' if new!=old else '天空局部曝光已达到下限'])
        if command=='lift_shadows':
            if not p['enabled'].get('light',True):
                return dict(params=p,notes=['光线调整已关闭，可先在调整页开启'])
            old=p['shadows']
            new=min(1,round(old+.15,4))
            p['shadows']=new
            return dict(params=p,notes=[f'阴影 {old:+.0%} → {new:+.0%}' if new!=old else '阴影已达到上限'])
        raise ValueError('未知本机调色指令')

    def suggestions(self, key):
        from suggestions import local_suggestions
        self.asset(key)
        if key in self.suggestion_cache:
            self.suggestion_cache.move_to_end(key)
            return dict(cards=deepcopy(self.suggestion_cache[key]), source='local', cache_hit=True)
        context,_=self.analysis(key)
        cards=local_suggestions(context)
        self.suggestion_cache[key]=deepcopy(cards)
        while len(self.suggestion_cache)>64:self.suggestion_cache.popitem(last=False)
        return dict(cards=cards, source='local', cache_hit=False)

    def apply_suggestion(self, key, card_id, raw, quality=None):
        from smart import suggest,apply_operations
        from recommendations import candidates
        self.asset(key)
        context,_=self.analysis(key)
        card=next((c for c in candidates(context) if c['id']==card_id),None)
        if card is None:raise ValueError('这张照片没有可用的此项建议')
        if card['preset']=='keep':
            params,notes=apply_operations(parameters(raw),card['adjustments'],context)
        else:
            result=suggest(context,card['preset'])
            params,notes=result['params'],result['notes']
        preview=self.preview(key,params,quality)['preview']
        return dict(params=params,title=card['title'],notes=notes,preview=preview)

    def quality_analysis(self,key,quality):
        source,cached=self.analysis(key)
        if not quality['denoise'] and quality['scale']==1:return source,cached
        cache_key=(key,quality['denoise'],quality['scale'])
        if cache_key in self.quality_analyses:
            self.quality_analyses.move_to_end(cache_key)
            return self.quality_analyses[cache_key],True
        from enhance import prepare_quality
        import cv2
        _,rgb=prepare_quality(source.image,source.rgb,**quality)
        if rgb.shape[:2]!=source.rgb.shape[:2]:
            rgb=cv2.resize(rgb,source.image.size,interpolation=cv2.INTER_AREA)
        context=copy(source)
        context.image=quantize(rgb);context.rgb=rgb;context.lab=rgb2lab(rgb)
        context.dehazed=None
        context.__dict__.pop('tuning_proxy',None)
        self.quality_analyses[cache_key]=context
        while len(self.quality_analyses)>3:self.quality_analyses.popitem(last=False)
        return context,False

    def preview(self, key, raw, quality=None, interactive=False):
        start=perf_counter(); p=parameters(raw)
        quality=quality_settings(quality)
        a,cached=self.quality_analysis(key,quality)
        if p['auto_dehaze']:p['dehaze_amt']=a.recommended_dehaze()
        if interactive and not (p['skin_match'] or p['skin_spot_fade'] or p['group_face_balance']):
            from tuning import proxy
            a=proxy(a, edge=720)
        if p['lut_id'] and p['lut_strength'] and p['enabled'].get('color', True):
            # 缓存命中前检查内容库，避免删改后预览仍成功、导出才发现错误。
            from cube_store import resolve_cube
            resolve_cube(p['lut_id'])
        cache_key=(key,json.dumps(p,sort_keys=True),quality['denoise'],quality['scale'],a.image.size,bool(interactive))
        self.asset(key)
        if cache_key in self.previews:
            self.previews.move_to_end(cache_key)
            return dict(preview=self.previews[cache_key],render_ms=(perf_counter()-start)*1000,
                        cache_hit=True,inference_count=segmentation.inference_count,dehaze_amt=p['dehaze_amt'])
        import geometry as geometry_module
        colors = geometry_module.color_params(p)
        color_key = (key, json.dumps(colors, sort_keys=True), quality['denoise'], quality['scale'], a.image.size)
        if color_key in self.color_previews:
            image = self.color_previews[color_key]
            self.color_previews.move_to_end(color_key)
        else:
            image = grade(a.image, analysis=a, **colors)
            self.color_previews[color_key] = image
            while len(self.color_previews) > 4: self.color_previews.popitem(last=False)
        image=geometry_module.apply(image,p)
        if p['portrait_zones'] or p['portrait_shape']:
            import portrait_studio
            geo_key = (p['rotation'], p['angle'], p['flip'], tuple(p['crop']) if p['crop'] else None, p['rotation_expanded'])
            studio_geo_key = ('geo', key, quality['denoise'], quality['scale'], a.image.size, geo_key)
            image = portrait_studio.apply_studio(image, p['portrait_zones'], p['portrait_shape'],
                                                 fast=interactive, cache_key=studio_geo_key, color_tag=color_key)
        if interactive:
            path=self.folder/(uuid4().hex+'.jpg'); save_new(image,path,quality=86)
        else:
            path=self.folder/(uuid4().hex+'.png'); save_new(image,path)
        self.previews[cache_key]=str(path)
        while len(self.previews)>64: self.previews.popitem(last=False)
        return dict(preview=str(path),render_ms=(perf_counter()-start)*1000,
                    cache_hit=cached,inference_count=segmentation.inference_count,dehaze_amt=p['dehaze_amt'])

    def sample_hsl(self,key,raw,x,y,quality=None):
        if not all(_coordinate(value) for value in (x,y)):
            raise ValueError('取色位置无效')
        from grade import hsl_band_at
        from geometry import apply,color_params
        p=parameters(raw)
        context,_=self.quality_analysis(key,quality_settings(quality))
        rgb=grade_array(context.image,analysis=context,hsl_input=True,**color_params(p))
        image=Image.fromarray(np.uint8(rgb*255+.5))
        return dict(band=hsl_band_at(apply(image,p),x,y))

    def match(self, key, references, raw, only=None, reference_scopes=None):
        from match import match
        target,_=self.analysis(key)
        # 先保留对象引用；LRU 淘汰只释放缓存，不会改变正在使用的分析。
        refs=[self.analysis(k)[0] for k in references]
        scopes=reference_scopes or {}
        if any(v not in ['water','sky','land','person','skin','all'] for v in scopes.values()):
            raise ValueError('参考图适用区域无效')
        return match(target,refs,parameters(raw),only,
                     [None if scopes.get(k,'all')=='all' else scopes[k] for k in references])

    def smart(self,key,style='smart',quality=None):
        from smart import suggest
        context,_=self.analysis(key)
        result=suggest(context,style)
        result['preview']=self.preview(key,result['params'],quality)['preview']
        return result

    def style_tiles(self,key,ids=None):
        """只渲染要显示的几款；不传 ids 时仍然全算（旧客户端兼容）。"""
        from smart import STYLES,suggest
        from grade import rgb2lab
        import cv2
        source,_=self.analysis(key)
        image=source.image.copy();image.thumbnail((320,240))
        context=Analysis.__new__(Analysis);context.image=image
        context.rgb=cv2.resize(source.rgb,image.size,interpolation=cv2.INTER_AREA)
        context.lab=rgb2lab(context.rgb);context.dehazed=None
        for name in ['water','sky','land','person','skin']:
            setattr(context,name,cv2.resize(getattr(source,name),image.size,interpolation=cv2.INTER_AREA))
        wanted=set(ids) if ids else None
        tiles={}
        for style in STYLES:
            if wanted is not None and style['id'] not in wanted: continue
            path=self.folder/(key+'-style-'+style['id']+'.png')
            if not path.exists():save_new(grade(image,analysis=context,**suggest(context,style['id'])['params']),path)
            tiles[style['id']]=str(path)
        return dict(tiles=tiles)

    def style_recommend(self,key):
        """按照片内容给首屏排序；只是顺序和一句理由，不删风格。"""
        from style_guide import recommend
        source,_=self.analysis(key)
        return recommend(source)

    def _repair_cache_key(self, asset, operation):
        src_digest = asset.source_digest if not asset.operations else None
        if not src_digest:
            src_digest = source_digest(asset.image_path)
        payload = json.dumps({'v': 1, 'src': src_digest, 'op': operation}, sort_keys=True, separators=(',', ':'))
        return sha256(payload.encode('utf-8')).hexdigest()[:32]

    def remove(self, key, box, classes=None, keep=None, strokes=None, radius=None, polygon=None, point=None, parts=None,
               repair_view=None):
        repair_input(box,classes,keep);shape_input(strokes,radius,polygon,point);parts_input(parts)
        if repair_view is not None:checked_geometry(repair_view)
        asset=self.asset(key)
        operation={k:v for k,v in dict(box=box,classes=classes,keep=keep,strokes=strokes,radius=radius,
                                      polygon=polygon,point=point,parts=parts,repair_view=repair_view).items()
                   if v is not None or k=='box'}
        cache_entry = None
        try:
            cache_entry = self.repair_cache_dir / self._repair_cache_key(asset, operation)
        except OSError:
            cache_entry = None
        new_key=uuid4().hex
        path=self.folder/(new_key+'-source.png')
        mask_path=self.folder/(new_key+'-repair-mask.png')
        cached_hit = False
        if cache_entry is not None and (cache_entry / 'result.png').is_file() and (cache_entry / 'mask.png').is_file():
            try:
                os.link(cache_entry / 'result.png', path)
                os.link(cache_entry / 'mask.png', mask_path)
                with Image.open(path) as probe_img:
                    probe_img.load()
                    image = probe_img.copy()
                with Image.open(mask_path) as probe_mask:
                    probe_mask.load()
                    mask = probe_mask.copy()
                cached_hit = True
            except Exception:
                path.unlink(missing_ok=True)
                mask_path.unlink(missing_ok=True)
                cached_hit = False
        if not cached_hit:
            from inpaint import remove
            with Image.open(asset.image_path) as im:
                image,mask=remove(im,box=tuple(box),classes=classes,keep=keep,strokes=strokes,radius=radius,
                                  polygon=polygon,point=point,parts=parts,repair_view=repair_view)
            if not (np.asarray(mask)>127).any():
                raise ValueError('选区里没有找到要去掉的东西。请查看选区，或换一种选法。')
            save_new(image,path)
            mask.save(mask_path)
            if cache_entry is not None:
                try:
                    self.repair_cache_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
                    from tempfile import TemporaryDirectory
                    with TemporaryDirectory(prefix='repair-', dir=self.folder) as staging:
                        os.link(path, os.path.join(staging, 'result.png'))
                        os.link(mask_path, os.path.join(staging, 'mask.png'))
                        os.rename(staging, cache_entry)
                except OSError:
                    pass
        pixels_path=None
        if asset.pixels_path:
            pixels=np.load(asset.pixels_path)
            pixels=np.where((np.asarray(mask)>0)[...,None],np.asarray(image,np.float32)/255,pixels)
            pixels_path=self.folder/(new_key+'-pixels.npy')
            with pixels_path.open('xb') as handle:np.save(handle,pixels)
        self.assets[new_key]=replace(asset,id=new_key,image_path=path,operations=asset.operations+[operation],pixels_path=pixels_path)
        return dict(id=new_key,source=str(path),mask=str(mask_path))

    def repair_mask(self,key,box,classes=None,keep=None,strokes=None,radius=None,polygon=None,point=None,parts=None,
                    repair_view=None):
        repair_input(box,classes,keep);shape_input(strokes,radius,polygon,point);parts_input(parts)
        if repair_view is not None:checked_geometry(repair_view)
        from inpaint import build_mask
        asset=self.asset(key)
        with Image.open(asset.image_path) as source:
            mask=build_mask(source,classes=classes,box=box,keep=keep,strokes=strokes,radius=radius,polygon=polygon,
                            point=point,parts=parts,repair_view=repair_view)
            m=np.asarray(mask,np.float32)/255*.55
            rgb=np.asarray(source.convert('RGB'),np.float32)/255
            overlay=Image.fromarray(np.uint8(np.clip(rgb*(1-m[...,None])+np.array([.85,.35,.35])*m[...,None],0,1)*255+.5))
        if not m.any(): raise ValueError('没有识别到选定类别，请调整框选或模式')
        if repair_view:
            from geometry import apply
            overlay = apply(overlay, repair_view)
        path=self.folder/(uuid4().hex+'-repair-overlay.png');save_new(overlay,path)
        return dict(overlay=str(path),pixels=int((m>0).sum()))

    def selection_overlay(self,key,selection,color=None,raw=None):
        """正在画的选区合成后的样子：透明底上选中部分半透明填充、边缘白线，叠在预览上看加减后的真实结果。
        color='cyan'（AI 改图页用）时填充为青色，跟普通选区的淡红区分开。"""
        import cv2
        from inpaint import shape_mask
        if not isinstance(selection,dict) or set(selection)-{'box','strokes','radius','polygon','point','parts'}:raise ValueError('选区格式无效')
        fill={'red':(240,80,80,80),'cyan':(0,215,230,80)}.get(color or 'red')
        if fill is None:raise ValueError('选区颜色无效')
        shape_input(selection.get('strokes'),selection.get('radius'),selection.get('polygon'),selection.get('point'));parts_input(selection.get('parts'))
        context,_=self.analysis(key)
        import geometry as geometry_module
        image = geometry_module.apply(context.image, parameters(raw or {}))
        inside=(shape_mask(image,selection.get('strokes'),selection.get('radius'),selection.get('polygon'),
                           selection.get('point'),selection.get('parts'),allow_large=True)>.5).astype(np.uint8)
        width=max(2,image.width//500)
        rgba=antialiased_outline(inside,width,fill)
        path=self.folder/(uuid4().hex+'-selection.png');save_new(Image.fromarray(rgba,'RGBA'),path)
        return dict(overlay=str(path),coverage=float(inside.mean()))

    def region_outline(self,key,raw,name):
        """选区轮廓：透明底上只画边缘（白线＋浅黑描边），叠在预览上常驻显示，不遮挡颜色。"""
        from geometry import project_mask
        from grade import local_mask
        p=parameters(raw);context,_=self.analysis(key)
        if name.startswith('selection-'):
            if name not in p['manual_masks']:raise ValueError('选区不存在')
            mask=local_mask(context,name,0,context.image.width,p['manual_masks'])
        elif name in ('water','sky','land','person'):mask=context.region(name)
        else:raise ValueError('未知区域')
        inside=(project_mask(mask,p)>.5).astype(np.uint8)
        if not name.startswith('selection-'):inside=clean_region(inside)
        if not inside.any():raise ValueError('这个区域在照片里找不到')
        width=max(2,inside.shape[1]//500)
        rgba=antialiased_outline(inside,width)
        path=self.folder/(uuid4().hex+'-outline.png');save_new(Image.fromarray(rgba,'RGBA'),path)
        return dict(outline=str(path))

    def manual_mask_overlay(self,key,raw,name):
        from geometry import apply
        from grade import local_mask
        p=parameters(raw)
        context,_=self.analysis(key)
        if name in ('water','sky','land','person','skin'):
            overlay=context.overlay(name)
        elif name in ('face-light','face-spots','face-balance'):
            if name == 'face-light':
                weight=context.face_light_mask[...,None]*.55
            elif name == 'face-spots':
                from portrait import facial_spot_correction
                correction=facial_spot_correction(context)
                if correction is None: raise ValueError('这张照片未识别到可淡化的小红点')
                weight=np.clip(correction[...,1:2]/4,0,1)*.8
            else:
                from portrait import group_face_lift
                lift=group_face_lift(context)
                if lift is None:raise ValueError('这张照片没有可均衡的暗脸')
                weight=np.clip(lift[...,None]/6,0,1)*.65
            image=context.rgb*(1-weight)+np.array([.22,.67,1.])*weight
            overlay=Image.fromarray(np.uint8(np.clip(image,0,1)*255+.5))
        else:
            if name not in p['manual_masks']:raise ValueError('选区不存在')
            feather=p['local'].get(name,{}).get('feather',.5)
            mask=local_mask(context,name,feather,context.image.width,p['manual_masks'])*.45
            rgb=context.rgb
            overlay=Image.fromarray(np.uint8(np.clip(rgb*(1-mask[...,None])+np.array([.9,.35,.3])*mask[...,None],0,1)*255+.5))
        path=self.folder/(uuid4().hex+'-local-overlay.png');save_new(apply(overlay,p),path)
        return dict(overlay=str(path))

    def adopt_generated(self,key,image_path):
        """把 AI 生成的图片作为这张照片的新版本：按内容存进 generated 目录，建立新资产并记一步编辑操作。"""
        asset=self.asset(key)
        source=Path(image_path).expanduser().resolve(strict=True)
        try:
            with Image.open(source) as probe:
                if probe.width*probe.height>60_000_000:raise ValueError('生成图尺寸过大')
                transparent = probe.format == 'PNG' and ('A' in probe.getbands() or 'transparency' in probe.info)
                image=probe.convert('RGBA' if transparent else 'RGB')
        except ValueError:raise
        except Exception:raise ValueError('生成结果不是有效的图片') from None
        self.generated_dir.mkdir(parents=True,exist_ok=True)
        already_stored = source.parent == self.generated_dir.resolve() and source.suffix.lower() == '.png'
        if already_stored:
            stored = self.generated_dir / source.name
        else:
            from io import BytesIO
            buffer=BytesIO();image.save(buffer,'PNG')
            stored=self.generated_dir/(sha256(buffer.getvalue()).hexdigest()[:32]+'.png')
            if not stored.exists():
                temporary=stored.with_name(stored.stem+'-'+uuid4().hex+'.png');temporary.write_bytes(buffer.getvalue());os.replace(temporary,stored)
        preview_edge = max(1200, min(2400, int(os.environ.get('SUITONE_PREVIEW_EDGE', '1800') or 1800)))
        new_key=uuid4().hex
        path=self.folder/(new_key+'-source.png')
        if already_stored and not transparent and max(image.size) <= preview_edge:
            try:
                os.link(stored, path)
            except OSError:
                save_new(_generated_display_image(image), path)
        else:
            working=_generated_display_image(image);working.thumbnail((preview_edge,preview_edge),Image.Resampling.LANCZOS)
            save_new(working,path)
        operation=dict(box=[0.,0.,1.,1.],generated=str(stored))
        self.assets[new_key]=replace(asset,id=new_key,image_path=path,operations=asset.operations+[operation],pixels_path=None)
        return dict(id=new_key,source=str(path),stored=str(stored),width=image.width,height=image.height)

    def bake_geometry(self,key,raw):
        """把裁切和旋转写进这张照片的编辑操作，之后的选区、移除和 AI 改图都按新画面来，不会错位。"""
        import geometry as geometry_module
        asset=self.asset(key); p=parameters(raw)
        if geometry_module.is_neutral(p):raise ValueError('还没有需要应用的裁切或旋转')
        image,pixels=replay_operations(asset)
        baked=geometry_module.apply(image,p)
        working=baked.copy();working.thumbnail((1200,1200),Image.Resampling.LANCZOS)
        thumb=baked.copy();thumb.thumbnail((200,160))
        new_key=uuid4().hex
        path=self.folder/(new_key+'-source.png');save_new(working,path)
        thumb_path=self.folder/(new_key+'-thumb.jpg');save_new(thumb,thumb_path)
        operation=dict(box=[0.,0.,1.,1.],geometry=dict(rotation=int(p['rotation'])%360,angle=float(p['angle']),
                                                       flip=p['flip'],crop=p['crop'],rotation_expanded=p['rotation_expanded']))
        self.assets[new_key]=replace(asset,id=new_key,image_path=path,thumbnail=thumb_path,operations=asset.operations+[operation],pixels_path=None)
        self.analyses.pop(key,None)
        return dict(id=new_key,width=baked.width,height=baked.height,operation=operation)

    def render_full_png(self,key,raw,quality=None,detail=None):
        """按原尺寸渲染调色、修复和画质后的成品，存成会话内临时 PNG（抠图等后续处理用，不是导出）。"""
        from render import render_full
        import geometry
        p=parameters(raw);q=quality_settings(quality)
        with self.lock:
            asset=self.asset(key)
            preview=copy(self.quality_analysis(asset.id,q)[0])
        image,pixels=replay_operations(asset)
        if q['denoise'] or q['scale']!=1:
            from enhance import prepare_quality
            image,pixels=prepare_quality(image,pixels,**q)
        if detail is not None and geometry.is_neutral(p) and not (p['portrait_zones'] or p['portrait_shape']):
            result=render_full(image,p,preview,pixels=pixels,box=self.detail_box(image.size,detail))
        else:
            result=geometry.apply(render_full(image,p,preview,pixels=pixels),p)
            if p['portrait_zones'] or p['portrait_shape']:
                import portrait_studio
                result=portrait_studio.apply_studio(result,p['portrait_zones'],p['portrait_shape'],fast=False)
            if detail is not None: result=result.crop(self.detail_box(result.size,detail))
        suffix='-detail.png' if detail is not None else '-full.png'
        path=self.folder/(uuid4().hex+suffix);save_new(result,path)
        return dict(path=str(path),width=result.width,height=result.height)

    @staticmethod
    def detail_box(size,detail):
        width,height=size
        x,y,target_width,target_height=detail
        w,h=min(width,target_width),min(height,target_height)
        left=min(max(0,round(x*width-w/2)),width-w)
        top=min(max(0,round(y*height-h/2)),height-h)
        return left,top,left+w,top+h

    def export(self, items, destination, options, report_failures=False):
        if not items: raise ValueError('没有可导出的照片')
        output_format=options.get('format') or 'jpeg'
        if output_format not in ['jpeg','png','psd','raw_xmp']:raise ValueError('导出格式仅支持 JPEG、PNG、PSD 和 RAW 加 XMP')
        import export_output
        settings=export_output.parse(options)
        positions=[item.get('output_index',index) for index,item in enumerate(items)]
        if any(type(position) is not int or position<0 for position in positions) or len(set(positions))!=len(positions):
            raise ValueError('导出编号位置无效')
        qualities=[quality_settings(i.get('quality',dict(denoise=options.get('denoise',False),scale=options.get('scale',1)))) for i in items]
        folder=Path(destination).expanduser().resolve(strict=True)
        if not folder.is_dir(): raise ValueError('请选择导出文件夹')
        batch=self.export_folder(folder,len(items),settings['subfolder'])
        self.progress=dict(done=0,total=len(items),name='准备导出')
        state=dict(done=0);lock=RLock();reserved=set()
        def one(job):
            index,item,quality=job
            known=self.assets.get(item['id'])
            name=known.path.name if known else f'照片 {index+1}'
            try:
                asset=self.asset(item['id'])
                name=asset.path.name
                with lock:self.progress=dict(done=state['done'],total=len(items),name=name)
                return self.export_one(asset,item,quality,index,batch,output_format,settings,options,lock,reserved)
            except (OSError,ValueError,MemoryError) as error:
                message=str(error) or '渲染照片时内存不足'
                if isinstance(error,FileNotFoundError) and known is not None and error.filename==str(known.path):
                    message=f'找不到原片「{name}」。请将照片放回原位置后重试。'
                return dict(name=name,error=message,output_index=index)
            finally:
                with lock:
                    state['done']+=1
                    self.progress=dict(done=state['done'],total=len(items),name=name)
        jobs=list(zip(positions,items,qualities))
        workers=1
        if output_format!='raw_xmp' and not (output_format=='psd' and settings['psd_depth']==16):
            try:workers=export_workers(self.asset(items[0]['id']),len(items))
            except (OSError,ValueError):pass  # 首张无法读取时仍逐张导出。
        if workers>1:
            from concurrent.futures import ThreadPoolExecutor
            with ThreadPoolExecutor(workers) as pool:outcomes=list(pool.map(one,jobs))
        else:outcomes=[one(job) for job in jobs]
        files=[o for o in outcomes if isinstance(o,str)]
        failed=[o for o in outcomes if isinstance(o,dict)]
        if failed and not files and not report_failures:raise ValueError(failed[0]['error'])
        return dict(directory=str(batch),files=files,failed=failed,skipped=sum(o is None for o in outcomes),
                    lut_note='LUT 近似保存全局颜色和影调，包括已导入的 LUT；不含局部、自动黑白点、去雾、纹理、修补和人像。')

    def match_exposure(self,reference,items,allow_partial=False):
        import tuning
        from concurrent.futures import ThreadPoolExecutor

        total=len(items)
        # 进度带本次请求标识，上一批的结果不能出现在新一批上。
        def progress(done,name):
            self.progress=dict(done=done,total=total,name=name,job=reference.get('job',''))
        progress(0,'准备参考照片')
        source_params=parameters(reference.get('params',{}))
        use_scene_metrics=reference.get('correction')=='scene'
        lock=RLock()

        def meter(asset):
            return tuning.metering_proxy(asset.image_path,asset.pixels_path)

        key=reference['id']
        if use_scene_metrics:
            source=self.scene_metrics(key)
        else:
            source=meter(self.asset(key)) if tuning.can_meter_globally(source_params) else self.analysis(key)[0]
            ref_lab=tuning.render_lab(tuning.proxy(source),source_params)

        def one(item):
            key=item['id']
            with lock:
                asset=self.asset(key)
            params=parameters(item.get('params',{}))
            if use_scene_metrics:
                result=dict(exposure=tuning.match_scene_exposure(source,source_params,self.scene_metrics(key)))
            elif tuning.can_meter_globally(params):
                result=tuning.match_exposure(source,source_params,meter(asset),params,ref_lab=ref_lab)
            else:
                # 分区调色和人像修饰依赖真实遮罩；不并发修改 Analysis 缓存。
                with lock:
                    context=self.analysis(key)[0]
                    result=tuning.match_exposure(source,source_params,context,params,ref_lab=ref_lab)
            return dict(id=key,**result)

        results=[];failed=[]
        # 每次只预取四项；按请求顺序交付，严格模式出错不计入后续任务。
        workers=1 if use_scene_metrics else min(4,max(total,1))
        with ThreadPoolExecutor(max_workers=workers) as pool:
            for start in range(0,total,workers):
                group=items[start:start+workers]
                jobs=[pool.submit(one,item) for item in group]
                for index,(item,job) in enumerate(zip(group,jobs),start):
                    name=f'照片 {index+1}'
                    try:
                        result=job.result()
                        with lock:
                            name=self.asset(item['id']).path.name
                        results.append(result)
                    except Exception as exc:
                        if not allow_partial:raise
                        failed.append(dict(id=item['id'],error=str(exc)))
                    finally:
                        progress(index+1,name)
        self.asset(reference['id'])
        return dict(results=results,failed=failed) if allow_partial else dict(results=results)

    def batch_tone_check(self,source_id,target_ids):
        """统一色调应用到整组前的本地场景体检：区分同场景合适项与跨场景差异项。"""
        from smart import scene_fit
        self.pin_batch_source(self.asset(source_id))
        source=self.scene_metrics(source_id)
        from cull import align_scene_context
        failed=[];measurements={source_id:source}
        self.progress=dict(done=0,total=len(target_ids),name='分析场景适配')
        for done,tid in enumerate(target_ids):
            try:
                asset=self.asset(tid)
                self.pin_batch_source(asset)
                self.progress=dict(done=done,total=len(target_ids),name=asset.path.name)
                measurements[tid]=self.scene_metrics(tid)
            except Exception as exc:
                failed.append(dict(id=tid,fit=False,reason='场景检查失败：'+str(exc)))
        ordered=sorted(measurements,key=lambda key:measurements[key].get('time') or float('inf'))
        aligned=dict(zip(ordered,align_scene_context([measurements[key] for key in ordered])))
        adjusted_source=dict(source,scene=aligned[source_id])
        results=[]
        for key in target_ids:
            if key not in measurements:continue
            reason=scene_fit(adjusted_source,dict(measurements[key],scene=aligned[key]))
            results.append(dict(id=key,fit=not reason,reason=reason))
        results+=failed
        return dict(results=results)

    def pin_batch_source(self, asset):
        """旧预览缓存可能还没有内容校验。先记录这批原片，再允许修改参数。"""
        identity = asset.source_identity
        if identity is None or asset.source_digest is not None:
            return
        digest = source_digest(asset.path)
        if source_identity(asset.path.stat()) != identity:
            raise ValueError('检查期间原图已改变，请重新导入')
        asset.source_digest = digest
        entry = self.source_previews.entry(asset.path, identity)
        self.source_previews.remember_digest(entry, asset.image_path, digest)

    def batch_tone_overview(self,ids):
        import cull
        if not isinstance(ids,list) or not all(isinstance(key,str) for key in ids):raise ValueError('样片范围无效')
        measurements=[];skipped=0
        for key in dict.fromkeys(ids):
            try:
                measurements.append((key,self.scene_metrics(key)))
            except (OSError,ValueError,RuntimeError):
                skipped+=1
        return dict(scenes=cull.tone_representatives(measurements),skipped=skipped)

    def export_raw_xmp(self,asset,item,index,batch,settings,lock,reserved):
        """原始 RAW 原样拷一份，旁边写同名 XMP。不重新渲染，所以很快，原文件也不动。"""
        import export_output,xmp
        from image_io import RAW_EXTENSIONS
        if asset.path.suffix.lower() not in RAW_EXTENSIONS:raise ValueError('不是 RAW 文件，不能用 RAW 加 XMP 导出')
        if asset.operations:raise ValueError('这张有移除杂物或 AI 改图，XMP 带不走，请用 PSD 导出')
        stem=export_output.stem(settings,asset.path.stem,index);suffix=asset.path.suffix
        with lock:
            path=batch/(stem+suffix);n=2
            sidecar=path.with_suffix('.xmp')
            while any(os.path.lexists(candidate) or candidate in reserved for candidate in (path,sidecar)):
                if settings['on_conflict']=='skip':return None
                path=batch/(stem+'-'+str(n)+suffix);n+=1
                sidecar=path.with_suffix('.xmp')
            reserved.update((path,sidecar))
        p=parameters(item.get('params',{}))
        orientation=None
        if p['rotation'] or p['flip'] or p['crop'] or abs(p['angle'])>=.01:
            from raw import source_orientation
            orientation=source_orientation(asset.path)
        if orientation is None and (p['rotation'] or p['flip']):
            raise ValueError('读取不到原片方向，旋转或翻转后的取景请导出成 PSD')
        if p['auto_dehaze'] and p['effect_strength'] and p['enabled'].get('light',True) and p['enabled'].get('dehaze',True):
            preview,_=self.analysis(item['id'])
            p['dehaze_amt']=preview.recommended_dehaze()
        text=xmp.sidecar(p,path.name,orientation)
        try:
            export_output.write_raw_pair(asset.path,path,sidecar,text)
        except FileExistsError:
            if settings['on_conflict']=='skip':return None
            raise
        return str(path)

    def cull_analyze(self,key):
        """一张照片的筛片指标。用原文件量，和调色无关。人脸小图放进这次会话的临时目录。"""
        import cull
        asset=self.asset(key)
        with self.cull_lock:
            if key in self.cull_metrics and self.cull_metrics[key][0]:
                return self.cull_metrics[key][1]
        with Image.open(asset.image_path) as image:
            result=cull.analyze(image,source=asset.path,crops=self.folder)
        with self.cull_lock:
            self.store_cull_metrics(key,(True,result))
        return result

    def store_cull_metrics(self,key,entry):
        self.cull_metrics[key]=entry
        self.cull_metrics.move_to_end(key)
        while len(self.cull_metrics)>512:self.cull_metrics.popitem(last=False)

    def scene_metrics(self,key):
        import cull
        asset=self.asset(key)
        with self.cull_lock:
            if key in self.cull_metrics:return self.cull_metrics[key][1]
        with Image.open(asset.image_path) as image:
            result=cull.analyze(image,source=asset.path,metric_edge=480,check_eyes=False)
        with self.cull_lock:
            if key not in self.cull_metrics:self.store_cull_metrics(key,(False,result))
        return result

    def cull_batch(self,ids):
        from concurrent.futures import ThreadPoolExecutor
        if not isinstance(ids,list) or len(ids)>24 or not all(isinstance(key,str) for key in ids):
            raise ValueError('筛片范围无效')
        def measure(key):
            try:return self.cull_analyze(key)
            except (OSError,ValueError,RuntimeError):return None
        keys=list(dict.fromkeys(ids))
        with ThreadPoolExecutor(max_workers=4) as pool:
            results=dict(zip(keys,pool.map(measure,keys)))
        return dict(results={key:item for key,item in results.items() if item is not None},
                    failed=[key for key,item in results.items() if item is None])

    def cull_skin_group(self, sample, targets):
        from analysis import Analysis
        from match import match_face_color
        if not isinstance(targets,list) or not 1 <= len(targets) <= 60:
            raise ValueError('一次可匹配 1–60 张所选照片')
        ids=[item['id'] for item in targets]
        if len(ids)!=len(set(ids)) or sample['id'] in ids:
            raise ValueError('样张和目标不可重复')
        rendered=self.render_full_png(sample['id'],sample.get('params',{}),sample.get('quality'))
        with Image.open(rendered['path']) as source:
            rgb=source.convert('RGB')
            rgb.thumbnail((1200,1200),Image.Resampling.LANCZOS)
            reference=Analysis(rgb)
        changed=[]; skipped=[]
        for item in targets:
            key=item['id']
            try:
                target,_=self.analysis(key)
                result=match_face_color(target,[reference],parameters(item.get('params',{})))
                if result['learned']:
                    rendered=self.preview(key,result['params'],item.get('quality'))
                    changed.append(dict(id=key,params=result['params'],preview=rendered['preview']))
                else: skipped.append(key)
            except (OSError,ValueError,KeyError,RuntimeError):
                skipped.append(key)
        return dict(changes=changed,skipped=skipped)

    def cull_similar_faces(self, ids):
        # Only after an explicit request; do not persist facial descriptors or return them to the UI.
        from cull_v2 import face_appearance, similar_people
        if not isinstance(ids,list) or not 2 <= len(ids) <= 160 or len(set(ids)) != len(ids):
            raise ValueError('按人物找相似需要选 2–160 张不同照片')
        items=[]
        for key in ids:
            try:
                asset=self.asset(key)
                faces=self.cull_analyze(key)['faces']
                with Image.open(asset.image_path) as original:
                    img=original.convert('RGB')
                    img.thumbnail((1024,1024),Image.Resampling.LANCZOS)
                    rgb=np.asarray(img)
                people=[dict(appearance=face_appearance(rgb,f['box'])) for f in faces]
            except (ValueError, OSError, KeyError):
                people=[]
            items.append(dict(faces=people))
        return dict(groups=similar_people(items))

    def event_variants(self,key,raw):
        shot=self.cull_analyze(key)
        if shot['scene'] not in ('stage','audience'):return dict(variants=[])
        from smart import event_variants
        analysis,_=self.analysis(key)
        return dict(variants=event_variants(key,parameters(raw),shot,analysis))

    def cull_groups(self,items):
        import cull
        order=sorted(range(len(items)),key=lambda i:items[i].get('time') or float('inf'))
        aligned=cull.align_scene_context([items[i] for i in order])
        scenes=[None]*len(items)
        for i,scene in zip(order,aligned):scenes[i]=scene
        return dict(groups=cull.groups(items),scenes=scenes)

    def smart_crops(self,items,ratio,flips=None):
        """批量比例裁切。保留人脸放不下或原片无法读取的照片。"""
        import cull,export_output
        flips=flips or {}
        if not isinstance(flips,dict) or any(value not in ('','h','v') for value in flips.values()):
            raise ValueError('裁切翻转设置无效')
        ratio=float(ratio)
        if not math.isfinite(ratio) or ratio<=0:raise ValueError('裁切比例无效')
        results=[]
        for key in items:
            try:
                asset=self.asset(key)
                with Image.open(asset.image_path) as image:
                    size=image.size
                    faces=cull.faces_for_crop(image.convert('RGB'))
                crop=export_output.smart_crop(size,ratio,faces,flips.get(key,''))
                results.append(dict(id=key,crop=crop,faces=len(faces),reason='faces' if crop is None else None))
            except (OSError,ValueError):
                results.append(dict(id=key,crop=None,reason='unavailable'))
        return dict(results=results)

    def export_folder(self,folder,count,subfolder):
        # 没指定子文件夹时沿用老规矩：单张直接放，多张新建 SuiTone-时间。
        if subfolder is not None:
            batch=folder/subfolder if subfolder else folder
            batch.mkdir(exist_ok=True)
            return batch
        if count==1:return folder
        base='SuiTone-'+datetime.now().astimezone().strftime('%Y%m%d-%H%M%S')
        batch=folder/base; n=2
        while batch.exists(): batch=folder/(base+'-'+str(n)); n+=1
        batch.mkdir()
        return batch

    def export_one(self,asset,item,quality,index,batch,output_format,settings,options,lock,reserved):
        import export_output
        if output_format=='raw_xmp':return self.export_raw_xmp(asset,item,index,batch,settings,lock,reserved)
        import geometry as geometry_module
        from render import render_full
        from tempfile import TemporaryDirectory
        suffix=dict(png='.png',psd='.psd').get(output_format,'.jpg')
        # 平台靠文件名把修好的图对回原片，.JPG 不能变成 .jpg。
        if output_format=='jpeg' and not settings['rename'] and asset.path.suffix.lower() in ('.jpg','.jpeg'):suffix=asset.path.suffix
        stem=export_output.stem(settings,asset.path.stem,index)
        path=batch/(stem+suffix)
        with_lut=bool(options.get('lut'))
        if settings['on_conflict']=='skip' and any(os.path.lexists(target) for target in export_output.output_paths(path,with_lut)):
            return None
        p=parameters(item.get('params',{}))
        stages=[] if output_format=='psd' else None
        high_depth=output_format=='psd' and settings['psd_depth']==16
        if high_depth:
            image,pixels=replay_operations(asset,stages,keep_depth=True)
        else:
            image,pixels=replay_operations(asset,stages)
        # 共用全图统计和缓存选区，在原尺寸逐条带计算颜色，避免 8K 照片占满内存。
        with lock:preview,_=self.quality_analysis(asset.id,quality)
        if quality['denoise'] or quality['scale']!=1:
            from enhance import prepare_quality
            image,pixels=prepare_quality(image,pixels,**quality)
        image,pixels=export_output.shrink_source(image,pixels,p,settings['long_edge'])
        rendered=render_full(image,p,preview,pixels=pixels,depth=16 if high_depth else 8)
        del image,pixels
        info=None
        if options.get('info_bar'):
            from info_bar import meta
            info=(meta(str(asset.path)), options.get('place',''))
        if high_depth:
            layers=export_output.psd16_layers(rendered,stages,p,settings,info)
        else:
            rendered=geometry_module.apply(rendered,p)
            if p['portrait_zones'] or p['portrait_shape']:
                import portrait_studio
                rendered=portrait_studio.apply_studio(rendered,p['portrait_zones'],p['portrait_shape'],fast=False)
            rendered=export_output.resize(rendered,settings['long_edge'])
            rendered=export_output.sharpen(rendered,settings['sharpen'])
            if info is not None:
                from info_bar import with_bar
                rendered=with_bar(rendered,*info)
            rendered=export_output.watermark(rendered,settings['watermark'])
        exif=source_exif(asset.path) if settings['metadata'] else None
        with TemporaryDirectory(prefix='.suitone-export-', dir=batch) as directory:
            staged=Path(directory)/path.name
            if output_format=='psd':
                import psd
                if not high_depth:
                    # 下层记录修图步骤，最上面是调色后的成片。
                    layers=[(name,np.asarray(export_output.fit_layer(geometry_module.apply(stage,p),rendered.size))) for name,stage in stages]
                    layers.append(('调色结果',np.asarray(rendered.convert('RGB'))))
                psd.write(staged,layers)
            elif settings['max_kb'] and output_format=='jpeg':
                data,_,_=export_output.limited_jpeg(rendered,settings['max_kb'],settings['quality'],exif)
                staged.write_bytes(data)
            else:
                save_new(rendered,staged,quality=settings['quality'],exif=exif)
            staged_files=[staged]
            if with_lut:
                from lut import base_lut,write_cube
                lut_path=staged.with_suffix('.cube')
                write_cube(base_lut(p),lut_path)
                staged_files.insert(0,lut_path)
            with lock:
                return export_output.publish_render(staged_files,path,settings['on_conflict'])


# 拍摄信息只带这些。相机私有数据（MakerNote、内嵌预览）太大，写不进 JPEG。
EXIF_MAIN=(0x010F,0x0110,0x0132,0x013B,0x8298)
EXIF_DETAIL=(0x829A,0x829D,0x8822,0x8827,0x8832,0x9003,0x9004,0x9204,0x9207,0x9209,0x920A,0xA405,0xA432,0xA433,0xA434,0xA435)
EXIF_LIMIT=60000


def source_exif(path):
    """拍摄信息跟着导出。RAW 从相机内嵌 JPEG 里读；方向已经转正，写成 1，否则看图软件会再转一次。"""
    from image_io import RAW_EXTENSIONS
    from io import BytesIO
    path=Path(path)
    try:
        if path.suffix.lower() in RAW_EXTENSIONS:
            from raw import embedded_jpeg
            data=embedded_jpeg(path)
            if data is None:return None
            source=BytesIO(data)
        else:source=path
        with Image.open(source) as image:
            original=image.getexif()
            if not original:return None
            result=Image.Exif()
            for tag in EXIF_MAIN:
                if tag in original:result[tag]=original[tag]
            detail=original.get_ifd(0x8769)
            kept={tag:detail[tag] for tag in EXIF_DETAIL if tag in detail}
            if kept:result[0x8769]=kept
            gps=original.get_ifd(0x8825)
            if gps:result[0x8825]=dict(gps)
            result[0x0112]=1
            data=result.tobytes()
            return data if len(data)<=EXIF_LIMIT else None
    except (OSError,ValueError,SyntaxError,TypeError):return None


def export_workers(asset,count):
    """按内存定并行数：每张约占像素数 × EXPORT_BYTES_PER_PIXEL，只用一半物理内存。"""
    if count<2:return 1
    width,height=asset_size(asset)
    need=width*height*EXPORT_BYTES_PER_PIXEL
    total=os.sysconf('SC_PAGE_SIZE')*os.sysconf('SC_PHYS_PAGES')
    return max(1,min(EXPORT_MAX_WORKERS,int(total/2/max(need,1)),count))


def asset_size(asset):
    with Image.open(asset.image_path) as image:return image.size


def serve(root, token, watch_stdin=True):
    from photo_live_service import LiveHub
    from model_manager import ModelManager
    live=LiveHub()
    engine=Engine(root)
    models=ModelManager()
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def response(self,code,value):
            data=json.dumps(value,ensure_ascii=False,allow_nan=False).encode()
            self.send_response(code); self.send_header('Content-Type','application/json; charset=utf-8')
            self.send_header('Content-Length',str(len(data))); self.end_headers()
            try: self.wfile.write(data)
            except (BrokenPipeError,ConnectionResetError): pass
        def authorized(self):
            supplied=self.headers.get('Authorization','')
            return secrets.compare_digest(supplied,'Bearer '+token)
        def do_GET(self):
            if not self.authorized(): return self.response(403,{'error':'当前会话未授权'})
            if self.path=='/photo-live':return self.response(200,live.status())
            if self.path=='/progress':return self.response(200,engine.progress)
            if self.path=='/assistant-providers':return self.response(200,dict(providers=engine.assistant.providers()))
            if self.path=='/styles':
                from smart import STYLES
                return self.response(200,dict(styles=[{k:style[k] for k in ['id','title','detail','family','category']} for style in STYLES]))
            if self.path.startswith('/assistant-status?'):
                from urllib.parse import parse_qs,urlsplit
                job=parse_qs(urlsplit(self.path).query).get('id',[''])[0]
                return self.response(200,engine.assistant.status(job))
            if self.path.startswith('/image-edit-status?'):
                from urllib.parse import parse_qs,urlsplit
                job=parse_qs(urlsplit(self.path).query).get('id',[''])[0]
                return self.response(200,engine.image_edit.status(job))
            if self.path=='/image-services':
                from image_edit import IMAGE_SERVICES, reference_limits
                # referenceLimits 是每个型号能加几张参考图，数字照官方文档，界面按它来限制和提示。
                return self.response(200,dict(services=[dict(id=k,**v,referenceLimits=reference_limits(k))
                                                      for k,v in IMAGE_SERVICES.items()]))
            if self.path.startswith('/recommendation-status?'):
                from urllib.parse import parse_qs,urlsplit
                job=parse_qs(urlsplit(self.path).query).get('id',[''])[0]
                return self.response(200,engine.ai_recommendations.status(job))
            if self.path=='/models/status':
                return self.response(200,models.status())
            if self.path!='/health': return self.response(404,{'error':'未知操作'})
            required=(*segmentation.model_files(), ASSETS/'lama/lama_fp32.onnx')
            return self.response(200,dict(ok=True,missing=[str(path) for path in required if not path.is_file()],
                                          missingPacks=models.missing_pack_ids()))
        def do_POST(self):
            if not self.authorized(): return self.response(403,{'error':'当前会话未授权'})
            try:
                length=int(self.headers.get('Content-Length','0'))
                if not 0<length<=1024*1024: raise ValueError('请求大小无效')
                data=json.loads(self.rfile.read(length))
                if self.path=='/photo-live/sample':
                    with engine.lock: photo=engine.asset(data['id']).image_path
                    return self.response(200,live.sample(photo))
                if self.path=='/photo-live/start':return self.response(200,live.start(data))
                if self.path=='/photo-live/stop':return self.response(200,live.stop())
                if self.path=='/photo-live/pause':return self.response(200,live.pause(data))
                if self.path=='/photo-live/review':return self.response(200,live.review(data))
                if self.path=='/models/download':
                    ids=data.get('ids')
                    if ids is not None and (not isinstance(ids,list) or not all(isinstance(x,str) for x in ids)):
                        raise ValueError('模型组列表格式无效')
                    return self.response(200,models.start_download(ids))
                if self.path=='/models/cancel':return self.response(200,models.cancel())
                if self.path=='/models/delete':return self.response(200,models.delete_pack(str(data.get('id',''))))
                if self.path=='/lut-import':
                    from cube_store import import_cube
                    return self.response(200, import_cube(data.get('path')))
                if self.path=='/lut-list':
                    from cube_store import list_cubes
                    return self.response(200, dict(cubes=list_cubes()))
                if self.path=='/lut-validate':
                    from cube_store import resolve_cube
                    cube=resolve_cube(data.get('id'))
                    return self.response(200, dict(size=cube.size))
                if self.path=='/image-edit-start':return self.response(200,engine.image_edit.start(data))
                if self.path=='/image-edit-cancel':return self.response(200,engine.image_edit.cancel(data['id']))
                if self.path=='/sharp-detail':
                    point=(data['x'],data['y'])
                    if not all(_coordinate(value) for value in point):raise ValueError('细节预览位置无效')
                    size=(data['width'],data['height'])
                    if not all(type(v) is int and 1<=v<=limit for v,limit in zip(size,(1280,896))):
                        raise ValueError('细节预览尺寸无效')
                    result=engine.render_full_png(data['id'],data.get('params',{}),data.get('quality'),detail=point+size)
                    return self.response(200,result)
                if self.path=='/assistant-vision-check':
                    from api_providers import vision_check
                    return self.response(200,vision_check(data))
                if self.path=='/image-models':
                    from jimeng_edit import list_image_models
                    return self.response(200,list_image_models(data.get('api_key', '')))
                if self.path=='/image-test':
                    from image_edit import test_image_connection
                    return self.response(200,test_image_connection(data.get('service',''),data.get('api_key',''),data.get('model','')))
                if self.path=='/assistant-models':
                    from api_providers import list_models
                    return self.response(200,list_models(data))
                if self.path=='/cull-batch':
                    return self.response(200,engine.cull_batch(data['ids']))
                if self.path=='/cull-similar-faces':
                    return self.response(200,engine.cull_similar_faces(data['ids']))
                with engine.lock:
                    if self.path=='/scan':result=engine.scan_paths(data['paths'])
                    elif self.path=='/import': result=engine.import_paths(data['paths'])
                    elif self.path=='/cull-analyze': result=engine.cull_analyze(data['id'])
                    elif self.path=='/event-variants': result=engine.event_variants(data['id'],data.get('params',{}))
                    elif self.path=='/cull-groups': result=engine.cull_groups(data['items'])
                    elif self.path=='/cull-skin-group': result=engine.cull_skin_group(data['sample'],data['targets'])
                    elif self.path=='/smart-crops': result=engine.smart_crops(data['items'],data['ratio'],data.get('flips'))
                    elif self.path=='/match-exposure': result=engine.match_exposure(data['reference'],data['items'],data.get('allow_partial') is True)
                    elif self.path=='/batch-tone-check': result=engine.batch_tone_check(data['source_id'],data['target_ids'])
                    elif self.path=='/batch-tone-overview': result=engine.batch_tone_overview(data['ids'])
                    elif self.path=='/analyze': result=engine.analyze(data['id'])
                    elif self.path=='/local-tone': result=engine.local_tone(data['id'],data['command'],data['params'],data.get('quality'))
                    elif self.path=='/sample-hsl': result=engine.sample_hsl(data['id'],data['params'],data['x'],data['y'],data.get('quality'))
                    elif self.path=='/bake-geometry': result=engine.bake_geometry(data['id'],data.get('params',{}))
                    elif self.path=='/preview':
                        options={'interactive':True} if data.get('interactive') is True else {}
                        result=engine.preview(data['id'],data.get('params',{}),data.get('quality'),**options)
                    elif self.path=='/suggestions': result=engine.suggestions(data['id'])
                    elif self.path=='/region-at': result=engine.region_at(data['id'],data['x'],data['y'],data.get('params'))
                    elif self.path=='/suggestion-apply': result=engine.apply_suggestion(data['id'],data['card_id'],data.get('params',{}),data.get('quality'))
                    elif self.path=='/recommendation-start':result=engine.ai_recommendations.start(data)
                    elif self.path=='/recommendation-cancel':result=engine.ai_recommendations.cancel(data['id'])
                    elif self.path=='/match': result=engine.match(data['id'],data['references'],data.get('params',{}),data.get('only'),data.get('reference_scopes'))
                    elif self.path=='/smart':result=engine.smart(data['id'],data.get('style','smart'),data.get('quality'))
                    elif self.path=='/style-tiles':result=engine.style_tiles(data['id'],data.get('ids'))
                    elif self.path=='/style-recommend':result=engine.style_recommend(data['id'])
                    elif self.path=='/assistant':result=engine.assistant.start(data)
                    elif self.path=='/assistant-cancel':result=engine.assistant.cancel(data['id'])
                    elif self.path=='/remove': result=engine.remove(data['id'],data['box'],data.get('classes'),data.get('keep'),
                                                                    data.get('strokes'),data.get('radius'),data.get('polygon'),data.get('point'),
                                                                    data.get('parts'),data.get('repair_view'))
                    elif self.path=='/repair-mask': result=engine.repair_mask(data['id'],data['box'],data.get('classes'),data.get('keep'),
                                                                              data.get('strokes'),data.get('radius'),data.get('polygon'),data.get('point'),
                                                                              data.get('parts'),data.get('repair_view'))
                    elif self.path=='/selection-overlay': result=engine.selection_overlay(data['id'],data['selection'],data.get('color'),data.get('params'))
                    elif self.path=='/region-outline': result=engine.region_outline(data['id'],data['params'],data['name'])
                    elif self.path=='/manual-mask-overlay': result=engine.manual_mask_overlay(data['id'],data['params'],data['name'])
                    elif self.path in ('/layer-split','/layer-compose'):
                        import layer_workflow
                        handler=layer_workflow.split if self.path=='/layer-split' else layer_workflow.compose
                        result=handler(engine,data)
                    elif self.path=='/portrait-studio':
                        import portrait_studio
                        result=portrait_studio.process(engine,data)
                    elif self.path=='/portrait-studio-preview':
                        import portrait_studio
                        result=portrait_studio.preview(engine,data)
                    elif self.path=='/portrait-studio-warm':
                        import portrait_studio
                        result=portrait_studio.warm(engine,data)
                    elif self.path=='/portrait-studio-overlay':
                        import portrait_studio
                        result=portrait_studio.overlay(engine,data)
                    elif self.path=='/adopt-generated': result=engine.adopt_generated(data['id'],data['path'])
                    elif self.path=='/render-full': result=engine.render_full_png(data['id'],data.get('params',{}),data.get('quality'))
                    elif self.path=='/export': result=engine.export(data['items'],data['destination'],data.get('options',{}),
                                                                  report_failures=data.get('report_failures') is True)
                    elif self.path=='/restore':
                        p=parameters(data.get('params',{}))
                        asset=engine.import_one(Path(data['path']).resolve(strict=True))
                        key=asset.id
                        for operation in data.get('operations',[]):
                            if operation.get('generated'):
                                if not Path(operation['generated']).is_file():raise ValueError('找不到这张照片的 AI 生成版本：'+operation['generated'])
                                key=engine.adopt_generated(key,operation['generated'])['id']
                            else:key=engine.remove(key,**{k:v for k,v in operation.items() if k!='generated'})['id']
                        result=dict(id=key,params=p)
                    else: return self.response(404,{'error':'未知操作'})
                self.response(200,result)
            except (ValueError,KeyError,TypeError,FileNotFoundError) as exc:
                self.response(400,{'error':str(exc)})
            except Exception as exc:
                print(f'{self.path}: {type(exc).__name__}: {exc}',file=sys.stderr,flush=True)
                self.response(500,{'error':str(exc)})
    server=ThreadingHTTPServer(('127.0.0.1',0),Handler)
    server.daemon_threads=True
    print(json.dumps(dict(port=server.server_port,session_dir=str(engine.folder))),flush=True)
    if watch_stdin:
        def watch():
            sys.stdin.buffer.read()
            server.shutdown()
        Thread(target=watch,daemon=True).start()
    try: server.serve_forever()
    finally:
        live.stop()
        server.server_close()


if __name__=='__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('--root',required=True)
    args=parser.parse_args()
    credential=os.environ.get('PHOTO_EDIT_SESSION_TOKEN')
    if not credential or len(credential)<32: raise SystemExit('缺少本次会话凭证，请通过 App 启动')
    serve(args.root,credential)
