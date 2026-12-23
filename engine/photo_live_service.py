"""随心本机 session 的照片直播 RPC；在前台 engine.lock 之外运行。"""
from pathlib import Path
from threading import Event, Lock, Thread
import hashlib
import json
import os
from photo_live import PhotoLiveQueue, load_event, validate_recipes


def _safe_worker_count():
    # A 2560-pixel color render needs several working buffers per photo.
    # Prefer 4 on normal production Macs; allow 6 only with generous RAM and CPUs.
    try:
        memory=os.sysconf("SC_PHYS_PAGES")*os.sysconf("SC_PAGE_SIZE")
    except (OSError,ValueError):
        memory=0
    return 6 if (os.cpu_count() or 0) >= 12 and memory >= 32 * 1024**3 else 4


class LiveHub:
    def __init__(self):
        self.guard=Lock()
        self.queue=None
        self.stop_signal=None
        self.thread=None
        self.warning=None
        self.workspace=None
        self.platform='generic'

    def start(self, data):
        from photo_live_render import make_renderer
        if not isinstance(data,dict) or not isinstance(data.get('incoming'),str) or not data['incoming'].strip():
            raise ValueError('请先选择收片目录')
        if data.get('destination') and data.get('allow_publish') is not True:
            raise ValueError('还未确认自动交付到所选目录')
        platform=data.get('platform','generic')
        if platform not in ('pailixiang','generic'):
            raise ValueError('不支持的照片直播平台模式')
        incoming=Path(data['incoming']).expanduser().resolve(strict=True)
        ledger_key=hashlib.sha256(os.fsencode(incoming)).hexdigest()[:24]
        workspace=Path.home()/'Library/Application Support/SuiTone/照片直播'/ledger_key
        event=data.get('event')
        recipes=load_event(event) if event else validate_recipes(data.get('recipes',{}))
        with self.guard:
            if self.queue is not None:
                raise ValueError('收片已在运行；修改目录或模式前请先停止')
            queue=PhotoLiveQueue(incoming,workspace,make_renderer(),
                                 mode=data.get('mode','smart'),
                                 destination=data.get('destination'),
                                 allow_publish=data.get('allow_publish') is True,
                                 workers=data.get('workers',_safe_worker_count()),recipes=recipes,
                                 include_existing=data.get('include_existing') is True)
            self.warning=None
            self.workspace=workspace
            self.platform=platform
            signal=Event()
            def loop():
                while not signal.is_set():
                    try:
                        queue.tick()
                    except (OSError,ValueError):
                        self.warning='暂时无法核对收片或状态，请检查文件夹'
                    else:
                        self.warning=None
                    signal.wait(.40)
            self.thread=Thread(target=loop,name='suitone-live-watch',daemon=True)
            self.stop_signal=signal
            self.queue=queue
            self.thread.start()
        return {'running':True}

    @staticmethod
    def sample(path):
        from photo_live_render import extract_sample_supported
        return {'skin':extract_sample_supported(path)}

    def status(self):
        with self.guard:
            if self.queue is None:
                return {'running':False,'paused':False,'active':0,'items':[]}
            state=self.queue.snapshot()
            values=[]
            counts={'running':0,'retry':0,'review':0,'exported':0,'local_ready':0,'failed':0,'excluded':0}
            for key,row in state['items'].items():
                st=row['status']
                if st=='before_start':continue
                if st in counts:counts[st]+=1
                v={k:row[k] for k in ('relative','status','scene','flags','delivery','output') if k in row}
                if st in {'local_ready','exported','review'}:
                    p=self.queue._stage_path(key)
                    if p.is_file() and not p.is_symlink():v['preview']=str(p)
                    original=(self.queue.incoming / row['relative']).resolve()
                    if original.is_relative_to(self.queue.incoming) and original.is_file():
                        v['source']=str(original)
                v['id']=key
                values.append(v)
            pending=[v for v in values if v['status']=='review']
            remainder=[v for v in values if v['status']!='review']
            return {'running':True,'paused':state['paused'],'active':state['active'],
                    'platform':self.platform,
                    'incoming':str(self.queue.incoming),
                    'destination':str(self.queue.destination) if self.queue.destination else '',
                    'counts':counts,
                    'warning':self.warning,'items':remainder[-1000:]+pending}

    def pause(self, data):
        with self.guard:
            if self.queue is None:raise ValueError('当前没有监听')
            self.queue.pause(data.get('paused') is True)
        return {'ok':True}

    def review(self, data):
        with self.guard:
            if self.queue is None:raise ValueError('当前没有监听')
            action=data.get('action')
            if action not in ('approve','exclude'):raise ValueError('未知复核操作')
            ok=(self.queue.approve(data['id'], exposure=data.get('exposure',0))
                if action=='approve' else self.queue.exclude(data['id']))
        return {'ok':ok}

    def stop(self):
        with self.guard:
            if self.queue is None:return {'running':False}
            queue=self.queue; signal=self.stop_signal; thread=self.thread
            # 禁止停止请求到达后仍自动写入交付目录。
            queue.pause()
            signal.set()
            thread.join(timeout=1.5)
            self.queue=None
            Thread(target=queue.close,name='suitone-live-finish',daemon=True).start()
        return {'running':False}
