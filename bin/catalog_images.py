#!/usr/bin/env python3
"""Ferramentas de imagem do "Criar Produto com IA" (fotos, 29/11/2026). Roda no venv /opt/rembg (rembg + Pillow).

  cutout IN OUT.png            recorta o produto da foto real (rembg, qualquer fundo) -> PNG com transparência
  white IN.png OUT.jpg [size]  produto recortado centralizado em fundo branco puro, sombra suave (capa do marketplace)
  color REF GEN                cor média do produto nas duas fotos (Lab) e a diferença (Delta E) -> JSON na saída
  scene IN.png BG OUT.jpg [size] recorte real sobre um cenário gerado (sem produto), com sombra de contato (24/12/2026)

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


def cmd_scene(src, bg, dst, size="1200", base_y="0.84", cx="0.5"):
    """Recorte da foto real sobre o cenário: o produto é a própria foto (fiel por construção). Ajusta só o brilho geral
    do recorte ao do cenário (leve), apoia o produto no terço de baixo e desenha sombra de contato + sombra suave."""
    size = int(size)
    back = Image.open(bg).convert("RGB")
    w, h = back.size
    side = min(w, h)
    back = back.crop(((w - side) // 2, (h - side) // 2, (w + side) // 2, (h + side) // 2)).resize((size, size), Image.LANCZOS)
    prod = Image.open(src).convert("RGBA")
    # cabe em 62% da altura e 70% da largura do quadro
    scale = min(size * 0.62 / prod.height, size * 0.70 / prod.width)
    prod = prod.resize((max(1, int(prod.width * scale)), max(1, int(prod.height * scale))), Image.LANCZOS)
    # luz: aproxima de leve o brilho médio do produto ao do cenário (no máximo 12%)
    from PIL import ImageStat, ImageEnhance
    bg_l = ImageStat.Stat(back.convert("L")).mean[0]
    rgb, alpha = prod.convert("RGB"), prod.getchannel("A")
    pr_l = ImageStat.Stat(rgb.convert("L"), alpha).mean[0] or bg_l
    factor = max(0.88, min(1.12, 1 + (bg_l - pr_l) / 255 * 0.25))
    rgb = ImageEnhance.Brightness(rgb).enhance(factor)
    prod = Image.merge("RGBA", (*rgb.split(), alpha))
    base = int(size * min(0.95, max(0.6, float(base_y))))
    x = int(size * float(cx)) - prod.width // 2
    x = max(10, min(size - prod.width - 10, x))
    y = max(10, base - prod.height)
    canvas = back.convert("RGBA")
    # sombra suave projetada (o próprio contorno, deslocado e desfocado)
    soft = Image.new("L", (size, size), 0)
    # sombra projetada: o contorno achatado e deitado atrás do produto, como luz vinda da frente e do alto
    flat = alpha.resize((prod.width, max(1, prod.height // 5))).point(lambda v: int(v * 0.55))
    soft.paste(flat, (x + int(prod.width * 0.06), base - flat.height + int(prod.height * 0.02)))
    soft = soft.filter(ImageFilter.GaussianBlur(max(10, prod.width // 18)))
    # sombra de contato: elipse escura e curta na base
    contact = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(contact)
    # pontos de apoio: a sombra de contato segue a largura do que toca a superfície (linha de baixo do recorte)
    bottom = alpha.crop((0, int(prod.height * 0.9), prod.width, prod.height)).getbbox()
    left, right = (x + bottom[0], x + bottom[2]) if bottom else (x + int(prod.width * 0.15), x + int(prod.width * 0.85))
    pad = int((right - left) * 0.12) + 6
    d.ellipse([left - pad, base - int(prod.height * 0.018), right + pad, base + int(prod.height * 0.022)], fill=200)
    contact = contact.filter(ImageFilter.GaussianBlur(max(6, prod.width // 30)))
    shadow = Image.composite(contact, soft, contact.point(lambda v: 255 if v > 0 else 0))
    canvas = Image.composite(Image.new("RGBA", (size, size), (18, 16, 14, 255)), canvas, shadow.point(lambda v: int(v * 0.85)))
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
    {"cutout": cmd_cutout, "white": cmd_white, "color": cmd_color, "scene": cmd_scene}[cmd](*args)
