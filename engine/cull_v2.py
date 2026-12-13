"""Local quality, expression and appearance measurements for review, not auto deletion."""
from math import atan2, degrees, hypot
import cv2
import numpy as np

FEATURE_SIZE = 112
FACE_FEATURE_SIZE = 120


def _norm(values):
    values = np.asarray(values, dtype=np.float32)
    return values / max(1.e-7, float(np.linalg.norm(values)))


def expression(scores, transform, blink):
    if transform is None or np.shape(transform) != (4,4) or not np.isfinite(transform).all():
        return None
    yaw = degrees(atan2(transform[0,2],transform[2,2]))
    pitch = degrees(atan2(-transform[1,2],hypot(transform[0,2],transform[2,2])))
    if abs(yaw) > 32 or abs(pitch) > 30 or not scores:
        return None
    def f(k):
        n = scores.get(k, 0.)
        return float(np.clip(n,0,1)) if np.isfinite(n) else 0.
    mouth = f("jawOpen")
    smile = min(f("mouthSmileLeft"),f("mouthSmileRight"))
    eyes_down = min(f("eyeLookDownLeft"),f("eyeLookDownRight"))
    # Expression signals not a judgment of the person; speech and downward gaze are review hints.
    ready = blink is not None and blink < .27
    tags = []
    if mouth >= .62 and smile < .24: tags.append("发言张嘴")
    if eyes_down >= .52 and pitch >= 12: tags.append("低头看稿")
    if ready and smile >= .42 and mouth <= .50: tags.append("自然微笑")
    score = (min(smile,.70) * .5 if ready else 0.) - max(0.,mouth-.48) * .7
    if "低头看稿" in tags: score -= .22
    return {"score":round(score,4),"tags":tags}


def _hist(values, bins):
    return np.histogram(values,bins=bins,range=(0,256))[0].astype(np.float32)


def scene_feature(rgb):
    small = cv2.resize(rgb,(32,32),interpolation=cv2.INTER_AREA)
    lab = cv2.cvtColor(small,cv2.COLOR_RGB2LAB)
    chunks=[]
    for y in (0,16):
        for x in (0,16):
            tile=lab[y:y+16,x:x+16]
            l=tile[...,0].astype(np.float32)
            dx=cv2.Sobel(l,cv2.CV_32F,1,0)
            dy=cv2.Sobel(l,cv2.CV_32F,0,1)
            mag,ang=cv2.cartToPolar(dx,dy)
            chunk=np.histogram(ang % np.pi,bins=8,range=(0,np.pi),weights=mag)[0]
            a,b=tile[...,1],tile[...,2]
            chunks.extend((_norm(chunk)*.55,_norm(_hist(tile[...,0],8))*.45,
                           _norm(_hist(a,6))*.3, _norm(_hist(b,6))*.3))
    return [round(float(v),5) for v in _norm(np.concatenate(chunks))]


def similarity(a,b,size=FEATURE_SIZE):
    if not isinstance(a,(list,tuple)) or not isinstance(b,(list,tuple)) or len(a)!=size or len(b)!=size:
        return None
    try:
        a,b=np.asarray(a,dtype=np.float32),np.asarray(b,dtype=np.float32)
    except (TypeError, ValueError, OverflowError):
        return None
    if not np.isfinite(a).all() or not np.isfinite(b).all() or np.linalg.norm(a) < 1e-4 or np.linalg.norm(b) < 1e-4:
        return None
    return float(np.dot(_norm(a),_norm(b)))


def strong_quality_hints(gray, faces):
    """Report only strong aggregate signals; avoid treating intentional dark frames as waste."""
    h,w=gray.shape
    if min(h,w)<24:
        return []
    thumbnail=cv2.resize(gray,(128,128),interpolation=cv2.INTER_AREA)
    p5,p50,p95=np.percentile(thumbnail,[5,50,95])
    if p95-p5 < 4 and not faces:
        return ["画面几乎无细节"]
    dx=cv2.Sobel(thumbnail,cv2.CV_32F,1,0)
    dy=cv2.Sobel(thumbnail,cv2.CV_32F,0,1)
    ex,ey=(dx*dx).mean(),(dy*dy).mean()
    lap=cv2.Laplacian(thumbnail,cv2.CV_32F).var()
    anisotropy=max(ex,ey)/max(1.,min(ex,ey))
    # This is a prompt for comparison, not automatic rejection. Sharp linear content may be intentional.
    if p95-p5>30 and anisotropy>10 and lap<16 and max(ex,ey)>65:
        return ["疑似大幅拖影"]
    return []


def face_appearance(rgb, box):
    """Short-lived local similarity hint; no age, gender, name or embedding database."""
    h,w = rgb.shape[:2]
    l,t,r,b = np.rint(np.array(box)*[w,h,w,h]).astype(int)
    if min(r-l,b-t)<44:
        return None
    crop=rgb[max(0,t):min(h,b),max(0,l):min(w,r)]
    if min(crop.shape[:2])<44:
        return None
    gray=cv2.resize(cv2.cvtColor(crop,cv2.COLOR_RGB2GRAY),(36,36),interpolation=cv2.INTER_AREA)
    if np.std(gray) < 10:
        return None
    gray=cv2.equalizeHist(gray)
    desc=[]
    for y in (4,14,24):
        for x in (4,14,24):
            tile=gray[y:y+9,x:x+9].astype(np.float32)
            dx,dy=cv2.Sobel(tile,cv2.CV_32F,1,0),cv2.Sobel(tile,cv2.CV_32F,0,1)
            mag,ang=cv2.cartToPolar(dx,dy)
            desc.extend(_norm(np.histogram(ang,bins=12,range=(0,2*np.pi),weights=mag)[0]))
    z=gray[8:28,8:28]
    desc.extend(_norm(_hist(z,12)))
    return [round(float(v),5) for v in _norm(desc)]


def similar_people(items, threshold=.968):
    """Conservative anonymous proposals; never merges two faces from one photo."""
    groups=[]
    for index,item in enumerate(items):
        for fidx,face in enumerate(item.get("faces") or []):
            feature=face.get("appearance")
            if similarity(feature,feature,FACE_FEATURE_SIZE) is None:
                continue
            ranked=[]
            for i,g in enumerate(groups):
                if any(index==m[0] for m in g):
                    continue
                values=[similarity(feature,m[2],FACE_FEATURE_SIZE) for m in g[-6:]]
                if values and all(v is not None for v in values):
                    ranked.append((min(values),i))
            ranked.sort(reverse=True)
            if ranked and ranked[0][0]>=threshold and (len(ranked)==1 or ranked[0][0]-ranked[1][0]>.018):
                groups[ranked[0][1]].append((index,fidx,feature))
            else:
                groups.append([(index,fidx,feature)])
    return [[{"photo":p,"face":f} for p,f,_ in g] for g in groups if len(g)>1]
