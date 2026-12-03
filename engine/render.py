"""全尺寸按条带计算；共享全图黑白点、影调和选区，避免接缝和内存峰值。"""
from types import SimpleNamespace
import numpy as np
from PIL import Image
from grade import grade_array,quantize,rgb2lab,sharpen_sigma
from geometry import color_params


def rows(field, width, height, top, bottom):
    import cv2
    source_height,source_width=field.shape[:2]
    sx,sy=source_width/width,source_height/height
    transform=np.array([[sx,0,(sx-1)/2],[0,sy,sy*(top+.5)-.5]],np.float64)
    return cv2.warpAffine(field.astype(np.float32),transform,(width,bottom-top),
                          flags=cv2.INTER_LINEAR|cv2.WARP_INVERSE_MAP,borderMode=cv2.BORDER_REPLICATE)


def render_full(image,params,preview,pixels=None,band=384,box=None,depth=8):
    # 裁切旋转由调用方在最后套用，这里只算颜色。
    params=color_params(dict(params))
    if params.get('auto_dehaze'):
        params['dehaze_amt']=preview.recommended_dehaze()
        params['auto_dehaze']=False
    # 全图统计取自同一份预览分析，保证拖滑块和导出使用相同的参数锚点。
    preview.local_masks={}
    grade_array(preview.image,analysis=preview,**params)
    width,height=image.size
    left,first_y,right,last_y=box or (0,0,width,height)
    size=(right-left,last_y-first_y)
    output=np.empty((size[1],size[0],3),np.uint16) if depth == 16 else Image.new('RGB',size)
    rng=np.random.default_rng(0)
    first_band=first_y//band*band
    # 保留导出使用的条带、边缘和抖动序列，局部像素才能逐个对齐。
    rng.bit_generator.advance(first_band*width*3)
    margin=max(16,width//250*2+4)
    if params.get('sharpen_amount'):
        margin=max(margin,int(np.ceil(4*sharpen_sigma(params.get('sharpen_radius',1),max(width,height))))+2)
    active_water=bool(preview.water.mean()>.01)
    active_sky=bool(preview.sky.mean()>.01)
    enabled=params.get('enabled',{})
    facial_spots=None
    if params.get('skin_spot_fade') and enabled.get('portrait',True):
        from portrait import facial_spot_correction
        facial_spots=facial_spot_correction(preview)
    group_lift=None
    if params.get('group_face_balance') and enabled.get('portrait',True):
        from portrait import group_face_lift
        group_lift=group_face_lift(preview)
    reference_face_mask=None
    if params.get('skin_match') and params['skin_match']['strength']:
        from match import face_match_mask
        reference_face_mask=face_match_mask(preview,params['skin_match'].get('geometry'))
    for core_top in range(first_band,last_y,band):
        core_bottom=min(height,core_top+band)
        top,bottom=max(0,core_top-margin),min(height,core_bottom+margin)
        tile=image.crop((0,top,width,bottom))
        rgb=np.asarray(tile,np.float32)/255 if pixels is None else pixels[top:bottom].astype(np.float32)
        context=SimpleNamespace(image=tile,rgb=rgb,global_fields=True,
                                level_points=preview.level_points,water_active=active_water,sky_active=active_sky)
        for name in ['water','sky','land','person','skin','face_light_mask','subject','background']:
            if hasattr(preview,name):
                setattr(context,name,rows(getattr(preview,name),width,height,top,bottom))
        context.sky_blurred=rows(preview.sky_blurred,width,height,top,bottom)
        context.region=lambda name:getattr(context,name)
        context.facial_spots=None if facial_spots is None else rows(facial_spots,width,height,top,bottom)
        context.group_lift=None if group_lift is None else rows(group_lift,width,height,top,bottom)
        context.face_match_mask=None if reference_face_mask is None else rows(reference_face_mask,width,height,top,bottom)
        context.lab=rgb2lab(rgb) if (params.get('skin_protect') or params.get('smooth') or params.get('bright')
                                     or params.get('face_light') or params.get('skin_deyellow') or params.get('skin_rosy')
                                     or params.get('effect_strength',1)<1) else None
        if enabled.get('contrast',True) and enabled.get('light',True):
            context.contrast_blur=rows(preview.contrast_blur,width,height,top,bottom)
        if params.get('clarity') and enabled.get('light',True) and hasattr(preview,'clarity_blur'):
            context.clarity_blur=rows(preview.clarity_blur,width,height,top,bottom)
        if active_water and enabled.get('water',True): context.water_mean=preview.water_mean
        context.dehazed=None
        if params.get('dehaze_amt',1) and enabled.get('dehaze',True) and enabled.get('light',True):
            transmission=rows(preview.dehaze_t,width,height,top,bottom)[...,None]
            context.dehazed=np.clip((rgb-preview.dehaze_A)/transmission+preview.dehaze_A,0,1)
        context.frame=(top,height,width)
        context.local_masks={key:rows(mask,width,height,top,bottom) for key,mask in getattr(preview,'local_masks',{}).items()}
        if params.get('texture'):context.glow_field=rows(preview.glow_field,width,height,top,bottom)
        rgb_out=grade_array(tile,analysis=context,**params)
        visible_top,visible_bottom=max(first_y,core_top),min(last_y,core_bottom)
        if depth == 16:
            samples=rgb_out[visible_top-top:visible_bottom-top,left:right]
            output[visible_top-first_y:visible_bottom-first_y]=np.rint(np.clip(samples,0,1)*65535)
            continue
        rendered=quantize(rgb_out[core_top-top:core_bottom-top],rng=rng)
        if box is not None:
            rendered=rendered.crop((left,visible_top-core_top,right,visible_bottom-core_top))
        output.paste(rendered,(0,visible_top-first_y))
    return output
