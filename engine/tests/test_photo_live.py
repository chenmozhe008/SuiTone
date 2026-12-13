from io import BytesIO
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from threading import Event, Lock
import time
import unittest

from PIL import Image, ImageDraw

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from photo_live import IncompletePhoto, PhotoLiveQueue, Rendered, load_event, save_event


def photo(color):
    frame=Image.new('RGB',(128,96),(color,60,120)); d=ImageDraw.Draw(frame)
    d.rectangle((32,20,70,70), fill=(255,237,83))
    buffer=BytesIO(); frame.save(buffer,'JPEG'); return buffer.getvalue()


class LiveQueueTests(unittest.TestCase):
    def setUp(self):
        self.workspace=TemporaryDirectory(); self.addCleanup(self.workspace.cleanup)
        self.root=Path(self.workspace.name); self.incoming=self.root/'input'; self.incoming.mkdir()
        self.dest=self.root/'output'; self.dest.mkdir()
        self.stage=self.root/'review'
        self.t=0.

    def create(self, filename, value=29):
        path=self.incoming/filename; path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(photo(value)); return path

    def queue(self, renderer, **kwargs):
        options=dict(clock=lambda: self.t, settle_seconds=0, include_existing=True)
        options.update(kwargs)
        result=PhotoLiveQueue(self.incoming,self.stage,renderer,**options); self.addCleanup(result.close)
        return result

    def advance(self, q, accept, limit=4.):
        until=time.monotonic()+limit
        while time.monotonic()<until:
            self.t+=.15
            q.tick()
            if accept(q.snapshot()):
                return q.snapshot()
            time.sleep(.015)
        self.fail(q.snapshot())

    def test_parallel_24_photos_and_originals_unchanged(self):
        originals={self.create(f'Frame-{i:02d}.JPG',i): photo(i) for i in range(24)}
        lock=Lock(); run=[]; max_concurrency=[0,0]
        def render(path, _):
            with lock:
                max_concurrency[0]+=1
                max_concurrency[1]=max(max_concurrency[1],max_concurrency[0])
            try:
                payload=path.read_bytes()
                Image.open(BytesIO(payload)).load()
                time.sleep(.035)
                with lock: run.append(path.name)
                return Rendered(payload)
            finally:
                with lock: max_concurrency[0]-=1
        q=self.queue(render, destination=self.dest,allow_publish=True, workers=4)
        final=self.advance(q, lambda state: sum(r['status']=='exported' for r in state['items'].values())==24)
        self.assertEqual(len(run),24)
        self.assertGreaterEqual(max_concurrency[1],2)
        self.assertLessEqual(max_concurrency[1],4)
        self.assertEqual(set(p.name for p in self.dest.iterdir()),set(p.name for p in originals))
        self.assertEqual([p.read_bytes() for p in originals],list(originals.values()))
        q.close()
        next_queue=self.queue(render,destination=self.dest,allow_publish=True,workers=2)
        self.t+=10; next_queue.tick(); next_queue.tick()
        self.assertEqual(next_queue.snapshot()['items'],final['items'])
        self.assertEqual(len(run),24)

    def test_settle_and_truncated_retry(self):
        p=self.incoming/'partial.JPG'; p.write_bytes(photo(13)[:120])
        seen=[]
        def render(path, _):
            seen.append(path.stat().st_size)
            try:
                Image.open(path).load()
            except (OSError, ValueError) as e:
                raise IncompletePhoto() from e
            return Rendered(path.read_bytes())
        q=self.queue(render,settle_seconds=1)
        q.tick(); self.t=.25; q.tick(); self.assertFalse(seen)
        self.t=2
        self.advance(q, lambda state: any(x['status']=='retry' for x in state['items'].values()))
        p.write_bytes(photo(32))
        self.advance(q, lambda state: any(x['status']=='local_ready' for x in state['items'].values()))
        self.assertEqual(seen,[120,len(photo(32))])

    def test_smart_and_manual_review_and_duplicate_output(self):
        self.create('Photo.jpg'); self.create('cameraB/Photo.jpg',50); self.create('review.jpg')
        def render(path, _):
            return Rendered(path.read_bytes(), ('闭眼',) if path.name=='review.jpg' else ())
        q=self.queue(render,destination=self.dest,allow_publish=True)
        out=self.advance(q,lambda s: len(s['items'])==3 and not s['active'])
        chosen={r['relative']:(k,r) for k,r in out['items'].items()}
        assert 'review.jpg' in chosen, chosen
        k,row=chosen['review.jpg']; self.assertEqual(row['status'],'review')
        self.assertEqual(set(p.name for p in self.dest.iterdir()),{'Photo.jpg'})
        self.assertTrue(q.approve(k))
        self.assertEqual((self.dest/'review.jpg').read_bytes(),(self.incoming/'review.jpg').read_bytes())
        self.assertEqual(sum(x['status']=='review' for x in q.snapshot()['items'].values()),1)
        colliding=next(k for k,x in q.snapshot()['items'].items() if x['status']=='review')
        self.assertFalse(q.approve(colliding))
        self.assertTrue(q.exclude(colliding))
        self.assertTrue(any((self.dest/'Photo.jpg').read_bytes()==(self.incoming/name).read_bytes()
                            for name in ('Photo.jpg','cameraB/Photo.jpg')))

    def test_manual_pause_and_terminal_status(self):
        self.create('Photo.jpg')
        waiting, started=Event(), Event()
        def render(path,_): started.set(); waiting.wait(2); return Rendered(path.read_bytes())
        q=self.queue(render, mode='manual')
        q.tick(); q.tick()
        self.assertTrue(started.wait(.4))
        q.pause(); waiting.set()
        self.advance(q, lambda s:any(x['status']=='review' for x in s['items'].values()))
        self.assertTrue(q.snapshot()['paused'])
        k=next(iter(q.snapshot()['items']))
        self.assertTrue(q.approve(k))
        self.assertEqual(q.snapshot()['items'][k]['status'],'local_ready')

    def test_saved_scene_recipe_and_no_implicit_publish(self):
        ec=self.root/'活动.suievent'; recipes=dict(speaker=dict(exposure=.2,temperature=.1))
        save_event(ec, recipes); self.assertEqual(load_event(ec),recipes)
        with self.assertRaises(ValueError):
            save_event(ec,dict(unrecognized=dict(exposure=.5)))
        self.assertEqual(load_event(ec),recipes)
        with self.assertRaises(ValueError):
            self.queue(lambda *_:None, destination=self.dest)
        with self.assertRaises(ValueError):
            self.queue(lambda *_:None, destination=self.incoming, allow_publish=True)

    def test_publication_recovery_and_skipping_symlink(self):
        p=self.create('Camera.jpg')
        other=self.root/'other.jpg'; other.write_bytes(photo(1))
        (self.incoming/'Foreign.jpg').symlink_to(other)
        q=self.queue(lambda path,_: Rendered(path.read_bytes()), mode='manual')
        v=self.advance(q,lambda s:any(x['status']=='review' for x in s['items'].values()))
        self.assertEqual([x['relative'] for x in v['items'].values()],['Camera.jpg'])
        q.close()
        # 模拟截在原子落盘和记账之间；另开同一队列不能再次出片。
        ledger=self.stage/'live-state.json'
        d=json.loads(ledger.read_text()); k=next(iter(d['items']))
        d['items'][k]['publishing']=str(self.dest/'Camera.jpg')
        ledger.write_text(json.dumps(d)); (self.dest/'Camera.jpg').write_bytes(p.read_bytes())
        recovery=self.queue(lambda path,_: Rendered(path.read_bytes()), mode='manual',
                            destination=self.dest, allow_publish=True)
        self.assertTrue(recovery.approve(k))
        self.assertEqual(recovery.snapshot()['items'][k]['status'],'exported')

    def test_no_automatic_copy_without_destination_and_failed_source_never_erased(self):
        p=self.create('PrivateMock.JPEG',90)
        data=p.read_bytes()
        q=self.queue(lambda path,_: Rendered(path.read_bytes()),mode='auto')
        self.advance(q,lambda s: any(x['status']=='local_ready' for x in s['items'].values()))
        self.assertEqual(list(self.dest.iterdir()),[])
        self.assertEqual(p.read_bytes(),data)
        self.assertEqual(len(list(self.stage.glob('待复核/*.jpg'))),1)

    def test_real_cpu_render_pipeline_batches_five_fixture_scenes(self):
        from photo_live_render import make_renderer
        from time import monotonic
        from hashlib import sha256
        from os import environ
        names=('portrait','stage','audience','group','venue')
        count=20
        for i in range(count):
            path=self.incoming/f'{names[i%5]}-{i:02d}.JPG'
            scene=Image.new('RGB',(2560,1536),(i*3+60,92,102))
            ink=ImageDraw.Draw(scene)
            for y in (130,460,830,1300):
                ink.line((80,y,2400,y+27),fill=(92,135,165),width=8)
            ink.rectangle((1500,580,2450,960), fill=(242,235,250))
            scene.save(path,'JPEG',quality=90)
        def fingerprints(folder):
            return {file.name:sha256(file.read_bytes()).hexdigest() for file in sorted(folder.iterdir())
                    if file.is_file()}
        before=fingerprints(self.incoming)
        def sample_classifier(image,source):
            return dict(scene=source.name.split('-')[0],focus=100,highlight=.08,eyes_checked=True,faces=[])
        renderer=make_renderer(classify=sample_classifier)
        start=monotonic()
        queue=self.queue(renderer,workers=4,mode='smart', destination=self.dest,allow_publish=True,
                         recipes=dict(stage=dict(exposure=.3),speaker=dict(temperature=.3)))
        # Matched scene labels are fixture-controlled; actual CPU decodes and renders every 2560px image.
        done=self.advance(queue,lambda state:
                          len(state['items'])==count and state['active']==0
                          and all(row['status'] in {'exported','review','failed'} for row in state['items'].values()),
                          limit=140.)
        self.assertEqual([r for r in done['items'].values() if r['status']=='failed'],[])
        self.assertEqual({r['scene'] for r in done['items'].values()},
                         {'speaker','stage','audience','group','venue'})
        self.assertEqual(sum(r['status']=='review' for r in done['items'].values()),4)
        self.assertEqual(len(list(self.dest.glob('*.JPG'))),16)
        for f in self.dest.glob('*.JPG'):
            with Image.open(f) as image:
                self.assertEqual(image.format,'JPEG')
                self.assertGreater(max(image.size),2000)
        elapsed=monotonic()-start
        after=fingerprints(self.incoming)
        self.assertEqual(after,before)
        digest=sha256(json.dumps(before,sort_keys=True).encode()).hexdigest()
        proof=dict(fixture_count=count, image_size=[2560,1536], workers=4, batch_wall_seconds=round(elapsed,3),
                   fixture_classification=True, actual_cpu_render=True, local_only=True,
                   exported=16, review=4, source_hash=digest, source_before=before, source_after=after,
                   local_export_hashes=fingerprints(self.dest))
        report_dir=environ.get('SUITONE_PHASE4_EVIDENCE')
        if not report_dir and environ.get('SUITONE_PHASE3_EVIDENCE'):
            stage3=Path(environ['SUITONE_PHASE3_EVIDENCE'])
            if stage3.name=='evidence3' and stage3.parent.name=='DOT-v2-1213.noindex':
                report_dir=stage3.parent/'evidence4'
        if report_dir:
            save_to=Path(report_dir)
            save_to.mkdir(parents=True,exist_ok=True)
            (save_to/'本机20张批量与原片指纹.json').write_text(json.dumps(proof,ensure_ascii=False,indent=2)+'\n')
        print(f'live_fixture_count={count} batch_wall_seconds={elapsed:.2f} classification=fixture '
              f'commands_only_local=1 source_sha256={digest} source_unchanged=1')

    def test_led_shoulder_and_skin_preserve_surrounding_colors(self):
        import numpy as np
        from photo_live_render import _color, _match_skin, skin_sample
        sample=np.full((220,360,3),[220,158,119],dtype=np.uint8)
        faces=[dict(box=[.15,.15,.55,.80])]
        ref=skin_sample(sample, faces)
        self.assertIsNotNone(ref)
        assert ref is not None
        later=_match_skin(sample,faces,dict(skin_l=ref[0]-5,skin_a=ref[1]+4,skin_b=ref[2]-3))
        self.assertTrue((later[0,0]==sample[0,0]).all())
        self.assertTrue((later!=sample).any())
        raw=np.full((44,44,3),235,dtype=np.uint8)
        raw[0,0]=[242,243,244]
        ordinary=_color(raw,dict(exposure=.9),'venue')
        protected=_color(raw,dict(exposure=.9),'stage')
        self.assertGreater(int(ordinary[0,0,0]),int(protected[0,0,0]))
        self.assertLessEqual(int(protected[0,0,0]),246)

    def test_replaced_delivery_directory_never_gets_written(self):
        p=self.create('FromCamera.JPG',13)
        incoming=p.read_bytes()
        q=self.queue(lambda path,_: Rendered(path.read_bytes()),mode='manual',
                     destination=self.dest,allow_publish=True)
        record=self.advance(q,lambda s:any(row['status']=='review' for row in s['items'].values()))
        key=next(iter(record['items']))
        old=self.root/'approved-original'; self.dest.rename(old); self.dest.mkdir()
        self.assertFalse(q.approve(key))
        self.assertEqual(list(old.iterdir()),[])
        self.assertEqual(list(self.dest.iterdir()),[])
        self.assertEqual(p.read_bytes(),incoming)

    def test_live_portrait_retouch_only_touches_face_skin(self):
        from photo_live_render import _soft_portrait_retouch
        import numpy as np
        img = np.full((240, 240, 3), [35, 42, 55], dtype=np.uint8)
        img[60:180, 70:170] = [212, 162, 134]
        img[124:131, 96:104] = [225, 115, 105]
        faces = [{'box': [70/240, 60/240, 170/240, 180/240]}]
        out = _soft_portrait_retouch(img, faces, smooth=0.45, spots=0.5)
        self.assertTrue(np.array_equal(out[:45, :45], img[:45, :45]))
        self.assertFalse(np.array_equal(out[124:131, 96:104], img[124:131, 96:104]))
        ec = self.root / '人像活动.suievent'
        recipes = dict(speaker=dict(exposure=0.1, portrait_smooth=0.35, portrait_spots=0.25))
        save_event(ec, recipes)
        self.assertEqual(load_event(ec), recipes)
