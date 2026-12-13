import base64
from io import BytesIO
import unittest

from PIL import Image
from nano_banana3 import API_REVISION, MODEL, PATH, make_request, parse_result


def png(mode, color, size=(8, 8), patch=None):
    image = Image.new(mode, size, color)
    if patch is not None:
        image.putpixel((1, 1), patch)
    raw = BytesIO()
    image.save(raw, "PNG")
    return raw.getvalue()


def block(raw):
    return {"type": "image", "mime_type": "image/png",
            "data": base64.b64encode(raw).decode("ascii")}


def response(*steps):
    return {"status": "completed", "steps": list(steps)}


def out(*raws):
    return {"type": "model_output", "content": [block(raw) for raw in raws]}


class TestNanoBanana3(unittest.TestCase):
    def setUp(self):
        self.base = png("RGB", "blue")
        self.one = png("RGBA", (0, 0, 0, 0), patch=(0, 255, 0, 255))
        self.two = png("RGBA", (0, 0, 0, 0), patch=(255, 0, 0, 200))

    def test_request(self):
        p = make_request("换背景", self.base, image_size="2K", aspect_ratio="3:4", background="transparent")
        self.assertEqual((MODEL, PATH, API_REVISION), ("gemini-nano-banana-3", "/v1beta/interactions", "2026-05-20"))
        self.assertEqual(p["model"], MODEL)
        self.assertIs(p["store"], False)
        self.assertEqual(p["input"][0], block(self.base))
        self.assertEqual(p["response_format"], {"type": "image", "mime_type": "image/png", "image_size": "2K",
                                                "aspect_ratio": "3:4", "background": "transparent"})

    def test_mask(self):
        mask = png("L", 0, (512, 512), patch=255)
        p = make_request("仅换帽子", png("RGB", "blue", (512, 512)), mask=mask)
        self.assertEqual([p["input"][i]["annotations"][0]["reference_type"] for i in (0, 1)],
                         ["base_image", "mask"])
        self.assertEqual(base64.b64decode(p["input"][1]["data"]), mask)

    def test_mask_rejects_empty_soft_wrong_size_and_color(self):
        for mask in (png("L", 0, (512, 512)), png("L", 0, (512, 512), patch=128),
                     png("L", 255, (511, 512)), png("RGB", "white", (512, 512))):
            with self.subTest(mask=mask), self.assertRaises(ValueError):
                make_request("改图", png("RGB", "blue", (512, 512)), mask=mask)
        with self.assertRaises(ValueError):
            make_request("改图", mask=png("L", 255))

    def test_mask_requires_supported_input_size(self):
        with self.assertRaises(ValueError):
            make_request("改图", self.base, mask=png("L", 255))

    def test_decomposition_background_defaults_to_auto(self):
        p = make_request("主体、道具", self.base, layers=3)
        self.assertNotIn("background", p["response_format"])
        self.assertIn("exactly 3", p["input"][-1]["text"])
        with self.assertRaises(ValueError):
            make_request("主体、道具", self.base, layers=3, background="transparent")

    def test_response_order_and_skip_thoughts(self):
        thought = {"type": "thought", "content": [block(self.two)]}
        self.assertEqual(parse_result(response(out(self.base), thought, out(self.one, self.two)), expected_layers=3),
                         (self.base, self.one, self.two))

    def test_layer_mismatch_never_partially_succeeds(self):
        for tree in (out(self.base, self.one), out(self.one, self.one, self.two),
                     out(self.base, self.base, self.two), out(self.base, self.one, png("RGBA", (0, 0, 0, 0))),
                     out(self.base, self.one, png("RGBA", (0, 0, 0, 0), (7, 7), (1, 1, 1, 255)))):
            with self.subTest(tree=tree), self.assertRaises(ValueError):
                parse_result(response(tree), expected_layers=3)

    def test_bad_image_or_state(self):
        for resp in ({"status": "failed", "steps": [out(self.base)]},
                     response(out(b"not a PNG")), response(), {"steps": None}):
            with self.subTest(resp=resp), self.assertRaises(ValueError):
                parse_result(resp)


if __name__ == "__main__":
    unittest.main()
