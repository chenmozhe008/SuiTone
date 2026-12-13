"""photo-edit 调色：节点式、分区（AI 遮罩）、全程 Lab + float，不出断层。

节点顺序（对应达芬奇思路）：
  1 一级：黑白点        2 去雾：暗通道 + 导向滤波（整张图统一，天空只给一半）
  3 对比曲线 + 轻微局部对比
  4 水：锁到一个绝对目标色（多张统一），保留原有明暗/波纹，高光碎光不动
  5 天：色相拉向干净蓝，轻微加深       6 土地：秋叶提饱和、绿色收向橄榄、暗坡回暖
用法：
  from grade import grade, load
  out = grade(load('IMG_1.jpg'), water=(54,-17,-7), dehaze=1.0)
  近景/俯拍（雾很薄）dehaze 给 0.35–0.6，大远景 1.0。
遮罩模型：SegFormer-B2 ADE20K ONNX，放在 ~/.cache/photo-edit/segformer/（model.onnx + config.json）。
  缺失时：curl -x http://127.0.0.1:7897 -L -o model.onnx https://huggingface.co/Xenova/segformer-b2-finetuned-ade-512-512/resolve/main/onnx/model.onnx （config.json 同路径）
"""
import os, json
import cv2
import numpy as np
from PIL import Image, ImageOps, ImageFilter

from paths import ASSETS
MD=str(ASSETS/'segformer')

# ---------- basics ----------
_M=np.array([[0.4124,0.3576,0.1805],[0.2126,0.7152,0.0722],[0.0193,0.1192,0.9505]]); _Mi=np.linalg.inv(_M); _WP=np.array([0.95047,1.0,1.08883])
def _pow(c,p):
    # cv2.pow 比 numpy 快约 7 倍；浮点误差 3e-7，远小于 8 位输出的一级（4e-3）。
    return cv2.pow(np.asarray(c,np.float32),p)
def _lin(c): return np.where(c<=0.04045,c/12.92,_pow(np.maximum(c+0.055,0)/1.055,2.4))
def _gam(c): c=np.clip(c,0,1); return np.where(c<=0.0031308,c*12.92,1.055*_pow(c,1/2.4)-0.055)
def _expose(a,ev,highlights):
    linear=_lin(a)*2**ev
    if ev>0 and highlights<0:
        # 在截断前对亮部做连续肩部压缩，保持线性 RGB 比例和高光细节。
        knee=1-.5*min(-highlights,1.)
        peak=linear.max(axis=-1,keepdims=True)
        shoulder=knee+(1-knee)*(-np.expm1(-np.maximum(peak-knee,0)/(1-knee)))
        linear=linear*np.where(peak>knee,shoulder/np.maximum(peak,1e-12),1.)
    return _gam(linear)
# 全局白平衡 v2：以 D65 为源，色温暖端约为 D50，冷端约为 D93。
# 参数仍然是编辑相对值，不把相机未做标定的相对量标成开尔文。
_BRADFORD = np.array([[.8951, .2664, -.1614],
                      [-.7502, 1.7135, .0367],
                      [.0389, -.0685, 1.0296]])
_SOURCE_WHITE = _M @ np.ones(3)
_CONES = _BRADFORD @ _SOURCE_WHITE
_TO_CONES = _BRADFORD @ _M
_FROM_CONES = np.linalg.inv(_TO_CONES)


def bradford_matrix(temperature, tint):
    """线性 sRGB → XYZ → LMS；按锥体通道比适应，再回到线性 RGB。"""
    if not temperature and not tint:
        return np.eye(3)
    anchor = np.array([.96422, 1., .82521]) if temperature >= 0 else np.array([.95256, 1., 1.41410])
    ratios = (_BRADFORD @ anchor / _CONES) ** abs(temperature)
    # 正值偏洋红，负值偏绿。目标白点总亮度归一，避免把白平衡变成曝光。
    ratios *= np.exp(np.array([.045, -.062, .053]) * tint)
    transform = _FROM_CONES @ np.diag(ratios) @ _TO_CONES
    return transform / (_M[1] @ transform @ np.ones(3))


def linear_balance(rgb, temperature, tint, exposure, roll_off, highlights):
    """曝光、白平衡都在线性空间完成，按三通道共用的肩部系数保留亮部色相。"""
    linear = _lin(rgb) * (2. ** exposure)
    if temperature or tint:
        linear = linear @ bradford_matrix(temperature, tint).astype(linear.dtype).T
    width = max(.66 * roll_off, -.5 * highlights if exposure > 0 else 0.)
    if width > 0:
        peak = np.max(linear, axis=-1, keepdims=True)
        knee = 1. - width
        delta = np.maximum(peak - knee, 0.)
        # 有理式肩部：膝点斜率 1、上界 1，负调整和暗部不动。
        shoulder = knee + width * delta / (width + delta)
        linear = linear * np.where(peak > knee, shoulder / np.maximum(peak, 1e-12), 1.)
    return _gam(linear)


def color_density_lab(lab, amount):
    """按色度压低染料亮度，而不是全图提高饱和度；中性色、极暗和浅肤色少受影响。"""
    if not amount:
        return lab
    L, a, b = np.moveaxis(lab, -1, 0)
    chroma = np.hypot(a, b)
    # 青蓝、红黄、绿三类色相用相同的密度曲线，不改变 a:b 的比值。
    pigment = ss(chroma, 6, 64) * ss(L, 7, 29) * (1 - ss(L, 85, 100))
    skin = ss(a, 3, 12) * ss(b, 2, 10) * (1 - ss(chroma, 30, 54)) * ss(L, 30, 55)
    weight = amount * pigment * (1 - .6 * skin)
    chroma_gain = 1 + weight * (.045 - .125 * ss(chroma, 48, 93))
    return np.stack((L - 6.0 * weight, a * chroma_gain, b * chroma_gain), axis=-1)


def rgb2lab(a):
    x=_lin(a)@_M.T.astype(a.dtype)/_WP.astype(a.dtype); f=np.where(x>0.008856,np.cbrt(x),7.787*x+16/116)
    return np.stack([116*f[...,1]-16,500*(f[...,0]-f[...,1]),200*(f[...,1]-f[...,2])],-1)
def lab2rgb(l):
    fy=(l[...,0]+16)/116; fx=fy+l[...,1]/500; fz=fy-l[...,2]/200; f=np.stack([fx,fy,fz],-1); cube=f*f*f
    return _gam(np.where(cube>0.008856,cube,(f-16/116)/7.787)*_WP.astype(l.dtype)@_Mi.T.astype(l.dtype))
def ss(x,a,b): t=np.clip((x-a)/(b-a),0,1); return t*t*(3-2*t)
def _protect_contrast_highlights(original, adjusted):
    """平滑压缩对比增强造成的亮部增量，避免把原有细节推成一片白。"""
    increase=np.maximum(adjusted-original,0)
    room=np.maximum(100-original,0)
    safe=np.maximum(room,1e-9)
    compressed=room*(-np.expm1(-increase/safe))
    return np.where(increase>0,original+compressed,adjusted)
def blur(m,r):
    H,W=m.shape; k=max(int(r),1)
    return np.asarray(Image.fromarray(m.astype(np.float32),'F').resize((max(W//k,2),max(H//k,2)),Image.BOX).resize((W,H),Image.BICUBIC))
def hue_pull(A,B,deg,k,w):
    C=np.hypot(A,B); h=np.arctan2(B,A); d=(np.deg2rad(deg)-h+np.pi)%(2*np.pi)-np.pi; h2=h+k*w*d
    return C*np.cos(h2), C*np.sin(h2)
def load(path, crop=None, long=4032):
    """crop = (l,t,r,b) fractions; HEIC 先用 sips 转 jpg"""
    im=ImageOps.exif_transpose(Image.open(path)).convert('RGB')
    if crop: W,H=im.size; im=im.crop((int(W*crop[0]),int(H*crop[1]),int(W*crop[2]),int(H*crop[3])))
    s=long/max(im.size)
    return im.resize((int(im.width*s),int(im.height*s)),Image.LANCZOS) if s<1 else im

# ---------- masks ----------
_sess=None
def seg(img):
    """returns soft water / sky masks at image size"""
    from segmentation import probabilities, mask
    p = probabilities(img)
    return mask(img, ['water','sea','river','lake','swimming pool'], p), mask(img, ['sky'], p)
def seg_classes(img, names):
    """soft mask (image size) for any ADE20K labels, e.g. ['person'], ['railing','fence'], ['car']"""
    from segmentation import mask
    return mask(img, names)

def _refine(m,lab,r):
    """岸线：边界带内按「离本地水色近还是离本地岸色近」逐像素判，偏向判岸（防青边）"""
    band=blur(m,max(r//2,4)); band=(band>0.05)&(band<0.95)
    def lm(w):
        den=np.maximum(blur(w,r*3),0)+1e-3; return np.stack([blur(lab[...,i]*w,r*3)/den for i in range(3)],-1)
    wt=np.array([0.5,1,1]); mw,ml=lm((m>0.9)*1.0),lm((m<0.1)*1.0)
    dw=np.linalg.norm((lab-mw)*wt,axis=-1); dl=np.linalg.norm((lab-ml)*wt,axis=-1)
    return np.clip(blur(np.where(band,1/(1+np.exp(np.clip(-(dl-dw-4)/2.5,-50,50))),m),2),0,1)
def masks(img,lab,segmentation=None):
    W,H=img.size; wm,sm=seg(img) if segmentation is None else segmentation
    if wm.mean()>0.5:   # 近景满幅水面：模型会把碎光认成天 -> 天并入水，只排除有把握的陆地
        other=np.clip(1-wm-sm,0,1); wm=np.clip(1-blur(ss(other,0.6,0.9),max(W//40,8)),0,1); sm=np.zeros_like(sm)
    else: wm=_refine(wm,lab,max(W//60,8))
    wm=ss(wm,0.35,0.65); sm=ss(sm,0.35,0.65)
    if wm.sum()>W*H*0.01:   # 暖色守卫：芦苇沙嘴/泥滩/倒影里的暖色不染成水
        mu=lab[wm>0.8].mean(0) if (wm>0.8).any() else lab.reshape(-1,3).mean(0)
        wm=wm*np.clip(1-blur(ss(lab[...,2]-mu[2],6,12),3),0,1)
    return wm,sm

# ---------- dehaze ----------
def _boxf(x,r):
    H,W=x.shape; c=np.cumsum(np.cumsum(np.pad(x,((1,0),(1,0))),0),1)
    y0=np.clip(np.arange(H)-r,0,H); y1=np.clip(np.arange(H)+r+1,0,H); x0=np.clip(np.arange(W)-r,0,W); x1=np.clip(np.arange(W)+r+1,0,W)
    return (c[y1][:,x1]-c[y0][:,x1]-c[y1][:,x0]+c[y0][:,x0])/((y1-y0)[:,None]*(x1-x0)[None,:])
def _guided(I,p,r,eps=1e-3):
    mI,mp=_boxf(I,r),_boxf(p,r); a=(_boxf(I*p,r)-mI*mp)/(_boxf(I*I,r)-mI*mI+eps); b=mp-a*mI
    return _boxf(a,r)*I+_boxf(b,r)
def dehaze(a,omega=0.65,tmin=0.55,r=7,return_fields=False):
    H,W=a.shape[:2]; k=max(W//1000,1); sw,sh=W//k,H//k
    sa=np.asarray(Image.fromarray((a*255).astype(np.uint8)).resize((sw,sh),Image.BOX),np.float64)/255
    dc=np.asarray(Image.fromarray((sa.min(-1)*255).astype(np.uint8)).filter(ImageFilter.MinFilter(2*r+1)),np.float64)/255
    idx=np.argsort(dc.ravel())[-max(dc.size//1000,1):]; A=np.clip(sa.reshape(-1,3)[idx].mean(0),0.6,1.0)
    t=_guided(sa.mean(-1),1-omega*dc/A.max(),max(sw//40,8))
    t=np.clip(np.asarray(Image.fromarray(t.astype(np.float32),'F').resize((W,H),Image.BICUBIC)),tmin,1)[...,None]
    out=np.clip((a-A)/t+A,0,1)
    return (out,A,t[...,0]) if return_fields else out

# ---------- grade ----------
def grade_array(img, water=(54.0,-17.0,-7.0), water_var=0.6, dehaze_amt=1.0,
                sky_hue=-100.0, autumn=0.25, black_white=0.5, contrast=1.0,
                exposure=0.0, saturation=1.0, enabled=None, regions=None,
                match_strength=1.0, skin_match=None, skin_protect=False, smooth=0.0, bright=0.0, analysis=None,auto_dehaze=False,
                temperature=0.0,tint=0.0,highlights=0.0,shadows=0.0,effect_strength=1.0,
                shadow_hue=-160.,shadow_chroma=0.,highlight_hue=65.,highlight_chroma=0.,fade=0.,
                midtone_hue=0.,midtone_chroma=0.,color_balance=0.,clarity=0.,
                skin_deyellow=0.,skin_rosy=0.,face_light=0.,skin_spot_fade=0.,group_face_balance=0.,hsl=None,
                whites=0.,blacks=0.,light=0.,vibrance=0.,texture=0.,local=None,manual_masks=None,
                rotation=None,angle=None,flip=None,crop=None,rotation_expanded=None,curves=None,
                sharpen_amount=0.,sharpen_radius=1.,sharpen_detail=.25,sharpen_mask=0.,hsl_input=False,
                white_balance_version=1,color_density=0.,highlight_roll_off=0.,lut_id='',lut_strength=1.):
    # 裁切、旋转、拉直和翻转在渲染之后单独套用，调色这里不参与。
    if auto_dehaze:
        if analysis is None:
            from analysis import Analysis
            analysis=Analysis(img)
        dehaze_amt=analysis.recommended_dehaze()
    a=np.asarray(img).astype(np.float64)/255 if analysis is None else analysis.rgb.copy()
    H,W=a.shape[:2]; enabled=enabled or {}
    on=lambda n: enabled.get(n, True) and (enabled.get('light',True) if n in ('levels','dehaze','contrast') else True)
    wm,sm=masks(img,rgb2lab(a)) if analysis is None else (analysis.water,analysis.sky)
    # 1+2 去雾（天空一半、宽羽化防山脊白边）+ 黑白点
    skw=analysis.sky_blurred if getattr(analysis,'global_fields',False) else np.clip(blur(sm,max(W//25,8)),0,1)
    if analysis is not None and not getattr(analysis,'global_fields',False): analysis.sky_blurred=skw
    if on('dehaze') and dehaze_amt:
        if analysis is not None and analysis.dehazed is None:
            analysis.dehazed,analysis.dehaze_A,analysis.dehaze_t=dehaze(a,return_fields=True)
        dz=dehaze(a) if analysis is None else analysis.dehazed
        w=((1-0.4*wm)*(1-0.5*skw))[...,None]*dehaze_amt; a=a*(1-w)+dz*w
    lv=a.copy()
    level_points=[]
    for c in range(3):
        l,h=analysis.level_points[c] if getattr(analysis,'global_fields',False) else np.percentile(a[...,c],[0.4,99.6])
        level_points.append((l,h));lv[...,c]=np.clip((a[...,c]-l)/max(h-l,1e-3),0,1)
    if analysis is not None and not getattr(analysis,'global_fields',False): analysis.level_points=level_points
    k=black_white if on('levels') else 0; a=a*(1-k)+lv*k
    wb = white_balance_version == 2 and on('color') and (temperature or tint)
    shoulder = highlight_roll_off if on('light') else 0.
    if wb or shoulder:
        a = linear_balance(a, temperature if wb else 0., tint if wb else 0.,
                           exposure if on('light') else 0., shoulder, highlights if on('light') else 0.)
    elif exposure and on('light'):
        a = _expose(a,exposure,highlights)
    lab=rgb2lab(a); L,A,B=lab[...,0].copy(),lab[...,1].copy(),lab[...,2].copy()
    # 3 对比
    if on('contrast'):
        old=L.copy()
        if getattr(analysis, 'global_curve_only', False):
            local_blur = L
        else:
            local_blur=analysis.contrast_blur if getattr(analysis,'global_fields',False) else blur(L,40)
        if analysis is not None and not getattr(analysis,'global_fields',False): analysis.contrast_blur=local_blur
        L=L+0.15*(L-local_blur); L=100*np.interp(L/100,[0,0.1,0.3,0.5,0.7,0.9,1],[0,0.09,0.28,0.5,0.72,0.91,1]); L=old+(L-old)*contrast
        L=_protect_contrast_highlights(old,L)
    # 4 水：绝对目标色
    if on('water') and getattr(analysis,'water_active',wm.sum()>W*H*0.01):
        sel=wm>0.8
        if not sel.any(): sel=wm>0.35
        mu=analysis.water_mean if getattr(analysis,'global_fields',False) else np.array([L[sel].mean(),A[sel].mean(),B[sel].mean()])
        if analysis is not None and not getattr(analysis,'global_fields',False): analysis.water_mean=mu
        keep=1-ss(L,80,95); m=wm*keep
        L=L*(1-wm)+(water[0]+0.75*(L-mu[0]))*wm
        A=A*(1-m)+(water[1]+water_var*(A-mu[1]))*m; B=B*(1-m)+(water[2]+water_var*(B-mu[2]))*m
    # 5 天
    if on('sky') and getattr(analysis,'sky_active',sm.sum()>W*H*0.01):
        A3,B3=hue_pull(A,B,sky_hue,0.5,sm); A=A*(1-sm)+A3*sm; B=B*(1-sm)+B3*sm-3*sm; L=L-1.5*sm
    # 6 土地
    land=np.clip(1-wm-sm,0,1) if on('land') else np.zeros_like(wm); C0=np.hypot(A,B); lw=land*ss(C0,5,14)*(1-ss(-B,-1,4))
    A2,B2=hue_pull(A,B,70.0,0.35,lw); A=A*(1-lw)+A2*lw; B=B*(1-lw)+B2*lw
    A=A*(1+autumn*lw); B=B*(1+autumn*lw)
    shd=land*(1-ss(L,25,55))*(1-ss(C0,8,16)); B=B+4*shd; A=A+0.5*shd; L=L+3*shd   # 去雾后暗坡发紫 -> 回暖
    sat=saturation if on('color') else 1
    if on('light'):
        # 「光线」总滑块：只推中间调，两端不动，避免拉过头变灰或爆白。
        if light:L=L+light*16*np.sin(np.pi*np.clip(L,0,100)/100)
        L=L+shadows*18*(1-ss(L,12,62))*ss(L,0,8)
        L=L+highlights*18*ss(L,42,85)*(1-ss(L,96,100))
        if whites:L=L+whites*12*ss(L,55,96)
        if blacks:L=L+blacks*12*(1-ss(L,4,40))
    if on('color'):
        if white_balance_version == 1:
            # 历史工程和历史风格文件：保留原本的 Lab 偏移，不隐式迁移。
            mid=.3+.7*np.clip(1-np.abs(L-50)/50,0,1)
            A=A+tint*7*mid; B=B+temperature*10*mid
        if shadow_chroma or highlight_chroma or midtone_chroma:
            shift=color_balance*18.
            shadow=(1-ss(L,18+shift,62+shift))*ss(L,0,10)*shadow_chroma
            highlight=ss(L,45+shift,86+shift)*(1-ss(L,98,100))*highlight_chroma
            mid_w=(np.sin(np.pi*np.clip(L,0,100)/100)**1.5)*midtone_chroma if midtone_chroma else 0.
            A=A+shadow*np.cos(np.deg2rad(shadow_hue))+highlight*np.cos(np.deg2rad(highlight_hue))+mid_w*np.cos(np.deg2rad(midtone_hue))
            B=B+shadow*np.sin(np.deg2rad(shadow_hue))+highlight*np.sin(np.deg2rad(highlight_hue))+mid_w*np.sin(np.deg2rad(midtone_hue))
    if clarity and on('light'):
        # 清晰度：中间调局部反差，导向滤波保边防白边；正值通透立体，负值柔和奶油。
        if analysis is not None and getattr(analysis,'global_fields',False) and hasattr(analysis,'clarity_blur'):
            c_base=analysis.clarity_blur
        else:
            c_base=_guided(L.astype(np.float32)/100,L.astype(np.float32)/100,max(W//60,6),eps=4e-3)*100
            if analysis is not None and not getattr(analysis,'global_fields',False): analysis.clarity_blur=c_base
        c_mid=np.sin(np.pi*np.clip(L,0,100)/100)
        L_new=np.clip(L+clarity*.75*(L-c_base)*c_mid,0,100)
        L=_protect_contrast_highlights(L,L_new) if clarity>0 else L_new
    if fade and on('light'):L=L+fade*14*(1-ss(L,0,58))
    lab=np.stack([L,A*sat,B*sat],-1)
    if hsl_input:return np.clip(lab2rgb(lab),0,1)
    if hsl and on('color'):lab=apply_hsl(lab,hsl)
    if vibrance and on('color'):
        # 「颜色」总滑块：加色时优先补淡的颜色，已经很浓的少动；减色时整体收。
        C=np.hypot(lab[...,1],lab[...,2])
        f=1+vibrance*(.8*(1-ss(C,10,60)) if vibrance>0 else .7)
        lab[...,1]*=f;lab[...,2]*=f
    if curves:
        lab=apply_tone_curves(lab,curves)
    if color_density and on('color'):
        lab = color_density_lab(lab, color_density)
    if lut_id and lut_strength > 0 and on('color'):
        from cube_store import resolve_cube
        from lut import tetrahedral
        rgb = lab2rgb(lab)
        mapped = np.clip(tetrahedral(resolve_cube(lut_id), rgb), 0, 1)
        lab = rgb2lab(rgb + (mapped - rgb) * lut_strength)
    if regions and on('match'):
        from match import apply_regions
        if analysis is None:
            from analysis import Analysis
            analysis=Analysis(img)
        lab=apply_regions(lab,analysis,regions,match_strength)
    if local:
        if analysis is None:
            from analysis import Analysis
            analysis=Analysis(img)
        lab=apply_local(lab,analysis,local,W,manual_masks or {})
    if on('portrait') and (skin_protect or smooth or bright or face_light or skin_deyellow or skin_rosy or skin_spot_fade or group_face_balance):
        if analysis is None:
            from analysis import Analysis
            analysis=Analysis(img)
        if analysis.skin.any():
            from portrait import adjust_lab
            lab=adjust_lab(analysis.lab,lab,analysis.skin,skin_protect,smooth,bright,
                           face_light=face_light,skin_deyellow=skin_deyellow,skin_rosy=skin_rosy,
                           face_mask=getattr(analysis,"face_light_mask",None))
        if skin_spot_fade:
            from portrait import facial_spot_correction
            correction=facial_spot_correction(analysis)
            if correction is not None:
                lift=skin_spot_fade*correction[...,0]
                lab[...,0]=np.where(lift>0,np.minimum(lab[...,0]+lift,100),lab[...,0])
                lab[...,1]-=skin_spot_fade*correction[...,1]
        if group_face_balance:
            from portrait import group_face_lift
            boost=group_face_lift(analysis)
            if boost is not None:
                lightness=lab[...,0]
                lift=group_face_balance*boost*np.clip((88-lightness)/30,0,1)
                lab[...,0]=lightness+lift
    if skin_match and skin_match['strength']:
        if analysis is None:
            from analysis import Analysis
            analysis=Analysis(img)
        from match import face_match_mask
        face_skin=analysis.face_match_mask if getattr(analysis,'global_fields',False) else face_match_mask(analysis,skin_match.get('geometry'))
        if face_skin is not None:
            weight=face_skin*skin_match['strength']
            lab[...,1]+=weight*skin_match['a_shift']
            lab[...,2]+=weight*skin_match['b_shift']
    if texture:lab=apply_texture(lab,analysis,texture,W,H)
    if sharpen_amount:
        frame=getattr(analysis,'frame',None)
        edge=max(frame[1:]) if frame else max(W,H)
        lab[...,0]=sharpen_luminance(lab[...,0],sharpen_amount,sharpen_sigma(sharpen_radius,edge),
                                     sharpen_detail,sharpen_mask)
    if effect_strength<1:
        original=analysis.lab if analysis is not None else rgb2lab(np.asarray(img,np.float64)/255)
        lab=original+(lab-original)*effect_strength
    return lab2rgb(lab)


def apply_tone_curves(lab, curves):
    def active(channel):
        return any(x != y for x,y in curves.get(channel, ()))

    def map_values(channel, values):
        x,y=np.asarray(curves[channel]).T
        return np.interp(values,x,y)

    if active('luma'):
        lab=lab.copy()
        lab[...,0]=100*map_values('luma',lab[...,0]/100)
    channels=[(i,key) for i,key in enumerate(('red','green','blue')) if active(key)]
    if channels:
        rgb=np.clip(lab2rgb(lab),0,1)
        for i,key in channels:
            rgb[...,i]=map_values(key,rgb[...,i])
        lab=rgb2lab(rgb)
    return lab


def sharpen_sigma(radius, edge):
    return max(.4,radius*edge/1200)


def sharpen_luminance(luma, amount, sigma, detail, masking):
    coarse=cv2.GaussianBlur(luma,(0,0),sigma)
    fine=cv2.GaussianBlur(luma,(0,0),max(.35,sigma*.45))
    high=(1-detail)*(luma-coarse)+detail*(luma-fine)
    if masking:
        high=high*ss(np.abs(luma-coarse),masking*2.5,masking*9)
    return np.clip(luma+amount*np.clip(high,-12,12),0,100)


HSL_BANDS=('red','orange','yellow','green','aqua','blue','purple','magenta')
HSL_FIELDS=('h','s','l')
_HSL_CENTERS=(0.,30.,60.,120.,180.,230.,275.,320.)


def _rgb_hue(rgb):
    """返回 sRGB 色相角 [0, 360)，与 Lightroom 八色分段一致。"""
    r,g,b=rgb[...,0],rgb[...,1],rgb[...,2]
    mx=np.maximum(np.maximum(r,g),b); mn=np.minimum(np.minimum(r,g),b); d=mx-mn
    safe=np.where(d>1e-6,d,1.)
    h=np.zeros_like(mx)
    m_r=(d>1e-6)&(mx==r); m_g=(d>1e-6)&(mx==g)&(~m_r); m_b=(d>1e-6)&(~m_r)&(~m_g)
    h=np.where(m_r,((g-b)/safe)%6.,h)
    h=np.where(m_g,(b-r)/safe+2.,h)
    h=np.where(m_b,(r-g)/safe+4.,h)
    return (h*60.)%360.


def hsl_band_at(image,x,y):
    """以取样点周边可靠色像素的最强色带为准，灰色或低信心时返回空。"""
    width,height=image.size
    px,py=min(width-1,int(x*width)),min(height-1,int(y*height))
    radius=max(2,min(6,round(max(width,height)/350)))
    patch=image.crop((max(0,px-radius),max(0,py-radius),min(width,px+radius+1),min(height,py+radius+1)))
    rgb=np.asarray(patch.convert('RGB'),np.float64)/255
    hue=_rgb_hue(rgb).ravel()
    lab=rgb2lab(rgb)
    weight=ss(np.hypot(lab[...,1],lab[...,2]),7.,17.).ravel()
    gap=np.abs((hue[:,None]-np.asarray(_HSL_CENTERS)+180)%360-180)
    votes=np.bincount(np.argmin(gap,axis=1),weights=weight,minlength=len(HSL_BANDS))
    winner=int(np.argmax(votes))
    if votes[winner] < .28*weight.size or votes[winner] < .55*votes.sum():
        return None
    return HSL_BANDS[winner]


def apply_hsl(lab,hsl):
    """八色 HSL：按 sRGB 色相平滑分区，中性灰自动门控，无接缝无色阶断层。"""
    active=[(i,name,hsl[name]) for i,name in enumerate(HSL_BANDS)
            if name in hsl and any(float(hsl[name].get(f,0.)) for f in HSL_FIELDS)]
    if not active:return lab
    L,A,B=lab[...,0].copy(),lab[...,1].copy(),lab[...,2].copy()
    C=np.hypot(A,B)
    gate=ss(C,4.,14.)
    hue=_rgb_hue(np.clip(lab2rgb(lab),0,1))
    dh=np.zeros_like(L); ds=np.zeros_like(L); dl=np.zeros_like(L)
    n=len(_HSL_CENTERS)
    for i,_name,vals in active:
        c=_HSL_CENTERS[i]
        dl_deg=(c-_HSL_CENTERS[(i-1)%n])%360.
        dr_deg=(_HSL_CENTERS[(i+1)%n]-c)%360.
        delta=(hue-c+180.)%360.-180.
        t=np.where(delta<0,-delta/dl_deg,delta/dr_deg)
        w=np.where(t<1.,.5*(1.+np.cos(np.pi*np.clip(t,0.,1.))),0.)*gate
        h_v=float(vals.get('h',0.)); s_v=float(vals.get('s',0.)); l_v=float(vals.get('l',0.))
        if h_v:dh=dh+w*h_v*np.deg2rad(30.)
        if s_v:ds=ds+w*s_v
        if l_v:dl=dl+w*l_v*18.
    if np.any(dh):
        cos_h,sin_h=np.cos(dh),np.sin(dh)
        A,B=A*cos_h-B*sin_h,A*sin_h+B*cos_h
    if np.any(ds):
        scale=np.clip(1.+ds,0.,2.5)
        A=A*scale; B=B*scale
    if np.any(dl):
        l_w=np.clip(1.-np.abs(L-50.)/55.,.15,1.)
        L=np.clip(L+dl*l_w,0.,100.)
    return np.stack([L,A,B],-1)


LOCAL_FIELDS=dict(exposure=(-1,1),contrast=(-1,1),highlights=(-1,1),temperature=(-1,1),
                  saturation=(-1,1),hue=(-180,180),feather=(0,1))


def local_mask(analysis,name,feather,W,manual_masks=None):
    """区域遮罩按羽化程度放宽边缘；分条渲染时直接取预览算好的那一份。"""
    cache=analysis.__dict__.setdefault('local_masks',{})
    selection=(manual_masks or {}).get(name)
    if selection is None:key=(name,round(float(feather),3))
    else:
        import json
        key=(name,round(float(feather),3),json.dumps(selection,sort_keys=True,separators=(',',':')))
    if getattr(analysis,'global_fields',False):return cache[key]
    if key not in cache:
        if len(cache)>=64:cache.clear()
        if selection is None:
            m=analysis.region(name)
        else:
            from inpaint import shape_mask
            from PIL import ImageDraw
            from geometry import apply,recover_mask
            image=analysis.image
            trace=[]
            if selection.get('geometry'):image=apply(image,selection['geometry'],trace)
            if any(selection.get(k) is not None for k in ('strokes','polygon','point','parts')):
                m=shape_mask(image,selection.get('strokes'),selection.get('radius'),selection.get('polygon'),selection.get('point'),
                             selection.get('parts'),allow_large=True)
            else:
                mask=Image.new('L',image.size,0);draw=ImageDraw.Draw(mask)
                l,t,r,b=selection['box'];draw.rectangle((int(l*image.width),int(t*image.height),int(r*image.width),int(b*image.height)),fill=255)
                m=np.asarray(mask,dtype=np.float32)/255
            if trace:m=recover_mask(m,trace)
        m=np.clip(blur(m,max(2,feather*W/25)),0,1) if feather>.02 else m
        # 人物的分割边界粗，羽化后会漫出轮廓发虚；贴回照片真实边缘。其他区域本来就要宽过渡。
        if selection is None and name=='person':
            m=np.clip(_guided(analysis.lab[...,0].astype(np.float32)/100,m.astype(np.float32),max(W//120,4),eps=2e-4),0,1)
        cache[key]=m
    return cache[key]


def apply_local(lab,analysis,local,W,manual_masks=None):
    """局部光线和颜色：只在识别到的区域里生效，边缘随羽化过渡。"""
    L,A,B=lab[...,0].copy(),lab[...,1].copy(),lab[...,2].copy()
    for name,v in local.items():
        g=lambda k:float(v.get(k,0))
        if not any(g(k) for k in LOCAL_FIELDS if k!='feather'):continue
        m=local_mask(analysis,name,g('feather'),W,manual_masks)
        L=L+g('exposure')*18*m
        L=L+g('contrast')*.4*(L-50)*m
        L=L+g('highlights')*18*ss(L,42,85)*m
        B=B+g('temperature')*12*m
        if g('hue'):
            t=np.deg2rad(g('hue'))*m;A,B=A*np.cos(t)-B*np.sin(t),A*np.sin(t)+B*np.cos(t)
        f=1+g('saturation')*m;A,B=A*f,B*f
    return np.stack([L,A,B],-1)


def apply_texture(lab,analysis,amount,W,H):
    """「质感」总滑块：暗角、柔光、颗粒一起加。按整幅坐标计算，分条渲染无接缝。"""
    top,full_h,full_w=getattr(analysis,'frame',(0,H,W)) if analysis is not None else (0,H,W)
    L=lab[...,0].copy()
    y=((np.arange(H)+top)/full_h-.5)[:,None]*2;x=(np.arange(W)/full_w-.5)[None,:]*2
    r=np.sqrt(x*x+y*y)/np.sqrt(2)
    if analysis is not None and getattr(analysis,'global_fields',False):glow=analysis.glow_field
    else:
        glow=blur(ss(L,65,95),max(4,W/50))
        if analysis is not None:analysis.glow_field=glow
    L=L+amount*10*glow*(1-L/100)
    L=L*(1-amount*.32*ss(r,.35,1.))
    # 颗粒：按整幅像素坐标取确定性噪声，粒径随画幅缩放，预览和导出观感一致。
    cy=np.floor((np.arange(H)+top)*1600/full_w)[:,None];cx=np.floor(np.arange(W)*1600/full_w)[None,:]
    n=np.modf(np.sin(cx*12.9898+cy*78.233)*43758.5453)[0]
    L=L+amount*3.2*(np.abs(n)-.5)*2*(1-np.abs(L-50)/60).clip(0,1)
    return np.stack([L,lab[...,1],lab[...,2]],-1)


def quantize(rgb,rng=None):
    """只在输出前量化一次，确定性 dither 防色阶断层。"""
    out=rgb+(rng if rng is not None else np.random.default_rng(0)).uniform(-0.5,0.5,rgb.shape)/255
    return Image.fromarray((np.clip(out,0,1)*255+0.5).astype(np.uint8))


def grade(img,water=(54.0,-17.0,-7.0),water_var=.6,dehaze_amt=1.0,sky_hue=-100.0,autumn=.25,**params):
    return quantize(grade_array(img,water=water,water_var=water_var,dehaze_amt=dehaze_amt,
                               sky_hue=sky_hue,autumn=autumn,**params))
