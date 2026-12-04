"""面向不同照片的保守初调和通用风格；不把某个案例的区域目标色当默认值。"""
from copy import deepcopy
import numpy as np

# 风格表：family＝natural（自然，求真）或 creative（出片，求惊艳）；params 覆盖在每张照片的智能初调之上，
# exposure_add 表示在初调曝光上加减。出片类都带 texture（暗角＋柔光＋颗粒），不只调颜色。
# 注意：阴影／高光染色在乘饱和度之前加，饱和度为 0 的风格染色会被抹掉；要带色调的单色风格用低饱和＋暖色做。
# id 一经发布不改（旧调整记录和 AI 都按 id 引用）；新增风格只加一行。
STYLES = [
    dict(id='smart',title='智能自然',detail='按每张照片的明暗与反差调整',family='natural',params={}),
    dict(id='true',title='真实还原',detail='只校正曝光，几乎不动颜色',family='natural',
         params=dict(contrast=.25,black_white=.08,highlights=-.04,shadows=.03)),
    dict(id='clean',title='清透',detail='轻对比，干净明亮',family='natural',params=dict(exposure_add=.12,contrast=.85,saturation=1.06)),
    dict(id='bright',title='明亮',detail='提亮暗部，保留高光',family='natural',params=dict(exposure_add=.25,light=.2,shadows=.22,contrast=.4)),
    dict(id='soft',title='柔和',detail='收住高光，保留柔和层次',family='natural',
         params=dict(contrast=.12,black_white=.06,highlights=-.3,shadows=.17,saturation=.94)),
    dict(id='warm',title='暖调',detail='温暖中间调，颜色略收敛',family='natural',params=dict(temperature=.38,tint=.04,contrast=.42,saturation=.93)),
    dict(id='cool',title='冷调',detail='清冷中间调，保留肤色',family='natural',params=dict(temperature=-.28,tint=-.03,contrast=.6,saturation=.95)),
    dict(id='vivid',title='鲜明',detail='增强色彩与层次',family='natural',params=dict(contrast=.95,saturation=1.18,highlights=-.18,shadows=.12)),
    dict(id='airy',title='轻盈',detail='明亮、柔和与淡彩',family='natural',
         params=dict(exposure_add=.2,contrast=.08,saturation=.9,highlights=-.35,shadows=.23,fade=.12)),
    dict(id='mono',title='黑白',detail='只留光影与纹理',family='natural',params=dict(saturation=0.,contrast=1.15,black_white=.3,skin_protect=False)),

    dict(id='film',title='暖胶片',detail='暖调、褪黑与柔高光',family='creative',
         params=dict(contrast=.65,saturation=.88,temperature=.48,shadow_hue=55.,shadow_chroma=5.,highlight_hue=70.,highlight_chroma=11.,fade=.5,highlights=-.45,texture=.45)),
    dict(id='portra',title='人像胶片',detail='暖肤色、柔反差、细颗粒',family='creative',
         params=dict(contrast=.45,saturation=.9,temperature=.22,tint=.05,highlight_hue=60.,highlight_chroma=7.,shadow_hue=-150.,shadow_chroma=4.,fade=.3,highlights=-.3,texture=.35)),
    dict(id='cinema',title='青橙电影',detail='冷影与暖光的明显分离',family='creative',
         params=dict(contrast=1.45,saturation=.84,shadow_hue=-155.,shadow_chroma=18.,highlight_hue=65.,highlight_chroma=13.,fade=.12,texture=.25)),
    dict(id='nightfilm',title='夜色胶片',detail='冷蓝夜色，灯光泛红晕',family='creative',
         params=dict(temperature=-.3,contrast=1.,saturation=1.05,shadow_hue=-110.,shadow_chroma=12.,highlight_hue=20.,highlight_chroma=14.,fade=.15,texture=.6)),
    dict(id='neon',title='霓虹夜色',detail='蓝紫阴影，洋红高光',family='creative',
         params=dict(contrast=1.55,saturation=1.18,temperature=-.18,shadow_hue=-85.,shadow_chroma=15.,highlight_hue=-15.,highlight_chroma=16.,black_white=.28,texture=.2)),
    dict(id='rich',title='浓郁正片',detail='饱满色彩，扎实反差',family='creative',
         params=dict(contrast=1.3,saturation=1.15,vibrance=.2,temperature=.15,black_white=.35,shadow_hue=-130.,shadow_chroma=5.,texture=.25)),
    dict(id='clearpositive',title='清冷正片',detail='青绿暗部，克制颜色',family='creative',
         params=dict(contrast=.9,saturation=.8,temperature=-.12,vibrance=-.2,shadow_hue=-170.,shadow_chroma=10.,highlight_hue=50.,highlight_chroma=4.,fade=.15,texture=.3)),
    dict(id='japan',title='日系通透',detail='明亮、低反差、偏青',family='creative',
         params=dict(exposure_add=.3,light=.2,contrast=.1,saturation=.78,temperature=-.15,tint=-.06,shadows=.3,highlights=-.25,fade=.25,texture=.15)),
    dict(id='cream',title='奶油清新',detail='暖白高光，柔和淡彩',family='creative',
         params=dict(exposure_add=.15,contrast=.2,saturation=.85,temperature=.2,tint=.08,highlight_hue=75.,highlight_chroma=10.,fade=.35,highlights=-.35,texture=.2)),
    dict(id='summer',title='盛夏',detail='明快暖色，色彩饱满',family='creative',
         params=dict(contrast=1.,saturation=1.2,vibrance=.3,temperature=.25,highlights=-.2,shadows=.15,texture=.15)),
    dict(id='golden',title='金色时刻',detail='琥珀暖光与柔和褪黑',family='creative',
         params=dict(temperature=.58,tint=.06,contrast=.8,saturation=.91,highlight_hue=75.,highlight_chroma=18.,shadow_hue=40.,shadow_chroma=6.,fade=.22,highlights=-.38,texture=.3)),
    dict(id='autumn',title='秋日',detail='橙黄更暖，绿色收敛',family='creative',
         params=dict(temperature=.35,tint=.04,saturation=1.05,vibrance=.2,highlight_hue=70.,highlight_chroma=10.,shadow_hue=30.,shadow_chroma=5.,contrast=.8,texture=.3)),
    dict(id='bluehour',title='蓝调时刻',detail='深蓝暗部，粉紫高光',family='creative',
         params=dict(temperature=-.45,tint=.12,contrast=.9,saturation=1.05,shadow_hue=-95.,shadow_chroma=14.,highlight_hue=-20.,highlight_chroma=8.,texture=.3)),
    dict(id='desert',title='沙漠',detail='暖沙色，蓝色褪淡',family='creative',
         params=dict(temperature=.4,saturation=.75,vibrance=-.2,contrast=.9,highlight_hue=70.,highlight_chroma=12.,shadow_hue=45.,shadow_chroma=8.,fade=.2,texture=.4)),
    dict(id='moody',title='暗调氛围',detail='压暗、低饱和、青色暗部',family='creative',
         params=dict(light=-.35,contrast=1.1,saturation=.7,shadow_hue=-150.,shadow_chroma=12.,highlight_hue=55.,highlight_chroma=5.,blacks=-.3,texture=.45)),
    dict(id='editorial',title='低饱和叙事',detail='克制颜色，冷影暖肤',family='creative',
         params=dict(contrast=1.1,saturation=.66,shadow_hue=-150.,shadow_chroma=9.,highlight_hue=58.,highlight_chroma=5.,fade=.16,texture=.2)),
    dict(id='bleach',title='银幕冷调',detail='低饱和、冷色与硬朗光影',family='creative',
         params=dict(temperature=-.24,contrast=1.8,saturation=.48,black_white=.42,shadows=-.18,highlights=-.12,shadow_hue=-140.,shadow_chroma=8.,fade=.05,texture=.3)),
    dict(id='matte',title='哑光',detail='抬起黑位，柔和低反差',family='creative',
         params=dict(contrast=.35,saturation=.85,fade=.8,highlights=-.2,texture=.3)),
    dict(id='vintage',title='复古褪色',detail='低反差与偏黄绿底色',family='creative',
         params=dict(contrast=.18,saturation=.72,temperature=.36,tint=-.17,shadow_hue=95.,shadow_chroma=12.,highlight_hue=72.,highlight_chroma=9.,fade=.72,texture=.55)),
    dict(id='polaroid',title='拍立得',detail='偏绿暗部，暖白高光，暗角',family='creative',
         params=dict(contrast=.4,saturation=.85,temperature=.1,tint=-.1,shadow_hue=170.,shadow_chroma=6.,highlight_hue=75.,highlight_chroma=10.,fade=.55,highlights=-.3,texture=.6)),
    dict(id='ccd',title='复古 CCD',detail='冷调、高反差、像早年数码相机',family='creative',
         params=dict(exposure_add=.1,contrast=1.2,saturation=1.15,temperature=-.2,tint=-.05,highlights=.1,black_white=.3,texture=.55)),
    dict(id='sepia',title='怀旧棕调',detail='近单色的旧照片棕',family='creative',
         params=dict(saturation=.22,temperature=.8,highlight_hue=70.,highlight_chroma=30.,shadow_hue=50.,shadow_chroma=20.,contrast=.7,fade=.35,texture=.55,skin_protect=False)),
    dict(id='silver',title='银盐黑白',detail='柔和颗粒的胶片黑白',family='creative',
         params=dict(saturation=0.,contrast=1.3,black_white=.4,fade=.15,texture=.65,skin_protect=False)),
    dict(id='noir',title='高反差黑白',detail='深黑、亮部与强反差',family='creative',
         params=dict(exposure_add=-.1,saturation=0.,contrast=2.,black_white=.7,highlights=.12,shadows=-.28,texture=.4,skin_protect=False)),
]
STYLE_BY_ID={style['id']:style for style in STYLES}

# 每款风格适合什么画面，只用于排序和首屏推荐，不影响参数本身。
# portrait 人像／landscape 风光／city 城市街景／night 夜色／daily 日常／food 食物
STYLE_SCENES = {
    'smart': ['portrait','landscape','city','night','daily','food'],
    'true': ['portrait','landscape','city','night','daily','food'],
    'clean': ['portrait','landscape','city','daily','food'],
    'bright': ['portrait','landscape','daily','food'],
    'soft': ['portrait','landscape','daily'],
    'warm': ['portrait','landscape','daily','food'],
    'cool': ['landscape','city','night'],
    'vivid': ['landscape','city','food'],
    'airy': ['portrait','landscape','daily','food'],
    'mono': ['landscape','city','night'],
    'film': ['portrait','landscape','daily'],
    'portra': ['portrait','daily'],
    'cinema': ['city','landscape','night','portrait'],
    'nightfilm': ['night','city'],
    'neon': ['night','city'],
    'rich': ['landscape','food','city'],
    'clearpositive': ['landscape','city','portrait'],
    'japan': ['portrait','daily','landscape','food'],
    'cream': ['portrait','daily','food'],
    'summer': ['landscape','food','daily'],
    'golden': ['landscape','portrait','daily'],
    'autumn': ['landscape'],
    'bluehour': ['landscape','city','night'],
    'desert': ['landscape'],
    'moody': ['night','city','landscape'],
    'editorial': ['portrait','city','daily'],
    'bleach': ['city','landscape','portrait'],
    'matte': ['portrait','daily','landscape'],
    'vintage': ['daily','portrait','landscape'],
    'polaroid': ['daily','portrait','food'],
    'ccd': ['daily','portrait','city'],
    'sepia': ['landscape','daily'],
    'silver': ['landscape','city','night'],
    'noir': ['landscape','city','night'],
}


def describe(analysis):
    luma=analysis.lab[...,0]
    low,mid,high=np.percentile(luma,[5,50,95])
    chroma=np.hypot(analysis.lab[...,1],analysis.lab[...,2])
    regions=analysis.summary()
    # 近中性像素的 a/b 偏离 0 就是整体偏色，模型判断「偏冷还是偏暖」靠这个，不只靠目测。
    neutral_pixels=(chroma<18)&(luma>15)&(luma<92)
    cast=dict(a=float(analysis.lab[...,1][neutral_pixels].mean()),b=float(analysis.lab[...,2][neutral_pixels].mean())) if neutral_pixels.mean()>.02 else None
    colors={name:[round(float(v),1) for v in analysis.lab[analysis.region(name)>.65].mean(0)]
            for name,info in regions.items() if info['available']}
    skin=np.asarray(analysis.skin)>.5
    faces=getattr(analysis,'faces',[]) or []
    subj_info=analysis.subject_summary() if hasattr(analysis,'subject_summary') else dict(area=0.,confidence=0.,available=False)
    backlit_faces=sum(1 for f in faces if f.get('backlit'))
    return dict(luma_p05=float(low),luma_median=float(mid),luma_p95=float(high),
                shadow_fraction=float((luma<8).mean()),highlight_fraction=float((luma>96).mean()),
                mean_chroma=float(np.median(chroma)),regions=regions,subject_available=subj_info['available'],
                color_cast=cast,region_lab=colors,
                skin_lab=[round(float(v),1) for v in analysis.lab[skin].mean(0)] if skin.mean()>.002 else None,
                faces=dict(count=len(faces),backlit=backlit_faces,
                           min_luma=min((f['luma'] for f in faces),default=None),
                           max_b=max((f['b'] for f in faces),default=None)) if faces else None,
                scene_hints=(['人物'] if regions['person']['available'] else [])+
                (['人脸逆光偏暗'] if backlit_faces else [])+
                (['开阔风景'] if regions['sky']['available'] and regions['land']['available'] else [])+
                (['暗调／夜景候选'] if mid<25 else []))


def neutral():
    from service import parameters
    return parameters(dict(water=[54.,-17.,-7.],water_var=.6,dehaze_amt=0.,auto_dehaze=False,
                           black_white=0.,contrast=0.,saturation=1.,skin_protect=True,
                           enabled=dict(water=False,sky=False,land=False)))


def suggest(analysis,style='smart'):
    if style not in STYLE_BY_ID:raise ValueError('未知风格')
    p=neutral();stats=describe(analysis)
    low,mid,high=(stats[key] for key in ['luma_p05','luma_median','luma_p95'])
    # 暗调和夜景只轻提；明亮画面也不强拉成同一个中灰。
    target=mid+4 if mid<25 else np.clip(mid,44,61)
    p['exposure']=float(np.clip(3*np.log2((target+16)/max(mid+16,1)),-.35,.65))
    p['black_white']=.18 if high-low>24 else .05
    p['contrast']=.5
    p['saturation']=1.03 if stats['mean_chroma']<25 else 1.
    p['shadows']=.16 if stats['shadow_fraction']>.05 else .05
    p['highlights']=-.2 if stats['highlight_fraction']>.01 else -.06
    # 有亮天空且黑位抬高的低反差画面才轻去雾；不对所有场景套远山参数。
    if stats['regions']['sky']['available'] and low>22 and high-low<50:p['dehaze_amt']=.18
    overrides=dict(STYLE_BY_ID[style]['params'])
    add=overrides.pop('exposure_add',0.)
    # 提亮类风格有上限，已经够亮的照片不再往上推。
    p['exposure']=float(min(p['exposure']+add,.9) if add>0 else np.clip(p['exposure']+add,-3,3))
    p.update(overrides)
    title=STYLE_BY_ID[style]['title']
    notes=[f'曝光 {p["exposure"]:+.2f} EV',f'对比 {p["contrast"]:.2f}',f'饱和 {p["saturation"]:.2f}']
    if p['dehaze_amt']:notes.append(f'轻去雾 {p["dehaze_amt"]:.2f}')
    if style=='smart':notes.append('按画面亮度与反差计算，保留原有色相')
    return dict(params=p,title=title,notes=notes,analysis=stats)


REGION_TITLES=dict(water='水面',sky='天空',land='地面',person='人物',subject='主体',background='背景')
LOCAL_TITLES=dict(exposure='曝光',contrast='对比',highlights='高光',temperature='冷暖',saturation='饱和',hue='色相',feather='羽化')
HSL_BAND_TITLES=dict(red='红色',orange='橙色',yellow='黄色',green='绿色',aqua='青绿',blue='蓝色',purple='紫色',magenta='洋红')
HSL_FIELD_TITLES=dict(h='色相偏移',s='饱和度',l='明度')


def _hue_name(deg):
    h = float(deg) % 360.0
    if h < 20 or h >= 340: return '暖红'
    if h < 50: return '暖橙'
    if h < 85: return '金黄'
    if h < 155: return '翠绿'
    if h < 210: return '青蓝'
    if h < 260: return '冷蓝'
    if h < 305: return '紫罗兰'
    return '洋红'


def _human_param_note(key, new_val, old_val, p):
    """把内部参数名和原始小数翻译成摄影师看得懂的白话说明。"""
    pct = lambda v, scale=1.0: f'{int(round(v / scale * 100)):+d}%'
    if key == 'exposure': return f'曝光 {new_val:+.2f} EV'
    if key == 'temperature':
        if abs(new_val) < 0.02: return '色温归中'
        return f'画面偏{"暖" if new_val > 0 else "冷"} {int(round(abs(new_val) / 2.5 * 100))}%'
    if key == 'tint':
        if abs(new_val) < 0.02: return '色调归中'
        return f'色调偏{"洋红" if new_val > 0 else "绿"} {int(round(abs(new_val) / 2.5 * 100))}%'
    if key == 'contrast':
        if abs(new_val) < 0.02: return '对比度归中'
        return f'对比度{"增强" if new_val > 0 else "柔和"} {int(round(abs(new_val) / 2.0 * 100))}%'
    if key == 'saturation':
        diff = int(round((new_val - 1.0) * 100))
        return f'整体饱和度 {diff:+d}%' if diff else '整体饱和度还原'
    if key == 'vibrance': return f'自然饱和度 {pct(new_val)}'
    if key == 'light': return f'中间调亮度 {pct(new_val)}'
    if key == 'highlights': return f'高光{"提亮" if new_val > 0 else "压暗"} {int(round(abs(new_val) * 100))}%'
    if key == 'shadows': return f'暗部{"提亮" if new_val > 0 else "压深"} {int(round(abs(new_val) * 100))}%'
    if key == 'whites': return f'白色电平 {pct(new_val)}'
    if key == 'blacks': return f'黑色电平 {pct(new_val)}'
    if key == 'black_white': return f'黑白场校准 {int(round(new_val * 100))}%'
    if key == 'dehaze_amt': return f'通透去雾 {int(round(new_val * 100))}%'
    if key == 'clarity':
        return f'清晰立体 +{int(round(new_val * 100))}%' if new_val >= 0 else f'柔和柔焦 {int(round(new_val * 100))}%'
    if key == 'texture': return f'胶片质感 {int(round(new_val * 100))}%'
    if key == 'fade': return f'暗部褪黑 {int(round(new_val * 100))}%'
    if key == 'face_light': return f'人脸补光 {pct(new_val)}'
    if key == 'skin_deyellow': return f'肤色去黄提亮 {int(round(new_val * 100))}%'
    if key == 'skin_rosy': return f'肤色{"增添红润" if new_val >= 0 else "去泛红"} {int(round(abs(new_val) * 100))}%'
    if key == 'skin_spot_fade': return f'淡化小红点 {new_val:.0%}'
    if key == 'group_face_balance': return f'合影暗脸均衡 {new_val:.0%}'
    if key == 'smooth': return f'皮肤柔化 {int(round(new_val * 100))}%'
    if key == 'bright': return f'肤色提亮 {int(round(new_val * 100))}%'
    if key == 'shadow_chroma':
        return f'暗部偏{_hue_name(p.get("shadow_hue", -160))}（{int(round(new_val / 30 * 100))}%）' if new_val > 0.5 else '取消暗部染色'
    if key == 'midtone_chroma':
        return f'中间调偏{_hue_name(p.get("midtone_hue", 0))}（{int(round(new_val / 30 * 100))}%）' if new_val > 0.5 else '取消中间调染色'
    if key == 'highlight_chroma':
        return f'高光偏{_hue_name(p.get("highlight_hue", 65))}（{int(round(new_val / 30 * 100))}%）' if new_val > 0.5 else '取消高光染色'
    if key in ('shadow_hue', 'midtone_hue', 'highlight_hue', 'color_balance'):
        return None
    if key == 'effect_strength': return f'整体强度 {int(round(new_val * 100))}%'
    return f'{key} {old_val:.2f} → {new_val:.2f}'


def apply_operations(params,operations,analysis,selected=None):
    """AI 只给数值操作；没有执行任意代码、文件或 shell 的入口。"""
    from service import parameters,LIMITS
    from grade import HSL_BANDS,HSL_FIELDS
    p=deepcopy(params)
    labels={'exposure':'曝光','contrast':'对比','saturation':'饱和','temperature':'色温',
            'tint':'色调','highlights':'高光','shadows':'阴影','black_white':'黑白点',
            'dehaze_amt':'去雾','effect_strength':'整体强度','smooth':'磨皮','bright':'肤色提亮',
            'face_light':'人脸补光','skin_deyellow':'肤色去黄','skin_rosy':'肤色红润',
            'skin_spot_fade':'淡化小红点','group_face_balance':'合影暗脸均衡',
            'match_strength':'参考强度','sky_hue':'天空色相','autumn':'土地饱和','water_var':'水色变化',
            'shadow_hue':'阴影色相','shadow_chroma':'阴影染色','highlight_hue':'高光色相','highlight_chroma':'高光染色','fade':'褪黑',
            'midtone_hue':'中间调色相','midtone_chroma':'中间调染色','color_balance':'色轮平衡','clarity':'清晰度',
            'whites':'白色','blacks':'黑色','light':'光线','vibrance':'颜色','texture':'质感'}
    notes=[]
    if len(operations)>48:raise ValueError('单次调整过多')
    for operation in operations:
        key,mode,value=operation['parameter'],operation['mode'],operation['value']
        if mode not in ['set','add','multiply'] or isinstance(value,bool) or not isinstance(value,(int,float)) or not np.isfinite(value):
            raise ValueError('AI 返回的数值操作无效')
        if key in LIMITS:
            old=p[key]
            result=value if mode=='set' else old+value if mode=='add' else old*value
            changed=float(np.clip(result,*LIMITS[key]))
            if key=='face_light' and changed!=0:
                mask=getattr(analysis,'face_light_mask',None)
                if mask is not None and not mask.any():
                    notes.append('没有识别到可单独补光的脸，可以用选区工具手动框选。')
                    continue
            if key=='skin_spot_fade' and changed!=0:
                from portrait import has_visible_spots
                if not has_visible_spots(analysis,p):
                    notes.append('当前构图里没有识别到可淡化的小红点')
                    continue
                if not p['enabled'].get('portrait',True):
                    notes.append('人像调整已关闭，可先在调整页开启')
                    continue
            if key=='group_face_balance' and changed!=0:
                from portrait import has_visible_group_lift
                if not has_visible_group_lift(analysis,p):
                    notes.append('当前构图里没有可单独均衡的暗脸')
                    continue
                if not p['enabled'].get('portrait',True):
                    notes.append('人像调整已关闭，可先在调整页开启')
                    continue
            p[key]=changed
            if key=='dehaze_amt':p['auto_dehaze']=False
            note=_human_param_note(key,p[key],old,p)
            if note:notes.append(note)
        elif key.startswith('hsl_'):
            parts=key.split('_')
            if len(parts)!=3 or parts[1] not in HSL_BANDS or parts[2] not in HSL_FIELDS:
                raise ValueError('AI 请求了尚未支持的参数')
            band,field=parts[1],parts[2]
            values=p['hsl'].setdefault(band,{})
            old=float(values.get(field,0.))
            result=value if mode=='set' else old+value if mode=='add' else old*value
            values[field]=float(np.clip(result,-1.,1.))
            notes.append(f'{HSL_BAND_TITLES[band]}{HSL_FIELD_TITLES[field]} {int(round(values[field]*100)):+d}%')
        elif key.startswith('local_'):
            from grade import LOCAL_FIELDS
            name,field=key[6:].split('_',1)
            if name=='selected':
                if selected is None:raise ValueError('请先选择要局部调整的区域')
                name,shape=selected;p['manual_masks'][name]=shape
            if name not in ['water','sky','land','person','subject','background'] and name not in p['manual_masks'] or field not in LOCAL_FIELDS:raise ValueError('AI 请求了尚未支持的参数')
            if name in ('subject','background'):
                avail=analysis.subject_summary()['available'] if hasattr(analysis,'subject_summary') else bool(analysis.region('subject').any())
                if not avail:
                    notes.append(REGION_TITLES[name]+'：没有明确主体，保持不变');continue
            elif name not in p['manual_masks'] and not analysis.summary()[name]['available']:
                notes.append(REGION_TITLES[name]+'：没有可靠区域，保持不变');continue
            values=p['local'].setdefault(name,{})
            old=values.get(field,0.)
            result=value if mode=='set' else old+value if mode=='add' else old*value
            values[field]=float(np.clip(result,*LOCAL_FIELDS[field]))
            if field!='feather' and 'feather' not in values:values['feather']=.5
            if field!='feather':
                unit=f'{int(round(values[field])):+d}°' if field=='hue' else f'{int(round(values[field]*100)):+d}%'
                notes.append(f'{REGION_TITLES.get(name,"选区")}{LOCAL_TITLES[field]} {unit}')
        elif key in ['skin_protect','water_enabled','sky_enabled','land_enabled','portrait_enabled']:
            if mode!='set' or value not in [0,1]:raise ValueError('节点开关操作无效')
            if key=='skin_protect':p[key]=bool(value)
            else:p['enabled'][key.removesuffix('_enabled')]=bool(value)
            notes.append(f'{key} {"开启" if value else "关闭"}')
        elif key.rsplit('_',1)[0] in ['water','sky','land','person'] and key.rsplit('_',1)[-1] in ['l','a','b']:
            name,channel=key.rsplit('_',1)
            if not analysis.summary()[name]['available']:
                notes.append(name+'：没有可靠区域，保持不变');continue
            i=['l','a','b'].index(channel)
            if name not in p['regions']:
                from grade import grade_array,rgb2lab
                from match import statistics
                current=statistics(rgb2lab(grade_array(analysis.image,analysis=analysis,**p)),analysis.region(name))
                if current is None:continue
                mean=current['mean'].tolist()
                p['regions'][name]=dict(mean=mean.copy(),source_mean=mean.copy(),chroma_scale=[1.,1.],
                    luma_x=[0.,100.],luma_y=[0.,100.],reference_luma_mean=mean[0],strength=1.,reference_count=0)
            region=p['regions'][name];values=region['mean']
            old=values[i]; result=value if mode=='set' else old+value if mode=='add' else old*value
            values[i]=float(np.clip(result,0 if i==0 else -100,100))
            p['enabled']['match']=True
            notes.append(f'{name} {"Lab"[i]} {old:.2f} → {values[i]:.2f}')
        else:raise ValueError('AI 请求了尚未支持的参数')
    return parameters(p),notes


def event_variants(key,params,shot,analysis):
    """为同一张活动照片给出三种适合交付的起点。"""
    highlight=-.25 if shot['highlight']>.055 else -.12
    shadow=.13 if shot['median']<115 else .06
    face=bool(params['enabled'].get('portrait',True) and analysis.face_light_mask.any())
    person=analysis.summary().get('person',{}).get('available',False)
    options=[
        ('干净纪实',dict(highlights=highlight,shadows=shadow,contrast=.08,face_light=.14 if face else 0),
         ['收住窗户和屏幕亮部','保留现场白平衡，适合活动记录']),
        ('人物优先' if face or person else '会场层次',
         dict(highlights=highlight-.07,shadows=shadow+.08,contrast=.13,clarity=.08,
              local_person_exposure=.14 if person else 0,
              face_light=.44 if face else 0),
         ['提起暗部层次，保住大屏高光', '优先提亮识别到的人物区域' if face or person else '适度增加现场层次']),
        ('自然暖光',dict(highlights=highlight,shadows=shadow+.07,contrast=-.08,temperature=.32,
                        saturation=.08,face_light=.23 if face else 0),
         ['整体微暖，保留现场灯光颜色','适合活动回顾和社交平台']),
    ]
    result=[]
    for title,delta,notes in options:
        changes=[dict(parameter=name,mode='add',value=value) for name,value in delta.items() if value]
        adjusted,_=apply_operations(params,changes,analysis)
        result.append(dict(id=key,title=title,params=adjusted,notes=notes))
    return result


def scene_fit(source,target):
    a,b=source['scene'],target['scene']
    if a!=b:
        return '场景暂无法确认，建议先复看' if 'scene' in (a,b) else '拍摄场景不同，建议按各组样张分别调整'
    if abs(source['median']-target['median'])>48:
        return '整体明暗差距过大'
    if target['highlight']>.25 and target['highlight']-source['highlight']>.18:
        return '目标照片亮部较多，建议单独处理'
    return ''


def classify_batch_fit(source_analysis, target_analyses):
    """把同一套色调应用到图集其余照片前的场景体检（纯本地快速判断，不耗 AI 费用）。
    返回 [(id, fit: bool, reason: str), ...]：
      - 同场景（亮暗差合理、室内外一致、无极端逆光差异）→ fit=True；
      - 跨场景（夜景 vs 白天、室内 vs 室外、强逆光/过暗差异过大）→ fit=False 并给中文原因。
    """
    def portrait(shot):
        person=shot['regions']['person']
        return person['available'] and (person['area']>=.25 or (person['area']>=.14 and shot.get('faces')))

    src = describe(source_analysis)
    src_l = src['luma_median']
    src_indoor = getattr(source_analysis, 'indoor_share', 0.0) >= 0.6
    src_night = src_l < 24.0
    src_sky = src['regions']['sky']['available']
    results = []
    for item_id, an in target_analyses:
        st = describe(an)
        tl = st['luma_median']
        t_indoor = getattr(an, 'indoor_share', 0.0) >= 0.6
        t_night = tl < 24.0
        t_sky = st['regions']['sky']['available']
        reasons = []
        if src_night != t_night and abs(tl - src_l) > 18.0:
            reasons.append('夜景与白天光线差异大' if t_night else '亮景与暗场光线差异大')
        elif abs(tl - src_l) > 28.0:
            reasons.append('整体明暗差距过大')
        if src_indoor != t_indoor and (src_sky != t_sky):
            reasons.append('室内与室外场景不同')
        if ((portrait(src) and st['regions']['person']['area']<.04)
                or (portrait(st) and src['regions']['person']['area']<.04)):
            reasons.append('近景人像与无人物场景不同')
        if st.get('faces') and st['faces'].get('backlit') and not (src.get('faces') and src['faces'].get('backlit')):
            reasons.append('人脸强逆光，建议单独补光')
        results.append(dict(id=item_id, fit=len(reasons) == 0, reason='；'.join(reasons)))
    return results
