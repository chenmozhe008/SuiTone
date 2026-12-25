"""Nano Banana 3 v1beta Interactions contract. No implicit network calls."""
from __future__ import annotations

import base64
import binascii
from io import BytesIO

from PIL import Image

MODEL = "gemini-nano-banana-3"
PATH = "/v1beta/interactions"
API_REVISION = "2026-05-20"
TIMEOUT = 300
MAX_EDGE = 8192
MAX_PIXELS = 70_000_000
MAX_ENCODED = 90_000_000
RATIOS = frozenset(("1:1", "1:4", "4:1", "1:8", "8:1",
                    "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9"))


def _open_png(raw):
    try:
        with Image.open(BytesIO(raw)) as image:
            if (image.format != "PNG" or max(image.size) > MAX_EDGE
                    or image.width * image.height > MAX_PIXELS
                    or getattr(image, "n_frames", 1) != 1):
                raise ValueError("需要单帧标准 PNG，且尺寸须在支持范围内。")
            image.load()
            return image.copy()
    except (OSError, Image.DecompressionBombError) as exc:
        raise ValueError("服务图片不是可读取的 PNG。") from exc


def _part(raw, role=None):
    _open_png(raw)
    part = {"type": "image", "mime_type": "image/png",
            "data": base64.b64encode(raw).decode("ascii")}
    if role is not None:
        part["annotations"] = [{"type": "image_metadata", "reference_type": role}]
    return part


def make_request(prompt, source=None, *, mask=None, references=(), layers=None,
                 aspect_ratio=None, image_size="1K", background="auto"):
    if not isinstance(prompt, str) or not prompt.strip():
        raise ValueError("请先输入改图要求。")
    if aspect_ratio is not None and aspect_ratio not in RATIOS:
        raise ValueError("所选画幅不受这个模型支持。")
    if image_size not in {"1K", "2K", "4K"} or background not in {"auto", "transparent", "opaque"}:
        raise ValueError("所选画质或背景格式不受支持。")
    refs = tuple(references)
    if layers is not None:
        auto_layers = layers in (0, "auto")
        if (not auto_layers and (type(layers) is not int or not 2 <= layers <= 6)) or source is None or mask is not None or refs:
            raise ValueError("拆层需要一张原图，支持自动或输出 2 到 6 层。")
        if background != "auto":
            raise ValueError("拆层时背景必须自动，以保留完整背景层。")
        if auto_layers:
            prompt = ("Intelligently separate the photo into 2 to 6 aligned full-canvas PNG layers in bottom-to-top order "
                      "based on the natural foreground subjects and background structure. "
                      "First return a fully opaque inpainted background. Each subsequent image "
                      "must isolate a separate foreground layer with real alpha, at its original "
                      "position and scale. Do not crop or independently re-center layers. " + prompt)
        else:
            prompt = (f"Return exactly {layers} full-canvas PNG layers in bottom-to-top order. "
                      "First return a fully opaque inpainted background. Each subsequent image "
                      "must isolate a separate foreground layer with real alpha, at its original "
                      "position and scale. Do not crop or independently re-center layers. " + prompt)
    inputs = []
    if mask is not None:
        if source is None:
            raise ValueError("使用硬蒙版前需要原图。")
        base_image, matte = _open_png(source), _open_png(mask)
        width, height = base_image.size
        patches = ((width + 31) // 32) * ((height + 31) // 32)
        if min(width, height) < 512 or max(width, height) > min(width, height) * 8 or patches > 4096:
            raise ValueError("硬蒙版原图需在 512 像素与 2K 档像素预算之间，且画幅不超过 8:1。")
        if matte.mode not in {"1", "L"} or matte.size != base_image.size:
            raise ValueError("黑白蒙版需要与原图像素尺寸一致。")
        hist = matte.convert("L").histogram()
        if not hist[-1] or sum(hist[1:-1]):
            raise ValueError("蒙版只允许纯黑与纯白，且须有可编辑的白色区域。")
        inputs += [_part(source, "base_image"), _part(mask, "mask")]
    elif source is not None:
        inputs.append(_part(source))
    if len(inputs) + len(refs) > 14:
        raise ValueError("输入图片数量超过模型上限。")
    inputs += [_part(ref) for ref in refs]
    inputs.append({"type": "text", "text": prompt.strip()})
    fmt = {"type": "image", "mime_type": "image/png", "image_size": image_size}
    if aspect_ratio is not None:
        fmt["aspect_ratio"] = aspect_ratio
    if background != "auto":
        fmt["background"] = background
    return {"model": MODEL, "store": False, "input": inputs, "response_modalities": ["text", "image"],
            "response_format": fmt,
            "generation_config": {"thinking_level": "high" if layers is not None else "medium"}}


def parse_result(response, *, expected_layers=None):
    if not isinstance(response, dict) or not isinstance(response.get("steps"), list):
        raise ValueError("改图服务未返回可读结果。")
    if response.get("status") not in (None, "completed"):
        raise ValueError("改图服务未完成。")
    pictures = []
    same_size = None
    for step in response["steps"]:
        if not isinstance(step, dict) or step.get("type") != "model_output":
            continue
        items = step.get("content")
        if not isinstance(items, list):
            raise ValueError("改图服务返回了无效内容。")
        for block in items:
            if not isinstance(block, dict) or block.get("type") != "image":
                continue
            encoded = block.get("data")
            if not isinstance(encoded, str) or len(encoded) > MAX_ENCODED:
                raise ValueError("改图服务返回的图片缺失或过大。")
            if block.get("mime_type", "image/png") != "image/png":
                raise ValueError("改图服务没有返回 PNG。")
            try:
                raw = base64.b64decode(encoded, validate=True)
            except (ValueError, binascii.Error) as exc:
                raise ValueError("改图服务返回的图片无法解码。") from exc
            image = _open_png(raw)
            if expected_layers is not None:
                if len(pictures) >= 6:
                    raise ValueError("拆层结果超出支持的图层数。")
                if same_size is not None and image.size != same_size:
                    raise ValueError("拆层结果的画布大小不一致。")
                same_size = image.size
                lo, hi = image.convert("RGBA").getchannel("A").getextrema()
                if (not pictures and lo != 255) or (pictures and (lo == 255 or hi == 0)):
                    raise ValueError("拆层结果缺少完整背景或有效透明前景。")
            pictures.append(raw)
    if not pictures:
        raise ValueError("改图服务未返回图片。")
    if expected_layers is not None:
        auto_layers = expected_layers in (0, "auto")
        if auto_layers:
            if not 2 <= len(pictures) <= 6:
                raise ValueError("改图服务返回的图层数超出支持范围（需 2 到 6 层）。")
        elif type(expected_layers) is not int or not 2 <= expected_layers <= 6 or len(pictures) != expected_layers:
            raise ValueError("改图服务返回的图层数与请求不符。")
    return tuple(pictures)
