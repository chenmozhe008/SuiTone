"""可复用的分区分析；滑块不触发识别，图像内容改变后才重新分析。"""
import numpy as np
from PIL import Image
from grade import rgb2lab, masks, blur
import segmentation

REGIONS = ('water', 'sky', 'land', 'person')
EXTRA_LOCAL_REGIONS = ('subject', 'background')

# 室内／人造物占主导时，小块地面或水面可能是亮边反光的误判。
INDOOR_LIMIT = 0.7
INDOOR_SMALL_REGION_LIMIT = 0.03


class Analysis:
    def __init__(self, image, rgb=None, probability_result=None):
        self.image = image
        self.rgb = np.asarray(image, np.float64) / 255 if rgb is None else rgb
        self.lab = rgb2lab(self.rgb)
        p = probability_result if probability_result is not None else segmentation.probabilities(image)
        self.indoor_share = segmentation.dominant_share(image, segmentation.INDOOR, p)
        water = segmentation.mask(image, ['water', 'sea', 'river', 'lake', 'swimming pool'], p)
        sky = segmentation.mask(image, ['sky'], p)
        self.water, self.sky = masks(image, self.lab, (water, sky))
        self.person = segmentation.mask(image, ['person'], p)
        self.subject = np.zeros_like(self.person)
        self.faces = []
        self.face_instances = []

        # 高精度遮罩增强（Vision 发丝人像/主体 + MediaPipe 478点挖空五官皮肤 + 天空保边精修）。
        # 纯色图没有可识别的结构。小图和纯色图都不启动外部推理。
        face_skin, face_boxes = None, None
        if max(image.size) >= 128 and any(low != high for low, high in image.getextrema()):
            try:
                import masks_v2
                self.sky = masks_v2.refine_sky_mask(self.sky, self.lab)
                self.water = masks_v2.refine_edge_mask(self.water, self.lab, eps=5e-4)
                v_person, v_subject, face_boxes = masks_v2.vision_masks_and_faces(image)
                if v_person is not None:
                    if v_person.max() > 0.2 and (v_person.mean() > 0.004 or self.person.mean() > 0.004):
                        self.person = v_person.astype(np.float64)
                    elif v_person.mean() < 0.004 and not face_boxes:
                        # Vision 人像与人脸均未检测到真人：拦截语义模型把猫/狗/玩偶误报为 person。
                        self.person = np.zeros_like(self.person)
                if v_subject is not None and v_subject.max() > 0.2:
                    self.subject = v_subject.astype(np.float64)
                elif self.person.max() > 0.2:
                    self.subject = self.person.copy()
                if face_boxes or self.person.mean() > 0.002:
                    face_skin, self.faces, self.face_instances = masks_v2.face_skin_and_stats(image, self.lab, face_boxes)
            except Exception:
                pass
        if not self.subject.any() and self.person.any():
            self.subject = self.person.copy()
        self.background = np.clip(1.0 - self.subject, 0.0, 1.0)

        # 建筑、车和无把握的背景不当作土地；避免参考土地把整幅城市染色。
        ground = segmentation.mask(image, ['earth', 'mountain', 'hill', 'field', 'grass', 'tree',
                                          'plant', 'sand', 'rock', 'land', 'palm'], p)
        self.land = np.clip(ground * (1 - self.water) * (1 - self.sky) * (1 - self.person), 0, 1)
        if max(image.size) >= 128 and self.land.max() > 0.05:
            try:
                import masks_v2
                self.land = masks_v2.refine_edge_mask(self.land, self.lab, eps=5e-4)
            except Exception:
                pass
        r, g, b = (self.rgb[..., i] * 255 for i in range(3))
        y = .299*r + .587*g + .114*b
        cr, cb = (r-y)*.713+128, (b-y)*.564+128
        ycrcb_skin = ((cr > 135) & (cr < 180) & (cb > 85) & (cb < 135) & (y > 50)) * (self.person > .4)
        ycrcb_skin = np.clip(blur(ycrcb_skin.astype(float), max(image.width//400, 2))*1.4, 0, 1)
        if face_skin is not None:
            # 脸部用 478 点挖空眼/眉/唇的精准遮罩，颈部/手臂沿用 YCrCb 肤色并扣掉五官区域
            self.skin = np.clip(np.maximum(face_skin.astype(np.float64), ycrcb_skin * 0.85), 0, 1)
        else:
            self.skin = ycrcb_skin
        # 补光只用确认的人脸。没有网格时，肤色蒙版仍供其他人像工具使用。
        self.face_light_mask = face_skin if face_skin is not None else np.zeros_like(self.skin)
        self.dehazed = None

    def region(self, name):
        if name == 'subject':
            if hasattr(self, 'subject'):
                return self.subject
            return self.person
        if name == 'background':
            if hasattr(self, 'background'):
                return self.background
            return np.clip(1.0 - self.region('subject'), 0.0, 1.0)
        return getattr(self, name)

    def subject_summary(self):
        m = self.region('subject')
        selected = m > .65
        area = float(selected.mean())
        conf = float(m[selected].mean()) if selected.any() else 0.0
        avail = 0.01 <= area <= 0.92 and conf >= 0.7
        return dict(area=area, confidence=conf, available=avail)

    def recommended_dehaze(self):
        """只作初始建议：暗景轻去雾，近景减弱，开阔远景保留原强度。"""
        if np.median(self.lab[...,0])<25:return .2
        sky=float(self.sky.mean())
        if sky>=.04:return 1.0
        if sky>=.01:return .6
        return .35

    def summary(self):
        result = {}
        # 手工拼出来的 Analysis（测试、缓存复用）没有这张表的统计，按「不是室内」处理。
        indoor = getattr(self, 'indoor_share', 0.0) >= INDOOR_LIMIT
        for name in REGIONS:
            m = self.region(name)
            selected = m > .65
            area = float(selected.mean())
            confidence = float(m[selected].mean()) if selected.any() else 0
            available = area >= (.003 if name=='person' else .01) and confidence >= .7
            # 保留室内窗景、鱼缸等较大区域，只抑制小块疑似误判。
            if available and indoor and name in ('land', 'water') and area < INDOOR_SMALL_REGION_LIMIT:
                available = False
            result[name] = {'area': area, 'confidence': confidence, 'available': available}
        return result

    def overlay(self, name):
        colors = {'water': (40, 190, 220), 'sky': (110, 140, 255),
                  'land': (220, 160, 60), 'person': (230, 100, 140), 'skin': (230, 100, 140)}
        m = self.region(name) * .45
        a = self.rgb*(1-m[..., None]) + np.array(colors[name])/255*m[..., None]
        return Image.fromarray(np.uint8(np.clip(a, 0, 1)*255+.5))
