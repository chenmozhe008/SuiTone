"""真正的行为约束：区域隔离、无区域不改变、单调影调、缓存与不覆盖。"""
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import sys
import unittest
from unittest.mock import patch
import numpy as np
from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from grade import grade_array,quantize,rgb2lab
from analysis import Analysis
from image_io import load_image,save_new
from match import apply_regions,_curve
from service import parameters,DEFAULTS,Engine
from lut import base_lut,write_cube,read_cube,apply


class EngineTests(unittest.TestCase):
    def test_blink_requires_two_visible_eyes_and_matching_eyelids(self):
        from cull import EYE_LANDMARKS, _blink_score

        def face(aperture):
            points=[SimpleNamespace(x=.5,y=.5) for _ in range(468)]
            for i, eye in enumerate(EYE_LANDMARKS):
                offset=i*.3
                coords=((.25,.4),(.38,.4),(.28,.4-aperture),(.28,.4+aperture),
                        (.34,.4-aperture),(.34,.4+aperture))
                for index,(x,y) in zip(eye,coords):
                    points[index]=SimpleNamespace(x=x+offset,y=y)
            return points

        normal=np.eye(4)
        side=np.eye(4);side[0,2]=.8;side[2,2]=.6
        lowered=np.eye(4);lowered[1,2]=-.65;lowered[2,2]=.76
        high=dict(eyeBlinkLeft=.67,eyeBlinkRight=.75)
        open_eyes=dict(eyeBlinkLeft=.08,eyeBlinkRight=.03)
        self.assertEqual(_blink_score(face(.008),high,normal,200,200),.67)
        self.assertEqual(_blink_score(face(.024),open_eyes,normal,200,200),.03)
        self.assertIsNone(_blink_score(face(.024),high,normal,200,200))
        self.assertIsNone(_blink_score(face(.008),dict(eyeBlinkLeft=.9,eyeBlinkRight=.16),normal,200,200))
        for transform in (side,lowered,None):
            self.assertIsNone(_blink_score(face(.008),high,transform,200,200))
        self.assertIsNone(_blink_score(face(.008),high,normal,45,45))

    def test_culling_tiny_or_narrow_images_returns_serializable_focus(self):
        import json
        from cull import analyze
        with patch('cull._faces', return_value=([],False)):
            for size in ((1,1),(5,13),(160,4),(7,8),(8,8)):
                with self.subTest(size=size):
                    report=analyze(Image.new('RGB',size,(96,96,96)))
                    self.assertEqual(report['focus'],0.)
                    json.dumps(report,allow_nan=False)

    def test_culling_uses_native_event_evidence_and_keeps_unknown_eye_state(self):
        from cull import analyze
        image=Image.new('RGB',(300,200),(70,135,203))
        group=dict(labels={'people':.88,'crowd':.28,'banner':.21},
                   faces=[[.18,.45,.22,.53],[.4,.45,.44,.53],[.62,.45,.66,.53]])
        detailed=[dict(box=[.39,.44,.45,.54],blink=.2)]
        with patch('cull._faces',return_value=(detailed,True)),patch('masks_v2.vision_cull_signals',return_value=group):
            result=analyze(image)
        self.assertEqual(result['scene'],'group')
        self.assertEqual(len(result['faces']),3)
        self.assertFalse(result['eyes_checked'])
        self.assertEqual([face['blink'] for face in result['faces']],[.2,None,None])
        for labels,expected in (({'podium':.44},'stage'),({'auditorium':.7,'people':.58},'audience'),
                                ({'sign':.6},'establishing'),({'outdoor':.9},'landscape')):
            with patch('cull._faces',return_value=([],True)),patch('masks_v2.vision_cull_signals',return_value=dict(labels=labels,faces=[])):
                self.assertEqual(analyze(image)['scene'],expected)

    def test_event_establishing_shots_are_separate_from_people_and_unrecognized_scenes(self):
        from cull import analyze
        image=Image.new('RGB',(300,200),(95,98,103))
        cases=[
            ({'sign':.3,'document':.12,'people':.07}, [], 'establishing'),
            ({'screenshot':.5,'adult':.37}, [], 'establishing'),
            ({'structure':.94,'window':.79,'wood_processed':.88,'people':.59}, [], 'establishing'),
            ({'auditorium':.8,'stage':.5}, [], 'establishing'),
            ({'screenshot':.47,'people':.65,'crowd':.4,'auditorium':.5}, [], 'audience'),
            ({'stage':.36,'people':.76}, [], 'stage'),
            ({'sign':.56}, [[.3,.25,.6,.65]], 'portrait'),
            ({'outdoor':.82,'mountain':.61}, [], 'landscape'),
            ({'people':.78,'crowd':.72,'document':.18}, [], 'scene'),
        ]
        with patch('cull._faces',return_value=([],False)):
            for labels,faces,expected in cases:
                with self.subTest(labels=labels), patch('masks_v2.vision_cull_signals',return_value=dict(labels=labels,faces=faces)):
                    self.assertEqual(analyze(image)['scene'],expected)

    def test_distinguishes_seated_crowd_from_speaker_and_uses_stage_detail_only_when_needed(self):
        from cull import analyze
        image=Image.new('RGB',(300,220),(100,110,120))
        audience=dict(labels=dict(people=.91,crowd=.78,podium=.16,chair=.14),
                      faces=[[.2,.1,.35,.3],[.41,.12,.48,.22],[.62,.15,.69,.25]])
        speaker=dict(labels=dict(people=.91,screenshot=.148,interior_room=.55),faces=[[.4,.21,.55,.42]])
        stage_detail=dict(labels=dict(people=.91,microphone=.21,podium=.041),faces=[])
        headshot=dict(labels=dict(people=.92),faces=speaker['faces'])
        hall=dict(labels=dict(people=.78,auditorium=.32,crowd=.72,podium=.115),faces=[])
        hall_detail=dict(labels=dict(podium=.34,auditorium=.40),faces=[])
        with patch('masks_v2.vision_cull_signals',side_effect=[audience, speaker, stage_detail, headshot, hall, hall_detail]) as vision:
            for expected in ('audience','stage','portrait','stage'):
                self.assertEqual(analyze(image,check_eyes=False)['scene'],expected)
        self.assertEqual([call.args[0].size for call in vision.call_args_list],
                         [(300,220),(300,220),(200,132),(300,220),(300,220),(250,132)])

    def test_recognizes_dim_audience_and_seated_speaker_from_separate_evidence(self):
        from cull import analyze
        image = Image.new('RGB', (300, 200), (40, 40, 40))
        audience = dict(labels=dict(people=.89, conference=.27, crowd=.19, seat=.44, furniture=.44, television=.18),
                        faces=[])
        empty_room = dict(labels=dict(audience['labels'], people=.07, crowd=.05), faces=[])
        speaker = dict(labels=dict(people=.91, laptop=.96, microphone=.08, furniture=.24, podium=.07),
                       faces=[[.56, .4, .65, .52]])
        speaker_detail = dict(labels=dict(podium=.25, microphone=.49), faces=[])
        desk_detail = dict(labels=dict(podium=.06, microphone=.05), faces=[])
        with patch('masks_v2.vision_cull_signals',
                   side_effect=[audience, empty_room, speaker, speaker_detail, speaker, desk_detail]) as vision:
            for expected in ('audience', 'night', 'stage', 'scene'):
                self.assertEqual(analyze(image, check_eyes=False)['scene'], expected)
        self.assertEqual([call.args[0].size for call in vision.call_args_list],
                         [(300, 200), (300, 200), (300, 200), (250, 120), (300, 200), (250, 120)])

    def test_tone_representatives_use_each_scene_and_skip_bad_samples_when_possible(self):
        from cull import tone_representatives
        def metrics(scene,median,focus,shadow=0,highlight=0):
            return dict(scene=scene,median=median,focus=focus,shadow=shadow,highlight=highlight)
        result=tone_representatives([
            ('blurred',metrics('portrait',115,1)),
            ('clipped',metrics('portrait',114,100,highlight=.5)),
            ('good',metrics('portrait',113,57)),
            ('night',metrics('night',30,39,shadow=.43)),
        ])
        self.assertEqual(result,[dict(scene='portrait',count=3,asset_id='good'),dict(scene='night',count=1,asset_id='night')])

    def test_face_fill_leaves_pixels_outside_its_mask_exactly_unchanged(self):
        from portrait import adjust_lab
        rng=np.random.default_rng(541)
        lab=rng.uniform(5,85,(32,64,3))
        skin=rng.uniform(0,1,lab.shape[:2])
        face=np.zeros_like(skin);face[10:21,14:32]=.8
        baseline=adjust_lab(lab,lab,skin,protect=True)
        changed=adjust_lab(lab,lab,skin,protect=True,face_light=.65,face_mask=face)
        np.testing.assert_array_equal(changed[face==0],baseline[face==0])
        self.assertTrue(np.all(changed[...,0][face>0] > baseline[...,0][face>0]))

    def test_facial_spot_fade_keeps_texture_features_and_background(self):
        from grade import lab2rgb
        from portrait import facial_spot_correction,has_visible_spots
        from render import render_full

        height,width=224,240
        yy,xx=np.mgrid[:height,:width]
        light=58+((xx+yy)%2)*2.
        red=np.full_like(light,14.)
        for x,y,drop,boost in ((84,122,3,12),(147,121,19,0),(181,62,3,12),(15,120,3,12)):
            spot=np.exp(-((xx-x)**2+(yy-y)**2)/(2*2.7**2))
            light-=drop*spot;red+=boost*spot
        lab=np.dstack((light,red,np.full_like(light,16.)))
        rgb=np.clip(lab2rgb(lab),0,1)
        image=Image.fromarray(np.uint8(rgb*255+.5))
        context=self.context(image)
        context.lab=lab
        context.rgb=rgb
        mask=np.zeros((height,width),np.float32)
        mask[22:202,24:216]=1
        mask[51:75,167:196]=0
        context.faces=[dict(box=[.1,.1,.9,.9])]
        context.face_light_mask=mask
        correction=facial_spot_correction(context)
        self.assertGreater(correction[122,84,1],4.)
        self.assertFalse(correction[110:132,135:159].any())
        self.assertFalse(correction[51:75,167:196].any())
        self.assertFalse(correction[mask==0].any())
        self.assertFalse(has_visible_spots(context,dict(crop=[.5,0,.5,1])))
        params=self.neutral_params()
        before=render_full(image,params,context,pixels=rgb,depth=16,band=47)
        after=render_full(image,dict(params,skin_spot_fade=1.),context,pixels=rgb,depth=16,band=47)
        np.testing.assert_array_equal(before[correction[...,1]==0],after[correction[...,1]==0])
        self.assertFalse(np.array_equal(before[122,84],after[122,84]))
        off=dict(params,enabled=dict(params['enabled'],portrait=False))
        disabled=render_full(image,dict(off,skin_spot_fade=1.),context,pixels=rgb,depth=16,band=47)
        np.testing.assert_array_equal(disabled,render_full(image,off,context,pixels=rgb,depth=16,band=47))

    def test_local_commands_preserve_other_settings_and_skip_regions_outside_the_crop(self):
        dim=(100,200)
        face=np.zeros(dim);face[30:50,25:50]=1
        sky=np.zeros(dim);sky[:20,:]=1
        facial_spots=np.zeros((*dim,2));facial_spots[35:39,30:34,1]=5
        context=SimpleNamespace(face_light_mask=face,sky=sky,facial_spots=facial_spots,group_lift=face*5)
        engine=SimpleNamespace(asset=lambda key:None,quality_analysis=lambda key,q:(context,True))
        raw=dict(exposure=.4, temperature=-.12, face_light=.3, local={'sky': {'exposure':-.2,'feather':.7}})
        p=parameters(raw)
        expected=dict(p,face_light=.45)
        result=Engine.local_tone(engine,'photo','face_light',raw)
        self.assertEqual(result['params'],expected)
        skin=Engine.local_tone(engine,'photo','skin_deyellow',raw)
        self.assertEqual(skin['params'],dict(p,skin_deyellow=.35))
        self.assertIn('肤色去黄',skin['notes'][0])
        disabled=dict(raw,enabled={'portrait':False})
        blocked=Engine.local_tone(engine,'photo','skin_deyellow',disabled)
        self.assertEqual(blocked['params'],parameters(disabled))
        self.assertIn('人像调整已关闭',blocked['notes'][0])
        dark=Engine.local_tone(engine,'photo','darken_sky',raw)['params']
        self.assertEqual(dark,dict(p,local={'sky':{'exposure':-.35,'feather':.7}}))
        self.assertEqual(Engine.local_tone(engine,'photo','fade_skin_spots',raw)['params'],dict(p,skin_spot_fade=.35))
        self.assertEqual(Engine.local_tone(engine,'photo','balance_group_faces',raw)['params'],dict(p,group_face_balance=.35))
        self.assertEqual(raw['local']['sky']['exposure'],-.2)
        cropped=dict(raw,crop=[.5,.6,.5,.4])
        for command,name in [('face_light','人脸'),('skin_deyellow','去黄'),('darken_sky','天空'),
                             ('fade_skin_spots','小红点'),('balance_group_faces','暗脸')]:
            result=Engine.local_tone(engine,'photo',command,cropped)
            self.assertEqual(result['params'],parameters(cropped))
            self.assertIn(name,result['notes'][0])
        self.assertEqual(Engine.local_tone(engine,'photo','lift_shadows',raw)['params'],dict(p,shadows=.15))

    def test_group_face_balance_changes_only_the_dark_face_and_skips_single_portraits(self):
        from portrait import group_face_lift
        from render import render_full
        image=Image.new('RGB',(180,120),(128,128,128))
        image.paste((91,74,59),(20,20,80,80))
        image.paste((191,170,152),(76,20,136,80))
        context=self.context(image)
        mask=np.ones((60,60),np.float32)
        context.faces=[dict(luma=37),dict(luma=69)]
        context.face_instances=[(20,20,mask),(76,20,mask)]
        lift=group_face_lift(context)
        self.assertGreater(lift[50,48],8)
        self.assertEqual(lift[50,77],0)
        self.assertEqual(lift[50,103],0)
        params=self.neutral_params()
        original=render_full(image,params,context,band=31)
        balanced=render_full(image,dict(params,group_face_balance=1.),context,band=31)
        before=np.asarray(original);after=np.asarray(balanced)
        np.testing.assert_array_equal(before[lift==0],after[lift==0])
        self.assertGreater(after[50,48,0],before[50,48,0]+14)
        single=SimpleNamespace(image=image,faces=context.faces[:1],face_instances=context.face_instances[:1])
        self.assertIsNone(group_face_lift(single))

    def test_region_hit_outline_and_overlay_follow_display_geometry(self):
        image=Image.new('RGB',(200,100),(70,70,70))
        context=self.context(image)
        context.sky[:50,:]=1
        context.land[50:,:]=1
        geometry=dict(rotation=90,flip='h',crop=[0,.25,.8,.5])
        with TemporaryDirectory() as directory:
            engine=SimpleNamespace(analysis=lambda key:(context,True),folder=Path(directory))
            self.assertEqual(Engine.region_at(engine,'photo',.25,.55,geometry)['region'],'sky')
            self.assertEqual(Engine.region_at(engine,'photo',.90,.55,geometry)['region'],'land')
            self.assertEqual(Engine.region_at(engine,'photo',.25,.55)['region'],'land')
            outline=Engine.region_outline(engine,'photo',geometry,'sky')['outline']
            overlay=Engine.manual_mask_overlay(engine,'photo',geometry,'sky')['overlay']
            with Image.open(outline) as edge, Image.open(overlay) as tint:
                self.assertEqual(edge.size,(80,100))
                self.assertEqual(tint.size,edge.size)
                self.assertGreater(edge.getpixel((49,50))[3],180)
                self.assertEqual(edge.getpixel((20,50))[3],0)
                self.assertGreater(tint.getpixel((20,50))[2],130)
                self.assertEqual(tint.getpixel((70,50)),(70,70,70))

    def test_manual_mask_drawn_on_transformed_view_tracks_its_original_pixels(self):
        from geometry import apply,project_mask
        from grade import local_mask
        from PIL import ImageDraw
        image=Image.new('RGB',(367,219),(110,120,130))
        context=self.context(image)
        view=dict(rotation=90,angle=13,flip='h',crop=[.1,.07,.78,.84])
        name='selection-0123456789ab'
        box=[.12,.2,.44,.7]
        raw=dict(manual_masks={name:dict(box=box,geometry=view)})
        params=parameters(raw)
        base=local_mask(context,name,0,image.width,params['manual_masks'])
        self.assertEqual(base.shape,(219,367))
        display=project_mask(base,view)>.5
        reference=Image.new('L',apply(image,view).size)
        width,height=reference.size
        ImageDraw.Draw(reference).rectangle([int(box[0]*width),int(box[1]*height),
                                             int(box[2]*width),int(box[3]*height)],fill=255)
        expected=np.asarray(reference)>0
        self.assertGreater(np.count_nonzero(display & expected)/np.count_nonzero(display | expected),.97)
        self.assertEqual(parameters(raw)['manual_masks'][name]['geometry'],view)
        with self.assertRaises(ValueError):
            parameters(dict(manual_masks={name:dict(box=box,geometry={'angle':181})}))
        neutral=self.neutral_params()
        tuned=dict(neutral,manual_masks=params['manual_masks'],local={name:dict(exposure=.8,feather=0)})
        normal=grade_array(image,analysis=context,**neutral)
        edited=grade_array(image,analysis=context,**tuned)
        np.testing.assert_array_equal(edited[base==0],normal[base==0])
        self.assertGreater(float((edited[base>.95] - normal[base>.95]).mean()),.04)

    def test_scene_check_distinguishes_a_portrait_from_a_similarly_bright_landscape(self):
        from smart import classify_batch_fit
        def scene(brightness,person,has_face=False):
            return dict(luma_median=brightness,
                        regions=dict(person=dict(available=person>0,area=person),sky=dict(available=not has_face)),
                        faces=dict(count=1,backlit=0) if has_face else None)
        sample=scene(65,0)
        similar=scene(56,0)
        portrait=scene(55,.43,True)
        with patch('smart.describe',side_effect=lambda summary:summary):
            result=classify_batch_fit(sample,[('similar',similar),('portrait',portrait)])
            self.assertTrue(result[0]['fit'])
            self.assertFalse(result[1]['fit'])
            self.assertIn('人像',result[1]['reason'])

    def test_batch_scene_and_exposure_continue_past_an_unreadable_target(self):
        def asset(key):
            if key == 'missing': raise FileNotFoundError('原图已移开')
            return SimpleNamespace(path=Path(key))
        engine=SimpleNamespace(asset=asset,analysis=lambda key:(object(),True),pin_batch_source=lambda asset:None,
                               scene_metrics=lambda key:dict(scene='stage',median=100,highlight=.08))
        ids=['first','missing','last']
        reference=dict(id='sample')
        items=[dict(id=key) for key in ids]
        with patch('tuning.proxy'), patch('tuning.render_lab'), patch('tuning.match_exposure',return_value=dict(exposure=.25)):
            fit=Engine.batch_tone_check(engine,'sample',ids)['results']
            self.assertEqual({item['id']:item['fit'] for item in fit},{'first':True,'missing':False,'last':True})
            result=Engine.match_exposure(engine,reference,items,allow_partial=True)
            self.assertEqual([item['id'] for item in result['results']],['first','last'])
            self.assertEqual(result['failed'],[dict(id='missing',error='原图已移开')])
            with self.assertRaisesRegex(FileNotFoundError,'原图已移开'):
                Engine.match_exposure(engine,reference,items)

    def test_scene_sequence_fills_only_a_similar_shot_between_two_speaker_photos(self):
        from cull import align_scene_context
        event=lambda scene,time,bits:dict(scene=scene,time=time,bits=bits)
        bits=[0]*256
        first=event('stage',0,bits); last=event('stage',26,bits)
        middle=event('scene',22,[1]*37+[0]*219)
        self.assertEqual(align_scene_context([first,middle,last]),['stage','stage','stage'])
        self.assertEqual(align_scene_context([first,dict(middle,bits=[1]*256),last])[1],'scene')
        self.assertEqual(align_scene_context([first,middle,dict(last,scene='audience')])[1],'scene')

    def test_event_variants_preserve_local_edits_and_offer_distinct_tones(self):
        from smart import event_variants
        context=SimpleNamespace(face_light_mask=np.ones((4,4)),summary=lambda:{})
        initial=parameters(dict(crop=[.1,.1,.8,.8],local={'sky':{'exposure':-.1}}))
        choices=event_variants('sample',initial,dict(highlight=.08,median=103),context)
        self.assertEqual([v['title'] for v in choices],['干净纪实','人物优先','自然暖光'])
        for variant in choices:
            self.assertEqual(variant['params']['crop'],initial['crop'])
            self.assertEqual(variant['params']['local'],initial['local'])
            self.assertLess(variant['params']['highlights'],0)
        self.assertGreater(choices[1]['params']['face_light'],choices[0]['params']['face_light'])
        self.assertGreater(choices[2]['params']['temperature'],choices[0]['params']['temperature'])

    def test_interactive_preview_cannot_replace_the_full_resolution_frame(self):
        with TemporaryDirectory() as folder:
            engine,asset,_=self.export_fixture(Path(folder),size=(1600,1066))
            params=dict(exposure=.10)
            fast=engine.preview(asset.id,params,interactive=True)
            final=engine.preview(asset.id,params)
            with Image.open(fast['preview']) as image:self.assertEqual(max(image.size),1080)
            with Image.open(final['preview']) as image:self.assertEqual(image.size,(1600,1066))
            self.assertNotEqual(fast['preview'],final['preview'])

    def test_sharp_detail_matches_export_at_original_pixel_coordinates(self):
        with TemporaryDirectory() as directory:
            root=Path(directory)
            source=root/'photo.png'
            rng=np.random.default_rng(21)
            Image.fromarray(rng.integers(0,256,(1249,1011,3),dtype=np.uint8)).save(source)
            engine=Engine(root)
            key=engine.import_one(source).id
            output=root/'output'
            output.mkdir()
            sharp=dict(sharpen_amount=1.2,sharpen_radius=2.8,sharpen_detail=.8,clarity=.3,texture=.2)
            for geometry,detail in [
                ({},(.94,.91,325,279)),
                (dict(rotation=90,angle=8,flip='v',crop=[.12,.17,.68,.59]),(.27,.71,199,235)),
            ]:
                with self.subTest(geometry=geometry):
                    params=dict(sharp,**geometry)
                    preview=engine.render_full_png(key,params,detail=detail)
                    engine.export([dict(id=key,params=params)],str(output),dict(format='png'))
                    export=max(output.glob('*.png'),key=lambda path:path.stat().st_mtime_ns)
                    with Image.open(export) as full, Image.open(preview['path']) as tile:
                        region=engine.detail_box(full.size,detail)
                        self.assertEqual(tile.size,detail[2:])
                        self.assertTrue(tile.info.get('icc_profile'))
                        np.testing.assert_array_equal(np.asarray(tile),np.asarray(full.crop(region)))
                    export.unlink()

    def test_contrast_preserves_continuous_gray_gradient_order(self):
        from smart import neutral
        values=np.linspace(0,1,4096)
        ramp=np.tile(values,(32,1))
        rgb=np.repeat(ramp[...,None],3,axis=2)
        image=Image.fromarray(np.uint8(rgb*255))
        zeros=np.zeros(ramp.shape)
        context=Analysis.__new__(Analysis)
        context.image=image;context.rgb=rgb;context.dehazed=None
        for name in ('water','sky','land','person','skin'):setattr(context,name,zeros)
        for strength in (0.,.65,1.25,2.):
            params=neutral();params['contrast']=strength
            result=grade_array(image,analysis=context,**params)
            self.assertTrue(np.isfinite(result).all())
            self.assertTrue(np.all(np.diff(result[16].mean(axis=1))>=-1e-8))

    def test_contrast_highlight_increase_preserves_headroom(self):
        from grade import _protect_contrast_highlights
        original=np.array([20.,80.,95.,99.,100.])
        adjusted=np.array([18.,82.,100.,103.,105.])
        result=_protect_contrast_highlights(original,adjusted)
        self.assertEqual(result[0],adjusted[0])
        self.assertTrue(np.all(result[1:4]>original[1:4]))
        self.assertTrue(np.all(result[1:4]<100.))
        self.assertEqual(result[-1],100.)
        self.assertTrue(np.allclose(_protect_contrast_highlights(original,original),original))

    def test_assistant_prompt_handles_missing_or_uncertain_subjects(self):
        from assistant import SYSTEM
        self.assertIn('对象明显不存在时，说明没有看到', SYSTEM)
        self.assertIn('无法确定时，说明无法确认', SYSTEM)
        self.assertIn('别指示用户框选不存在的对象', SYSTEM)

    def test_exposure_with_highlight_recovery_preserves_smooth_bright_detail(self):
        from grade import _expose
        values=np.linspace(0,1,4096,dtype=np.float64)
        ramp=np.repeat(values[None,:,None],3,axis=2)
        clipped=_expose(ramp,.5,0)[0,:,0]
        recovered=_expose(ramp,.5,-.4)[0,:,0]
        self.assertTrue(np.all(np.diff(recovered)>=-1e-12))
        self.assertLess(np.max(np.abs(np.diff(recovered,2))),.001)
        self.assertLess(np.count_nonzero(recovered>=.999),np.count_nonzero(clipped>=.999))
        self.assertTrue(np.allclose(recovered[values<.5],clipped[values<.5]))
        color=np.array([[[.9,.6,.3]]])
        from grade import _lin
        ratio=_lin(_expose(color,.5,-.4))[0,0]
        self.assertTrue(np.allclose(ratio/ratio[0],_lin(color)[0,0]/_lin(color)[0,0,0],atol=1e-8))

    def test_cli_cancellation_interrupts_blocked_input(self):
        from assistant import AssistantBridge
        from threading import Event,Thread
        from time import monotonic
        from unittest.mock import Mock,patch
        with TemporaryDirectory() as folder:
            bridge=AssistantBridge(SimpleNamespace(folder=Path(folder)))
            started=Event();release=Event();finished=Event();cancel=Event();errors=[]
            child=Mock();child.returncode=None
            def write(_):
                started.set();release.wait(5)
            child.stdin.write.side_effect=write
            child.poll.side_effect=lambda: child.returncode
            def terminate():
                child.returncode=-15;release.set()
            child.terminate.side_effect=terminate
            def invoke():
                try:
                    bridge._invoke_once('claude','test',cancel,monotonic()+10,
                                        [{'label':'fixture','data':b'image'}])
                except Exception as exc:errors.append(exc)
                finally:finished.set()
            with patch('assistant.executable',return_value='/test/claude'),patch('assistant.subprocess.Popen',return_value=child):
                thread=Thread(target=invoke,daemon=True);thread.start()
                try:
                    self.assertTrue(started.wait(2))
                    cancel.set()
                    self.assertTrue(finished.wait(1),'取消应中断阻塞的 CLI 输入')
                    self.assertIsInstance(errors[0],InterruptedError)
                finally:
                    release.set();thread.join(3)

    def test_claude_image_input_is_structured_and_tools_remain_disabled(self):
        from assistant import AssistantBridge
        from threading import Event
        from time import monotonic
        from unittest.mock import Mock,patch
        import base64,json
        with TemporaryDirectory() as folder:
            bridge=AssistantBridge(SimpleNamespace(folder=Path(folder)));calls=[]
            def run(command,**kwargs):
                child=Mock();child.stdin=Mock();child.poll.return_value=0;child.returncode=0
                calls.append((command,child))
                kwargs['stdout'].write((json.dumps({'type':'result','structured_output':{'reply':'ok','selection':'none','actions':[]}})+'\n').encode())
                return child
            with patch('assistant.executable',return_value='/test/claude'),patch('assistant.subprocess.Popen',side_effect=run):
                result=bridge._invoke_once('claude','test prompt',Event(),monotonic()+10,
                    [{'label':'公开样片','data':b'image-fixture'}])
            command,child=calls[0]
            self.assertEqual(result['reply'],'ok')
            self.assertEqual(command[command.index('--tools')+1],'')
            self.assertEqual(command[command.index('--input-format')+1],'stream-json')
            self.assertEqual(command[command.index('--output-format')+1],'stream-json')
            self.assertIn('--verbose',command)
            message=json.loads(child.stdin.write.call_args.args[0])
            self.assertEqual(message['message']['content'][1]['text'],'公开样片')
            self.assertEqual(base64.b64decode(message['message']['content'][2]['source']['data']),b'image-fixture')

    def test_advice_preserves_repair_options_and_rejects_unavailable_export(self):
        from assistant import SYSTEM,safe_advice,validate_plan
        from smart import neutral
        context=self.context(Image.new('RGB',(32,32),(100,110,120)))
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        plan=dict(reply='请在导出流程中设置 3:4，保存时选择覆盖原文件。',selection='none',actions=[])
        result=validate_plan(plan,[dict(id='a',params=neutral())],engine)
        self.assertIn('不能覆盖原文件',result['reply'])
        self.assertIn('裁切工具',result['reply'])
        self.assertNotIn('选择覆盖',result['reply'])
        self.assertEqual(safe_advice('请涂抹或框选后再修复。'),'请涂抹或框选后再修复。')
        self.assertIn('画笔、套索、点选物体和方框',SYSTEM)
        self.assertNotIn('只支持框选',SYSTEM)
        self.assertIn('local_selected_exposure',SYSTEM)
        self.assertIn('裁切工具',safe_advice('可以在导出时设置裁剪比例。'))

    def test_visual_review_cannot_apply_preset_or_tool_operation(self):
        from assistant import validate_plan
        from smart import neutral
        context=self.context(Image.new('RGB',(32,32),(100,110,120)))
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        targets=[{'id':'a','params':neutral()}]
        action=dict(id='a',preset='film',adjustments=[],operations=[])
        plan=dict(reply='建议',selection='none',actions=[action])
        with self.assertRaises(ValueError):validate_plan(plan,targets,engine,{'review_only':True})
        action['preset']='keep';action['operations']=[{'kind':'denoise','value':1}]
        with self.assertRaises(ValueError):validate_plan(plan,targets,engine,{'review_only':True})
        action['operations']=[];action['adjustments']=[{'parameter':'shadows','mode':'add','value':.05}]
        result=validate_plan(plan,targets,engine,{'review_only':True})
        self.assertAlmostEqual(result['changes'][0]['params']['shadows'],.05)

    def test_api_adapter_requires_image_consent_and_does_not_expose_credentials(self):
        from anthropic_provider import invoke, ENDPOINT
        from assistant import SCHEMA
        from io import BytesIO
        from urllib.error import HTTPError
        import json
        calls=[]
        class Response:
            def __enter__(self): return self
            def __exit__(self,*args): pass
            def read(self,limit):
                return json.dumps({'stop_reason':'end_turn','content':[{'type':'text','text':'{"reply":"ok","selection":"none","actions":[]}'}]}).encode()
        def opener(request,timeout):
            calls.append(request);return Response()
        image=[{'label':'当前照片 a','data':b'fixture-image'}]
        with self.assertRaises(ValueError):invoke('fixture-secret','test',SCHEMA,image,opener=opener)
        self.assertEqual(calls,[])
        result=invoke('fixture-secret','test',SCHEMA,image,image_consent=True,opener=opener)
        self.assertEqual(result['reply'],'ok')
        self.assertEqual(calls[0].full_url,ENDPOINT)
        body=json.loads(calls[0].data)
        self.assertEqual(body['messages'][0]['content'][2]['source']['type'],'base64')
        self.assertEqual(body['output_config']['format']['schema'],SCHEMA)
        def denied(request,timeout): raise HTTPError(ENDPOINT,401,'fixture-secret',{},BytesIO())
        with self.assertRaises(ValueError) as error:invoke('fixture-secret','test',SCHEMA,opener=denied)
        self.assertNotIn('fixture-secret',str(error.exception))

    def test_openai_compatible_providers_send_images_and_hide_credentials(self):
        from api_providers import invoke, list_models, resolve
        from assistant import SCHEMA
        from io import BytesIO
        from urllib.error import HTTPError
        import json
        calls=[]
        class Response:
            def __init__(self,value):self.value=value
            def __enter__(self): return self
            def __exit__(self,*args): pass
            def read(self,limit):return json.dumps(self.value).encode()
        reply={'choices':[{'finish_reason':'stop','message':{'content':'```json\n{"reply":"ok","selection":"none","actions":[]}\n```'}}]}
        def opener(request,timeout):
            calls.append(request);return Response(reply)
        image=[{'label':'当前照片 a','data':b'fixture-image'}]
        data=dict(provider='qwen',api_key='fixture-secret',image_consent=True)
        self.assertEqual(invoke(data,'test',SCHEMA,image,opener=opener)['reply'],'ok')
        request=calls[0];body=json.loads(request.data)
        self.assertEqual(request.full_url,'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions')
        self.assertEqual(request.get_header('Authorization'),'Bearer fixture-secret')
        self.assertEqual(body['model'],'qwen3-vl-plus')
        self.assertEqual(body['response_format'],{'type':'json_object'})
        self.assertIn('JSON Schema',body['messages'][0]['content'][0]['text'])
        self.assertTrue(body['messages'][0]['content'][2]['image_url']['url'].startswith('data:image/jpeg;base64,'))
        self.assertNotIn('fixture-secret',request.data.decode())
        invoke(dict(provider='openai',api_key='k',model='gpt-x'),'test',SCHEMA,opener=opener)
        body=json.loads(calls[1].data)
        self.assertEqual(body['response_format']['json_schema']['schema'],SCHEMA)
        self.assertEqual(body['model'],'gpt-x')
        with self.assertRaises(ValueError):invoke(dict(provider='qwen',api_key='k'),'test',SCHEMA,image,opener=opener)
        self.assertEqual(len(calls),2)
        for url in ['http://example.com/v1','ftp://x','',None]:
            with self.assertRaises(ValueError):resolve(dict(provider='custom',api_key='k',model='m',base_url=url))
        self.assertEqual(resolve(dict(provider='custom',api_key='k',model='m',base_url='http://localhost:11434/v1/'))[3],
                         'http://localhost:11434/v1')
        with self.assertRaises(ValueError):resolve(dict(provider='nope',api_key='k'))
        def denied(request,timeout): raise HTTPError(request.full_url,401,'fixture-secret',{},BytesIO())
        with self.assertRaises(ValueError) as error:invoke(dict(provider='deepseek',api_key='fixture-secret'),'test',SCHEMA,opener=denied)
        self.assertNotIn('fixture-secret',str(error.exception))
        def echoed(request,timeout):
            raise HTTPError(request.full_url,401,'',{},BytesIO(json.dumps({'error':{'message':'bad key sk-fixture-secret'}}).encode()))
        with self.assertRaises(ValueError) as error:invoke(dict(provider='deepseek',api_key=' ｓｋ-fixture-secret\u200b\n'),'test',SCHEMA,opener=echoed)
        self.assertIn('服务商返回',str(error.exception));self.assertNotIn('sk-fixture-secret',str(error.exception))
        self.assertEqual(resolve(dict(provider='deepseek',api_key=' ｓｋ-ab\u200bc\n'))[1],'sk-abc')
        reply={'data':[{'id':'models/gemini-b'},{'id':'gemini-a'}]}
        self.assertEqual(list_models(dict(provider='gemini',api_key='k'),opener=opener)['models'],['gemini-a','gemini-b'])
        self.assertTrue(calls[-1].full_url.endswith('/v1beta/openai/models'))

    def test_api_provider_uses_common_validation_without_putting_key_in_prompt(self):
        from assistant import AssistantBridge
        from smart import neutral
        from threading import Event,RLock
        from unittest.mock import patch
        context=self.context(Image.new('RGB',(32,32),(80,90,100)))
        engine=SimpleNamespace(lock=RLock(),analysis=lambda key:(context,True))
        bridge=AssistantBridge(engine);bridge.events['job']=Event();bridge.jobs['job']={'state':'preparing'}
        data=dict(provider='anthropic',api_key='fixture-secret',message='只讨论，不修改',
                  targets=[dict(id='a',params=neutral(),quality={'denoise':False,'scale':1})],
                  image_consent=False)
        def invoke(key,prompt,schema,images,**kwargs):
            self.assertEqual(key,'fixture-secret');self.assertNotIn(key,prompt);self.assertEqual(images,[])
            return dict(reply='建议',selection='none',actions=[])
        with patch('anthropic_provider.invoke',side_effect=invoke):bridge._run('job',data)
        result=bridge.status('job')
        self.assertEqual(result['state'],'done');self.assertEqual(result['changes'],[])
        self.assertNotIn('fixture-secret',repr(result))

    def test_provider_distinguishes_truncated_and_invalid_responses(self):
        from api_providers import invoke
        from assistant import SCHEMA
        import json
        class Response:
            def __init__(self,choice):self.choice=choice
            def __enter__(self):return self
            def __exit__(self,*args):pass
            def read(self,limit):return json.dumps({'choices':[self.choice]}).encode()
        data=dict(provider='deepseek',api_key='test-secret',model='test')
        with self.assertRaisesRegex(ValueError,'回复被截断'):
            invoke(data,'test',SCHEMA,opener=lambda request,timeout:Response({'finish_reason':'length','message':{'content':'{'}}))
        with self.assertRaisesRegex(ValueError,'不是有效的结构化回复'):
            invoke(data,'test',SCHEMA,opener=lambda request,timeout:Response({'finish_reason':'stop','message':{'content':'invalid'}}))

    def test_multiple_variants_are_independent_and_never_apply_operations(self):
        from assistant import validate_plan
        from smart import neutral
        from analysis import Analysis
        from grade import rgb2lab
        image=Image.new('RGB',(32,32),(100,110,120))
        context=Analysis.__new__(Analysis);context.image=image
        context.rgb=np.asarray(image,dtype=float)/255;context.lab=rgb2lab(context.rgb);context.dehazed=None
        for name in ('water','sky','land','person','skin'):setattr(context,name,np.zeros((32,32)))
        class FixtureEngine:
            def analysis(self,key):return context,True
        source=neutral();targets=[dict(id='a',params=source)]
        variants=[dict(id='a',title=name,preset='keep',operations=[],adjustments=[dict(parameter='temperature',mode='add',value=value)])
                  for name,value in [('暖',.3),('冷',-.3),('原色',0.)]]
        result=validate_plan(dict(reply='三种效果',selection='none',actions=[],variants=variants),targets,FixtureEngine())
        self.assertEqual([v['params']['temperature'] for v in result['variants']],[.3,-.3,0.])
        self.assertEqual(result['changes'],[]);self.assertEqual(source['temperature'],0.)
        variants[0]['operations']=[dict(kind='undo',value=0)]
        with self.assertRaises(ValueError):validate_plan(dict(reply='',selection='none',actions=[],variants=variants),targets,FixtureEngine())

    def test_local_suggestions_only_offer_detected_regions(self):
        from suggestions import local_suggestions
        class Context:
            def __init__(self,sky,person): self.sky=sky;self.person=person;self.lab=np.full((10,10,3),50.)
            def summary(self):
                return {'sky':{'available':self.sky},'person':{'available':self.person}}
        for sky in [False,True]:
            for person in [False,True]:
                cards=local_suggestions(Context(sky,person))
                ids={card['id'] for card in cards}
                self.assertEqual('sky' in ids,sky)
                self.assertEqual('person' in ids,person)
                self.assertGreaterEqual(len(cards),3)
                self.assertLessEqual(len(cards),5)
                self.assertEqual(len(cards),len(ids))

    def test_local_suggestions_use_tonal_content(self):
        from suggestions import local_suggestions
        class Context:
            def __init__(self, light): self.lab=np.full((10,10,3),light)
            def summary(self): return {}
        dark={c['id'] for c in local_suggestions(Context(10))}
        bright={c['id'] for c in local_suggestions(Context(95))}
        mid={c['id'] for c in local_suggestions(Context(50))}
        self.assertIn('shadows',dark);self.assertNotIn('highlights',dark)
        self.assertIn('highlights',bright);self.assertNotIn('shadows',bright)
        self.assertNotIn('shadows',mid);self.assertNotIn('highlights',mid)

    def test_local_suggestions_cache_does_not_share_mutable_results(self):
        class Context:
            lab=np.full((10,10,3),50.)
            def summary(self):return {'sky':{'available':True},'person':{'available':False}}
        with TemporaryDirectory() as folder:
            engine=Engine(folder);engine.asset=lambda key:None
            calls=[]
            def analyze(key): calls.append(key);return Context(),False
            engine.analysis=analyze
            first=engine.suggestions('photo')
            first['cards'][0]['title']='changed locally'
            second=engine.suggestions('photo')
            self.assertFalse(first['cache_hit']);self.assertTrue(second['cache_hit'])
            self.assertNotEqual(second['cards'][0]['title'],'changed locally')
            self.assertEqual(calls,['photo'])

    def test_suggestion_applies_only_available_card_to_current_parameters(self):
        from smart import neutral
        context=self.context(Image.new('RGB',(48,48),(100,110,120)))
        with TemporaryDirectory() as folder:
            engine=Engine(folder);engine.asset=lambda key:None
            engine.analysis=lambda key:(context,True)
            engine.preview=lambda key,p,quality:{'preview':'fixture-preview'}
            params=neutral();params['exposure']=.3
            result=engine.apply_suggestion('photo','shadows',params)
            self.assertAlmostEqual(result['params']['shadows'],.12)
            self.assertAlmostEqual(result['params']['exposure'],.3)
            self.assertEqual(result['preview'],'fixture-preview')
            with self.assertRaises(ValueError):engine.apply_suggestion('photo','sky',params)

    def test_visual_inputs_require_explicit_consent_before_reading_assets(self):
        from vision import prepare_images
        from threading import Event
        class UnreadableEngine:
            def __getattr__(self, name):
                raise AssertionError('未授权时不应读取照片')
        self.assertEqual(prepare_images(UnreadableEngine(), {'targets': []}), [])
        self.assertEqual(prepare_images(UnreadableEngine(), {'targets': [], 'image_consent': False}), [])
        with self.assertRaises(ValueError):
            prepare_images(UnreadableEngine(), {'targets': [], 'image_consent': 1})
        cancelled=Event();cancelled.set()
        with self.assertRaises(InterruptedError):
            prepare_images(UnreadableEngine(), {'targets':[{'id':'x'}], 'image_consent':True},cancelled)

    def test_review_comparison_sends_before_and_after_in_one_bounded_attachment(self):
        from vision import prepare_images
        from io import BytesIO
        with TemporaryDirectory() as folder:
            before=Path(folder)/'before.png';after=Path(folder)/'after.png'
            Image.new('RGB',(1200,800),(25,35,45)).save(before)
            Image.new('RGB',(1200,800),(180,190,200)).save(after)
            class MockEngine:
                def preview(self,key,params,quality):
                    return {'preview':str(before if key=='original' else after)}
            data={'image_consent':True,'review_only':True,
                  'targets':[{'id':'edited','params':{},'quality':{}}],
                  'review_before':[{'id':'edited','source_id':'original','params':{},'quality':{}}]}
            result=prepare_images(MockEngine(),data)
            self.assertEqual(len(result),1)
            self.assertIn('左侧调整前，右侧调整后',result[0]['label'])
            with Image.open(BytesIO(result[0]['data'])) as image:
                self.assertLessEqual(max(image.size),1024)
                self.assertLess(image.getpixel((image.width//4,image.height//2))[0],50)
                self.assertGreater(image.getpixel((image.width*3//4,image.height//2))[0],150)
                self.assertFalse(image.getexif())
            data['repair_selection']={'id':'edited','box':[.1,.2,.4,.5]}
            with_selection=prepare_images(MockEngine(),data)
            self.assertEqual(len(with_selection),2)
            self.assertIn('用户指定的选区',with_selection[1]['label'])

    def test_review_job_does_not_claim_images_when_consent_is_off(self):
        from assistant import AssistantBridge
        from smart import neutral
        from threading import Event,RLock
        from unittest.mock import patch
        context=self.context(Image.new('RGB',(32,32),(80,90,100)))
        engine=SimpleNamespace(lock=RLock(),analysis=lambda key:(context,True))
        bridge=AssistantBridge(engine);bridge.events['job']=Event();bridge.jobs['job']={'state':'preparing'}
        data=dict(provider='codex',message='复看',targets=[dict(id='a',params=neutral(),quality={})],
                  image_consent=False,review_only=True,
                  review_before=[dict(id='a',source_id='a',params=neutral(),quality={})])
        def invoke(provider,prompt,cancel,*images):
            self.assertNotIn('每张对照图左侧',prompt)
            self.assertFalse(images)
            return dict(reply='建议',selection='none',actions=[])
        with patch.object(bridge,'_invoke',side_effect=invoke):bridge._run('job',data)
        self.assertEqual(bridge.status('job')['state'],'done')

    def test_review_job_sends_comparison_to_model_with_clear_order(self):
        from assistant import AssistantBridge
        from smart import neutral
        from threading import Event,RLock
        from unittest.mock import patch
        context=self.context(Image.new('RGB',(32,32),(80,90,100)))
        engine=SimpleNamespace(lock=RLock(),analysis=lambda key:(context,True))
        bridge=AssistantBridge(engine);bridge.events['job']=Event();bridge.jobs['job']={'state':'preparing'}
        data=dict(provider='codex',message='复看',targets=[dict(id='a',params=neutral(),quality={})],
                  image_consent=True,review_only=True,
                  review_before=[dict(id='a',source_id='a',params=neutral(),quality={})])
        attachment=[dict(label='照片对照 a：左侧调整前，右侧调整后',data=b'fixture')]
        def invoke(provider,prompt,cancel,images):
            self.assertIn('每张对照图左侧为调整前、右侧为调整后',prompt)
            self.assertEqual(images,attachment)
            return dict(reply='建议',selection='none',actions=[])
        with patch('vision.prepare_images',return_value=attachment),patch.object(bridge,'_invoke',side_effect=invoke):bridge._run('job',data)
        self.assertEqual(bridge.status('job')['state'],'done')

    def test_visual_inputs_use_current_preview_strip_metadata_and_keep_selection(self):
        from vision import prepare_images
        from io import BytesIO
        class MockEngine:
            def __init__(self, path): self.path=path; self.called=[]
            def preview(self, key, params, quality):
                self.called.append((key, params, quality)); return {'preview': str(self.path)}
            def asset(self, key): return SimpleNamespace(image_path=self.path)
        with TemporaryDirectory() as folder:
            path=Path(folder)/'source.jpg'
            image=Image.new('RGB',(1500,1000),(100,120,140))
            exif=Image.Exif();exif[270]='private test metadata'
            image.save(path,exif=exif)
            engine=MockEngine(path)
            data={'image_consent':True,'targets':[{'id':'a','params':{'exposure':.2},'quality':{'scale':1}}],
                  'reference_ids':['b'],'repair_selection':{'id':'a','box':[.1,.2,.3,.4]}}
            result=prepare_images(engine,data)
            self.assertEqual(len(result),3)
            self.assertEqual(engine.called,[('a',{'exposure':.2},{'scale':1})])
            self.assertIn('用户指定的选区',result[1]['label'])
            for attachment in result:
                with Image.open(BytesIO(attachment['data'])) as sent:
                    self.assertEqual(sent.size,(1024,683))
                    self.assertFalse(sent.getexif())
            self.assertNotEqual(result[0]['data'],result[1]['data'])
            data['targets']*=21
            with self.assertRaises(ValueError):prepare_images(engine,data)

    def test_quality_preview_is_cached_across_color_edits_without_new_segmentation(self):
        from unittest.mock import patch
        from smart import neutral
        image=Image.fromarray(np.random.default_rng(4).integers(60,180,(48,64,3),dtype=np.uint8))
        with TemporaryDirectory() as folder:
            engine=Engine(folder);source=Path(folder)/'noise.png';save_new(image,source)
            asset=engine.import_one(source);context=self.context(image)
            engine.analysis=lambda key:(context,True)
            calls=[]
            def process(im,pixels,**quality):
                calls.append(quality)
                return im,pixels*.8
            with patch('enhance.prepare_quality',side_effect=process):
                plain=engine.preview(asset.id,neutral())
                improved=engine.preview(asset.id,neutral(),dict(denoise=True,scale=1))
                params=neutral();params['exposure']=.3
                engine.preview(asset.id,params,dict(denoise=True,scale=1))
                repeated=engine.preview(asset.id,neutral(),dict(denoise=True,scale=1))
            self.assertEqual(len(calls),1)
            self.assertEqual(repeated['preview'],improved['preview'])
            self.assertNotEqual(plain['preview'],improved['preview'])
            self.assertEqual(plain['inference_count'],repeated['inference_count'])
            self.assertFalse(np.array_equal(np.asarray(Image.open(plain['preview'])),np.asarray(Image.open(improved['preview']))))

    def test_rotation_reuses_color_render_and_matches_direct_output(self):
        from unittest.mock import patch
        from smart import neutral
        from geometry import apply
        image=Image.fromarray(np.random.default_rng(8).integers(40,220,(96,128,3),dtype=np.uint8))
        with TemporaryDirectory() as folder:
            engine=Engine(folder); source=Path(folder)/'source.png'; save_new(image,source)
            asset=engine.import_one(source); context=self.context(image)
            engine.analysis=lambda key:(context,True)
            import service
            real_grade=service.grade
            with patch('service.grade', wraps=real_grade) as grade_call:
                engine.preview(asset.id,neutral())
                rotated=engine.preview(asset.id,dict(neutral(),angle=12))
                engine.preview(asset.id,dict(neutral(),angle=20))
                self.assertEqual(grade_call.call_count,1)
                engine.preview(asset.id,dict(neutral(),angle=20,exposure=.2))
                self.assertEqual(grade_call.call_count,2)
            expected=apply(real_grade(image,analysis=context,**neutral()),dict(angle=12))
            self.assertTrue(np.array_equal(np.asarray(Image.open(rotated['preview'])),np.asarray(expected)))

    def test_expanded_crop_survives_baking_and_replay(self):
        from service import replay_operations
        from geometry import apply
        image = Image.fromarray(np.random.default_rng(14).integers(30, 220, (120, 160, 3), dtype=np.uint8))
        with TemporaryDirectory() as folder:
            engine = Engine(folder)
            source = Path(folder) / 'source.png'; save_new(image, source)
            asset = engine.import_one(source)
            raw = dict(angle=12, rotation_expanded=True, crop=[.2, .2, .6, .6])
            baked = engine.bake_geometry(asset.id, raw)
            self.assertTrue(baked['operation']['geometry']['rotation_expanded'])
            replayed, _ = replay_operations(engine.asset(baked['id']))
            np.testing.assert_array_equal(np.asarray(replayed), np.asarray(apply(image, raw)))

    def test_export_uses_each_photos_quality_without_recipe_sidecar(self):
        from unittest.mock import patch
        from smart import neutral
        image=Image.new('RGB',(64,48),(90,120,150))
        with TemporaryDirectory() as folder:
            root=Path(folder);destination=root/'exports';destination.mkdir()
            source=root/'source.png';save_new(image,source);original=source.read_bytes()
            engine=Engine(root);asset=engine.import_one(source)
            engine.analysis=lambda key:(self.context(image),True)
            def process(im,pixels=None,**quality):
                size=(im.width*quality['scale'],im.height*quality['scale'])
                im=im.resize(size)
                return im,np.asarray(im,dtype=np.float32)/255
            qualities=[dict(denoise=True,scale=2),dict(denoise=False,scale=1)]
            with patch('enhance.prepare_quality',side_effect=process):
                result=engine.export([dict(id=asset.id,params=neutral(),quality=q) for q in qualities],destination,
                                    dict(format='png',denoise=True,scale=4))
            sizes=[]
            for path in result['files']:
                with Image.open(path) as rendered:sizes.append(rendered.size)
            self.assertEqual(sizes,[(128,96),(64,48)])
            self.assertEqual(source.read_bytes(),original)
            # 导出只产图片，不再在旁边留 .photoedit 调整记录（用户反馈「保存后多了一个文件」）。
            self.assertEqual([p.name for p in Path(result['directory']).glob('*.photoedit')],[])
            before=set(destination.iterdir())
            with self.assertRaises(ValueError):engine.export([dict(id=asset.id,quality=dict(scale=3))],destination,{})
            self.assertEqual(set(destination.iterdir()),before)

    def neutral_params(self):
        from smart import neutral
        return neutral()

    def test_person_mask_stays_on_the_subject_edge(self):
        from grade import local_mask
        image=Image.new('RGB',(400,300),(220,160,60))
        image.paste((20,20,30),(150,0,250,300))
        context=self.context(image)
        person=np.zeros((300,400),np.float32);person[:,140:260]=1
        context.person=person
        mask=local_mask(context,'person',.5,400)
        self.assertLess(float(mask[150,120]),.3)
        self.assertGreater(float(mask[150,200]),.7)

    def test_smart_crop_keeps_the_face_and_the_ratio(self):
        import export_output
        crop=export_output.smart_crop((3000,2000),4/5,[dict(box=[.75,.2,.85,.4])])
        self.assertAlmostEqual(crop[2]*3000/(crop[3]*2000),4/5,places=4)
        self.assertLessEqual(crop[0],.75);self.assertGreaterEqual(crop[0]+crop[2],.85)
        self.assertLessEqual(crop[0]+crop[2],1.0001)
        self.assertEqual(export_output.smart_crop((3000,2000),3/2,[]),[0.,0.,1.,1.])
        with self.assertRaises(ValueError):export_output.smart_crop((10,10),0,[])
        faces=[dict(box=[.04,.26,.17,.41]),dict(box=[.71,.25,.85,.42])]
        self.assertIsNone(export_output.smart_crop((3000,2000),4/5,faces))
        mirrored=export_output.smart_crop((3000,2000),4/5,faces[:1],flip='h')
        self.assertLessEqual(mirrored[0],.83)
        self.assertGreaterEqual(mirrored[0]+mirrored[2],.96)
        tall=export_output.smart_crop((1000,2000),1,[dict(box=[.4,.3,.6,.77])])
        self.assertLessEqual(tall[1],.3)
        self.assertGreaterEqual(tall[1]+tall[3],.77)

    def test_psd_export_has_two_named_layers_and_a_readable_composite(self):
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder))
            params=self.neutral_params();params['saturation']=.2
            path=engine.export([dict(id=asset.id,params=params)],destination,dict(format='psd',long_edge=300))['files'][0]
            self.assertTrue(path.endswith('.psd'))
            data=Path(path).read_bytes()
            self.assertEqual(data[:4],b'8BPS')
            self.assertIn('调色结果'.encode('utf-16-be'),data)
            self.assertIn('原图'.encode('utf-16-be'),data)
            with Image.open(path) as image:self.assertEqual(image.size,(300,200))

    def test_psd_keeps_each_edit_as_its_own_aligned_layer(self):
        import psd as psd_module
        with TemporaryDirectory() as folder:
            root=Path(folder);engine,asset,destination=self.export_fixture(root)
            generated=root/'ai.png';Image.new('RGB',(300,300),(200,30,30)).save(generated)
            asset.operations=[dict(box=[0.,0.,1.,1.],generated=str(generated))]
            params=self.neutral_params();params['crop']=[0,0,.5,1]
            with patch('psd.write', wraps=psd_module.write) as writer:
                result = engine.export([dict(id=asset.id,params=params)],destination,dict(format='psd'))
            _, captured = writer.call_args.args
            self.assertTrue(Path(result['files'][0]).is_file())
            self.assertEqual([name for name,_ in captured],['原图','AI 改图 1','调色结果'])
            self.assertEqual({pixels.shape for _,pixels in captured},{captured[-1][1].shape})
            self.assertGreater(captured[1][1][...,0].mean(),150)

    def test_psd16_export_retains_sub_byte_tones_and_layer_alignment(self):
        import struct
        from zlib import decompress
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder),(192,128))
            ramp=13000+np.arange(192,dtype=np.uint16)*7
            samples=np.broadcast_to(ramp[None,:,None],(128,192,3)).astype(np.float32)/65535
            image=Image.fromarray(np.uint8(np.rint(samples*255)))
            params=self.neutral_params()
            params.update(flip='h',crop=[.125,.125,.75,.75])
            with patch('service.load_pixels',return_value=(image,samples)), patch('info_bar.meta',return_value={}):
                exported=engine.export([dict(id=asset.id,params=params)],destination,
                    dict(format='psd',psd_depth=16,info_bar=True,place='SuiTone',watermark=dict(text='SuiTone')))
            data=Path(exported['files'][0]).read_bytes()
            channels,height,width,depth,mode=struct.unpack_from('>HIIHH',data,12)
            self.assertEqual((channels,height,width,depth,mode),(3,103,144,16,3))
            self.assertIn('原图'.encode('utf-16-be'),data)
            self.assertIn('调色结果'.encode('utf-16-be'),data)
            info=data.index(b'8BIMLr16')+8
            offset=info+4
            self.assertEqual(struct.unpack_from('>h',data,offset)[0],2)
            # 图层记录之后是按同一顺序写入的逐通道数据。
            first_record=offset+2
            first_channel_size=struct.unpack_from('>I',data,first_record+20)[0]
            second_record=first_record+52+struct.unpack_from('>I',data,first_record+48)[0]
            first_channel=second_record+52+struct.unpack_from('>I',data,second_record+48)[0]
            self.assertEqual(struct.unpack_from('>H',data,first_channel)[0],2)
            base=np.frombuffer(decompress(data[first_channel+2:first_channel+first_channel_size]),dtype='>u2').reshape(height,width)
            np.testing.assert_array_equal(base[30],ramp[::-1][24:168])
            self.assertFalse(base[96:].any())
            composite=np.frombuffer(data[-height*width*6:],dtype='>u2').reshape(3,height,width)
            self.assertGreater(np.count_nonzero(composite[:,30,:]%257),400)
            self.assertGreater(np.unique(composite[0,30]).size,100)

    def test_export_stays_under_a_file_size_limit(self):
        import export_output
        image=Image.effect_noise((3000,2000),80).convert('RGB')
        data,quality,size=export_output.limited_jpeg(image,300,94)
        self.assertLessEqual(len(data),300*1024)
        self.assertLess(size[0],3000)
        smooth=Image.linear_gradient('L').resize((1000,800)).convert('RGB')
        data,quality,size=export_output.limited_jpeg(smooth,400,94)
        self.assertEqual((quality,size),(94,(1000,800)))
        with self.assertRaises(ValueError):export_output.parse(dict(max_file_kb=10))

    def test_export_file_size_option_reaches_the_file(self):
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder),size=(1600,1200))
            path=engine.export([dict(id=asset.id,params=self.neutral_params())],destination,dict(format='jpeg',max_file_kb=120))['files'][0]
            self.assertLessEqual(Path(path).stat().st_size,120*1024)
            with Image.open(path) as image:self.assertIn('icc_profile',image.info)

    def test_exif_keeps_shooting_info_but_drops_oversized_private_data(self):
        from service import source_exif
        with TemporaryDirectory() as folder:
            path=Path(folder)/'x.jpg'
            exif=Image.Exif();exif[0x010F]='Nikon';exif[0x0112]=6
            detail=exif.get_ifd(0x8769);detail[0x8827]=400;detail[0x927C]=b'x'*30000
            Image.new('RGB',(32,32)).save(path,exif=exif)
            result=Image.Exif();result.load(source_exif(path))
            self.assertEqual((result[0x010F],result[0x0112]),('Nikon',1))
            self.assertEqual(result.get_ifd(0x8769).get(0x8827),400)
            self.assertNotIn(0x927C,result.get_ifd(0x8769))

    def test_raw_gain_follows_the_camera_jpeg_so_night_stays_dark(self):
        import raw
        scene=np.full((64,64,3),.1,np.float32)
        night=raw.camera_gain(scene,.12);day=raw.camera_gain(scene,.5)
        self.assertLess(night,day)
        self.assertAlmostEqual(float(np.median(raw._tone(scene*night))),.12,places=2)
        self.assertAlmostEqual(float(np.median(raw._tone(scene*day))),.5,places=2)

    def test_raw_falls_back_to_the_system_decoder(self):
        import raw,rawpy
        with TemporaryDirectory() as folder:
            source=Path(folder)/'x.png';Image.new('RGB',(60,40),(200,100,50)).save(source)
            with patch('rawpy.imread',side_effect=rawpy.LibRawFileUnsupportedError('no')):
                rgb=raw.load_raw_array(source,long=30)
            self.assertEqual(rgb.shape,(20,30,3))
            self.assertAlmostEqual(float(rgb[0,0,0]),200/255,places=1)

    def test_raw_xmp_export_copies_the_raw_untouched_and_writes_settings(self):
        import xml.etree.ElementTree as tree
        with TemporaryDirectory() as folder:
            root=Path(folder);engine,asset,destination=self.export_fixture(root)
            raw_file=root/'DSC1.ARW';raw_file.write_bytes(b'rawbytes');engine.asset=lambda key:SimpleNamespace(path=raw_file,operations=[])
            params=self.neutral_params();params.update(exposure=.5,contrast=.4,highlights=-.3,saturation=1.2,crop=[.1,.1,.5,.5],temperature=.2)
            result=engine.export([dict(id=asset.id,params=params)],destination,dict(format='raw_xmp',subfolder=''))
            copy=Path(result['files'][0]);self.assertEqual(copy.read_bytes(),b'rawbytes');self.assertEqual(copy.name,'DSC1.ARW')
            node=tree.parse(copy.with_suffix('.xmp')).getroot()[0][0]
            crs='{http://ns.adobe.com/camera-raw-settings/1.0/}'
            self.assertEqual(node.attrib[crs+'Exposure2012'],'+0.50')
            self.assertEqual(node.attrib[crs+'Highlights2012'],'-30')
            self.assertEqual(node.attrib[crs+'Saturation'],'20')
            self.assertEqual(node.attrib[crs+'CropRight'],'0.600000')
            self.assertEqual(node.attrib[crs+'RawFileName'],'DSC1.ARW')
            self.assertIn(crs+'ColorGradeGlobalHue',node.attrib)
            self.assertNotIn(crs+'Sharpness',node.attrib)
            self.assertEqual(list(node),[])

    def test_xmp_writes_all_curve_channels_and_sharpening_in_camera_raw_units(self):
        import xml.etree.ElementTree as tree
        from xmp import sidecar
        p=parameters(dict(curves=dict(luma=[[0,.1],[.5,.7],[1,.9]],red=[[0,0],[.4,.48],[1,1]]),
                          sharpen_amount=1.2,sharpen_radius=1.6,sharpen_detail=.7,sharpen_mask=.52))
        ns=dict(crs='http://ns.adobe.com/camera-raw-settings/1.0/',rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#')
        node=tree.fromstring(sidecar(p,'A&B.CR2'))[0][0]
        crs='{'+ns['crs']+'}'
        self.assertEqual(node.attrib[crs+'RawFileName'],'A&B.CR2')
        self.assertEqual(node.attrib[crs+'ToneCurveName2012'],'Custom')
        self.assertEqual([node.attrib[crs+key] for key in ('Sharpness','SharpenRadius','SharpenDetail','SharpenEdgeMasking')],
                         ['120','1.6','70','52'])
        for channel,points in {
            '':['0, 26','128, 178','255, 230'],'Red':['0, 0','102, 122','255, 255'],
            'Green':['0, 0','255, 255'],'Blue':['0, 0','255, 255']
        }.items():
            self.assertEqual([item.text for item in node.findall('crs:ToneCurvePV2012'+channel+'/rdf:Seq/rdf:li',ns)],points)

    def test_xmp_respects_tone_groups_and_style_strength(self):
        from xmp import settings

        adjusted = dict(exposure=.8, highlights=-.4, contrast=.6, dehaze_amt=.7, saturation=1.6,
                        temperature=.5, shadow_chroma=5, vibrance=.2, texture=.4, sharpen_amount=.8,
                        curves={'luma': [[0, .1], [1, 1]]}, crop=[.25, 0, .5, 1])
        half = settings(dict(adjusted, effect_strength=.5))
        self.assertEqual(half['crs:Exposure2012'], '+0.40')
        expected = {'Highlights2012': -20, 'Contrast2012': 15, 'Dehaze': 35,
                    'Saturation': 30, 'Vibrance': 10, 'Texture': 20, 'Sharpness': 40}
        for key, value in expected.items():
            self.assertEqual(half['crs:' + key], value)
        hidden = settings(dict(adjusted, enabled={'light': False, 'color': False}))
        neutral = settings(dict(adjusted, effect_strength=0))
        for result in (hidden, neutral):
            self.assertEqual(result['crs:Exposure2012'], '+0.00')
            self.assertEqual(result['crs:CropRight'], '0.750000')
            for key in ('Highlights2012', 'Contrast2012', 'Dehaze', 'Saturation', 'Vibrance'):
                self.assertEqual(result['crs:' + key], 0)
            self.assertNotIn('crs:ColorGradeGlobalSat', result)
            self.assertNotIn('crs:ColorGradeShadowSat', result)
        self.assertIn('crs:ToneCurveName2012', hidden)
        self.assertNotIn('crs:ToneCurveName2012', neutral)
        self.assertNotIn('crs:Sharpness', neutral)
        self.assertEqual(neutral['crs:Texture'], 0)
        for switch, key in [('dehaze', 'Dehaze'), ('contrast', 'Contrast2012')]:
            result = settings(dict(adjusted, enabled={switch: False}))
            self.assertEqual(result['crs:' + key], 0)
            self.assertEqual(result['crs:Exposure2012'], '+0.80')

    def test_xmp_keeps_orthogonal_crop_and_defers_combined_free_angle(self):
        from xmp import settings
        from geometry import apply
        from PIL import ImageOps

        original = Image.effect_noise((160, 100), 30)
        crop = [.1, .2, .5, .4]

        def oriented(image, orientation):
            tagged = image.copy()
            tagged.getexif()[274] = orientation
            return ImageOps.exif_transpose(tagged)

        for source in range(1, 9):
            for rotation in (0, 90, 180, 270):
                for flip in ('', 'h', 'v'):
                    with self.subTest(source=source, rotation=rotation, flip=flip):
                        edit = dict(crop=crop, rotation=rotation, flip=flip)
                        written = settings(edit, orientation=source)
                        box = tuple(round(float(written['crs:Crop' + edge]) * size)
                                    for edge, size in zip(('Left', 'Top', 'Right', 'Bottom'), (160, 100, 160, 100)))
                        displayed = oriented(original.crop(box), written.get('tiff:Orientation', source))
                        expected = apply(oriented(original, source), edit)
                        self.assertEqual(displayed.size, expected.size)
                        self.assertEqual(displayed.tobytes(), expected.tobytes())

        self.assertEqual(settings(dict(crop=crop, rotation_expanded=True, angle=.005))['crs:CropAngle'], '0.00')
        for transform in (dict(rotation=90), dict(flip='h'), dict(rotation_expanded=True)):
            result = settings(dict(crop=crop, exposure=.3, angle=12, **transform))
            self.assertNotIn('crs:CropRight', result)
            self.assertEqual(result['crs:Exposure2012'], '+0.30')

    def test_raw_xmp_does_not_guess_unknown_source_orientation(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            engine, _, destination = self.export_fixture(root)
            source = root / 'unknown.CR2'
            source.write_bytes(b'original raw')
            engine.asset = lambda key: SimpleNamespace(path=source, operations=[])
            params = dict(self.neutral_params(), rotation=90)
            with patch('raw.source_orientation', return_value=None):
                with self.assertRaisesRegex(ValueError, '读取不到原片方向'):
                    engine.export([dict(id='unknown', params=params)], destination, dict(format='raw_xmp'))
            self.assertEqual(list(destination.iterdir()), [])

    def test_raw_xmp_resolves_automatic_dehaze_for_the_actual_photo(self):
        import xml.etree.ElementTree as tree

        with TemporaryDirectory() as folder:
            root = Path(folder)
            engine, _, destination = self.export_fixture(root)
            source = root / 'night.CR2'
            source.write_bytes(b'original raw')
            engine.asset = lambda key: SimpleNamespace(path=source, operations=[])
            with patch.object(engine, 'analysis', return_value=(SimpleNamespace(recommended_dehaze=lambda: .2), True)) as analyze:
                params = dict(self.neutral_params(), auto_dehaze=True, enabled={}, dehaze_amt=1., effect_strength=.5)
                engine.export([dict(id='night', params=params)], destination, dict(format='raw_xmp'))
                analyze.assert_called_once_with('night')
            node = tree.parse(destination / 'night.xmp').getroot()[0][0]
            self.assertEqual(node.attrib['{http://ns.adobe.com/camera-raw-settings/1.0/}Dehaze'], '10')
            self.assertEqual((destination / 'night.CR2').read_bytes(), source.read_bytes())

    def test_raw_xmp_refuses_non_raw_and_edits_it_cannot_carry(self):
        with TemporaryDirectory() as folder:
            root=Path(folder);engine,asset,destination=self.export_fixture(root)
            with self.assertRaises(ValueError):engine.export([dict(id=asset.id,params=self.neutral_params())],destination,dict(format='raw_xmp'))
            raw_file=root/'DSC1.ARW';raw_file.write_bytes(b'x');engine.asset=lambda key:SimpleNamespace(path=raw_file,operations=[dict(box=[0,0,1,1])])
            with self.assertRaises(ValueError):engine.export([dict(id=asset.id,params=self.neutral_params())],destination,dict(format='raw_xmp'))

    def test_raw_exports_reserve_the_sidecar_name_across_extensions(self):
        with TemporaryDirectory() as folder:
            root=Path(folder);engine,_,destination=self.export_fixture(root)
            first=root/'DSC.ARW';second=root/'DSC.DNG'
            first.write_bytes(b'first');second.write_bytes(b'second')
            engine.asset=lambda key:SimpleNamespace(path={'a':first,'b':second}[key],operations=[])
            existing=destination/'DSC.xmp';existing.write_text('已有调整')
            options=dict(format='raw_xmp',subfolder='')
            items=[dict(id='a'),dict(id='b')]
            skipped=engine.export(items,destination,dict(options,on_conflict='skip'))
            self.assertEqual(skipped['skipped'],2)
            self.assertEqual(list(destination.iterdir()),[existing])
            result=engine.export(items,destination,options)
            raw_paths=[Path(path) for path in result['files']]
            self.assertEqual([path.name for path in raw_paths],['DSC-2.ARW','DSC-3.DNG'])
            self.assertEqual([path.read_bytes() for path in raw_paths],[b'first',b'second'])
            for path in raw_paths:
                self.assertIn(path.name,path.with_suffix('.xmp').read_text())
            self.assertEqual(existing.read_text(),'已有调整')

    def test_raw_pair_failure_cleans_own_sidecar_and_preserves_a_concurrent_file(self):
        import os
        from export_output import write_raw_pair
        with TemporaryDirectory() as folder:
            root=Path(folder)
            original=root/'source.CR2';original.write_bytes(b'original')
            raw=root/'encoded.CR2';sidecar=raw.with_suffix('.xmp')
            link=os.link
            def competing_writer(staged,target):
                if target==raw:target.write_bytes(b'other process')
                return link(staged,target)
            with patch('export_output.os.link',side_effect=competing_writer):
                with self.assertRaises(FileExistsError):write_raw_pair(original,raw,sidecar,'settings')
            self.assertEqual(raw.read_bytes(),b'other process')
            self.assertEqual(original.read_bytes(),b'original')
            self.assertFalse(sidecar.exists())
            self.assertEqual(set(root.iterdir()),{original,raw})

    def test_raw_pair_falls_back_to_exclusive_write_without_hard_links(self):
        import errno
        from export_output import write_raw_pair
        with TemporaryDirectory() as folder:
            root=Path(folder)
            original=root/'source.CR2';original.write_bytes(b'raw bytes')
            raw=root/'copy.CR2';sidecar=raw.with_suffix('.xmp')
            with patch('export_output.os.link',side_effect=OSError(errno.ENOTSUP,'unsupported')):
                write_raw_pair(original,raw,sidecar,'调色')
            self.assertEqual(raw.read_bytes(),original.read_bytes())
            self.assertEqual(sidecar.read_text(),'调色')

    def test_export_for_upload_keeps_the_exact_file_name_at_the_first_level(self):
        with TemporaryDirectory() as folder:
            root=Path(folder);image=Image.new('RGB',(64,48),(90,90,90))
            sources=[root/'DSC_0001.JPG',root/'DSC_0002.jpeg']
            for path in sources:image.save(path,format='JPEG')
            engine=Engine(root);assets=[engine.import_one(p) for p in sources]
            engine.analysis=lambda key:(self.context(image),True)
            destination=root/'upload';destination.mkdir()
            result=engine.export([dict(id=a.id,params=self.neutral_params()) for a in assets],destination,dict(format='jpeg',subfolder=''))
            self.assertEqual(sorted(p.name for p in destination.iterdir()),['DSC_0001.JPG','DSC_0002.jpeg'])
            self.assertEqual(Path(result['directory']),destination.resolve())

    def test_cull_groups_only_chain_neighbours(self):
        import cull
        same=[0]*256;other=[1]*128+[0]*128
        items=[dict(bits=same,time=None),dict(bits=same,time=None),dict(bits=other,time=None),dict(bits=same,time=None),dict(bits=same,time=None)]
        self.assertEqual(cull.groups(items),[0,0,None,1,1])
        near=[dict(bits=same,time=100.),dict(bits=[1]*50+[0]*206,time=103.)]
        far=[dict(bits=same,time=100.),dict(bits=[1]*50+[0]*206,time=500.)]
        self.assertEqual(cull.groups(near),[0,0])
        self.assertEqual(cull.groups(far),[None,None])

    def test_cull_analyze_finds_a_blurrier_photo_and_works_without_the_model(self):
        import cull
        from unittest.mock import patch
        from PIL import ImageFilter
        image=Image.effect_noise((800,600),60).convert('RGB')
        with patch('cull._landmarker',return_value=None):
            sharp=cull.analyze(image);soft=cull.analyze(image.filter(ImageFilter.GaussianBlur(6)))
        self.assertFalse(sharp['eyes_checked'])
        self.assertEqual(sharp['faces'],[])
        self.assertLess(soft['focus'],sharp['focus']*.1)
        self.assertEqual(len(sharp['bits']),256)

    def export_fixture(self,root,size=(600,400)):
        image=Image.effect_noise(size,40).convert('RGB')
        source=root/'photo.jpg';image.save(source,exif=Image.Exif())
        engine=Engine(root);asset=engine.import_one(source)
        engine.analysis=lambda key:(self.context(image),True)
        destination=root/'exports';destination.mkdir()
        return engine,asset,destination

    def test_export_renames_resizes_and_uses_subfolder(self):
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder))
            result=engine.export([dict(id=asset.id,params=self.neutral_params())]*2,destination,dict(format='jpeg',long_edge=300,quality=70,sharpen='screen',subfolder='成片',rename=dict(text='作品',start=7)))
            self.assertEqual(Path(result['directory']),destination.resolve()/'成片')
            self.assertEqual(sorted(Path(p).name for p in result['files']),['作品-0007.jpg','作品-0008.jpg'])
            with Image.open(result['files'][0]) as exported:self.assertEqual(exported.size,(300,200))

    def test_export_never_upscales_and_never_overwrites(self):
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder))
            options=dict(format='jpeg',long_edge=5000,subfolder='')
            first=engine.export([dict(id=asset.id,params=self.neutral_params())],destination,options)
            content=Path(first['files'][0]).read_bytes()
            second=engine.export([dict(id=asset.id,params=self.neutral_params())],destination,options)
            self.assertNotEqual(first['files'],second['files'])
            self.assertEqual(Path(first['files'][0]).read_bytes(),content)
            with Image.open(first['files'][0]) as exported:self.assertEqual(exported.size,(600,400))
            skipped=engine.export([dict(id=asset.id,params=self.neutral_params())],destination,dict(options,on_conflict='skip'))
            self.assertEqual((skipped['files'],skipped['skipped']),([],1))

    def test_failed_jpeg_encoding_leaves_no_file_and_can_retry(self):
        with TemporaryDirectory() as folder:
            engine, asset, destination = self.export_fixture(Path(folder))
            jobs = [dict(id=asset.id, params=self.neutral_params())]
            options = dict(format='jpeg', max_file_kb=240, subfolder='', on_conflict='skip')
            with patch('export_output.limited_jpeg', side_effect=OSError('编码失败')):
                with self.assertRaisesRegex(ValueError, '编码失败'):
                    engine.export(jobs, destination, options)
            self.assertEqual(list(destination.iterdir()), [])
            retried = engine.export(jobs, destination, options)
            self.assertEqual([Path(path).name for path in retried['files']], ['photo.jpg'])
            self.assertEqual(retried['skipped'], 0)
            with Image.open(retried['files'][0]) as result:
                result.load()

    def test_parallel_export_skips_duplicate_names(self):
        from render import render_full
        from threading import Barrier

        with TemporaryDirectory() as folder:
            engine, asset, destination = self.export_fixture(Path(folder))
            jobs = [dict(id=asset.id, params=self.neutral_params())] * 2
            rendering = Barrier(2)

            def synchronized_render(*args, **kwargs):
                rendering.wait(timeout=10)
                return render_full(*args, **kwargs)

            options = dict(format='jpeg', subfolder='', long_edge=240, on_conflict='skip')
            with patch('service.export_workers', return_value=2), patch('render.render_full', side_effect=synchronized_render):
                result = engine.export(jobs, destination, options)
            self.assertEqual([Path(path).name for path in result['files']], ['photo.jpg'])
            self.assertEqual(result['skipped'], 1)
            self.assertEqual(result['failed'], [])

    def test_export_cleanup_when_copy_fails_on_a_volume_without_hard_links(self):
        import errno

        def interrupted_copy(_, target):
            target.write(b'partial data')
            raise OSError('目标卷写入中断')

        with TemporaryDirectory() as folder:
            engine, asset, destination = self.export_fixture(Path(folder))
            jobs = [dict(id=asset.id, params=self.neutral_params())]
            with patch('export_output.os.link', side_effect=OSError(errno.ENOTSUP, 'unsupported')):
                with patch('export_output.shutil.copyfileobj', side_effect=interrupted_copy):
                    with self.assertRaisesRegex(ValueError, '目标卷写入中断'):
                        engine.export(jobs, destination, dict(format='jpeg'))
                self.assertEqual(list(destination.iterdir()), [])
                result = engine.export(jobs, destination, dict(format='jpeg'))
            with Image.open(result['files'][0]) as image:
                image.load()

    def test_rendered_photo_and_lut_use_the_same_name_after_collision(self):
        with TemporaryDirectory() as folder:
            engine, asset, destination = self.export_fixture(Path(folder))
            existing = destination / 'photo.cube'
            existing.write_text('已有 LUT')
            jobs = [dict(id=asset.id, params=self.neutral_params())]
            options = dict(format='jpeg', subfolder='', long_edge=240, lut=True)
            skipped = engine.export(jobs, destination, dict(options, on_conflict='skip'))
            self.assertEqual(skipped['skipped'], 1)
            self.assertEqual(list(destination.iterdir()), [existing])
            result = engine.export(jobs, destination, options)
            self.assertEqual([Path(path).name for path in result['files']], ['photo-2.jpg'])
            self.assertTrue((destination / 'photo-2.cube').is_file())
            self.assertEqual(existing.read_text(), '已有 LUT')

    def test_export_shrinks_source_for_small_output_but_keeps_crop_size(self):
        import export_output
        image=Image.new('RGB',(4000,2000));p=self.neutral_params();p['crop']=[0,0,.5,1]
        shrunk,_=export_output.shrink_source(image,None,p,500)
        self.assertEqual(shrunk.size,(1000,500))
        p['angle']=2
        self.assertEqual(export_output.shrink_source(image,None,p,500)[0].size,(4000,2000))

    def test_export_watermark_changes_only_its_corner(self):
        import export_output
        image=Image.new('RGB',(400,300),(90,90,90))
        marked=np.asarray(export_output.watermark(image,export_output.parse(dict(watermark=dict(text='SuiTone',position='bottom_right')))['watermark']),int)
        moved=np.abs(marked-90).sum(-1)>0
        self.assertTrue(moved[200:,200:].any())
        self.assertFalse(moved[:150].any())

    def test_export_keeps_camera_metadata_unless_turned_off(self):
        with TemporaryDirectory() as folder:
            root=Path(folder);image=Image.new('RGB',(64,48),(90,90,90))
            exif=Image.Exif();exif[0x010F]='Canon';exif[0x0112]=1
            source=root/'photo.jpg';image.save(source,exif=exif)
            engine=Engine(root);asset=engine.import_one(source)
            engine.analysis=lambda key:(self.context(image),True)
            destination=root/'exports';destination.mkdir()
            kept=engine.export([dict(id=asset.id,params=self.neutral_params())],destination,dict(format='jpeg'))['files'][0]
            removed=engine.export([dict(id=asset.id,params=self.neutral_params())],destination,dict(format='jpeg',metadata=False))['files'][0]
            with Image.open(kept) as photo:self.assertEqual(photo.getexif().get(0x010F),'Canon')
            with Image.open(removed) as photo:self.assertIsNone(photo.getexif().get(0x010F))

    def test_export_rejects_bad_options_before_writing(self):
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder))
            for bad in (dict(quality=0),dict(long_edge=-1),dict(sharpen='x'),dict(on_conflict='overwrite'),dict(rename=dict(text=' ')),dict(watermark=dict(text='a',position='x'))):
                with self.assertRaises(ValueError):engine.export([dict(id=asset.id,params=self.neutral_params())],destination,bad)
            self.assertEqual(list(destination.iterdir()),[])

    def test_export_reports_a_failed_photo_and_keeps_the_rest(self):
        with TemporaryDirectory() as folder:
            engine,asset,destination=self.export_fixture(Path(folder))
            from unittest.mock import patch
            real=__import__('service').replay_operations;calls=[]
            def flaky(item,stages=None):
                calls.append(1)
                if len(calls)==1:raise OSError('读不到文件')
                return real(item,stages)
            with patch('service.replay_operations',side_effect=flaky),patch('service.EXPORT_MAX_WORKERS',1):
                result=engine.export([dict(id=asset.id,params=self.neutral_params())]*2,destination,dict(format='jpeg'))
            self.assertEqual((len(result['files']),len(result['failed'])),(1,1))

    def test_export_continues_when_the_first_original_has_been_moved(self):
        with TemporaryDirectory() as folder:
            root=Path(folder)
            engine,first,destination=self.export_fixture(root)
            source=root/'second.jpg';Image.new('RGB',(64,48),(130,120,110)).save(source)
            second=engine.import_one(source)
            first.path.rename(first.path.with_name('moved.jpg'))
            result=engine.export([dict(id=first.id),dict(id=second.id)],destination,dict(format='png',subfolder=''))
            self.assertEqual([Path(file).name for file in result['files']],['second.png'])
            self.assertEqual([failure['name'] for failure in result['failed']],[first.path.name])
            self.assertEqual((engine.progress['done'],engine.progress['total']),(2,2))

    def test_denoise_keeps_float_precision_until_final_quantization(self):
        from enhance import prepare_quality
        gradient=np.broadcast_to(np.linspace(.3,.6,512,dtype=np.float32)[None,:,None],(24,512,3)).copy()
        image=Image.fromarray(np.uint8(gradient*255+.5))
        _,pixels=prepare_quality(image,gradient,denoise=True,scale=1)
        self.assertEqual(pixels.shape,gradient.shape)
        self.assertTrue(np.isfinite(pixels).all())
        fractional=np.abs(pixels*255-np.round(pixels*255))
        self.assertGreater((fractional>.01).mean(),.8)

    def region(self):
        return dict(mean=[50,-24,-10],source_mean=[50,0,0],chroma_scale=[1,1],
                    luma_x=[0,25,50,75,100],luma_y=[0,20,50,80,100],reference_luma_mean=50,strength=1,reference_count=1)

    def test_matching_never_tints_unselected_mountain(self):
        lab=np.zeros((24,32,3));lab[...,0]=50
        mask=np.zeros((24,32));mask[12:]=1
        context=SimpleNamespace(region=lambda name:mask)
        result=apply_regions(lab,context,{'water':self.region()})
        np.testing.assert_array_equal(result[:12],lab[:12])
        self.assertLess(result[18,10,1],-20)

    def test_zero_match_strength_is_identity(self):
        lab=np.random.default_rng(4).uniform(0,70,(20,30,3))
        context=SimpleNamespace(region=lambda name:np.ones((20,30)))
        np.testing.assert_array_equal(apply_regions(lab,context,{'water':self.region()},0),lab)

    def test_luma_curve_has_no_reversals_or_large_steps(self):
        values=np.linspace(-5,105,10000)
        mapped=_curve(values,[0,20,50,80,100],[0,10,48,85,100])
        self.assertTrue(np.all(np.diff(mapped)>0))
        self.assertLess(np.diff(mapped).max(),.05)

    def test_invalid_curve_and_nan_rejected(self):
        bad=deepcopy(DEFAULTS);bad['regions']={'water':self.region()};bad['regions']['water']['luma_x']=[0,0,50,75,100]
        with self.assertRaises(ValueError):parameters(bad)
        with self.assertRaises(ValueError):parameters({'dehaze_amt':float('nan')})
        with self.assertRaises(ValueError):parameters({'unknown':1})

    def test_disabling_nodes_leaves_float_input_and_aspect_intact(self):
        image=Image.fromarray(np.random.default_rng(3).integers(30,220,(40,75,3),dtype=np.uint8))
        zeros=np.zeros((40,75))
        context=SimpleNamespace(rgb=np.asarray(image,np.float64)/255,water=zeros,sky=zeros)
        p=dict(enabled={n:False for n in ['levels','dehaze','contrast','water','sky','land','match','portrait']})
        output=grade_array(image,analysis=context,**p)
        self.assertEqual(output.shape,(40,75,3))
        self.assertLess(abs(output-context.rgb).max(),.0001)
        self.assertTrue(np.isfinite(output).all())

    def test_save_never_overwrites_and_keeps_profile(self):
        with TemporaryDirectory() as folder:
            path=Path(folder)/'source.png'; image=Image.new('RGB',(93,47),(50,100,140))
            save_new(image,path); original=path.read_bytes()
            with self.assertRaises(FileExistsError):save_new(Image.new('RGB',(1,1)),path)
            self.assertEqual(path.read_bytes(),original)
            self.assertEqual(load_image(path).size,(93,47))
            with Image.open(path) as im:self.assertIn('icc_profile',im.info)

    def test_export_formats_keep_dimensions_profile_and_source(self):
        from smart import neutral
        with TemporaryDirectory() as folder:
            root=Path(folder);destination=root/'exports';destination.mkdir()
            image=Image.new('RGB',(93,47),(70,120,160))
            source=root/'photo.png';save_new(image,source);original=source.read_bytes()
            engine=Engine(root);asset=engine.import_one(source)
            engine.analysis=lambda key:(self.context(image),True)
            for fmt,extension in [('jpeg','.jpg'),('png','.png')]:
                result=engine.export([dict(id=asset.id,params=neutral())],destination,dict(format=fmt))
                path=Path(result['files'][0]);self.assertEqual(path.suffix,extension)
                with Image.open(path) as exported:
                    self.assertEqual(exported.size,image.size);self.assertIn('icc_profile',exported.info)
                self.assertEqual(source.read_bytes(),original)
            before=set(destination.iterdir())
            with self.assertRaises(ValueError):engine.export([dict(id=asset.id)],destination,dict(format='unsupported'))
            self.assertEqual(set(destination.iterdir()),before)

    def test_infobar_allows_missing_exif(self):
        from info_bar import with_bar
        image=Image.new('RGB',(1200,675))
        output=with_bar(image,{},'测试地点')
        self.assertEqual(output.width,image.width)
        self.assertGreater(output.height,image.height)
        np.testing.assert_array_equal(np.asarray(output)[:image.height],np.asarray(image))

    def test_lut_round_trip_and_domain(self):
        with TemporaryDirectory() as folder:
            path=Path(folder)/'test.cube'
            table=base_lut({'exposure':.2,'saturation':1.1,'contrast':1})
            write_cube(table,path);read=read_cube(path)
            self.assertEqual(read.shape,(33,33,33,3));self.assertTrue(np.isfinite(read).all())
            np.testing.assert_allclose(read,table,atol=5.1e-7)
            self.assertEqual(apply(read,Image.new('RGB',(39,21))).size,(39,21))

    def test_dither_preserves_smooth_gradient(self):
        gradient=np.broadcast_to(np.linspace(.2,.6,2048)[None,:,None],(32,2048,3))
        image=quantize(gradient)
        mean=np.asarray(image).mean(axis=(0,2))
        self.assertGreater(len(np.unique(mean)),200)
        self.assertLess(abs(np.diff(mean)).max(),1)

    def test_stripe_export_has_no_boundary_dependence(self):
        from render import render_full
        rgb=np.broadcast_to(np.linspace(.2,.8,300)[None,:,None],(600,300,3)).copy()
        image=Image.fromarray(np.uint8(rgb*255+.5))
        preview=image.resize((75,150));z=np.zeros((150,75))
        context=SimpleNamespace(image=preview,rgb=np.asarray(preview,dtype=float)/255,
                                water=z,sky=z,land=z,person=z,skin=z,dehazed=None)
        disabled={key:False for key in ['light','color','levels','dehaze','contrast','water','sky','land','match','portrait']}
        first=render_full(image,{'enabled':disabled},context,band=97)
        second=render_full(image,{'enabled':disabled},context,band=211)
        np.testing.assert_array_equal(np.asarray(first),np.asarray(second))

    def test_startup_cleans_finished_sessions_and_caps_cache(self):
        from service import clean_temporary
        import tempfile,os
        tmp=Path(tempfile.mkdtemp())
        dead=tmp/'app-session-dead';dead.mkdir();(dead/'owner.pid').write_text('999999');(dead/'x.png').write_bytes(b'1')
        legacy=tmp/'app-session-legacy';legacy.mkdir()
        live=tmp/'app-session-live';live.mkdir();(live/'owner.pid').write_text(str(os.getpid()))
        starting=tmp/('app-session-'+str(os.getpid())+'-starting');starting.mkdir()
        interrupted=tmp/'app-session-999999-starting';interrupted.mkdir()
        cache=tmp/'app-cache/segmentation';cache.mkdir(parents=True)
        for i in range(3):
            f=cache/(str(i)*64+'.npz');f.write_bytes(b'x'*100);os.utime(f,(i,i))
        writing=cache/('a'*64+'-writing.npz');writing.write_bytes(b'x'*100)
        clean_temporary(tmp,cache_limit=150)
        self.assertFalse(dead.exists());self.assertTrue(legacy.exists());self.assertTrue(live.exists())
        self.assertTrue(starting.exists());self.assertFalse(interrupted.exists())
        self.assertEqual(sorted(f.name for f in cache.iterdir()),['2'*64+'.npz',writing.name])

    def test_jpeg_preview_survives_restart_and_lru_pruning(self):
        from service import Engine, source_digest
        with TemporaryDirectory() as folder:
            root=Path(folder).resolve()
            source=root/'photo.JPG'
            Image.new('RGB',(1300,900),'forestgreen').save(source)
            cold=Engine(root)
            original=cold.import_paths([str(source)])['photos'][0]
            entry=cold.source_previews.entry(source,cold.asset(original['id']).source_identity)
            (entry/'source.sha256').unlink()
            legacy=Engine(root)
            with patch('service.source_digest',side_effect=AssertionError('legacy cache read original bytes')):
                old=legacy.import_one(source)
            with patch('service.source_digest',wraps=source_digest) as digest:
                legacy.pin_batch_source(old)
                digest.assert_called_once_with(source)
            warm=Engine(root)
            with patch('service.load_pixels',side_effect=AssertionError('original decoded on cache hit')):
                with patch('service.source_digest',side_effect=AssertionError('original hashed on cache hit')):
                    result=warm.import_paths([str(source)])
            reopened=result['photos'][0]
            self.assertEqual(reopened['id'],original['id'])
            self.assertEqual(Path(reopened['original']).read_bytes(),Path(original['original']).read_bytes())
            self.assertEqual(Path(reopened['thumbnail']).read_bytes(),Path(original['thumbnail']).read_bytes())
            warm.source_previews.prune(limit=0)
            self.assertEqual(list(warm.source_previews.root.iterdir()),[])
            self.assertTrue(Path(reopened['original']).is_file())
            self.assertTrue(source.is_file())

    def test_original_returned_to_its_path_can_retry_but_changed_bytes_are_rejected(self):
        import os
        from service import Engine
        with TemporaryDirectory() as folder:
            root=Path(folder)
            source=root/'photo.jpg'
            Image.new('RGB',(140,90),'red').save(source)
            engine=Engine(root)
            asset=engine.import_one(source)
            elsewhere=source.with_suffix('.hold')
            source.rename(elsewhere)
            with self.assertRaises(FileNotFoundError):
                engine.asset(asset.id)
            elsewhere.rename(source)
            self.assertIs(engine.asset(asset.id),asset)

            before=source.stat()
            changed=source.read_bytes()
            source.write_bytes(changed[:-1]+bytes([changed[-1]^1]))
            os.utime(source,ns=(before.st_atime_ns,before.st_mtime_ns))
            with self.assertRaisesRegex(ValueError,'源文件已改变'):
                engine.asset(asset.id)

    def test_vision_scene_retries_transient_timeout_before_falling_back(self):
        import json
        from collections import OrderedDict
        from subprocess import TimeoutExpired
        from masks_v2 import vision_cull_signals
        calls=[]
        good=dict(labels={'podium':.8},faces=[])
        def run(command, capture_output, timeout):
            calls.append(timeout)
            output=Path(command[-1])
            if len(calls)==1:
                output.write_text('incomplete')
                raise TimeoutExpired(command,timeout)
            self.assertFalse(output.exists())
            output.write_text(json.dumps(good))
            return SimpleNamespace(returncode=0)
        with patch('masks_v2._ensure_vision_binary',return_value=Path('/fixture')), patch('masks_v2._cull_cache',OrderedDict()), patch('masks_v2.subprocess.run',side_effect=run):
            image=Image.new('RGB',(128,96),'salmon')
            self.assertEqual(vision_cull_signals(image),good)
            self.assertEqual(vision_cull_signals(image),good)
        self.assertEqual(calls,[8,20])

    def test_changed_missing_and_corrupt_jpeg_never_reuse_stale_preview(self):
        import os
        from service import Engine, load_pixels
        with TemporaryDirectory() as folder:
            root=Path(folder)
            source=root/'photo.jpg'
            Image.new('RGB',(140,90),'red').save(source)
            first=Engine(root)
            initial=first.import_one(source)
            entry=first.source_previews.entry(source,initial.source_identity)
            (entry/'preview.png').unlink()
            (entry/'preview.png').write_bytes(b'invalid png')
            repaired=Engine(root)
            with patch('service.load_pixels',wraps=load_pixels) as decode:
                self.assertEqual(repaired.import_one(source).id,initial.id)
                decode.assert_called_once()
            self.assertEqual((entry/'preview.png').read_bytes(),initial.image_path.read_bytes())

            stat=source.stat()
            replacement=root/'replacement.jpg'
            Image.new('RGB',(140,90),'blue').save(replacement)
            self.assertEqual(replacement.stat().st_size,stat.st_size)
            os.utime(replacement,ns=(stat.st_atime_ns,stat.st_mtime_ns))
            os.replace(replacement,source)
            with self.assertRaisesRegex(ValueError,'源文件已改变'):
                first.asset(initial.id)
            current=Engine(root).import_one(source)
            self.assertNotEqual(current.id,initial.id)
            with Image.open(current.image_path) as image:
                self.assertGreater(image.getpixel((2,2))[2],240)
            source.rename(replacement)
            self.assertEqual(Engine(root).import_paths([str(source)])['photos'],[])

    def test_corrupt_segmentation_cache_is_recomputed(self):
        import hashlib,json
        from collections import OrderedDict
        from unittest.mock import patch
        import segmentation
        with TemporaryDirectory() as folder:
            root=Path(folder);model=root/'model';model.mkdir()
            (model/'model.onnx').write_bytes(b'model')
            (model/'config.json').write_text(json.dumps({'id2label':{'0':'sky','1':'land'}}))
            image=Image.new('RGB',(8,8),(80,120,140))
            signature=str(((model/'model.onnx').stat().st_mtime_ns,(model/'config.json').stat().st_mtime_ns,'imagenet-512-bicubic-v1'))
            digest=hashlib.sha256(image.tobytes()+signature.encode()).hexdigest()
            cache=root/'cache';cache.mkdir();(cache/(digest+'.npz')).write_bytes(b'broken')
            session=SimpleNamespace(get_inputs=lambda:[SimpleNamespace(name='input')],run=lambda *args:[np.zeros((1,2,2,2),np.float32)])
            with patch.object(segmentation,'MODEL_DIR',model),patch.object(segmentation,'cache_dir',cache),patch.object(segmentation,'_cache',OrderedDict()),patch.object(segmentation,'_session',session):
                probabilities,labels=segmentation.probabilities(image)
            self.assertEqual(probabilities.shape,(2,2,2));self.assertEqual(labels[0],'sky')
            with np.load(cache/(digest+'.npz')) as saved:self.assertEqual(saved['p'].shape,(2,2,2))

    def test_pp_mobileseg_reuses_soft_masks_without_sharing_the_legacy_cache(self):
        import hashlib, json
        from collections import OrderedDict
        import segmentation
        with TemporaryDirectory() as folder:
            root=Path(folder)
            model=root/'pp-mobileseg';model.mkdir()
            self.assertEqual(segmentation.model_directory(root),model)
            legacy=root/'segformer';legacy.mkdir()
            self.assertEqual(segmentation.model_directory(root),legacy)
            weights=model/'model.onnx';weights.write_bytes(b'model')
            config=model/'config.json';config.write_text(json.dumps({'id2label':{'0':'sky','1':'land'}}))
            image=Image.new('RGB',(8,8),(80,120,140))
            signature=str((weights.stat().st_mtime_ns,config.stat().st_mtime_ns,'imagenet-512-bicubic-v1'))
            cache=root/'cache';cache.mkdir()
            digest=hashlib.sha256(image.tobytes()+signature.encode()).hexdigest()
            np.savez_compressed(cache/(digest+'.npz'), p=np.zeros((2,128,128),np.float32))
            logits=np.zeros((1,2,512,512),np.float32)
            logits[0,0,2::4,2::4]=2
            session=SimpleNamespace(get_inputs=lambda:[SimpleNamespace(name='input')],run=lambda *args:[logits])
            with patch.object(segmentation,'MODEL_DIR',model),patch.object(segmentation,'cache_dir',cache),patch.object(segmentation,'_cache',OrderedDict()),patch.object(segmentation,'_session',session):
                probabilities,labels=segmentation.probabilities(image)
            self.assertEqual(probabilities.shape,(2,128,128))
            self.assertEqual(labels,{0:'sky',1:'land'})
            np.testing.assert_allclose(probabilities[0],.880797,atol=1e-6)
            np.testing.assert_allclose(probabilities.sum(0),1,atol=1e-6)
            self.assertEqual(len(list(cache.glob('*.npz'))),2)

    def test_vision_check_uses_test_image_and_judges_answer(self):
        from api_providers import vision_check
        import json
        sent=[]
        def reply(left,right):
            class Response:
                def __enter__(self):return self
                def __exit__(self,*a):pass
                def read(self,limit):return json.dumps({'choices':[{'finish_reason':'stop','message':{'content':json.dumps({'left':left,'right':right})}}]}).encode()
            def opener(request,timeout):sent.append(json.loads(request.data));return Response()
            return opener
        self.assertTrue(vision_check(dict(provider='qwen',api_key='k'),opener=reply('红色','蓝色'))['vision'])
        self.assertEqual(len(sent[0]['messages'][0]['content']),3)  # 文字＋标签＋一张测试图
        self.assertFalse(vision_check(dict(provider='qwen',api_key='k'),opener=reply('无法看到图片','无'))['vision'])

    def test_jimeng_adapter_sends_base64_keeps_ratio_and_hides_key(self):
        from jimeng_edit import jimeng_edit,ENDPOINT,output_size
        from io import BytesIO
        from urllib.error import HTTPError
        import json,base64
        src=BytesIO();Image.new('RGB',(300,200),(10,20,30)).save(src,'JPEG')
        out=BytesIO();Image.new('RGB',(2048,1368),(200,10,10)).save(out,'PNG')
        calls=[]
        class Response:
            def __enter__(self):return self
            def __exit__(self,*a):pass
            def read(self,limit):return json.dumps({'data':[{'b64_json':base64.b64encode(out.getvalue()).decode()}]}).encode()
        def opener(request,timeout):calls.append(request);return Response()
        result=jimeng_edit('fixture-secret','doubao-seedream-4-0-250828',src.getvalue(),'换成雪山背景',opener=opener)
        self.assertEqual(result[0]['mime'],'image/png')
        body=json.loads(calls[0].data)
        self.assertEqual(calls[0].full_url,ENDPOINT);self.assertEqual(calls[0].get_header('Authorization'),'Bearer fixture-secret')
        self.assertTrue(body['image'].startswith('data:image/jpeg;base64,'))
        self.assertEqual(body['size'],output_size(300,200));self.assertEqual(body['size'],'2048x1360')
        for w,h in [(300,200),(4000,300),(300,4000),(1000,1000),(6000,4000)]:
            ow,oh=map(int,output_size(w,h).split('x'))
            self.assertTrue(921_600<=ow*oh<=4_624_220,(w,h,ow,oh));self.assertAlmostEqual(ow/oh,w/h,delta=.15*w/h)
        self.assertFalse(body['watermark']);self.assertEqual(body['response_format'],'b64_json')
        self.assertNotIn('fixture-secret',calls[0].data.decode())
        def denied(request,timeout):raise HTTPError(request.full_url,401,'',{},BytesIO(b'{"error":{"message":"bad key fixture-secret"}}'))
        with self.assertRaises(ValueError) as error:jimeng_edit('fixture-secret','m',src.getvalue(),'x',opener=denied)
        self.assertNotIn('fixture-secret',str(error.exception))
        with self.assertRaises(ValueError):jimeng_edit('','m',src.getvalue(),'x',opener=opener)

    def test_generation_proposal_is_validated_and_exclusive(self):
        from assistant import validate_plan
        from smart import neutral
        context=self.context(Image.new('RGB',(64,64),(120,135,145)))
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        targets=[dict(id='one',params=neutral())]
        base=dict(reply='换背景需要生成新图',selection='none',actions=[],variants=[])
        result=validate_plan(dict(base,generate=dict(needed=True,prompt='把背景换成雪山，人物不变')),targets,engine)
        self.assertEqual(result['generation']['prompt'],'把背景换成雪山，人物不变');self.assertEqual(result['changes'],[])
        self.assertIsNone(validate_plan(dict(base,generate=dict(needed=False,prompt='')),targets,engine)['generation'])
        with self.assertRaises(ValueError):validate_plan(dict(base,generate=dict(needed=True,prompt='  ')),targets,engine)
        action=dict(id='one',preset='keep',adjustments=[dict(parameter='exposure',mode='add',value=.1)],operations=[])
        with self.assertRaises(ValueError):validate_plan(dict(base,actions=[action],generate=dict(needed=True,prompt='加只猫')),targets,engine)

    def test_image_edit_job_renders_sends_and_returns_result(self):
        from service import Engine
        from time import monotonic, sleep
        import tempfile
        root=Path(tempfile.mkdtemp());engine=Engine(root);engine.generated_dir=root/'generated'
        source=root/'photo.jpg';Image.new('RGB',(320,200),(30,60,200)).save(source)
        key=engine.import_one(source).id
        base=dict(id=key,params={},service='mock',prompt='换背景',image_consent=True)
        with self.assertRaises(ValueError):engine.image_edit.start(dict(base,image_consent=False))
        with self.assertRaises(ValueError):engine.image_edit.start(dict(base,service='jimeng'))  # 没密钥
        job=engine.image_edit.start(base)['id']
        # 冷启动模型时，生成任务仍需走完真实本地渲染，再进入模拟服务。
        deadline = monotonic() + 60
        status = engine.image_edit.status(job)
        while status['state'] == 'running' and monotonic() < deadline:
            sleep(.05)
            status = engine.image_edit.status(job)
        self.assertEqual(status['state'],'done',status)
        result=Image.open(status['paths'][0])
        self.assertEqual(result.size,(320,200));self.assertGreater(np.asarray(result)[-2,10,0],150)  # 模拟图底部色带
        adopted=engine.adopt_generated(key,status['paths'][0])
        self.assertTrue(Path(adopted['stored']).is_file())

    def test_generation_with_selection_only_changes_selected_area_at_full_size(self):
        from service import Engine
        from time import sleep
        import tempfile
        root=Path(tempfile.mkdtemp());engine=Engine(root);engine.generated_dir=root/'generated'
        source=root/'photo.jpg';Image.new('RGB',(1600,1000),(30,60,200)).save(source,quality=95)
        key=engine.import_one(source).id
        graded=np.asarray(Image.open(engine.render_full_png(key, {'exposure':2})['path']),int)
        job=engine.image_edit.start(dict(id=key,params={'exposure':2},service='mock',prompt='把右边换掉',image_consent=True,
                                         selection=dict(box=[0,0,1,1],parts=[dict(box=[.6,0,1,1])])))['id']
        for _ in range(200):
            status=engine.image_edit.status(job)
            if status['state']!='running':break
            sleep(.05)
        self.assertEqual(status['state'],'done',status)
        out=np.asarray(Image.open(status['paths'][0]),int)
        self.assertEqual(out.shape[:2],(1000,1600))                     # 原尺寸，不是 2048 缩图
        self.assertGreater(graded[500,200,1], 65)                       # 曝光已体现在送出的画面
        np.testing.assert_array_equal(out[500,200],graded[500,200])     # 选区外保持当前画面
        self.assertGreater(out[-5,1500,0],150)                          # 选区内换成模拟图（底部色带）
        with self.assertRaises(ValueError):engine.image_edit.start(dict(id=key,service='mock',prompt='x',image_consent=True,selection=dict(glow=1)))

    def test_generated_version_persists_and_replays(self):
        from service import Engine,replay_operations
        import tempfile
        root=Path(tempfile.mkdtemp());engine=Engine(root);engine.generated_dir=root/'generated'
        original=root/'photo.jpg';Image.new('RGB',(300,200),(30,60,90)).save(original)
        asset=engine.import_one(original)
        made=root/'made.png';Image.new('RGB',(150,100),(220,40,40)).save(made)
        result=engine.adopt_generated(asset.id,str(made))
        stored=Path(result['stored']);self.assertTrue(stored.is_file());self.assertEqual(stored.parent,root/'generated')
        made.unlink()  # 临时结果删掉后，版本仍从 generated 目录读取
        new=engine.asset(result['id'])
        self.assertEqual(new.operations[-1]['generated'],str(stored))
        image,pixels=replay_operations(new)
        self.assertEqual(image.size,(150,100));self.assertGreater(np.asarray(image)[50,75,0],200)
        self.assertEqual(engine.adopt_generated(asset.id,str(stored))['stored'],str(stored))  # 同内容只存一份
        stored.rename(root/'moved.png')
        with self.assertRaises(ValueError):replay_operations(new)
        bad=root/'bad.png';bad.write_bytes(b'not an image')
        with self.assertRaises(ValueError):engine.adopt_generated(asset.id,str(bad))

    def test_clean_region_fills_specks_and_drops_crumbs(self):
        from service import clean_region
        inside=np.zeros((200,300),np.uint8);inside[100:]=1
        inside[150,100]=0;inside[160:163,200:203]=0      # 水面里的亮点小洞
        inside[20:23,50:53]=1                             # 天上的碎点
        out=clean_region(inside.copy())
        self.assertEqual(out[150,100],1);self.assertEqual(out[161,201],1);self.assertEqual(out[21,51],0)
        self.assertEqual(out[180,150],1);self.assertEqual(out[50,150],0)

    def test_region_outline_draws_only_the_edge(self):
        from service import Engine
        import tempfile
        engine=Engine.__new__(Engine);engine.folder=Path(tempfile.mkdtemp())
        sky=np.zeros((100,200));sky[:40]=1
        context=SimpleNamespace(image=Image.new('RGB',(200,100)),sky=sky,region=lambda name:sky)
        engine.analysis=lambda key:(context,True)
        out=np.asarray(Image.open(engine.region_outline('a',{},'sky')['outline']))
        self.assertEqual(out.shape,(100,200,4))
        self.assertEqual(out[10,100,3],0);self.assertEqual(out[80,100,3],0)   # 区域内外都透明
        self.assertGreater(out[39:42,100,3].max(),200)                        # 边缘有线
        with self.assertRaises(ValueError):engine.region_outline('a',{},'unknown')

    def test_reference_strength_drops_when_reference_differs_a_lot(self):
        from match import suggested_strength
        names={'sky':'天空','water':'水'}
        close,advice=suggested_strength({'sky':(3.,5.)},names)
        far,warning=suggested_strength({'sky':(-40.,10.),'water':(2.,40.)},names)
        self.assertLessEqual(close,.8);self.assertGreaterEqual(far,.45);self.assertLess(far,close)
        self.assertIn('天空比这张暗很多',warning[0]);self.assertIn('水颜色',warning[0]);self.assertNotIn('暗很多',advice[0])

    def test_selection_parts_add_and_subtract_in_order(self):
        from inpaint import build_mask,shape_mask
        from service import parts_input
        from unittest.mock import patch
        image=Image.new('RGB',(200,100),(120,120,120))
        parts=[dict(box=[0,0,.5,1]),dict(strokes=[[[.25,.1],[.25,.9]]],radius=.03,subtract=True),
               dict(polygon=[[.7,.2],[.9,.2],[.9,.8],[.7,.8]])]
        m=shape_mask(image,parts=parts)>.5
        self.assertTrue(m[50,10]);self.assertFalse(m[50,50]);self.assertTrue(m[50,160]);self.assertFalse(m[50,120])
        removal=np.asarray(build_mask(image,box=(0,0,1,1),parts=parts,grow=1))>127
        self.assertTrue(removal[50,160]);self.assertFalse(removal[50,120])
        # 选区里点选允许大片区域（如整片天空），移除杂物时仍然拒绝
        p=np.zeros((2,10,10),np.float32);p[1]=1;p[0,8:,:]=1;p[1,8:,:]=0
        with patch('segmentation.probabilities',return_value=(p,{0:'person',1:'sky'})):
            self.assertGreater(shape_mask(image,parts=[dict(point=[.5,.3])]).mean(),.5)
            with self.assertRaises(ValueError):build_mask(image,box=(0,0,1,1),point=[.5,.3])
        for bad in [[],[dict(box=[0,0,.5,1],subtract=True)],[dict(subtract=False)],[dict(box=[0,0,.5,1],glow=1)],[dict(box=[0,0,.5,1],subtract='yes')]]:
            with self.assertRaises(ValueError):parts_input(bad)
        parts_input(parts)

    def test_brush_lasso_and_object_selection_masks(self):
        from inpaint import build_mask
        from service import shape_input
        from unittest.mock import patch
        image=Image.new('RGB',(200,100),(120,120,120))
        brush=np.asarray(build_mask(image,box=(0,0,1,1),strokes=[[[.1,.5],[.4,.5]]],radius=.03))>127
        self.assertTrue(brush[50,20:80].all());self.assertFalse(brush[10].any());self.assertFalse(brush[:,150:].any())
        lasso=np.asarray(build_mask(image,box=(0,0,1,1),polygon=[[.6,.2],[.9,.2],[.9,.8],[.6,.8]]))>127
        self.assertTrue(lasso[50,140]);self.assertFalse(lasso[50,60])
        # 点选：左上角一小块是“人”，其余是天空；点人得到那一块，点天空拒绝。
        p=np.zeros((2,10,10),np.float32);p[1]=1;p[0,1:3,1:3]=1;p[1,1:3,1:3]=0
        labels={0:'person',1:'sky'}
        with patch('segmentation.probabilities',return_value=(p,labels)):
            obj=np.asarray(build_mask(image,box=(0,0,1,1),point=[.15,.15],grow=1))>127
            self.assertTrue(obj[15,30]);self.assertFalse(obj[80,150])
            with self.assertRaises(ValueError):build_mask(image,box=(0,0,1,1),point=[.8,.8])
        for bad in [dict(strokes=[[[.1,1.5]]],radius=.02),dict(strokes=[[[.1,.1]]],radius=.5),
                    dict(polygon=[[.1,.1],[.2,.2]]),dict(point=[.1]),dict(strokes=[[[.1,.1]]])]:
            with self.assertRaises(ValueError):shape_input(**bad)
        shape_input(strokes=[[[.1,.1],[.2,.2]]],radius=.02);shape_input(polygon=[[0,0],[1,0],[1,1]]);shape_input(point=[.5,.5])

    def test_foreground_point_repair_maps_back_to_the_source_after_crop_and_flip(self):
        from service import replay_operations
        image = Image.new('RGB', (200, 120), (32, 64, 96))
        box = [0, 0, 1, 1]
        view = dict(flip='h', crop=[.25, 0, .5, 1])
        parts = [dict(point=[.2, .4], foreground_point=True)]

        def selected_instance(photo, point):
            self.assertEqual(photo.size, (100, 120))
            self.assertEqual(point, [.2, .4])
            mask = np.zeros((120, 100), dtype=bool)
            mask[32:58, 12:34] = True
            return mask

        with TemporaryDirectory() as folder:
            original = Path(folder) / 'source.png'
            image.save(original)
            engine = Engine(Path(folder) / 'engine')
            asset = engine.import_one(original)
            with patch('masks_v2.vision_instance_at', side_effect=selected_instance), \
                 patch('inpaint._lama', return_value=Image.new('RGB', (512, 512), 'white')):
                preview = engine.repair_mask(asset.id, box, parts=parts, repair_view=view)
                result = engine.remove(asset.id, box, parts=parts, repair_view=view)
                replayed, _ = replay_operations(engine.asset(result['id']))
            with Image.open(preview['overlay']) as overlay, Image.open(result['mask']) as mask, \
                 Image.open(result['source']) as repaired:
                self.assertEqual(overlay.size, (100, 120))
                self.assertNotEqual(overlay.getpixel((20, 48)), image.getpixel((20, 48)))
                self.assertEqual(overlay.getpixel((80, 48)), image.getpixel((20, 48)))
                self.assertGreater(mask.getpixel((129, 48)), 127)
                self.assertEqual(mask.getpixel((70, 48)), 0)
                np.testing.assert_array_equal(replayed, repaired)

    def test_foreground_point_repair_guards_large_additions_and_keeps_legacy_selections(self):
        from inpaint import build_mask
        image = Image.new('RGB', (80, 60))
        legacy = dict(point=[.6, .5])
        foreground = dict(legacy, foreground_point=True)
        selected = np.ones((60, 80), dtype=bool)
        with patch('masks_v2.vision_instance_at', return_value=selected) as vision, \
             patch('inpaint.object_mask', return_value=selected) as fallback:
            with self.assertRaisesRegex(ValueError, '四分之一'):
                build_mask(image, parts=[foreground])
            fallback.assert_not_called()
            build_mask(image, parts=[legacy])
            fallback.assert_called_once_with(image, legacy['point'], True)
            vision.assert_called_once_with(image, foreground['point'])
        with patch('masks_v2.vision_instance_at', return_value=None), \
             patch('inpaint.object_mask', return_value=selected) as fallback:
            build_mask(image, parts=[foreground])
            fallback.assert_called_once_with(image, foreground['point'], False)

    def test_cli_quota_error_fails_fast_instead_of_spinning(self):
        from assistant import AssistantBridge
        from threading import Event
        from time import monotonic
        from unittest.mock import patch
        import tempfile
        # 模拟 CLI：打印额度用完后不退出（真实 Codex 会反复重试）。
        script=Path(tempfile.mkdtemp())/'fake-cli'
        script.write_text('#!/bin/sh\ncat >/dev/null\necho "ERROR: You have hit your usage limit" >&2\nsleep 60\n')
        script.chmod(0o755)
        bridge=AssistantBridge(SimpleNamespace(folder=Path(tempfile.mkdtemp())))
        start=monotonic()
        with patch('assistant.executable',return_value=str(script)):
            with self.assertRaises(ValueError) as error:bridge._invoke_once('codex','提示 quota 不算',Event(),monotonic()+30)
        self.assertLess(monotonic()-start,5)
        self.assertIn('额度',str(error.exception))
        from assistant import early_failure
        self.assertIsNone(early_failure('codex','用户说：0.4291 401 429'))

    def test_texture_and_local_have_no_stripe_seams(self):
        from render import render_full
        rgb=np.broadcast_to(np.linspace(.2,.8,300)[None,:,None],(600,300,3)).copy()
        image=Image.fromarray(np.uint8(rgb*255+.5))
        preview=image.resize((75,150));z=np.zeros((150,75));sky=z.copy();sky[:60]=1
        def context():
            c=SimpleNamespace(image=preview,rgb=np.asarray(preview,dtype=float)/255,
                              water=z,sky=sky,land=z,person=z,skin=z,dehazed=None)
            c.region=lambda name:getattr(c,name)
            return c
        disabled={key:False for key in ['levels','dehaze','contrast','water','sky','land','match','portrait']}
        params={'enabled':disabled,'texture':.8,'local':{'sky':{'exposure':-.5,'temperature':-.6,'feather':.6}}}
        first=np.asarray(render_full(image,params,context(),band=97),int)
        second=np.asarray(render_full(image,params,context(),band=211),int)
        self.assertLessEqual(np.abs(first-second).max(),1)
        plain=np.asarray(render_full(image,{'enabled':disabled},context(),band=211),int)
        # 局部：天空在上方，变暗变冷；底部远离天空的地方不受影响（暗角和颗粒另算）。
        self.assertLess(first[:150].mean(),plain[:150].mean()-5)
        self.assertGreater(first[:150,:,2].mean()-first[:150,:,0].mean(),plain[:150,:,2].mean()-plain[:150,:,0].mean())

    def test_local_only_changes_selected_region(self):
        from grade import apply_local
        lab=np.full((40,40,3),50.);lab[...,1]=5;lab[...,2]=10
        c=SimpleNamespace(sky=np.zeros((40,40)));c.sky[:20]=1;c.region=lambda name:getattr(c,name)
        out=apply_local(lab,c,{'sky':{'exposure':.5,'saturation':-.5,'feather':0}},40)
        self.assertGreater(out[:20,:,0].mean(),55);np.testing.assert_allclose(out[20:],lab[20:])
        self.assertLess(abs(out[:20,:,2]).mean(),10)
        with self.assertRaises(ValueError):parameters({'local':{'face':{'exposure':.2}}})
        with self.assertRaises(ValueError):parameters({'local':{'sky':{'exposure':3}}})
        with self.assertRaises(ValueError):parameters({'local':{'sky':{'glow':1}}})
        self.assertEqual(parameters({'local':{'sky':{'exposure':.2}}})['local']['sky']['exposure'],.2)

    def test_manual_box_and_brush_change_only_selected_pixels(self):
        from grade import apply_local
        image=Image.new('RGB',(100,100),(100,100,100))
        lab=np.full((100,100,3),50.)
        box='selection-123456789abc'; brush='selection-abcdef123456'
        masks={box:dict(box=[.1,.1,.3,.3]),brush:dict(box=[.6,.6,.8,.8],strokes=[[[.65,.65],[.75,.75]]],radius=.03)}
        context=SimpleNamespace(image=image)
        local={box:dict(exposure=.5,feather=0),brush:dict(exposure=-.5,feather=0)}
        out=apply_local(lab,context,local,100,masks)
        self.assertGreater(out[20,20,0],lab[20,20,0]);self.assertLess(out[70,70,0],lab[70,70,0])
        np.testing.assert_allclose(out[40:55,40:55],lab[40:55,40:55])
        self.assertEqual(parameters(dict(local=local,manual_masks=masks))['manual_masks'],masks)
        with self.assertRaises(ValueError):parameters(dict(local=local,manual_masks={box:masks[box]}))

    def test_ai_selected_adjustment_requires_and_persists_exact_selection(self):
        from assistant import validate_plan
        from smart import neutral
        image=Image.new('RGB',(64,64),(100,100,100));context=self.context(image)
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        target=[dict(id='a',params=neutral())]
        plan=dict(reply='提亮选区',selection='none',actions=[dict(id='a',preset='keep',operations=[],
            adjustments=[dict(parameter='local_selected_exposure',mode='add',value=.4)])])
        with self.assertRaises(ValueError):validate_plan(plan,target,engine)
        shape=dict(id='a',box=[.1,.1,.4,.4],strokes=[[[.2,.2],[.3,.3]]],radius=.02)
        result=validate_plan(plan,target,engine,dict(repair_selection=shape))
        p=result['changes'][0]['params'];key=next(iter(p['manual_masks']))
        self.assertEqual(p['manual_masks'][key],{k:v for k,v in shape.items() if k!='id'})
        self.assertEqual(p['local'][key]['exposure'],.4)
        self.assertEqual(p['exposure'],0)

    def test_manual_mask_full_render_has_no_stripe_seams(self):
        from render import render_full
        image=Image.new('RGB',(120,240),(110,120,130));preview=image.resize((60,120));z=np.zeros((120,60))
        def context():
            c=SimpleNamespace(image=preview,rgb=np.asarray(preview,dtype=float)/255,
                              water=z,sky=z,land=z,person=z,skin=z,dehazed=None)
            c.region=lambda name:getattr(c,name)
            return c
        name='selection-123456789abc'
        p=dict(enabled={key:False for key in ['levels','dehaze','contrast','water','sky','land','match','portrait']},
               manual_masks={name:dict(box=[.1,.2,.6,.8])},local={name:dict(exposure=.5,feather=.4)})
        a=np.asarray(render_full(image,p,context(),band=43),int);b=np.asarray(render_full(image,p,context(),band=97),int)
        self.assertLessEqual(np.abs(a-b).max(),1)

    def test_reference_without_water_preserves_existing_parameters(self):
        from match import match
        image=Image.new('RGB',(64,64),(110,110,110));rgb=np.asarray(image,dtype=float)/255;z=np.zeros((64,64))
        context=Analysis.__new__(Analysis)
        context.image=image;context.rgb=rgb;context.lab=rgb2lab(rgb);context.dehazed=None
        for name in ['water','sky','land','person','skin']:setattr(context,name,z)
        p=deepcopy(DEFAULTS);p['match_strength']=.35
        result=match(context,[context],p,only='water')
        self.assertEqual(result['params'],p)
        self.assertEqual(result['learned'],[])

    def test_skin_reference_respects_crop_after_restoring_full_frame(self):
        from match import match
        from render import render_full

        size = (120, 100)
        target = self.context(Image.new('RGB', size, (157, 121, 105)))
        reference = self.context(Image.new('RGB', size, (176, 112, 101)))
        mask = np.zeros((100, 120), np.float32)
        mask[20:80, 10:45] = 1
        mask[20:80, 75:110] = 1
        target.face_light_mask = reference.face_light_mask = mask
        params = dict(self.neutral_params(), crop=[0, 0, .5, 1], exposure=.1)

        result = match(target, [reference], params, only='skin')
        calibrated = parameters(result['params'])
        self.assertEqual(result['learned'], ['skin'])
        self.assertEqual(calibrated['skin_match']['geometry']['crop'], params['crop'])
        self.assertEqual(calibrated['exposure'], .1)
        self.assertEqual(calibrated['regions'], {})
        before = np.asarray(render_full(target.image, dict(params, crop=None), target, band=27))
        after = np.asarray(render_full(target.image, dict(calibrated, crop=None), target, band=27))
        visible = mask.astype(bool)
        visible[:, 60:] = False
        np.testing.assert_array_equal(before[~visible], after[~visible])
        self.assertTrue(np.all(np.any(before[visible] != after[visible], axis=-1)))
        before_lab = rgb2lab(before / 255)[visible]
        after_lab = rgb2lab(after / 255)[visible]
        self.assertLess(np.max(np.abs(before_lab[:, 0] - after_lab[:, 0])), .5)

    def test_skin_reference_unavailable_does_not_apply_another_scope(self):
        from match import match

        image = Image.new('RGB', (100, 100), (150, 110, 90))
        target = self.context(image)
        reference = self.context(image)
        target.face_light_mask = np.zeros((100, 100), np.float32)
        reference.face_light_mask = np.ones((100, 100), np.float32)
        params = dict(self.neutral_params(), exposure=.2)

        missing = match(target, [reference], params, reference_regions=['skin'])
        self.assertEqual(missing['learned'], [])
        self.assertEqual(missing['params'], params)
        target.face_light_mask = reference.face_light_mask
        excluded = match(target, [reference], params, only='skin', reference_regions=['sky'])
        self.assertEqual(excluded['learned'], [])
        self.assertEqual(excluded['params'], params)

    def context(self,image):
        context=Analysis.__new__(Analysis)
        context.image=image;context.rgb=np.asarray(image,dtype=float)/255;context.lab=rgb2lab(context.rgb);context.dehazed=None
        for name in ['water','sky','land','person','skin']:setattr(context,name,np.zeros(context.rgb.shape[:2]))
        return context

    def test_smart_is_scene_adaptive_and_never_forces_case_colors(self):
        from smart import suggest
        dark=self.context(Image.new('RGB',(64,64),(14,19,25)))
        bright=self.context(Image.new('RGB',(64,64),(205,210,215)))
        first=suggest(dark)['params'];second=suggest(bright)['params']
        self.assertGreater(first['exposure'],second['exposure'])
        for p in [first,second]:
            self.assertFalse(p['enabled']['water']);self.assertFalse(p['enabled']['sky']);self.assertFalse(p['enabled']['land'])
            self.assertFalse(p['auto_dehaze']);self.assertLessEqual(p['dehaze_amt'],.18)
            parameters(p)

    def test_style_strength_zero_returns_original(self):
        from smart import suggest
        image=Image.fromarray(np.random.default_rng(9).integers(10,245,(64,64,3),dtype=np.uint8))
        context=self.context(image);p=suggest(context,'warm')['params'];p['effect_strength']=0
        np.testing.assert_allclose(grade_array(image,analysis=context,**p),context.rgb,atol=5e-5)

    def test_mono_style_is_neutral_and_tone_adjustments_stay_finite(self):
        from smart import suggest
        image=Image.fromarray(np.random.default_rng(10).integers(10,245,(64,64,3),dtype=np.uint8))
        context=self.context(image);p=suggest(context,'mono')['params']
        result=grade_array(image,analysis=context,**p)
        self.assertTrue(np.isfinite(result).all());self.assertLess(np.ptp(result,axis=-1).max(),.0001)

    def test_all_styles_are_valid_distinct_and_keep_disabled_regions(self):
        from smart import STYLES,suggest
        image=Image.fromarray(np.random.default_rng(12).integers(15,240,(64,64,3),dtype=np.uint8))
        context=self.context(image);outputs=[]
        for style in STYLES:
            with self.subTest(style=style['id']):
                p=parameters(suggest(context,style['id'])['params'])
                self.assertTrue(all(not p['enabled'][key] for key in ['water','sky','land']))
                result=grade_array(image,analysis=context,**p)
                self.assertEqual(result.shape,context.rgb.shape)
                self.assertTrue(np.isfinite(result).all())
                for previous in outputs:self.assertGreater(np.abs(result-previous).mean(),.001)
                outputs.append(result)

    def test_ai_plan_validates_scope_and_uses_relative_parameters(self):
        from assistant import validate_plan
        from smart import neutral
        context=self.context(Image.new('RGB',(64,64),(120,135,145)))
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        targets=[dict(id='one',params=neutral()),dict(id='two',params=dict(neutral(),exposure=.3))]
        plan=dict(reply='整批曝光轻提',selection='none',actions=[dict(id=t['id'],preset='keep',adjustments=[dict(parameter='exposure',mode='add',value=.15)]) for t in targets])
        result=validate_plan(plan,targets,engine)
        self.assertAlmostEqual(result['changes'][0]['params']['exposure'],.15)
        self.assertAlmostEqual(result['changes'][1]['params']['exposure'],.45)
        bad=deepcopy(plan);bad['actions'][0]['id']='outside'
        with self.assertRaises(ValueError):validate_plan(bad,targets,engine)
        bad=deepcopy(plan);bad['actions'][0]['adjustments'][0]['parameter']='shell'
        with self.assertRaises(ValueError):validate_plan(bad,targets,engine)
        self.assertEqual(targets[0]['params']['exposure'],0)

    def test_ai_questions_do_not_produce_changes_and_missing_regions_stay_put(self):
        from assistant import validate_plan
        from smart import neutral,apply_operations
        context=self.context(Image.new('RGB',(64,64),(120,135,145)))
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        p=neutral();targets=[dict(id='one',params=p)]
        result=validate_plan(dict(reply='可以先试自然风格。',selection='none',actions=[]),targets,engine)
        self.assertEqual(result['changes'],[])
        updated,notes=apply_operations(p,[dict(parameter='water_a',mode='add',value=-3)],context)
        self.assertEqual(updated,p);self.assertTrue(notes)

    def test_ai_operations_are_bounded_and_require_real_context(self):
        from assistant import validate_plan
        from smart import neutral
        context=self.context(Image.new('RGB',(64,64),(120,135,145)))
        engine=SimpleNamespace(analysis=lambda key:(context,True))
        targets=[dict(id='one',params=neutral())]
        action=dict(id='one',preset='keep',adjustments=[],operations=[
            dict(kind='denoise',value=1),dict(kind='upscale',value=2),
            dict(kind='repair',value=0),dict(kind='match',value=0)])
        plan=dict(reply='准备处理',selection='none',actions=[action])
        available=dict(repair_selection=dict(id='one',box=[.1,.1,.4,.4]),reference_ids=['ref'])
        result=validate_plan(plan,targets,engine,available)
        self.assertEqual([op['kind'] for op in result['changes'][0]['operations']],['denoise','upscale','repair','match'])
        with self.assertRaises(ValueError):validate_plan(plan,targets,engine,dict(reference_ids=['ref']))
        with self.assertRaises(ValueError):validate_plan(plan,targets,engine,dict(repair_selection=available['repair_selection']))
        for op in [dict(kind='upscale',value=3),dict(kind='denoise',value=2),dict(kind='shell',value=0)]:
            invalid=deepcopy(plan);invalid['actions'][0]['operations']=[op]
            with self.assertRaises(ValueError):validate_plan(invalid,targets,engine,available)
        undo=deepcopy(plan);undo['actions'][0]['operations']=[dict(kind='undo',value=0)]
        with self.assertRaises(ValueError):validate_plan(undo,targets,engine,available)
        self.assertEqual(validate_plan(undo,targets,engine,dict(undo_available=True))['changes'][0]['operations'][0]['kind'],'undo')
        undo['actions'][0]['operations'].append(dict(kind='denoise',value=1))
        with self.assertRaises(ValueError):validate_plan(undo,targets,engine,dict(undo_available=True))

    def test_ai_cancellation_wins_before_result_is_published(self):
        from assistant import AssistantBridge
        from threading import Event
        from unittest.mock import patch
        from smart import neutral
        context=self.context(Image.new('RGB',(64,64),(120,135,145)))
        from threading import RLock
        engine=SimpleNamespace(lock=RLock(),analysis=lambda key:(context,True))
        bridge=AssistantBridge(engine);key='cancelled-job';event=Event()
        bridge.events[key]=event;bridge.jobs[key]=dict(state='preparing')
        data=dict(provider='codex',targets=[dict(id='one',params=neutral())],history=[],message='调整')
        def invoke(*args):
            return dict(reply='计划',selection='none',actions=[])
        def validate(*args):
            event.set()
            return dict(reply='计划',selection='none',changes=[])
        with patch.object(bridge,'_invoke',side_effect=invoke),patch('assistant.validate_plan',side_effect=validate):
            bridge._run(key,data)
        self.assertEqual(bridge.status(key)['state'],'cancelled')

    def test_cli_failures_are_actionable_and_do_not_echo_private_logs(self):
        from assistant import cli_failure
        private='private-fixture-value'
        network=cli_failure('codex','stream disconnected '+private)
        self.assertTrue(network.retryable);self.assertNotIn(private,str(network))
        for output in ['401 unauthorized '+private,'429 rate limit '+private,'unexpected argument '+private]:
            error=cli_failure('codex',output)
            self.assertFalse(error.retryable);self.assertNotIn(private,str(error))

    def test_transient_cli_retry_happens_once_and_auth_errors_do_not_retry(self):
        from assistant import AssistantBridge,CLIRequestError,SCHEMA
        from smart import STYLES
        from threading import Event
        bridge=AssistantBridge(None);calls=[]
        def invoke(*args):
            calls.append(1)
            if len(calls)==1:raise CLIRequestError('temporary',retryable=True)
            return dict(reply='ok',selection='none',actions=[])
        bridge._invoke_once=invoke
        self.assertEqual(bridge._invoke('codex','test',Event())['reply'],'ok');self.assertEqual(len(calls),2)
        calls=[]
        def unauthorized(*args):calls.append(1);raise CLIRequestError('auth')
        bridge._invoke_once=unauthorized
        with self.assertRaises(CLIRequestError):bridge._invoke('codex','test',Event())
        self.assertEqual(len(calls),1)
        self.assertEqual(set(SCHEMA['properties']['actions']['items']['properties']['preset']['enum']),{'keep'}|{s['id'] for s in STYLES})

    def test_codex_request_disables_general_tools(self):
        from assistant import AssistantBridge
        from threading import Event
        from time import monotonic
        from unittest.mock import Mock,patch
        with TemporaryDirectory() as folder:
            bridge=AssistantBridge(SimpleNamespace(folder=Path(folder)))
            commands=[]
            def run(command,**kwargs):
                commands.append(command)
                output=Path(command[command.index('--output-last-message')+1])
                output.write_text('{"reply":"测试","selection":"none","actions":[]}')
                child=Mock();child.stdin=Mock();child.poll.return_value=0;child.returncode=0
                return child
            with patch('assistant.executable',return_value='/test/codex'),patch('assistant.subprocess.Popen',side_effect=run):
                result=bridge._invoke_once('codex','测试',Event(),monotonic()+10)
            self.assertEqual(result['actions'],[])
            disabled={commands[0][i+1] for i,x in enumerate(commands[0][:-1]) if x=='--disable'}
            self.assertTrue({'shell_tool','unified_exec','apps','browser_use'}.issubset(disabled))

    def test_codex_receives_only_prepared_image_attachments(self):
        from assistant import AssistantBridge
        from threading import Event
        from time import monotonic
        from unittest.mock import Mock,patch
        with TemporaryDirectory() as folder:
            bridge=AssistantBridge(SimpleNamespace(folder=Path(folder)))
            sent=[]
            def run(command,**kwargs):
                paths=[Path(command[i+1]) for i,x in enumerate(command[:-1]) if x=='--image']
                sent.extend(path.read_bytes() for path in paths)
                Path(command[command.index('--output-last-message')+1]).write_text('{"reply":"ok","selection":"none","actions":[]}')
                child=Mock();child.stdin=Mock();child.poll.return_value=0;child.returncode=0
                return child
            with patch('assistant.executable',return_value='/test/codex'),patch('assistant.subprocess.Popen',side_effect=run):
                bridge._invoke_once('codex','test',Event(),monotonic()+10,[{'label':'a','data':b'first'}, {'label':'b','data':b'second'}])
            self.assertEqual(sent,[b'first',b'second'])

    def test_vision_consent_controls_end_to_end_cli_attachments(self):
        from assistant import AssistantBridge
        from smart import neutral
        from time import monotonic,sleep
        from unittest.mock import Mock,patch
        with TemporaryDirectory() as folder:
            root=Path(folder);source=root/'sample.png'
            Image.new('RGB',(48,32),(100,110,120)).save(source)
            engine=Engine(root);asset=engine.import_one(source)
            context=self.context(Image.new('RGB',(48,32),(100,110,120)))
            engine.analysis=lambda key:(context,True)
            bridge=AssistantBridge(engine);seen=[]
            def run(command,**kwargs):
                seen.append(sum(x=='--image' for x in command))
                Path(command[command.index('--output-last-message')+1]).write_text('{"reply":"ok","selection":"none","actions":[]}')
                child=Mock();child.stdin=Mock();child.poll.return_value=0;child.returncode=0
                return child
            with patch('assistant.executable',return_value='/test/codex'),patch('assistant.subprocess.Popen',side_effect=run):
                for allowed in [False,True]:
                    job=bridge.start(dict(provider='codex',message='只讨论',targets=[dict(id=asset.id,params=neutral())],image_consent=allowed))['id']
                    deadline=monotonic()+10
                    while bridge.status(job)['state'] in ('preparing','thinking') and monotonic()<deadline:sleep(.01)
                    self.assertEqual(bridge.status(job)['state'],'done')
            self.assertEqual(seen,[0,1])

    def test_old_recipes_keep_manual_dehaze(self):
        self.assertFalse(parameters(dict(dehaze_amt=.35))['auto_dehaze'])

    def test_extreme_reference_curve_is_bounded_and_editable(self):
        from match import match
        target=self.context(Image.fromarray(np.tile(np.linspace(15,230,64,dtype=np.uint8)[None,:,None],(64,1,3))))
        ref=self.context(Image.new('RGB',(64,64),(253,253,253)))
        target.water=np.ones((64,64));ref.water=np.ones((64,64))
        from smart import neutral
        result=match(target,[ref],neutral(),only='water')
        p=result['params']['regions']['water'];y=np.array(p['luma_y'])
        self.assertTrue(np.all((y>=0)&(y<=100)));self.assertTrue((np.diff(y)>0).all())
        parameters(result['params'])

    def test_non_human_subject_is_not_mislabeled_as_person_and_edges_refine(self):
        import masks_v2
        from analysis import Analysis
        img_arr = np.full((160, 160, 3), 25, dtype=np.uint8)
        img_arr[40:120, 40:120] = 215
        img = Image.fromarray(img_arr)
        v_person = np.zeros((160, 160), np.float32)
        v_subject = np.zeros((160, 160), np.float32)
        v_subject[40:120, 40:120] = 1.0
        fake_probs = np.zeros((2, 16, 16), np.float32)
        fake_probs[0, 4:12, 4:12] = 0.95  # 模拟语义模型把猫误判成 person
        fake_probs[1] = 1.0 - fake_probs[0]
        fake_labels = {0: 'person', 1: 'wall'}
        with patch('masks_v2.vision_masks_and_faces', return_value=(v_person, v_subject, [])):
            a = Analysis(img, probability_result=(fake_probs, fake_labels))
        self.assertEqual(float(a.person.max()), 0.0)
        self.assertGreater(float(a.subject[80, 80]), 0.9)
        coarse = np.zeros((160, 160), np.float32)
        coarse[32:128, 32:128] = 1.0
        refined = masks_v2.refine_edge_mask(coarse, a.lab)
        self.assertLess(float(refined[34, 34]), float(coarse[34, 34]))
        self.assertGreater(float(refined[80, 80]), 0.9)


if __name__=='__main__':unittest.main()
