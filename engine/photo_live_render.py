"""照片直播专用、独立于前台 Engine/Store 的渲染器。"""
from io import BytesIO
import math

import cv2
import numpy as np
from PIL import Image
from image_io import load_image
from photo_live import IncompletePhoto, Rendered

try:
    from PIL.ImageCms import createProfile, ImageCmsProfile
    SRGB = ImageCmsProfile(createProfile("sRGB")).tobytes()
except (ImportError, OSError):
    SRGB = None


def straighten_angle(gray):
    """只在足够多的长直线方向一致时拉直，避免把台阶或斜构图拉平。"""
    h,w=gray.shape
    edge=cv2.Canny(gray,60,150)
    lines=cv2.HoughLinesP(edge,1,np.pi/720,32,minLineLength=max(20,int(w*.16)),maxLineGap=max(3,int(w*.012)))
    if lines is None:return 0.
    angles=[]
    # OpenCV 4 returns N×1×4; OpenCV 5 on macOS can return N×4.
    for x0,y0,x1,y1 in np.asarray(lines).reshape(-1,4):
        dx=float(x1-x0); dy=float(y1-y0)
        if abs(dx)<w*.12:continue
        angle=math.degrees(math.atan2(dy,dx))
        angle=(angle+90)%180-90
        if abs(angle)<=8:angles.append((angle,math.hypot(dx,dy)))
    if len(angles)<3:return 0.
    values=np.array(angles); median=np.median(values[:,0])
    agree=abs(values[:,0]-median)<.55
    if values[agree,1].sum()<.64*values[:,1].sum():return 0.
    value=float(np.average(values[agree,0],weights=values[agree,1]))
    return value if .24<=abs(value)<=3. else 0.


def _scene_map(result, aspect):
    kind=result.get('scene')
    if kind in {'audience','group','stage'}:return kind
    if kind=='portrait':return 'speaker'
    if kind=='scene' and len(result.get('faces',[]))==1 and aspect<1.23:return 'speaker'
    if len(result.get('faces',[]))>=3:return 'group'
    return 'venue'


def _color(rgb, data, scene, allow_balance=True):
    """以原色为起点；发光大屏和肤色等复核信号不会当作强制套滤镜。"""
    x=rgb.astype(np.float32)/255.
    y=x[...,0]*.2126+x[...,1]*.7152+x[...,2]*.0722
    middle=float(np.median(y))
    ev=float(np.clip(data.get('exposure',0)+np.clip((.44-middle)*1.45,-.22,.35),-.8,.8))
    neutral=(np.max(x,axis=2)-np.min(x,axis=2)<.13)&(y>.20)&(y<.82)
    if neutral.mean()>.06 and allow_balance:
        n=np.median(x[neutral],axis=0); gain=np.clip((float(n.mean())-n)*.16,-.025,.025)
    else:
        gain=np.zeros(3,dtype=np.float32)
    temp=float(np.clip(data.get('temperature',0)*.025,-.07,.07))
    tint=float(np.clip(data.get('tint',0)*.018,-.04,.04))
    gain+=np.array([temp+tint*.32,-tint,-temp+tint*.32],dtype=np.float32)
    # 自动均衡基于中位亮度，留住暗场与高亮文字；不过滤或重画屏幕。
    out=x*np.float32(2**(ev*.8))+gain[None,None,:]*np.sqrt(y[...,None])
    contrast=float(np.clip(data.get('contrast',0),-.75,2.5))
    lift=float(np.clip(data.get('light',0),-.8,.8))
    if contrast or lift:
        u=np.clip(y,0,1)
        curve=(u-.5)*u*(1-u)*contrast*.40 + u*(1-u)*lift*.25
        out+=curve[...,None]
    sat=float(np.clip(data.get('saturation',1),.15,1.9))
    vib=float(np.clip(data.get('vibrance',0),-.8,.8))
    if sat != 1 or vib:
        base=(out[...,0]*.2126+out[...,1]*.7152+out[...,2]*.0722)[...,None]
        chroma=np.clip(np.max(x,axis=2)-np.min(x,axis=2),0,1)
        relative=sat+vib*.45*(1-chroma)
        out=base+(out-base)*relative[...,None]
    high=float(np.clip(data.get('highlights',0)*.055,-.10,.10))
    out+=high*np.clip((y[...,None]-.6)/.4,0,1)
    if scene=='stage':
        w=np.clip((y-.63)/.27,0,1)
        w=w*w*(3-2*w)
        # 接近原图饱和的屏幕内容不再额外提亮；保护彩色文字的细节。
        target=np.minimum(out, x+.012)
        out=out*(1-w[...,None])+target*w[...,None]
    return np.uint8(np.clip(out,0,1)*255+.5)


def _skin_mask(rgb, faces):
    # Only cheeks inside a detected face, not similarly colored furniture or garments.
    h,w=rgb.shape[:2]
    mask=np.zeros((h,w),np.uint8)
    for face in faces:
        try: x0,y0,x1,y1=(float(z) for z in face['box'])
        except (KeyError,ValueError,TypeError): continue
        if not (0<=x0<x1<=1 and 0<=y0<y1<=1): continue
        center=(round((x0+x1)*.5*w),round((y0+(y1-y0)*.62)*h))
        radius=(max(1,round((x1-x0)*w*.28)),max(1,round((y1-y0)*h*.20)))
        cv2.ellipse(mask,center,radius,0,0,360,255,-1)
    x=cv2.cvtColor(rgb,cv2.COLOR_RGB2YCrCb)
    keep=(x[...,0]>30)&(x[...,1]>131)&(x[...,1]<183)&(x[...,2]>68)&(x[...,2]<136)
    return (mask>0)&keep


def skin_sample(rgb,faces):
    selected=_skin_mask(rgb,faces)
    if np.count_nonzero(selected)<60:return None
    lab=cv2.cvtColor(rgb.astype(np.float32)/255,cv2.COLOR_RGB2Lab)
    return tuple(float(v) for v in np.median(lab[selected],axis=0))


def _match_skin(rgb,faces,recipe):
    if not {'skin_l','skin_a','skin_b'}<=set(recipe):return rgb
    selected=_skin_mask(rgb,faces)
    if np.count_nonzero(selected)<60:return rgb
    x=rgb.astype(np.float32)/255
    lab=cv2.cvtColor(x,cv2.COLOR_RGB2Lab)
    source=np.median(lab[selected],axis=0)
    ref=np.array([recipe[k] for k in ('skin_l','skin_a','skin_b')],dtype=np.float32)
    delta=np.clip((ref-source)*.30,[-4,-3,-3],[4,3,3]).astype(np.float32)
    weight=cv2.GaussianBlur(selected.astype(np.float32),(0,0),max(2.,rgb.shape[1]*.003))
    out=cv2.cvtColor(lab+weight[...,None]*delta,cv2.COLOR_Lab2RGB)
    result=rgb.copy()
    used=weight>.002
    result[used]=np.uint8(np.clip(out[used],0,1)*255+.5)
    return result


def extract_sample_supported(path):
    from cull import analyze
    image=load_image(path,long=640).convert('RGB')
    hints=analyze(image,source=path)
    vals=skin_sample(np.asarray(image),hints.get('faces',[]))
    return dict(zip(('skin_l','skin_a','skin_b'),vals or ()))


def make_renderer(*, classify=None, edge=2560):
    if classify is None:
        from cull import analyze
        classify=analyze
    edge=int(edge)
    if not 256<=edge<=2560:raise ValueError("现场成片长边无效")

    def run(path, recipes):
        try:
            image=load_image(path,long=edge).convert('RGB')
        except (OSError, ValueError) as exc:
            raise IncompletePhoto("照片未就绪或格式无法解码") from exc
        proxy=image.copy(); proxy.thumbnail((640,640),Image.Resampling.BILINEAR)
        hints=classify(proxy,source=path)
        scene=_scene_map(hints, image.width/image.height)
        gray=np.asarray(proxy.convert('L'))
        angle=straighten_angle(gray)
        if angle:
            # PIL 逆时针为正；屏幕坐标向下，正斜率画面应逆时针。
            image=image.rotate(angle, Image.Resampling.BICUBIC)
            ow,oh=image.size
            a=math.radians(abs(angle))
            shrink=max(ow/oh,oh/ow)*math.sin(a) + (1-math.cos(a))
            pad_x=round(ow*shrink/2); pad_y=round(oh*shrink/2)
            if pad_x and pad_y and 2*pad_x<ow*.2 and 2*pad_y<oh*.2:
                image=image.crop((pad_x,pad_y,ow-pad_x,oh-pad_y))
        orig=np.asarray(image)
        recipe=recipes.get(scene,{})
        edited=_color(orig, recipe, scene)
        if not angle: edited=_match_skin(edited,hints.get('faces',[]),recipe)
        output=Image.fromarray(edited,'RGB')
        flags=[]
        faces=hints.get('faces') or []
        if any(isinstance(face.get('blink'),(int,float)) and face['blink'] >= .27 for face in faces):
            flags.append("有人闭眼")
        focus=hints.get('focus')
        if isinstance(focus,(int,float)) and focus<25:
            flags.append("焦点需要确认")
        if hints.get('highlight',0)>.055 and scene=='stage':
            flags.append("大屏亮部需要确认")
        if hints.get('shadow',0)>.27 and faces:
            flags.append("人物可能在逆光中")
        if faces and not hints.get('eyes_checked') and scene in {'speaker','group'}:
            flags.append("眼睛状态未能核实")
        buffer=BytesIO()
        output.save(buffer,'JPEG',quality=91,optimize=False,icc_profile=SRGB)
        return Rendered(buffer.getvalue(),tuple(flags),scene)
    return run
