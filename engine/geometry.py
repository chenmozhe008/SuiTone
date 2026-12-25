"""裁切与旋转：放在调色之后做，只改变出片的取景。

这样画面分析、区域识别、选区和 AI 改图仍然基于完整原图，裁切只影响最终看到的范围。
"""
import math

from PIL import Image, ImageOps


def _largest_inside(width, height, angle):
    """旋转后能放进去的最大矩形，避免四个角露出空白。

    保持原画面的宽高比：界面上拖动角度时就是按「放大到刚好盖住、保持比例」显示的，
    这里用同一个缩放系数，松手之后的成片才和拖动时看到的一样，不会突然变形。
    任意角度都适用：先把角度折到 0–90°，公式本身对大于 90° 的旋转同样成立。
    """
    angle = math.radians(abs(angle) % 180)
    sin_a, cos_a = abs(math.sin(angle)), abs(math.cos(angle))
    ratio = width / height
    scale = cos_a + sin_a * max(ratio, 1 / ratio)
    if scale <= 1e-6:
        return width, height
    # 向下取整再留 1 像素余量：旋转后的画布中心可能差半个像素，取整偏大就会切出黑角。
    return max(1, int(width / scale) - 1), max(1, int(height / scale) - 1)


def _rotate(image, angle, trace):
    if trace is not None:trace.append(('rotate',angle,image.size))
    return image.rotate(angle,resample=Image.BICUBIC,expand=True)


def _crop(image, box, trace):
    if trace is not None:trace.append(('crop',box,image.size))
    return image.crop(box)


def straighten(image, angle, trace=None):
    """小角度拉直：转完按内接矩形裁掉空白。"""
    if abs(angle) < 0.01:
        return image
    rotated = _rotate(image,angle,trace)
    w, h = _largest_inside(image.width, image.height, angle)
    left = (rotated.width - w) // 2
    top = (rotated.height - h) // 2
    return _crop(rotated,(left,top,left+w,top+h),trace)


def apply(image, params, trace=None):
    """按旋转 → 拉直 → 翻转 → 裁切的顺序套用几何调整。"""
    rotation = int(params.get('rotation') or 0) % 360
    angle = float(params.get('angle') or 0)
    flip = params.get('flip') or ''
    crop = params.get('crop')
    if rotation:
        image = _rotate(image,-rotation,trace)
    if params.get('rotation_expanded'):
        if abs(angle) >= 0.01:
            image = _rotate(image,angle,trace)
    else:
        image = straighten(image,angle,trace)
    if flip in ('h','v'):
        if trace is not None:trace.append(('flip',flip,image.size))
        image = ImageOps.mirror(image) if flip=='h' else ImageOps.flip(image)
    if crop:
        x, y, w, h = crop
        box = (round(x * image.width), round(y * image.height),
               round((x + w) * image.width), round((y + h) * image.height))
        box = (max(0, box[0]), max(0, box[1]), min(image.width, box[2]), min(image.height, box[3]))
        if box[2] - box[0] >= 8 and box[3] - box[1] >= 8:
            image = _crop(image,box,trace)
    return image


GEOMETRY_KEYS = ('rotation', 'angle', 'flip', 'crop', 'rotation_expanded')


def color_params(params):
    """调色只管颜色，几何与本机人像精修塑形字段要在渲染最后单独套用。"""
    excluded = set(GEOMETRY_KEYS) | {'portrait_zones', 'portrait_shape'}
    return {key: value for key, value in params.items() if key not in excluded}


def is_neutral(params):
    return not (int(params.get('rotation') or 0) % 360 or abs(float(params.get('angle') or 0)) >= 0.01
                or params.get('flip') or params.get('crop'))


def project_mask(mask, params):
    """选区随显示构图变换，保留蒙版精度，旋转填充区域权重为零。"""
    if is_neutral(params):
        return mask
    import numpy as np
    image=Image.fromarray(np.asarray(mask,dtype=np.float32))
    return np.clip(np.asarray(apply(image,params)),0,1)


def recover_mask(mask, trace):
    """把当前构图中画的蒙版映回底图，裁掉的区域补零。"""
    import numpy as np
    image=Image.fromarray(np.asarray(mask,dtype=np.float32))
    for action,value,size in reversed(trace):
        if action=='crop':
            restored=Image.new('F',size)
            restored.paste(image,value[:2])
            image=restored
        elif action=='flip':
            image=ImageOps.mirror(image) if value=='h' else ImageOps.flip(image)
        else:
            angle=math.radians(value)
            c,s=round(math.cos(angle),15),round(math.sin(angle),15)
            x,y=size[0]/2,size[1]/2
            transform=(c,s,image.width/2-c*x-s*y,-s,c,image.height/2+s*x-c*y)
            image=image.transform(size,Image.Transform.AFFINE,transform,resample=Image.Resampling.BILINEAR)
    return np.clip(np.asarray(image),0,1)
