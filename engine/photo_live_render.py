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
    count=len(result.get('faces') or [])
    if count>=2:return 'group'
    if kind=='portrait':return 'speaker'
    if kind=='scene' and count==1 and aspect<1.23:return 'speaker'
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


def _refine_group_landmarks(image, faces):
    """远处合照小脸只信局部复核；不让一个粗检测框直接修改像素。"""
    from cull import _faces
    w,h=image.size
    completed=[]
    retried=0
    for face in faces:
        if face.get('eyes_box') is not None or retried>=8:
            completed.append(face)
            continue
        try:
            ax,ay,ar,ab=map(float,face['box'])
            fw,fh=(ar-ax)*w,(ab-ay)*h
            if not (float(face['focus'])>=18 and min(fw,fh)>=28):
                completed.append(face)
                continue
        except (ValueError,KeyError,TypeError):
            completed.append(face)
            continue
        retried+=1
        x,y=max(0,round(ax*w-.38*fw)),max(0,round(ay*h-.38*fh))
        r,b=min(w,round(ar*w+.38*fw)),min(h,round(ab*h+.38*fh))
        tile=image.crop((x,y,r,b))
        if min(tile.size)<250:
            ratio=min(3.,250/min(tile.size))
            tile=tile.resize(tuple(round(d*ratio) for d in tile.size),Image.Resampling.BICUBIC)
        found,_=_faces(np.ascontiguousarray(tile))
        out=face
        if len(found)==1 and found[0].get('eyes_box'):
            candidate=found[0]
            def project(box):
                return [(x+box[0]*(r-x))/w,(y+box[1]*(b-y))/h,
                        (x+box[2]*(r-x))/w,(y+box[3]*(b-y))/h]
            box=project(candidate['box'])
            cx,cy=(box[0]+box[2])/2,(box[1]+box[3])/2
            if (ax<cx<ar and ay<cy<ab and .48*(ar-ax)<box[2]-box[0]<1.38*(ar-ax)
                    and .48*(ab-ay)<box[3]-box[1]<1.38*(ab-ay)):
                out=dict(face,box=box,eyes_box=project(candidate['eyes_box']))
        completed.append(out)
    return completed


def _balance_group_faces(rgb, original, faces, strength, proxy_size):
    """按脸轻提受阴影影响的皮肤，不把天生深肤色当作曝光问题。"""
    if not strength or len(faces) < 2:
        return rgb
    h,w=original.shape[:2]
    pw,ph=proxy_size
    inspected=[]
    for face in faces:
        # Require landmark-backed geometry, not a coarse Vision-only fallback box.
        try:
            x0,y0,x1,y1=map(float,face['box'])
            ex0,ey0,ex1,ey1=map(float,face['eyes_box'])
            focus=float(face['focus'])
            if not (focus>=18 and 0.008<=x0<ex0<ex1<x1<=.992 and .008<=y0<ey0<ey1<y1<=.992):
                continue
            if min((x1-x0)*pw,(y1-y0)*ph)<32:
                continue
        except (KeyError,ValueError,TypeError):
            continue
        x,y,r,b=round(x0*w),round(y0*h),round(x1*w),round(y1*h)
        if min(r-x,b-y)<24:
            continue
        patch=original[y:b,x:r]
        Y,Cr,Cb=cv2.split(cv2.cvtColor(patch,cv2.COLOR_RGB2YCrCb))
        gy,gx=np.ogrid[:b-y,:r-x]
        # Cheeks below the eyes; exclude eye area, jaw edge and adjacent clothing.
        q=((gx/(r-x)-.5)/.32)**2+((gy/(b-y)-.62)/.25)**2
        # Broad skin gate with tapered ends retains different complexions. It is never
        # the sole permission to adjust: require both landmark geometry and shadow.
        skin=(Cr>=129)&(Cr<=184)&(Cb>=66)&(Cb<=140)
        eligible=(q<.82)&skin&(Y>=25)&(Y<=211)&(np.max(patch,axis=2)<231)
        if np.count_nonzero(eligible)<max(70, .10*np.count_nonzero(q<.82)):
            continue
        q20,q55,q82=np.quantile(Y[eligible],[.20,.55,.82])
        inspected.append((x,y,r,b,q,eligible,Y,float(q20),float(q55),float(q82)))
    if len(inspected)<2:
        return rgb
    # Relative ceiling, not a shared target complexion. A dim face also needs
    # evidence of shade within itself, otherwise uniform dark skin stays untouched.
    reference=float(np.quantile([z[8] for z in inspected],.72))
    overall=np.zeros((h,w),dtype=np.float32)
    for x,y,r,b,q,eligible,Y,lo,mid,light in inspected:
        gap=reference-lo
        if gap<22 or light-lo<19 or lo>=130:
            continue
        shape=np.clip(1-q/.82,0,1)
        shape=(shape*shape*(3-2*shape)).astype(np.float32)
        shade=np.clip((light-Y.astype(np.float32))/max(18.,light-lo),0,1)
        amount=np.float32(np.clip(strength,0,1)*min(.075,gap/255*.45))
        delta=shape*shade*amount*eligible
        # Do not stack proposals when landmarks overlap.
        overall[y:b,x:r]=np.maximum(overall[y:b,x:r],delta)
    active=overall>0
    if not np.any(active):
        return rgb
    result=rgb.copy()
    values=rgb[active].astype(np.float32)
    high=values.max(axis=1)
    # Keep the brightest channel from crossing a deliberately conservative ceiling,
    # and preserve RGB ratios instead of pushing one skin hue toward another.
    limit=np.clip((220.-high)/28.,0,1)
    gain=1.+overall[active]*limit
    result[active]=np.uint8(np.clip(values*gain[:,None]+.5,0,255))
    return result


def _soft_portrait_retouch(rgb, faces, smooth, spots):
    """直播快修可选的轻量保纹理磨皮与瑕疵淡化：仅作用于检测到的人脸脸颊皮肤 ROI，不碰眼眉唇与背景。"""
    smooth = float(np.clip(smooth or 0., 0., 1.))
    spots = float(np.clip(spots or 0., 0., 1.))
    if (not smooth and not spots) or not faces:
        return rgb
    from grade import rgb2lab, lab2rgb
    from portrait_studio import frequency_retouch
    h, w = rgb.shape[:2]
    result = rgb.copy()
    for face in faces[:6]:
        try:
            x0, y0, x1, y1 = (float(v) for v in face['box'])
        except (KeyError, ValueError, TypeError):
            continue
        if not (0 <= x0 < x1 <= 1 and 0 <= y0 < y1 <= 1):
            continue
        px0, py0 = max(0, int(x0 * w)), max(0, int(y0 * h))
        px1, py1 = min(w, int(x1 * w)), min(h, int(y1 * h))
        if min(px1 - px0, py1 - py0) < 36:
            continue
        roi = result[py0:py1, px0:px1]
        rh, rw = roi.shape[:2]
        mask = np.zeros((rh, rw), np.uint8)
        cv2.ellipse(mask, (rw // 2, int(rh * 0.58)), (max(1, int(rw * 0.34)), max(1, int(rh * 0.30))), 0, 0, 360, 255, -1)
        # 挖掉眼眉带与唇部，保留五官锐度
        cv2.rectangle(mask, (int(rw * 0.14), int(rh * 0.24)), (int(rw * 0.86), int(rh * 0.48)), 0, -1)
        cv2.ellipse(mask, (rw // 2, int(rh * 0.76)), (max(1, int(rw * 0.22)), max(1, int(rh * 0.10))), 0, 0, 360, 0, -1)
        ycrcb = cv2.cvtColor(roi, cv2.COLOR_RGB2YCrCb)
        skin = (mask > 0) & (ycrcb[..., 0] > 35) & (ycrcb[..., 1] > 131) & (ycrcb[..., 1] < 196) & (ycrcb[..., 2] > 68) & (ycrcb[..., 2] < 136)
        if np.count_nonzero(skin) < 80:
            continue
        alpha = cv2.GaussianBlur(skin.astype(np.float32), (0, 0), max(1.5, rw * 0.02)) * skin
        lab = rgb2lab(roi.astype(np.float32) / 255.)
        out = frequency_retouch(lab, alpha, smooth) if smooth > 0 else lab.copy()
        if spots > 0:
            a_ch = out[..., 1].astype(np.float32)
            a_blur = cv2.GaussianBlur(a_ch, (0, 0), max(2.0, rw * 0.025))
            red_spots = alpha * np.clip((a_ch - a_blur - 2.4) / 5.0, 0., 1.)
            out[..., 1] -= red_spots * spots * np.clip(a_ch - a_blur, 0., 6.) * 0.65
            l_ch = out[..., 0].astype(np.float32)
            l_blur = cv2.GaussianBlur(l_ch, (0, 0), max(2.0, rw * 0.025))
            out[..., 0] += red_spots * spots * np.clip(l_blur - l_ch, 0., 4.) * 0.55
        updated = np.uint8(np.clip(lab2rgb(out), 0, 1) * 255 + .5)
        result[py0:py1, px0:px1] = np.where(alpha[..., None] > 0.01, updated, roi)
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
        if not angle:
            if scene=='group' and recipe.get('group_face_balance',0)>0:
                located=_refine_group_landmarks(proxy,hints.get('faces') or [])
                edited=_balance_group_faces(edited,orig,located,recipe['group_face_balance'],proxy.size)
            edited=_match_skin(edited,hints.get('faces') or [],recipe)
            if recipe.get('portrait_smooth',0)>0 or recipe.get('portrait_spots',0)>0:
                edited=_soft_portrait_retouch(edited,hints.get('faces') or [],
                                              recipe.get('portrait_smooth',0),recipe.get('portrait_spots',0))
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
