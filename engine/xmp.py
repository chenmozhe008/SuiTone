"""写 XMP 旁车文件：RAW 原文件不动，Lightroom、Camera Raw 打开时读取这些设置继续调。

两边算法不同，这里是近似对应，不保证逐像素一致。分区调整、选区、移除杂物和 AI 改图没有对应项，不写入。
"""
from math import atan2, degrees, hypot
from xml.sax.saxutils import quoteattr

TEMPLATE = '''<x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="SuiTone">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   xmlns:tiff="http://ns.adobe.com/tiff/1.0/"
{attributes}>{curves}
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
'''
CURVE_FIELDS = dict(luma='ToneCurvePV2012',red='ToneCurvePV2012Red',
                    green='ToneCurvePV2012Green',blue='ToneCurvePV2012Blue')
# 当前视图的两个坐标轴分别取自原片的哪一轴。负号表示沿这一轴反向取值。
TIFF_AXES = {1: (1, 2), 2: (-1, 2), 3: (-1, -2), 4: (1, -2),
             5: (2, 1), 6: (-2, 1), 7: (-2, -1), 8: (2, -1)}


def _clamp(value, low=-100, high=100):
    return int(round(max(low, min(high, value))))


def _hue(lab_degrees):
    """Lab 色相角换成 Lightroom 色轮角度的粗略对应：Lab 0° 偏品红红，色轮 0° 是红。"""
    return int(round((lab_degrees - 30) % 360))


def _framing(params, orientation):
    """从随心的取景框写出 Adobe 的原片坐标，以及最终显示方向。"""
    rotation = int(params.get('rotation') or 0) % 360
    flip = params.get('flip')
    x_axis, y_axis = TIFF_AXES.get(orientation, TIFF_AXES[1])
    for _ in range(rotation // 90):
        x_axis, y_axis = -y_axis, x_axis
    if flip == 'h':
        x_axis = -x_axis
    if flip == 'v':
        y_axis = -y_axis
    values = {}
    if rotation or flip:
        values['tiff:Orientation'] = next(code for code, axes in TIFF_AXES.items() if axes == (x_axis, y_axis))

    crop, angle = params.get('crop'), float(params.get('angle') or 0)
    if abs(angle) < .01:
        angle = 0.
    # 自由角度与改变坐标方向同时作用时不能直接套用 RAW 的裁切矩形。
    if angle and (rotation or flip or params.get('rotation_expanded') or orientation not in (None, 1)):
        return values
    if not crop and not angle:
        return values
    x, y, width, height = crop or (0, 0, 1, 1)
    raw_bounds = [None, None]
    for axis, start, end in ((x_axis, x, x + width), (y_axis, y, y + height)):
        raw_bounds[abs(axis) - 1] = (start, end) if axis > 0 else (1 - end, 1 - start)
    (left, right), (top, bottom) = raw_bounds
    values.update({'crs:HasCrop': 'True', 'crs:CropLeft': f'{left:.6f}', 'crs:CropTop': f'{top:.6f}',
                   'crs:CropRight': f'{right:.6f}', 'crs:CropBottom': f'{bottom:.6f}',
                   'crs:CropAngle': f'{angle:.2f}', 'crs:CropConstrainToWarp': 0})
    return values


def settings(params, file_name=None, orientation=1):
    p = params
    enabled = p.get('enabled') or {}
    strength = float(p.get('effect_strength', 1.))
    light = strength if enabled.get('light', True) else 0.
    color = strength if enabled.get('color', True) else 0.
    contrast = light if enabled.get('contrast', True) else 0.
    dehaze = light if enabled.get('dehaze', True) else 0.
    exposure = (float(p.get('exposure', 0)) + float(p.get('light', 0)) * .8) * light
    values = {
        'crs:Version': '15.4', 'crs:ProcessVersion': '11.0', 'crs:HasSettings': 'True',
        'crs:WhiteBalance': 'As Shot',
        # light 只推中间调，按 16 级 L* ≈ 0.8 档近似并入曝光。
        'crs:Exposure2012': f"{max(-5, min(5, exposure or 0.)):+.2f}",
        'crs:Contrast2012': _clamp(float(p.get('contrast', 0)) * 50 * contrast),
        'crs:Highlights2012': _clamp(float(p.get('highlights', 0)) * 100 * light),
        'crs:Shadows2012': _clamp(float(p.get('shadows', 0)) * 100 * light),
        'crs:Whites2012': _clamp(float(p.get('whites', 0)) * 100 * light),
        'crs:Blacks2012': _clamp(float(p.get('blacks', 0)) * 100 * light),
        'crs:Saturation': _clamp((float(p.get('saturation', 1)) - 1) * 100 * color),
        'crs:Vibrance': _clamp(float(p.get('vibrance', 0)) * 100 * color),
        'crs:Texture': _clamp(float(p.get('texture', 0)) * 100 * strength),
        'crs:Dehaze': _clamp(float(p.get('dehaze_amt', 0)) * 100 * dehaze),
    }
    if strength and p.get('sharpen_amount'):
        values['crs:Sharpness'] = _clamp(p['sharpen_amount'] * strength * 100, 0, 150)
        values['crs:SharpenRadius'] = f"{p.get('sharpen_radius',1):.1f}"
        values['crs:SharpenDetail'] = _clamp(p.get('sharpen_detail',.25) * 100, 0, 100)
        values['crs:SharpenEdgeMasking'] = _clamp(p.get('sharpen_mask',0) * 100, 0, 100)
    if strength and any(x != y for points in p.get('curves',{}).values() for x,y in points):
        values['crs:ToneCurveName2012'] = 'Custom'
    # RAW 的绝对色温取决于相机，这里没法算，冷暖用颜色分级的全局色调表达：色温在黄蓝轴，色调在品红绿轴。
    warm, magenta = float(p.get('temperature', 0)), float(p.get('tint', 0))
    amount = hypot(warm, magenta) * color
    if amount > .005:
        values['crs:ColorGradeGlobalHue'] = int(round(degrees(atan2(warm, magenta)) % 360))
        values['crs:ColorGradeGlobalSat'] = _clamp(amount * 18, 0, 100)
    for ours, theirs in (('shadow', 'Shadow'), ('highlight', 'Highlight')):
        chroma = float(p.get(ours + '_chroma', 0)) * color
        if chroma > 0:
            values[f'crs:ColorGrade{theirs}Hue'] = _hue(float(p.get(ours + '_hue', 0)))
            values[f'crs:ColorGrade{theirs}Sat'] = _clamp(chroma * 3, 0, 100)
    values.update(_framing(p, orientation))
    if file_name:
        values['crs:RawFileName'] = file_name
    return values


def sidecar(params, file_name=None, orientation=1):
    values=settings(params,file_name,orientation)
    attributes='\n'.join(f'   {key}={quoteattr(str(value))}' for key,value in values.items())
    curves=''
    if values.get('crs:ToneCurveName2012')=='Custom':
        strength=params.get('effect_strength',1.)
        for channel,field in CURVE_FIELDS.items():
            points=params.get('curves',{}).get(channel,((0,0),(1,1)))
            # XMP 点从 0 到 255。小于一个 XMP 输入级的点合并，保留两端。
            knots={}
            for x,y in points[1:-1]:
                lower=round(x*255)
                if 0<lower<255:knots[lower]=round((x+(y-x)*strength)*255)
            knots[0]=round(points[0][1]*strength*255)
            knots[255]=round((1+(points[-1][1]-1)*strength)*255)
            sequence=''.join(f'\n     <rdf:li>{x}, {y}</rdf:li>' for x,y in sorted(knots.items()))
            curves+=f'\n   <crs:{field}><rdf:Seq>{sequence}\n   </rdf:Seq></crs:{field}>'
    return TEMPLATE.format(attributes=attributes,curves=curves)
