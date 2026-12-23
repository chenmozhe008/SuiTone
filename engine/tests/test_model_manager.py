import http.server
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import model_manager  # noqa: E402


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


class TestModelManager(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / "runtime"
        self.srv_dir = Path(self.tmp.name) / "server"
        self.srv_dir.mkdir(parents=True)
        (self.srv_dir / "a.bin").write_bytes(b"A" * 2048)
        (self.srv_dir / "b.bin").write_bytes(b"B" * 1024)

        handler = lambda *a, **kw: _QuietHandler(*a, directory=str(self.srv_dir), **kw)
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

        self.packs = [
            {
                "id": "alpha",
                "title": "测试模型 A",
                "description": "desc",
                "required_for": "test",
                "size_mb": 1,
                "files": [
                    {
                        "relpath": "alpha/a.bin",
                        "min_bytes": 1500,
                        "approx_bytes": 2048,
                        "label": "A",
                        "urls": [
                            f"http://127.0.0.1:{self.port}/missing.bin",
                            f"http://127.0.0.1:{self.port}/a.bin",
                        ],
                    }
                ],
            },
            {
                "id": "beta",
                "title": "测试模型 B",
                "description": "desc",
                "required_for": "test",
                "size_mb": 1,
                "files": [
                    {
                        "relpath": "beta/b.bin",
                        "min_bytes": 1500,  # deliberately larger than 1024 to test min_bytes check
                        "approx_bytes": 2048,
                        "label": "B",
                        "urls": [f"http://127.0.0.1:{self.port}/b.bin"],
                    }
                ],
            },
        ]
        self.mgr = model_manager.ModelManager(root=self.root, packs=self.packs)

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.tmp.cleanup()

    def _wait_idle(self, timeout=5.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            st = self.mgr.status()
            if not st["downloading"]:
                return st
            time.sleep(0.05)
        self.fail("download did not finish in time")

    def test_status_initially_missing(self):
        st = self.mgr.status()
        self.assertFalse(st["allInstalled"])
        self.assertFalse(st["bundled"])
        self.assertEqual(self.mgr.missing_pack_ids(), ["alpha", "beta"])

    def test_mirror_fallback_download_and_delete(self):
        self.mgr.start_download(["alpha"])
        st = self._wait_idle()
        alpha = next(p for p in st["packs"] if p["id"] == "alpha")
        self.assertTrue(alpha["installed"])
        self.assertEqual(alpha["diskBytes"], 2048)
        self.assertTrue((self.root / "alpha/a.bin").is_file())
        self.assertFalse((self.root / "alpha/a.bin.part").exists())

        st2 = self.mgr.delete_pack("alpha")
        alpha2 = next(p for p in st2["packs"] if p["id"] == "alpha")
        self.assertFalse(alpha2["installed"])
        self.assertFalse((self.root / "alpha/a.bin").exists())

    def test_rejects_incomplete_file(self):
        self.mgr.start_download(["beta"])
        st = self._wait_idle()
        beta = next(p for p in st["packs"] if p["id"] == "beta")
        self.assertFalse(beta["installed"])
        self.assertIsNotNone(beta["error"])
        self.assertFalse((self.root / "beta/b.bin").exists())
        self.assertFalse((self.root / "beta/b.bin.part").exists())

    def test_bundled_readonly_detection(self):
        bundled_root = Path(self.tmp.name) / "SuiTone.app/Contents/Resources/models"
        bundled_root.mkdir(parents=True)
        mgr = model_manager.ModelManager(root=bundled_root, packs=self.packs)
        self.assertTrue(mgr.bundled)
        with self.assertRaises(ValueError):
            mgr.start_download(["alpha"])
        with self.assertRaises(ValueError):
            mgr.delete_pack("alpha")


if __name__ == "__main__":
    unittest.main()
