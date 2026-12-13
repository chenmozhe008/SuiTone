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


# 六组各有六个新风格。曲线是黑位、阴影、中间调、亮部、白位五个手工定点；
# 八色混合只列需要偏移的色带，不对所有色彩一刀切。
# 旧风格保留配方与 ID：重新应用旧预设也不偷偷切换白平衡算法。
STYLE_CATEGORIES = {
    'portrait': '人像清新', 'film': '胶片模拟', 'event': '商业活动',
    'landscape': '风光城市', 'still': '美食静物', 'monochrome': '轻修黑白',
}
_LEGACY_GROUPS = {
    'portrait': 'clean bright soft airy japan cream',
    'film': 'film portra cinema nightfilm clearpositive editorial bleach matte vintage polaroid ccd',
    'event': 'smart true warm cool',
    'landscape': 'neon golden autumn bluehour desert moody',
    'still': 'vivid rich summer',
    'monochrome': 'mono sepia silver noir',
}
for _category, _ids in _LEGACY_GROUPS.items():
    for _style in STYLES:
        if _style['id'] in _ids.split():
            _style['category'] = _category


def _develop(id, title, detail, category, scenes, temperature, tint, saturation, density, roll, curve, mixes,
             **extra):
    params = dict(temperature=temperature, tint=tint, saturation=saturation,
                  color_density=density, highlight_roll_off=roll, white_balance_version=2,
                  curves={'luma': [[x,y] for x,y in zip([0.,.24,.5,.76,1.],curve)]},
                  hsl={band: dict(zip('hsl', values)) for band,values in mixes.items()},
                  **extra)
    return dict(id=id,title=title,detail=detail,category=category,
                family='natural' if category in ('portrait','event') else 'creative',
                scenes=scenes.split(),params=params)


_NEW_STYLES = [
    _develop('linen_portrait','亚麻肤色','淡掉青绿背景，保留暖肤色','portrait','portrait daily',
             .12,.04,.95,.10,.36,[.025,.26,.53,.78,.98],dict(green=(0,-.16,.04),orange=(0,-.04,.06))),
    _develop('porcelain_daylight','窗边净白','清白高光，削弱室内黄光','portrait','portrait daily',
             -.08,.03,.93,.13,.45,[.015,.254,.535,.792,.98],dict(yellow=(0,-.22,.06),orange=(0,-.03,.03))),
    _develop('morning_rose','晨光淡粉','暖中间调，红色保持柔和','portrait','portrait daily',
             .17,.08,.91,.12,.42,[.035,.265,.55,.785,.987],dict(red=(.03,-.13,.05),green=(0,-.12,.04))),
    _develop('soft_overcast','阴天柔肤','轻提面部暗调，灰白层次不丢','portrait','portrait',
             .07,.035,.97,.13,.27,[.025,.29,.548,.783,.99],dict(orange=(0,0,.08),aqua=(0,-.24,0))),
    _develop('portrait_open_shade','树荫净色','抑制反射绿，红黄不发灰','portrait','portrait',
             .03,.10,.96,.18,.25,[.013,.278,.525,.768,.992],dict(green=(-.07,-.24,-.04),yellow=(-.035,-.15,.04))),
    _develop('neutral_editorial_skin','自然妆感','保留服装颜色，压低肤色泛红','portrait','portrait',
             -.01,.015,1.0,.14,.24,[.008,.25,.515,.775,.99],dict(red=(0,-.17,.03),orange=(.015,-.06,.03))),

    _develop('daylight_200','日光负片','亮部偏蜜黄，暗部略抬','film','portrait daily landscape',
             .20,.01,.94,.21,.46,[.05,.255,.53,.79,.972],dict(yellow=(-.08,.03,.03),blue=(0,-.15,.05)),texture=.28),
    _develop('tungsten_500','钨丝负片','灯光偏琥珀，阴影偏青','film','night city',
             -.17,.045,.96,.31,.65,[.03,.207,.494,.772,.963],dict(blue=(-.06,.15,-.09),yellow=(-.07,.12,.03)),
             shadow_hue=-161.,shadow_chroma=7.,highlight_hue=59.,highlight_chroma=9.,texture=.32),
    _develop('washed_snapshot','旧相册','褪黑与灰蓝，留下淡暖白','film','daily portrait',
             .09,-.04,.77,.15,.37,[.076,.287,.525,.758,.96],dict(green=(-.04,-.2,.08),blue=(-.02,-.31,.12)),texture=.55),
    _develop('mountain_slide','冷绿反转片','阴影收紧，树影和水色分开','film','landscape city',
             -.14,.015,1.07,.35,.49,[.012,.195,.484,.795,.985],dict(green=(.14,.10,-.07),aqua=(-.08,.18,-.08)),texture=.23),
    _develop('soft_print','柔白相纸','中间调偏暖，亮部做纸白','film','daily portrait',
             .12,.015,.87,.2,.56,[.054,.258,.536,.772,.953],dict(orange=(.03,.04,.05),blue=(0,-.29,.08)),texture=.26),
    _develop('cool_documentary','冷调纪实','钢蓝覆盖冷光，人物暖色保留','film','city night daily',
             -.15,-.01,.86,.27,.44,[.02,.22,.491,.777,.977],dict(aqua=(.06,.08,-.1),orange=(0,.06,.035)),texture=.18),

    _develop('event_neutral','会场净色','中和会场偏色，保留品牌颜色','event','event daily portrait',
             .01,.025,1.,.12,.38,[.009,.26,.527,.779,.993],dict(yellow=(0,-.10,.05),magenta=(0,-.07,0))),
    _develop('event_stage','舞台控光','少压暗红色，收住聚光灯','event','event night',
             -.035,.05,.97,.25,.73,[.012,.215,.487,.741,.954],dict(magenta=(0,-.21,.01),red=(0,-.09,.015))),
    _develop('event_wedding','婚礼柔白','保住白纱层次和自然暖肤','event','event portrait daily',
             .13,.05,.94,.16,.62,[.026,.265,.554,.794,.974],dict(orange=(.02,-.05,.06),yellow=(0,-.16,.025))),
    _develop('event_conference','论坛现场','稳定室内灰白，细提发言者暗部','event','event portrait',
             -.065,.07,.965,.15,.49,[.016,.281,.529,.766,.98],dict(green=(-.02,-.18,.015),orange=(0,-.04,.07))),
    _develop('event_flash','直闪还原','柔化额头高光，保住深色衣料','event','event portrait',
             .04,-.015,.93,.19,.68,[.018,.259,.502,.736,.952],dict(red=(0,-.12,.03),blue=(0,.04,-.03))),
    _develop('event_expo','展陈明亮','提高白墙通透感，轻控灯带','event','event daily city',
             -.035,.025,1.01,.18,.52,[.014,.274,.556,.8,.982],dict(aqua=(0,-.13,.04),yellow=(0,-.09,.09))),

    _develop('coastal_wind','海岸风','青蓝海水与白浪分开','landscape','landscape',
             -.16,.025,1.04,.29,.41,[.013,.219,.518,.787,.985],dict(aqua=(-.08,.15,-.04),blue=(.055,.10,-.1))),
    _develop('forest_after_rain','雨后森林','给林地留暗调，绿叶不荧光','landscape','landscape',
             -.08,.02,.94,.32,.38,[.022,.217,.489,.745,.984],dict(green=(.07,-.13,-.08),yellow=(.04,-.22,-.03))),
    _develop('solar_stone','暖石城','突出墙材暖色，淡去蓝色反光','landscape','city landscape',
             .18,.035,1.01,.24,.4,[.016,.238,.519,.799,.985],dict(orange=(.01,.11,.035),blue=(0,-.28,.05))),
    _develop('blue_glass','玻璃城','城市钢蓝与干净中间调','landscape','city',
             -.18,.035,.93,.29,.42,[.012,.221,.508,.779,.98],dict(aqua=(.05,.09,-.05),blue=(.045,.13,-.06))),
    _develop('city_rainlights','街灯微雨','让灯箱压住亮、路面仍有颜色','landscape','city night',
             -.10,.07,.94,.33,.64,[.021,.212,.474,.723,.942],dict(blue=(-.03,.09,-.07),magenta=(0,-.20,.06))),
    _develop('sand_haze','旷野薄雾','克制天空饱和，远近自然分离','landscape','landscape',
             .075,.035,.84,.17,.49,[.039,.255,.521,.77,.965],dict(yellow=(-.06,-.12,.07),blue=(0,-.20,.14))),

    _develop('matte_bakery','烘焙暖光','保留焦糖暖色和浅色面包纹理','still','food daily',
             .22,.025,1.03,.22,.41,[.02,.249,.523,.784,.976],dict(yellow=(-.05,.14,.03),orange=(0,.13,.04))),
    _develop('fresh_market','食材本色','保持蔬果颜色，不把白盘染绿','still','food daily',
             -.02,.04,1.04,.26,.40,[.015,.248,.529,.78,.987],dict(green=(.035,.12,.035),yellow=(.02,-.07,.07))),
    _develop('porcelain_table','瓷盘净白','收去餐桌反光的黄，白盘不过曝','still','food',
             -.065,.04,.98,.18,.58,[.016,.265,.538,.783,.968],dict(yellow=(0,-.23,.085),orange=(0,.06,.04))),
    _develop('studio_product','产品中性','保留包装配色与背景灰阶','still','food daily',
             0.,.01,1.,.10,.39,[.004,.253,.517,.775,.989],dict(aqua=(0,-.04,.02),magenta=(0,-.04,.015))),
    _develop('cocoa_table','可可暗调','保留深棕层次，控制亮盘反差','still','food',
             .095,.045,.96,.32,.47,[.021,.219,.492,.747,.968],dict(orange=(.02,.13,-.04),yellow=(-.05,-.13,.04))),
    _develop('floral_softbox','花材柔光','紫红不溢出，花瓣细白有层次','still','food daily',
             .055,.025,.91,.20,.63,[.027,.269,.547,.789,.974],dict(magenta=(.02,-.20,.08),purple=(0,-.06,.07))),

    _develop('mono_window','窗边黑白','柔和灰阶，人脸和窗光容易分辨','monochrome','daily city',
             0.,0.,0.,0.,.54,[.04,.275,.55,.79,.966],dict(red=(0,0,.09),orange=(0,0,.08)),skin_protect=False),
    _develop('mono_street','街拍黑白','略深的黑与轻透的亮面','monochrome','city daily',
             0.,0.,0.,0.,.35,[.01,.193,.491,.802,.984],dict(blue=(0,0,-.13),red=(0,0,.05)),skin_protect=False),
    _develop('mono_print','纸感灰阶','留纸白和松软的暗部','monochrome','daily',
             0.,0.,0.,0.,.60,[.069,.282,.528,.759,.938],dict(yellow=(0,0,.09),blue=(0,0,.08)),texture=.2,skin_protect=False),
    _develop('mono_arch','建筑灰阶','凸显结构，天空不与石墙混在一起','monochrome','city landscape',
             0.,0.,0.,0.,.34,[.012,.201,.496,.758,.985],dict(blue=(0,0,-.24),orange=(0,0,.095)),skin_protect=False),
    _develop('mono_high_key','明调黑白','保留白衣和淡色背景的微反差','monochrome','daily landscape',
             0.,0.,0.,0.,.67,[.033,.295,.584,.813,.967],dict(yellow=(0,0,.09),blue=(0,0,-.07)),skin_protect=False),
    _develop('mono_ink','微暖墨色','接近单色，黑位带轻微暖灰','monochrome','night city daily',
             .115,.035,.075,.09,.41,[.018,.217,.498,.784,.977],dict(red=(0,0,.07),blue=(0,0,-.06)),
             shadow_hue=45.,shadow_chroma=4.,skin_protect=False),
]
for _style in _NEW_STYLES:
    STYLE_SCENES[_style['id']] = _style.pop('scenes')
STYLES.extend(_NEW_STYLES)
STYLE_BY_ID.update((style['id'], style) for style in _NEW_STYLES)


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
    if not overrides.get('temperature') and not overrides.get('tint'):
        p['white_balance_version']=2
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
    if key == 'color_density': return f'色彩密度 {int(round(new_val * 100))}%'
    if key == 'highlight_roll_off': return f'高光柔化 {int(round(new_val * 100))}%'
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
    if key == 'skin_deyellow': return f'肤色去黄 {int(round(new_val * 100))}%'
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
