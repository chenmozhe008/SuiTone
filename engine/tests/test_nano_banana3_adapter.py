from contextlib import nullcontext
from io import BytesIO
import json
import unittest

from image_edit import gemini_edit, call_service, IMAGE_SERVICES, ImageEditBridge
from nano_banana3 import MODEL
from test_nano_banana3 import png, out, response


class TestNanoBanana3Adapter(unittest.TestCase):
    def test_default_uses_interactions_and_preserves_transparent_layers(self):
        base = png("RGB", "blue")
        a = png("RGBA", (0, 0, 0, 0), patch=(1, 2, 3, 255))
        b = png("RGBA", (0, 0, 0, 0), patch=(4, 5, 6, 255))
        def mock(request, timeout):
            self.assertTrue(request.full_url.endswith("/v1beta/interactions"))
            self.assertEqual(timeout, 300)
            self.assertEqual(request.get_header("Api-revision"), "2026-05-20")
            data = json.loads(request.data)
            self.assertEqual(data["model"], MODEL)
            self.assertFalse(data["store"])
            self.assertNotIn("synthetic-key", request.data.decode())
            return nullcontext(BytesIO(json.dumps(response(out(base), out(a, b))).encode()))
        result = call_service("gemini", "synthetic-key", None, base, "拆出人物和道具",
                              layer_count=3, opener=mock)
        self.assertEqual([item["data"] for item in result], [base, a, b])
        self.assertIn("gemini-2.5-flash-image", IMAGE_SERVICES["gemini"]["models"])

    def test_mask_sent_only_to_supported_route(self):
        raw = png("RGB", "blue", (512, 512))
        mask = png("L", 0, (512, 512), patch=255)
        def mock(request, timeout):
            parts = json.loads(request.data)["input"]
            self.assertEqual(parts[1]["annotations"][0]["reference_type"], "mask")
            return nullcontext(BytesIO(json.dumps(response(out(raw))).encode()))
        result = gemini_edit("synthetic-key", MODEL, raw, "只改局部", mask=mask, opener=mock)
        self.assertEqual(result[0]["data"], raw)

    def test_bridge_saves_five_original_layers_and_does_not_change_source(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from types import SimpleNamespace
        from threading import RLock
        from time import monotonic, sleep
        from unittest.mock import patch

        base = png("RGB", "blue", (128, 128))
        layers = [base] + [png("RGBA", (0, 0, 0, 0), (128, 128),
                               (i, i + 1, i + 2, 255)) for i in range(4)]
        with TemporaryDirectory() as raw_folder:
            root = Path(raw_folder)
            original = root / "original.png"
            original.write_bytes(base)
            generated_dir = root / "generated"
            engine = SimpleNamespace(folder=root, generated_dir=generated_dir, lock=RLock(),
                                     asset=lambda key: object(),
                                     render_full_png=lambda *args: {"path": str(original)})
            bridge = ImageEditBridge(engine)
            def fake(service, key, model, image, prompt, **kwargs):
                self.assertEqual(kwargs["layer_count"], 5)
                return [{"mime": "image/png", "data": raw} for raw in layers]
            with patch("image_edit.call_service", side_effect=fake):
                key = bridge.start({"id": "fixture", "service": "gemini", "api_key": "synthetic-key",
                                    "image_consent": True, "prompt": "分五层", "layer_count": 5})["id"]
                deadline = monotonic() + 5
                while monotonic() < deadline and bridge.status(key)["state"] == "running":
                    sleep(0.01)
            result = bridge.status(key)
            self.assertEqual(result["state"], "done", result)
            paths = tuple(Path(name) for name in result["paths"])
            self.assertEqual(len(paths), 5)
            self.assertEqual([p.read_bytes() for p in paths], layers)
            self.assertTrue(all(p.parent.parent == generated_dir for p in paths))
            self.assertEqual(original.read_bytes(), base)
