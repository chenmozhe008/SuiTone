"""人像：肤色保护 + 轻修饰（不替代像素蛋糕的精修）。
  skin_mask(img)                      person 遮罩 ∩ YCrCb 肤色范围，羽化
  protect_skin(orig, graded, k=0.85)  风格调色后，皮肤区域的颜色(a/b)退回原图，只保留新的亮度 → 肤色不被调青/调黄
  retouch(img, smooth=0.5, bright=0.3) 皮肤低频磨平但留纹理（导向滤波做频率分离），脸部轻提亮
"""
import numpy as np
from PIL import Image
from grade import seg_classes, rgb2lab, lab2rgb, blur, _guided
def adjust_lab(original, lab, mask, protect=False, smooth=0.0, bright=0.0,
               face_light=0.0, skin_deyellow=0.0, skin_rosy=0.0, face_mask=None):
    out=lab.copy()
    if protect:
        w=(mask*.85)[...,None]
        out[...,1:]=out[...,1:]*(1-w)+original[...,1:]*w
    if smooth or bright or face_light:
        L=out[...,0]/100
        if smooth or bright:
            base=_guided(L,L,max(L.shape[1]//250,4),eps=2e-3)
            adjusted=base+(L-base)*(1-.6*smooth)+bright*.04*(1-L)
            out[...,0]=100*(L*(1-mask)+adjusted*mask)
        if face_light:
            # 脸部独立补光：主推暗部到中间调，保留高光不过曝。
            lift=face_light*.14*(1-L)*np.clip((L-.02)/.16,0,1)
            weight = mask if face_mask is None else face_mask
            lightness=out[...,0]
            out[...,0]=np.where(weight>0,np.clip(lightness+100*lift*weight,0,100),lightness)
    if skin_deyellow:
        # 去黄去暗沉：只把偏黄(b*>18)和偏绿(a*<9)的肤色温柔拉回干净通透，不动正常红润。
        A,B=out[...,1],out[...,2]
        excess_b=np.maximum(B-18.,0.)
        B=B-skin_deyellow*.55*excess_b*mask
        excess_g=np.maximum(9.-A,0.)
        A=A+skin_deyellow*.45*excess_g*mask
        out[...,1],out[...,2]=A,B
    if skin_rosy:
        out[...,1]=out[...,1]+skin_rosy*6.*mask
    return out


def facial_spot_correction(analysis):
    """脸部内部小红点的 Lab 校正量。缓存平滑校正场，保留原像素的纹理。"""
    if hasattr(analysis, 'facial_spots'):
        return analysis.facial_spots
    faces = getattr(analysis, 'faces', [])
    correction = _red_spots(analysis.lab, analysis.face_light_mask, faces) if faces else None
    analysis.facial_spots = correction
    return correction


def has_visible_spots(analysis, params):
    from geometry import project_mask

    correction = facial_spot_correction(analysis)
    return correction is not None and np.any(project_mask(correction[..., 1] / 8, params) > .0625)


def group_face_lift(analysis):
    """用可辨识的人脸建立亮度基准，只给明显偏暗的脸分配有限补光。"""
    if hasattr(analysis, 'group_lift'):
        return analysis.group_lift
    pairs = [(face, instance) for face, instance in zip(getattr(analysis, 'faces', []),
                                                        getattr(analysis, 'face_instances', []))
             if min(instance[2].shape) >= 36 and 18 <= face['luma'] <= 88]
    lift = None
    if len(pairs) >= 2:
        reference = min(70, float(np.percentile([face['luma'] for face, _ in pairs], 75)))
        protected = []
        for face, (left, top, mask) in pairs:
            # 保留脸与脸之间自然的明暗差异，极暗处也不强行拉平。
            gain = np.clip((reference - face['luma'] - 8) * .8, 0, 10)
            height, width = mask.shape
            roi = np.s_[top:top+height, left:left+width]
            if gain <= .25:
                protected.append((roi, mask))
                continue
            if lift is None:
                lift = np.zeros(analysis.image.size[::-1], dtype=np.float32)
            lift[roi] = np.maximum(lift[roi], gain*mask)
        if lift is not None:
            for roi, mask in protected:
                region = lift[roi]
                region[mask > 0] = 0
    analysis.group_lift = lift
    return lift


def has_visible_group_lift(analysis, params):
    from geometry import project_mask

    lift = group_face_lift(analysis)
    return lift is not None and np.any(project_mask(lift / 10, params) > .01)


def _red_spots(lab, face_skin, faces):
    import cv2

    height, width = face_skin.shape
    correction = None
    for face in faces:
        left, top, right, bottom = np.rint(np.asarray(face['box']) * [width, height, width, height]).astype(int)
        span = min(right - left, bottom - top)
        if span < 64:
            continue
        roi = np.s_[top:bottom, left:right]
        face_lab = lab[roi][..., :2].astype(np.float32)
        sigma = max(2.3, span * .022)
        fine = cv2.GaussianBlur(face_lab, (0, 0), max(.85, span * .004))
        surround = cv2.GaussianBlur(face_lab, (0, 0), sigma)
        red = fine[..., 1] - surround[..., 1]
        dark = surround[..., 0] - fine[..., 0]
        distance = cv2.distanceTransform(np.uint8(face_skin[roi] > .9), cv2.DIST_L2, 5)
        safe = distance > max(3, 1.15 * sigma)
        # 只处理有局部泛红的小点，避开五官边缘、深色特征和较大的色块。
        candidate = (red > 2.8) & (dark < 7.5) & (fine[..., 0] > 28) & safe
        count, labels, stats, _ = cv2.connectedComponentsWithStats(np.uint8(candidate), connectivity=8)
        min_area = max(2, round(span * span * .00003))
        max_area = max(10, round(span * span * .008))
        accepted = np.zeros(count, np.uint8)
        for index, (_, _, w, h, area) in enumerate(stats[1:], 1):
            if min_area <= area <= max_area and max(w, h) < .15 * span and max(w, h) <= 2.8 * min(w, h) and area >= .29 * w * h:
                accepted[index] = 1
        if not accepted.any():
            continue
        spots = accepted[labels].astype(np.float32)
        soft = cv2.GaussianBlur(spots, (0, 0), max(.65, span * .007))
        strength = np.minimum(soft * 2, 1) * safe
        if correction is None:
            correction = np.zeros((height, width, 2), dtype=np.float32)
        correction[roi] = np.maximum(correction[roi], np.dstack((
            np.clip(dark, 0, 5) * strength * .35,
            np.clip(red, 0, 10) * strength * .8,
        )))
    return correction


def skin_mask(img):
    a=np.asarray(img.convert('RGB'),np.float64); r,g,b=a[...,0],a[...,1],a[...,2]
    Y=0.299*r+0.587*g+0.114*b; Cr=(r-Y)*0.713+128; Cb=(b-Y)*0.564+128
    skin=((Cr>135)&(Cr<180)&(Cb>85)&(Cb<135)&(Y>50)).astype(np.float64)
    person=seg_classes(img,['person'])>0.4
    m=skin*person
    return np.clip(blur(m,max(img.width//400,2))*1.4,0,1)
def protect_skin(orig, graded, k=0.85, m=None):
    m=skin_mask(orig) if m is None else m
    lo=rgb2lab(np.asarray(orig,np.float64)/255); lg=rgb2lab(np.asarray(graded,np.float64)/255)
    w=(m*k)[...,None]; out=lg.copy(); out[...,1:]=lg[...,1:]*(1-w[...,0:1])+lo[...,1:]*w[...,0:1]
    return Image.fromarray((np.clip(lab2rgb(out),0,1)*255+0.5).astype(np.uint8))
def retouch(img, smooth=0.5, bright=0.3, m=None):
    m=skin_mask(img) if m is None else m
    lab=rgb2lab(np.asarray(img.convert('RGB'),np.float64)/255); L=lab[...,0]/100
    r=max(img.width//250,4); base=_guided(L,L,r,eps=2e-3)       # edge-aware low frequency
    detail=L-base; Ls=base+detail*(1-0.6*smooth)                 # keep 40%+ of texture, never plastic
    Ls=Ls+bright*0.04*(1-Ls)                                       # gentle lift
    lab[...,0]=100*(L*(1-m)+Ls*m)
    return Image.fromarray((np.clip(lab2rgb(lab),0,1)*255+0.5).astype(np.uint8))
