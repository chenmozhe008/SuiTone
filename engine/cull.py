"""筛片分析：只给每张照片量指标，入选还是拒绝由界面按用户的标准判定，用户确认后才生效。

指标都在长边 1600 的缩小图上算，一张约 0.1 秒。闭眼用 MediaPipe 的眨眼分数；模型或依赖缺失时
eyes_checked=False，界面如实说明没查闭眼，其余指标照常。
"""
from datetime import datetime
from math import atan2, degrees, hypot
from pathlib import Path
from threading import Lock
import cv2
import numpy as np
from PIL import Image, ImageOps
from paths import ASSETS

EDGE = 1600
TILE = 8
HASH_SIZE = 16
# 16×16 明暗哈希的差异位数（共 256 位）：时间紧挨时放宽，没有时间信息时要更像才算连拍。
SIMILAR_BITS, SIMILAR_BITS_NEAR = 26, 64
BURST_SECONDS = 8
MODEL = ASSETS / 'face' / 'face_landmarker.task'
# 两组眼角和两处上下眼睑中的关键点。
EYE_LANDMARKS = ((33, 133, 160, 144, 158, 153), (263, 362, 385, 380, 387, 373))

_lock = Lock()
_detector = None


def _landmarker():
    """创建失败返回 None。MediaPipe 出错后实例不能再用，由调用方清掉重建。"""
    global _detector
    if _detector is None and MODEL.exists():
        try:
            from mediapipe.tasks import python as tasks
            from mediapipe.tasks.python import vision
            options = vision.FaceLandmarkerOptions(base_options=tasks.BaseOptions(model_asset_path=str(MODEL)),
                                                   output_face_blendshapes=True, output_facial_transformation_matrixes=True, num_faces=12,
                                                   min_face_detection_confidence=.3)
            _detector = vision.FaceLandmarker.create_from_options(options)
        except (ImportError, RuntimeError, OSError, ValueError):
            return None
    return _detector


def _blink_score(points, scores, transform, width, height):
    """只有两只眼都能可靠判定时才返回分数。"""
    if transform is None or not np.isfinite(transform).all():
        return None
    yaw = degrees(atan2(transform[0, 2], transform[2, 2]))
    pitch = degrees(atan2(-transform[1, 2], hypot(transform[0, 2], transform[2, 2])))
    if abs(yaw) > 32 or abs(pitch) > 26:
        return None

    left, right = scores.get('eyeBlinkLeft'), scores.get('eyeBlinkRight')
    if left is None or right is None or (max(left, right) >= .42 and min(left, right) < .27):
        return None
    blink = min(left, right)

    def distance(a, b):
        return hypot((points[a].x-points[b].x)*width, (points[a].y-points[b].y)*height)

    for start, end, top_a, bottom_a, top_b, bottom_b in EYE_LANDMARKS:
        span = distance(start, end)
        if span < 8:
            return None
        aperture = (distance(top_a, bottom_a)+distance(top_b, bottom_b))/(2*span)
        # 眨眼分数与眼睑间距冲突时，把该张照片留给人工确认。
        if blink >= .27 and aperture > .18:
            return None
    return blink


def _faces(rgb):
    """返回人脸框和可靠的双眼闭合分数，以及模型是否运行成功。"""
    global _detector
    with _lock:
        detector = _landmarker()
        if detector is None:
            return [], False
        import mediapipe as mp
        try:
            result = detector.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb))
        except (RuntimeError, ValueError):
            _detector = None
            return [], False
    from cull_v2 import expression
    faces = []
    height, width = rgb.shape[:2]
    transforms = result.facial_transformation_matrixes
    for index, (points, shapes) in enumerate(zip(result.face_landmarks, result.face_blendshapes)):
        xs, ys = [p.x for p in points], [p.y for p in points]
        scores = {shape.category_name: shape.score for shape in shapes}
        transform = transforms[index] if index < len(transforms) else None
        box = [max(min(xs), 0.), max(min(ys), 0.), min(max(xs), 1.), min(max(ys), 1.)]
        blink = _blink_score(points, scores, transform, width, height)
        item = dict(box=box, blink=blink, expression=expression(scores, transform, blink))
        eye_points = np.array([(points[k].x, points[k].y) for group in EYE_LANDMARKS for k in group])
        if np.isfinite(eye_points).all():
            item['eyes_box'] = np.clip(np.r_[eye_points.min(axis=0), eye_points.max(axis=0)], 0, 1).tolist()
        faces.append(item)
    return faces, True


def _focus(gray):
    """最清楚那几块的拉普拉斯方差：背景虚化不会拖低，主体糊了才低。"""
    h, w = gray.shape
    laplacian = cv2.Laplacian(gray, cv2.CV_32F)
    rows, columns = min(TILE, h), min(TILE, w)
    tiles = [float(laplacian[h * i // rows:h * (i + 1) // rows, w * j // columns:w * (j + 1) // columns].var())
             for i in range(rows) for j in range(columns)]
    return float(np.percentile(tiles, 90))


def _face_focus(gray, face):
    h, w = gray.shape
    left, top, right, bottom = face['box']
    crop = gray[int(top * h):max(int(bottom * h), int(top * h) + 1), int(left * w):max(int(right * w), int(left * w) + 1)]
    if min(crop.shape) < 16:
        return None
    return float(cv2.Laplacian(crop, cv2.CV_32F).var())


def _add_face_boxes(detected, boxes):
    faces = list(detected)
    for box in boxes:
        left, top, right, bottom = np.clip(box, 0, 1).tolist()
        if right-left < .012 or bottom-top < .012:
            continue
        cx, cy = (left+right)/2, (top+bottom)/2
        if any(f['box'][0] <= cx <= f['box'][2] and f['box'][1] <= cy <= f['box'][3] for f in faces):
            continue
        faces.append(dict(box=[left,top,right,bottom],blink=None))
    return faces


def faces_for_crop(image):
    from masks_v2 import vision_cull_signals

    detected,_ = _faces(np.asarray(image))
    signals=vision_cull_signals(image)
    return _add_face_boxes(detected,signals['faces']) if signals is not None else detected


def capture_time(path):
    from service import source_exif
    try:
        data = source_exif(path)
        if not data:
            return None
        exif = Image.Exif()
        exif.load(data)
        text = exif.get_ifd(0x8769).get(0x9003) or exif.get(0x0132)
        return datetime.strptime(str(text).strip(), '%Y:%m:%d %H:%M:%S').timestamp() if text else None
    except (OSError, ValueError, SyntaxError):
        return None


def analyze(image, source=None, crops=None, metric_edge=EDGE, check_eyes=True, anonymous_people=False):
    """量一张照片。crops 是目录时把人脸小图存进去，确认时能直接看清谁闭眼。"""
    from masks_v2 import vision_cull_signals
    from cull_v2 import scene_feature, strong_quality_hints, face_appearance
    original = ImageOps.exif_transpose(image).convert('RGB')
    signals = vision_cull_signals(original)
    image = original
    if max(original.size) > metric_edge:
        image = original.copy()
        image.thumbnail((metric_edge, metric_edge))
    rgb = np.asarray(image)
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY)
    faces, eyes_checked = _faces(rgb) if check_eyes else ([],False)
    if signals is not None:
        faces = _add_face_boxes(faces, signals['faces'])
    eyes_checked = eyes_checked and all(face['blink'] is not None for face in faces)
    for index, face in enumerate(faces):
        face['focus'] = _face_focus(gray, face)
        if crops is not None:
            left, top, right, bottom = face['box']
            margin = (right - left) * .25
            box = (max(0, int((left - margin) * image.width)), max(0, int((top - margin) * image.height)),
                   min(image.width, int((right + margin) * image.width)), min(image.height, int((bottom + margin) * image.height)))
            path = Path(crops) / f'{Path(source).stem if source else "face"}-{id(image)}-{index}.jpg'
            image.crop(box).save(path, quality=85)
            face['crop'] = str(path)
            eye_box = face.get('eyes_box')
            if eye_box:
                l,t,r,b = eye_box
                margin_x, margin_y = (r-l)*.12, max((r-l)*.085,(b-t)*.36)
                px = tuple(int(v) for v in ((l-margin_x)*original.width,(t-margin_y)*original.height,
                                             (r+margin_x)*original.width,(b+margin_y)*original.height))
                px = tuple(np.clip(px,[0,0,0,0],[original.width,original.height,original.width,original.height]).tolist())
                if px[2] > px[0]+12 and px[3] > px[1]+4:
                    eye_path = path.with_name(path.stem+'-eyes.jpg')
                    eyes = original.crop(px)
                    if max(eyes.size)<=1600:
                        eyes.save(eye_path,quality=94)
                        face['eye_crop'] = str(eye_path)
        if anonymous_people:
            signature = face_appearance(rgb, face['box'])
            if signature: face['appearance'] = signature
    bits = np.asarray(image.resize((HASH_SIZE, HASH_SIZE), Image.Resampling.BOX).convert('L'), np.float32)
    median_l = float(np.median(gray))
    shadow_ratio = float((gray <= 5).mean())
    scene = _classify_scene(rgb, faces, median_l, shadow_ratio, None if signals is None else signals['labels'])
    if signals is not None and scene in ('portrait', 'group', 'scene'):
        if _stage_detail(original, faces, signals['labels'], vision_cull_signals):
            scene = 'stage'
    crop_hint = _crop_hint(faces)
    from image_io import RAW_EXTENSIONS
    return dict(focus=_focus(gray), faces=faces, eyes_checked=eyes_checked,
                highlight=float((gray >= 250).mean()), shadow=shadow_ratio, median=median_l,
                is_raw=source is not None and Path(source).suffix.lower() in RAW_EXTENSIONS,
                time=capture_time(source) if source else None, bits=(bits > bits.mean()).astype(int).ravel().tolist(),
                scene=scene, crop_hint=crop_hint, scene_feature=scene_feature(rgb),
                quality_hints=strong_quality_hints(gray, faces))


def _classify_scene(rgb, faces, median_l, shadow_ratio, labels=None):
    """秒级场景归类：把同类型照片真正分到一起，方便按组筛片与统一调色。"""
    if labels is not None:
        score = lambda name: labels.get(name, 0.)
        largest = max(((f['box'][2]-f['box'][0])*(f['box'][3]-f['box'][1]) for f in faces), default=0.)
        seating=max(score('furniture'), score('desk'), score('table'), score('seat'))
        outside=max(score('outdoor'),score('sky'),score('mountain'),score('beach'))
        people=max(score('people'),score('adult'),score('child'),score('teen'))
        if not faces and outside<.42 and score('crowd')<.18:
            display=max(score('sign'),score('screenshot'),score('television'),score('stage'),score('auditorium'))
            materials=score('document')>=.15 and score('structure')>=.5
            venue=min(score('structure'),score('window'),score('wood_processed'))>=.72
            if ((people<.27 and (display>=.22 or materials)) or (people<.42 and score('screenshot')>=.38)
                    or (people<.62 and venue)):
                return 'establishing'
        if score('podium')>=.26 or score('stage')>=.24:
            return 'stage'
        chairs=max(seating,score('chair'),score('armchair'))
        if len(faces)>=3 and score('crowd')>=.62 and chairs>=.08:
            return 'audience'
        if score('podium')>=.12 and score('people')>=.4:
            return 'stage'
        if ((score('auditorium') >= .34 and score('people') >= .2)
                or (score('crowd') >= .39 and seating >= .18)):
            return 'audience'
        # 近处只有讲师、留下大量会场画面的广角照，不能当成肖像特写。
        speaker_in_room=(len(faces)<=2 and largest<.012 and score('people')>=.65
                         and score('crowd')<.38 and score('wood_processed')>=.55
                         and score('window')>=.45 and seating>=.12 and rgb.shape[1]>rgb.shape[0])
        if speaker_in_room or (score('curtain') >= .25 and max(score('sign'),score('spotlight')) >= .14):
            return 'stage'
        if len(faces) >= 3 or (score('people') >= .55 and score('crowd') >= .18
                                and max(score('sign'),score('screenshot'),score('banner')) >= .12):
            return 'group'
        # 背对镜头的观众常没有可见人脸。用座位、屏幕和会场共同佐证，再看亮度。
        screen = max(score('television'), score('computer'), score('screenshot'))
        conference = score('conference') >= .25 and max(screen, score('crowd')) >= .14
        seated = score('crowd') >= .2 or (score('chair') >= .18 and score('desk') >= .23)
        if (largest < .012 and outside < .35 and people >= .75 and seating >= .18
                and max(score('seat'), score('chair')) >= .1 and (conference or (screen >= .2 and seated))):
            return 'audience'
        # 会场远景的人脸可能太小，仍可用讲台和舞台标识区分发言与观众。
        if (not faces and people >= .8 and score('crowd') < .12 and score('podium') >= .11
                and score('auditorium') >= .09 and score('sign') >= .25):
            return 'stage'
        if faces:
            return 'portrait' if largest >= .012 else 'scene'
        if median_l < 58. or shadow_ratio > .35:
            return 'night'
        if outside >= .42:
            return 'landscape'
        return 'scene'
    if faces:
        max_w = max((f['box'][2] - f['box'][0]) for f in faces)
        if len(faces) >= 3 or max_w < 0.08:
            return 'group'
        return 'portrait'
    if median_l < 58.0 or shadow_ratio > 0.35:
        return 'night'
    h, w = rgb.shape[:2]
    top = rgb[:max(h // 3, 1)].astype(np.float32)
    # 上方偏亮偏蓝或开阔横图归为室外风光
    blue_sky = float(((top[..., 2] > top[..., 0] + 10) & (top.mean(-1) > 105)).mean())
    if blue_sky > 0.18 or (w > h * 1.15 and median_l > 95.0):
        return 'landscape'
    return 'scene'


def _stage_detail(image, faces, labels, vision):
    """整图线索不足时，只复看可能是发言的局部，不改变筛片的人脸框。"""
    width, height = image.size
    score = lambda name: labels.get(name, 0.)
    if not faces and score('auditorium')>=.2 and score('crowd')>=.48 and score('podium')>=.08:
        detail = vision(image.crop((width//12,height*2//5,width-width//12,height)))
        scores = (detail or {}).get('labels', {})
        return scores.get('podium',0.)>=.28 and scores.get('auditorium',0.)>=.29
    if not 1<=len(faces)<=2 or score('people')<.65 or score('crowd')>=.36:
        return False
    seated_speaker = (len(faces) == 1 and score('laptop') >= .65 and score('microphone') >= .05
                      and score('furniture') >= .16 and score('crowd') < .22)
    if seated_speaker:
        detail = vision(image.crop((width//12, height*2//5, width-width//12, height)))
        scores = (detail or {}).get('labels', {})
        if scores.get('microphone', 0.) >= .19 and scores.get('podium', 0.) >= .2:
            return True
    if score('microphone')<.12 and max(score('screenshot'),score('podium'))<.1:
        return False
    detail = vision(image.crop((width//6,height//5,width-width//6,height*4//5)))
    scores = (detail or {}).get('labels', {})
    return scores.get('microphone',0.)>=.19 and scores.get('podium',0.)>=.04


def _crop_hint(faces):
    """基于人脸位置给出轻量二次构图建议（只在明显可优化时提示，不刷屏）。"""
    if not faces or len(faces) > 2:
        return None
    primary = max(faces, key=lambda f: (f['box'][2] - f['box'][0]) * (f['box'][3] - f['box'][1]))
    left, top, right, bottom = primary['box']
    cx = (left + right) / 2.0
    if top > 0.36:
        return '建议裁切：头顶留白偏多'
    if cx < 0.22 or cx > 0.78:
        return '建议裁切：人物偏靠边'
    return None


def groups(items):
    """按拍摄顺序把连拍归组：只和前一张比，避免同地点隔很久的照片被串到一起。返回每张的组号，单张是 None。"""
    from cull_v2 import similarity
    assigned, current, size = [None] * len(items), 0, 1
    for index in range(1, len(items)):
        before, now = items[index - 1], items[index]
        difference = int(np.count_nonzero(np.asarray(before['bits']) != np.asarray(now['bits'])))
        near = before.get('time') is not None and now.get('time') is not None and abs(now['time'] - before['time']) <= BURST_SECONDS
        feature = similarity(before.get('scene_feature'), now.get('scene_feature'))
        known_time = before.get('time') is not None and now.get('time') is not None
        matches = difference <= (SIMILAR_BITS_NEAR if near else SIMILAR_BITS)
        if feature is not None:
            matches = ((not known_time or near) and feature >= (.86 if near else .95)
                       and difference <= (112 if near else 54))
        if matches:
            assigned[index - 1] = assigned[index] = current
            size += 1
        else:
            if size > 1:
                current += 1
            size = 1
    return assigned


def align_scene_context(items):
    """同一段相近的拍摄中，只补齐被两侧强证据夹住的未分类照片。"""
    scenes=[item.get('scene') for item in items]
    def near(a,b):
        at,bt=a.get('time'),b.get('time')
        return (at is not None and bt is not None and abs(at-bt)<=30
                and 'bits' in a and 'bits' in b
                and np.count_nonzero(np.asarray(a['bits'])!=np.asarray(b['bits']))<=SIMILAR_BITS_NEAR)
    for i in range(1,len(items)-1):
        before,current,after=items[i-1:i+2]
        label=before.get('scene')
        if (current.get('scene')=='scene' and label in ('stage','audience') and after.get('scene')==label
                and near(before,current) and near(current,after)):
            scenes[i]=label
    return scenes


def tone_representatives(items):
    """每个场景选一张适合定调的样片，避开极亮、极暗或明显模糊的照片。"""
    scenes={}
    for key,item in items:scenes.setdefault(item['scene'],[]).append((key,item))
    result=[]
    for scene,members in scenes.items():
        median=float(np.median([item['median'] for _,item in members]))
        typical_focus=float(np.median([item['focus'] for _,item in members]))
        candidates=[entry for entry in members if entry[1]['focus']>=typical_focus*.5
                    and entry[1]['highlight']<=.1 and entry[1]['shadow']<=.35] or members
        key,_=min(candidates,key=lambda entry:(abs(entry[1]['median']-median),-entry[1]['focus']))
        result.append(dict(scene=scene,count=len(members),asset_id=key))
    return sorted(result,key=lambda entry:-entry['count'])
