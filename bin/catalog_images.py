#!/usr/bin/env python3
"""Ferramentas de imagem do "Criar Produto com IA" (fotos, 29/11/2026). Roda no venv /opt/rembg (rembg + Pillow).

  cutout IN OUT.png            recorta o produto da foto real (rembg, qualquer fundo) -> PNG com transparência
  white IN.png OUT.jpg [size]  produto recortado centralizado em fundo branco puro, sombra suave (capa do marketplace)
  color REF GEN                cor média do produto nas duas fotos (Lab) e a diferença (Delta E) -> JSON na saída

O produto nunca é desenhado aqui: é sempre o recorte da foto real.
"""
import json
import math
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

MODEL = os.environ.get("REMBG_MODEL", "isnet-general-use")
_session = None


def session():
    global _session
    if _session is None:
        from rembg import new_session
        _session = new_session(MODEL)
    return _session


def cut(img):
    from rembg import remove
    out = remove(img.convert("RGB"), session=session())
    alpha = out.getchannel("A")
    box = alpha.point(lambda v: 255 if v > 24 else 0).getbbox()
    return out.crop(box) if box else out


def cmd_cutout(src, dst):
    cut(Image.open(src)).save(dst, "PNG")


def cmd_white(src, dst, size="1200"):
    size = int(size)
    prod = Image.open(src).convert("RGBA")
    scale = size * 0.84 / max(prod.size)
    prod = prod.resize((max(1, int(prod.width * scale)), max(1, int(prod.height * scale))), Image.LANCZOS)
    canvas = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    x, y = (size - prod.width) // 2, (size - prod.height) // 2
    # sombra de contato suave embaixo do produto
    shadow = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(shadow)
    cx, base, spread = x + prod.width // 2, y + prod.height, int(prod.width * 0.8)
    d.ellipse([cx - spread // 2, base - int(prod.height * 0.03), cx + spread // 2, base + int(prod.height * 0.035)], fill=60)
    shadow = shadow.filter(ImageFilter.GaussianBlur(max(8, prod.width // 22)))
    canvas = Image.composite(Image.new("RGBA", (size, size), (60, 60, 60, 255)), canvas, shadow)
    canvas.alpha_composite(prod, (x, y))
    canvas.convert("RGB").save(dst, "JPEG", quality=90, optimize=True)


def mean_lab(img):
    rgba = cut(img).convert("RGBA")
    rgba.thumbnail((256, 256))
    px = [p for p in rgba.getdata() if p[3] > 200]
    if not px:
        return None
    r = sum(p[0] for p in px) / len(px); g = sum(p[1] for p in px) / len(px); b = sum(p[2] for p in px) / len(px)

    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    rl, gl, bl = lin(r), lin(g), lin(b)
    X = (0.4124 * rl + 0.3576 * gl + 0.1805 * bl) / 0.95047
    Y = (0.2126 * rl + 0.7152 * gl + 0.0722 * bl)
    Z = (0.0193 * rl + 0.1192 * gl + 0.9505 * bl) / 1.08883

    def f(t):
        return t ** (1 / 3) if t > 0.008856 else 7.787 * t + 16 / 116
    return [116 * f(Y) - 16, 500 * (f(X) - f(Y)), 200 * (f(Y) - f(Z))]


def cmd_color(ref, gen):
    a, b = mean_lab(Image.open(ref)), mean_lab(Image.open(gen))
    delta = math.dist(a, b) if a and b else None
    print(json.dumps({"ref_lab": a, "gen_lab": b, "delta_e": round(delta, 1) if delta is not None else None}))


if __name__ == "__main__":
    cmd, *args = sys.argv[1:]
    {"cutout": cmd_cutout, "white": cmd_white, "color": cmd_color}[cmd](*args)
