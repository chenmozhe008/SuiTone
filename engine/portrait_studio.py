"""Local, opt-in portrait tools. Existing recipes are not upgraded implicitly."""
import cv2
import numpy as np

INTENSITY = {"保留自然纹理": .22, "轻柔匀肤": .40, "细致精修": .58}
KNOBS = {"smooth", "spots", "under_eye", "folds", "shine", "eye", "teeth"}


def _mask(value, shape):
    a = np.asarray(value, dtype=np.float32)
    if a.shape != shape or not np.isfinite(a).all():
        raise ValueError("人像遮罩与照片尺寸不符")
    return np.clip(a, 0, 1)


def _strength(value):
    value = float(value)
    if not np.isfinite(value) or not 0 <= value <= 1:
        raise ValueError("精修强度须为 0–1")
    return value


def frequency_retouch(lab, mask, strength, radius=None):
    """Modify only the smooth base; re-add the original signed high frequency layer."""
    matrix = np.asarray(lab, dtype=np.float32)
    alpha = _mask(mask, matrix.shape[:2])
    strength = _strength(strength)
    if not strength or not alpha.any():
        return np.array(lab, copy=True)
    radius = max(1.25, min(12., min(matrix.shape[:2]) / 95.)) if radius is None else float(radius)
    if not np.isfinite(radius) or not 1 <= radius <= 26:
        raise ValueError("纹理分离半径无效")
    out = matrix.copy()
    # Normalized blur prevents dark hair, clothing and background bleeding into the base.
    weight = cv2.GaussianBlur(alpha, (0, 0), radius)
    for i, gain in enumerate((.65, .60, .60)):
        value = matrix[..., i]
        low = cv2.GaussianBlur(value * alpha, (0, 0), radius) / np.maximum(weight, .025)
        broad = cv2.GaussianBlur(value * alpha, (0, 0), 3 * radius) / np.maximum(
            cv2.GaussianBlur(alpha, (0, 0), 3 * radius), .025)
        correction = np.clip(broad - low, -8., 8.) * alpha * strength * gain
        out[..., i] = np.where(alpha > 0, value + correction, value)
    return np.where(alpha[..., None] > 0, out, np.asarray(lab))


def retouch_zones(lab, masks, controls):
    """Explicitly designated masks only. Never guesses tooth or eye location."""
    src = np.asarray(lab)
    out = np.array(src, dtype=np.float32, copy=True)
    if set(controls) - KNOBS:
        raise ValueError("未知的人像精修项目")
    for name, raw in controls.items():
        strength = _strength(raw)
        if not strength or name not in masks:
            continue
        m = _mask(masks[name], src.shape[:2])
        if not m.any():
            continue
        if name == "smooth":
            out = frequency_retouch(out, m, strength)
            continue
        light = out[..., 0]
        if name in ("under_eye", "folds", "spots"):
            surrounding = cv2.GaussianBlur(light.astype(np.float32), (0,0), 5.)
            light += m * strength * np.clip(surrounding - light, 0, 4. if name == "folds" else 6.)
            if name in ("under_eye", "spots"):
                a = out[..., 1]
                surround_a = cv2.GaussianBlur(a.astype(np.float32), (0,0), 5.)
                a += m * strength * np.clip(surround_a - a, -5., 5.) * .65
        if name == "shine":
            light -= m * strength * np.clip((light - 68) * .19, 0, 6.)
        if name == "eye":
            light += m * strength * 3. * np.clip((91-light)/35, 0, 1)
        if name == "teeth":
            # Preserve natural warmth; apply only to a delivered teeth selection.
            out[..., 2] -= m * strength * np.clip((out[..., 2]-4.) * .30, 0., 6.)
            light += m * strength * 2. * np.clip((91-light)/34, 0, 1)
    return np.where(np.any(out != np.asarray(src, dtype=np.float32), axis=-1)[..., None], out, src)


def inverse_mls_similarity(source, target, points):
    """Inverse moving least squares, supporting exact control points and proper rotation."""
    p = np.asarray(target, dtype=np.float64)
    q = np.asarray(source, dtype=np.float64)
    x = np.asarray(points, dtype=np.float64)
    if (p.ndim != 2 or p.shape[-1] != 2 or p.shape != q.shape or not 3 <= len(p) <= 80
            or not np.isfinite(p).all() or not np.isfinite(q).all()):
        raise ValueError("变形控制点无效")
    d = p[None] - x[:, None]
    distance = (d*d).sum(axis=-1)
    win = np.argmin(distance, axis=1)
    on = distance[np.arange(len(x)), win] < 1e-10
    w = 1. / np.maximum(distance, 1e-8)
    w /= w.sum(axis=1, keepdims=True)
    cp = w @ p
    cq = w @ q
    a, b = p[None] - cp[:, None], q[None] - cq[:, None]
    den = (w * (a*a).sum(axis=-1)).sum(axis=1)
    real = (w * (a*b).sum(axis=-1)).sum(axis=1) / np.maximum(den, 1e-10)
    imag = (w * (a[...,0]*b[...,1]-a[...,1]*b[...,0])).sum(axis=1) / np.maximum(den, 1e-10)
    v = x-cp
    out = cq + np.column_stack((real*v[:,0]-imag*v[:,1], imag*v[:,0]+real*v[:,1]))
    out[on] = q[win[on]]
    return out


def warp_subject(array, subject, source, target, face_region=None):
    """Warp only inside the reliable subject, with an eroded donor mask and fixed edges."""
    src = np.asarray(array)
    h, w = src.shape[:2]
    m = _mask(subject, (h,w))
    confident = m >= .89
    # Uncertain / mixed-color edge pixels are preserved, never remapped.
    core = cv2.erode(confident.astype(np.uint8), np.ones((5,5), np.uint8)).astype(bool)
    if face_region is not None:
        core &= _mask(face_region, (h,w)) > .03
    if not core.any():
        return src.copy()
    anchors = np.array([[0,0],[w/2,0],[w-1,0],[0,h/2],[w-1,h/2],
                        [0,h-1],[w/2,h-1],[w-1,h-1]])
    origin, dest = np.asarray(source), np.asarray(target)
    if origin.shape != dest.shape or origin.ndim != 2 or origin.shape[-1] != 2 or len(origin) > 60:
        raise ValueError("传入的变形控制点有误")
    if np.max(np.linalg.norm(dest-origin,axis=-1), initial=0) > .12 * min(w,h):
        raise ValueError("调节过强，会损坏边缘")
    ys,xs = np.nonzero(core)
    y0,x0,y1,x1 = ys.min(),xs.min(),ys.max()+1,xs.max()+1
    xx,yy = np.meshgrid(np.arange(x0,x1,dtype=np.float32),np.arange(y0,y1,dtype=np.float32))
    for start in range(0,len(xs),4096):
        ix,iy = xs[start:start+4096],ys[start:start+4096]
        coords = np.column_stack((ix,iy))
        mapped = inverse_mls_similarity(np.vstack((origin,anchors)), np.vstack((dest,anchors)), coords)
        for axis,n in ((0,w),(1,h)):
            mapped[:,axis] = np.clip(mapped[:,axis],0,n-1.)
        donor = np.floor(mapped).astype(int)
        donor_next = np.minimum(donor+1, [w-1,h-1])
        keep = confident[donor[:,1],donor[:,0]] & confident[donor_next[:,1],donor[:,0]]
        keep &= confident[donor[:,1],donor_next[:,0]] & confident[donor_next[:,1],donor_next[:,0]]
        yy[iy[keep]-y0,ix[keep]-x0] = mapped[keep,1]
        xx[iy[keep]-y0,ix[keep]-x0] = mapped[keep,0]
    if max(h,w) >= 32767:
        raise ValueError("照片尺寸超出本机液化范围")
    warped = cv2.remap(src,xx,yy,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
    result = src.copy()
    scope = core[y0:y1,x0:x1]
    result[y0:y1,x0:x1][scope] = warped[scope]
    return result


JAW = [234, 93, 132, 58, 172, 136, 150, 149, 176, 148, 152, 377, 400, 378, 379, 365, 397, 288, 361, 323, 454]
EYE = [33, 160, 159, 158, 133, 153, 145, 144, 362, 385, 386, 387, 263, 373, 374, 380]
STEADY = [1, 4, 6, 10, 61, 291, 13, 14, 168]


def face_control_points(points, slim=0., chin=0., eye=0.):
    """Construct conservative MLS control points from the MediaPipe mesh."""
    mesh = np.asarray(points,dtype=float)
    if mesh.ndim != 2 or mesh.shape[-1] != 2 or mesh.shape[0] < 468 or not np.isfinite(mesh).all():
        raise ValueError("没有足够可靠的人脸网格")
    slim,chin,eye = (_strength(x) for x in (slim,chin,eye))
    left,right = mesh[234,0],mesh[454,0]
    width = abs(right-left)
    if width < 24:
        raise ValueError("人脸过小，不建议变形")
    middle = (left+right) / 2
    ids = JAW+EYE+STEADY
    src = mesh[ids].copy()
    dst = src.copy()
    dst[:len(JAW),0] -= (src[:len(JAW),0]-middle) * slim * .105
    jaw_ids = JAW[5:16]
    dst[5:16,1] -= chin * width * .036 * np.sin(np.linspace(.3,2.84,len(jaw_ids)))
    start = len(JAW)
    for sl in (slice(start,start+8),slice(start+8,start+16)):
        center = src[sl,1].mean()
        dst[sl,1] = center+(src[sl,1]-center)*(1.+eye*.13)
    return src,dst


def zone_masks(lab, mesh):
    from masks_v2 import _FACE_OVAL, _LEFT_EYE, _RIGHT_EYE, _LEFT_BROW, _RIGHT_BROW, _LIPS_OUTER
    h,w = lab.shape[:2]
    mesh = np.asarray(mesh, dtype=float)
    rounded = np.rint(mesh).astype(np.int32)
    def polygon(ids):
        result=np.zeros((h,w),dtype=np.uint8)
        cv2.fillPoly(result,[rounded[ids]],255)
        return result.astype(np.float32)/255
    def oval(x,y,rx,ry):
        result=np.zeros((h,w),dtype=np.uint8)
        cv2.ellipse(result,(round(float(x)),round(float(y))), (max(1,round(rx)),max(1,round(ry))), 0,0,360,255,-1)
        return result.astype(np.float32)/255
    face=polygon(_FACE_OVAL)
    scale=max(12.,abs(mesh[454,0]-mesh[234,0]))
    blur=max(1.0,scale*.013)
    eyes=[polygon(step) for step in (_LEFT_EYE,_RIGHT_EYE)]
    exclusion=np.maximum.reduce(eyes+[polygon(seq) for seq in (_LEFT_BROW,_RIGHT_BROW,_LIPS_OUTER)])
    skin=face*(1-cv2.dilate(exclusion,np.ones((max(3,round(scale*.024)),)*2,np.uint8)))
    skin=cv2.GaussianBlur(skin,(0,0),blur)*skin
    def attention(points, shift, rx, ry):
        areas=[oval(x,y+shift*scale,rx*scale,ry*scale) for x,y in mesh[points]]
        return cv2.GaussianBlur(np.maximum.reduce(areas),(0,0),2*blur)*skin
    # Eye whites and teeth are only bright interiors; exclude iris centers and red lips.
    L,A,B=np.moveaxis(lab,-1,0)
    pupil=np.maximum(oval(*mesh[468],.034*scale,.034*scale),oval(*mesh[473],.034*scale,.034*scale)) if len(mesh)>=478 else 1.
    whites=np.maximum(*eyes)*(1-pupil)*np.clip((L-46)/20,0,1)*np.clip((13-A)/10,0,1)
    lips_inner=polygon([78,191,80,81,82,13,312,311,310,415,308,324,318,402,317,14,87,178,88,95])
    teeth=lips_inner*np.clip((L-54)/14,0,1)*np.clip((14-A)/8,0,1)*np.clip((26-B)/14,0,1)
    red=A-cv2.GaussianBlur(A.astype(np.float32),(0,0),max(2,blur*1.8))
    spots=skin*np.clip((red-2.7)/5.,0,1)
    shine=skin*np.clip((L-cv2.GaussianBlur(L.astype(np.float32),(0,0),max(2,blur*2.7))-2.)/9.,0,1)
    return {"smooth":skin,"spots":spots,"under_eye":attention([145,374],.044,.085,.027),
            "folds":attention([98,327],.081,.036,.07),"shine":shine,"eye":whites,"teeth":teeth},face


def process(engine, data):
    """Generate an isolated portrait proof, never commit the version until the App confirms."""
    from pathlib import Path
    from uuid import uuid4
    from PIL import Image
    from grade import rgb2lab, lab2rgb
    from masks_v2 import portrait_landmarks, vision_masks_and_faces
    controls = data.get("zones") or {}
    shape = data.get("shape") or {}
    if not isinstance(controls,dict) or set(controls)-KNOBS or not isinstance(shape,dict) or set(shape)-{"slim","chin","eye"}:
        raise ValueError("人像精修参数有误")
    if not any(_strength(v) for v in list(controls.values()) + list(shape.values())):
        raise ValueError("请先选择至少一种精修")
    rendered = engine.render_full_png(data["id"],data.get("params",{}),data.get("quality"))
    with Image.open(rendered["path"]) as opened:
        image=opened.convert("RGB")
    w,h=image.size
    meshes=portrait_landmarks(image)
    if not meshes:
        raise ValueError("没有识别到可靠的人脸，原片不变")
    mesh=max(meshes,key=lambda m: float(np.ptp(m[:,0])*np.ptp(m[:,1])))
    safe_mesh=np.asarray(mesh,dtype=float)
    if not np.isfinite(safe_mesh).all() or min(np.ptp(safe_mesh,axis=0))<35:
        raise ValueError("人脸过小或不完整，建议先换清晰近景")
    lo=safe_mesh.min(axis=0); hi=safe_mesh.max(axis=0); margin=(hi-lo)*.2
    x0,y0=np.maximum(0,lo-margin).astype(int); x1,y1=np.minimum([w,h],hi+margin+1).astype(int)
    if (x1-x0)*(y1-y0)>6_000_000:
        raise ValueError("人像区域过大，暂不适合实时精修")
    if x1-x0 < 30 or y1-y0 < 30:
        raise ValueError("人像区域不完整")
    roi=np.asarray(image.crop((x0,y0,x1,y1)))
    lab=rgb2lab(roi.astype(np.float32)/255.)
    loc=safe_mesh-[x0,y0]
    zones,face=zone_masks(lab,loc)
    revised=retouch_zones(lab,zones,controls)
    out=np.uint8(np.clip(lab2rgb(revised),0,1)*255+.5)
    touched=np.any(np.abs(revised-lab)>1e-6,axis=-1)
    out=np.where(touched[...,None],out,roi)
    if any(shape.values()):
        thumb=image.copy()
        thumb.thumbnail((1200,1200))
        person,subject,_=vision_masks_and_faces(thumb)
        if person is None or not np.any(np.asarray(person)>.89):
            raise ValueError("未检测到足够可靠的本机人像遮罩，已保留背景和原图")
        mask=np.asarray(person,dtype=np.float32)
        # Map the mask directly to the target crop, not to a full-size intermediate.
        yy,xx=np.meshgrid(np.arange(y0,y1,dtype=np.float32),np.arange(x0,x1,dtype=np.float32),indexing='ij')
        sx=(xx+.5)*mask.shape[1]/w-.5; sy=(yy+.5)*mask.shape[0]/h-.5
        subject=cv2.remap(mask,sx,sy,cv2.INTER_LINEAR,borderMode=cv2.BORDER_REPLICATE)
        source,destination=face_control_points(loc,**shape)
        region=cv2.dilate(face,np.ones((9,9),np.uint8))
        warped=warp_subject(out,subject,source,destination,region)
        distance=cv2.distanceTransform((region>.03).astype(np.uint8),cv2.DIST_L2,5)
        mixing=np.clip(distance/5,0,1)[...,None]
        out=np.uint8(out*(1-mixing)+warped*mixing+.5)
    if np.array_equal(out,roi):
        raise ValueError("这张照片的精修区域不够明确，未应用")
    image.paste(Image.fromarray(out),(x0,y0))
    path=Path(engine.folder)/('portrait-proof-'+uuid4().hex+'.png')
    with path.open('xb') as handle:
        image.save(handle,'PNG')
    return {"path":str(path),"faces":len(meshes),
            "notes":["只调整画面中最大的一张脸","已保留背景与原片"]}
