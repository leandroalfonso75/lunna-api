#!/usr/bin/env python3
"""Artes com texto e montagem de kit do "Criar Produto com IA" (29/11/2026). Roda no venv /opt/rembg (Pillow).

  compose SPEC.json OUT.png   junta os recortes dos componentes de um kit (tamanhos relativos e quantidades) -> PNG
  art SPEC.json OUT.jpg       arte 1200x1200: o recorte real do produto + textos escritos aqui (nunca pela IA)

Os textos chegam prontos (já conferidos com a ficha do produto ou editados pelo usuário). Identidade única por
produto: a mesma cor de destaque (tirada do próprio produto), o mesmo fundo e a mesma tipografia em todas as artes.
"""
import colorsys
import json
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1200
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
INK = (28, 31, 43)
INK2 = (82, 88, 104)


def font(size, bold=False):
    try:
        return ImageFont.truetype(BOLD if bold else FONT, size)
    except OSError:
        return ImageFont.load_default()


def accent_of(img):
    """Cor de destaque: a cor mais saturada e frequente do produto; produto sem cor viva -> azul-ardósia escuro."""
    small = img.convert("RGBA").copy()
    small.thumbnail((96, 96))
    best, score = None, 0
    counts = {}
    px = small.load()
    for r, g, b, a in (px[x, y] for y in range(small.height) for x in range(small.width)):
        if a < 200:
            continue
        h, l, s = colorsys.rgb_to_hls(r / 255, g / 255, b / 255)
        if s < 0.35 or l < 0.18 or l > 0.82:
            continue
        key = (round(h * 24) % 24)
        counts[key] = counts.get(key, 0) + 1
    if counts:
        key, n = max(counts.items(), key=lambda kv: kv[1])
        if n > 25:
            r, g, b = colorsys.hls_to_rgb(key / 24, 0.42, 0.62)
            best = (int(r * 255), int(g * 255), int(b * 255))
    return best or (38, 52, 92)


def tint(c, k):
    return tuple(int(255 - (255 - v) * k) for v in c)


def background(accent):
    bg = Image.new("RGB", (S, S), (255, 255, 255))
    top = tint(accent, 0.10)
    d = ImageDraw.Draw(bg)
    for y in range(S):
        t = y / S
        d.line([(0, y), (S, y)], fill=tuple(int(top[i] * (1 - t) + 255 * t) for i in range(3)))
    d.rectangle([0, S - 18, S, S], fill=accent)  # faixa da identidade
    return bg.convert("RGBA")


def fit(img, w, h):
    img = img.copy()
    k = min(w / img.width, h / img.height)
    return img.resize((max(1, int(img.width * k)), max(1, int(img.height * k))), Image.LANCZOS)


def shadowed(canvas, prod, x, y):
    sh = Image.new("L", canvas.size, 0)
    d = ImageDraw.Draw(sh)
    cx, base, spread = x + prod.width // 2, y + prod.height, int(prod.width * 0.75)
    d.ellipse([cx - spread // 2, base - int(prod.height * 0.03), cx + spread // 2, base + int(prod.height * 0.035)], fill=70)
    sh = sh.filter(ImageFilter.GaussianBlur(max(8, prod.width // 22)))
    canvas = Image.composite(Image.new("RGBA", canvas.size, (50, 50, 60, 255)), canvas, sh)
    canvas.alpha_composite(prod, (x, y))
    return canvas


def wrap(draw, text, fnt, width):
    words, lines, cur = str(text).split(), [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if draw.textlength(t, font=fnt) <= width:
            cur = t
        else:
            if cur:
                lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def title_block(d, title, accent, x=70, y=70, width=1060, size=70):
    f = font(size, True)
    lines = wrap(d, title, f, width)[:2]
    while len(wrap(d, title, f, width)) > 2 and size > 46:
        size -= 4
        f = font(size, True)
        lines = wrap(d, title, f, width)[:2]
    for ln in lines:
        d.text((x, y), ln, font=f, fill=INK)
        y += int(size * 1.18)
    d.rounded_rectangle([x, y + 8, x + 120, y + 18], radius=5, fill=accent)
    return y + 50


def bullets(d, items, accent, x, y, width, size=44, max_y=1120):
    f = font(size)
    for it in items:
        lines = wrap(d, it, f, width - 70)
        if y + len(lines) * size * 1.25 > max_y:
            break
        r = size // 2
        d.ellipse([x, y + 4, x + 2 * r, y + 4 + 2 * r], fill=accent)
        d.line([(x + r * 0.55, y + 4 + r * 1.05), (x + r * 0.9, y + 4 + r * 1.4), (x + r * 1.5, y + 4 + r * 0.65)], fill=(255, 255, 255), width=max(3, size // 12))
        for i, ln in enumerate(lines):
            d.text((x + 2 * r + 22, y + i * int(size * 1.22)), ln, font=f, fill=INK)
        y += int(len(lines) * size * 1.22) + 30
    return y


def dim_line(d, a, b, label, accent, vertical):
    d.line([a, b], fill=accent, width=5)
    for p in (a, b):
        if vertical:
            d.line([(p[0] - 18, p[1]), (p[0] + 18, p[1])], fill=accent, width=5)
        else:
            d.line([(p[0], p[1] - 18), (p[0], p[1] + 18)], fill=accent, width=5)
    f = font(42, True)
    tw = d.textlength(label, font=f)
    if vertical:
        cx, cy = a[0] + 30, (a[1] + b[1]) // 2 - 26
        d.rounded_rectangle([cx - 10, cy - 8, cx + tw + 14, cy + 58], radius=12, fill=(255, 255, 255), outline=accent, width=3)
        d.text((cx + 2, cy), label, font=f, fill=INK)
    else:
        cx, cy = (a[0] + b[0]) // 2 - tw // 2, a[1] + 24
        d.rounded_rectangle([cx - 14, cy - 8, cx + tw + 14, cy + 58], radius=12, fill=(255, 255, 255), outline=accent, width=3)
        d.text((cx, cy), label, font=f, fill=INK)


def cmd_compose(spec_path, out):
    """Kit: recortes lado a lado; 'scale' = tamanho relativo real (maior medida), 'qty' = quantidade."""
    spec = json.load(open(spec_path, encoding="utf-8"))
    parts = []
    biggest = max(p.get("scale") or 1 for p in spec["parts"])
    for p in spec["parts"]:
        img = Image.open(p["path"]).convert("RGBA")
        rel = (p.get("scale") or biggest) / biggest
        rel = max(rel, 0.28)  # peça muito pequena ainda precisa aparecer
        h = int(900 * rel)
        img = img.resize((max(1, int(img.width * h / img.height)), h), Image.LANCZOS)
        parts.append((img, max(1, int(p.get("qty") or 1)), p.get("label")))
    gap = 60
    widths = [img.width + (min(q, 3) - 1) * int(img.width * 0.35) for img, q, _ in parts]
    W = sum(widths) + gap * (len(parts) - 1)
    H = max(img.height for img, _, _ in parts) + 40
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    x = 0
    badge_font = font(60, True)
    for (img, q, _), w in zip(parts, widths):
        for i in range(min(q, 3) - 1, -1, -1):  # cópias por trás, deslocadas
            canvas.alpha_composite(img, (x + i * int(img.width * 0.35), H - img.height - 20 - i * 12))
        if q > 3:
            d = ImageDraw.Draw(canvas)
            d.text((x, 0), f"{q}x", font=badge_font, fill=INK)
        x += w + gap
    canvas.crop(canvas.getbbox() or (0, 0, W, H)).save(out, "PNG")


def cmd_art(spec_path, out):
    spec = json.load(open(spec_path, encoding="utf-8"))
    prod = Image.open(spec["product"]).convert("RGBA")
    accent = tuple(spec["accent"]) if spec.get("accent") else accent_of(prod)
    canvas = background(accent)
    d = ImageDraw.Draw(canvas)
    kind = spec.get("kind", "lista")
    y = title_block(d, spec.get("title", ""), accent)
    if kind == "medidas":
        extra = [ln for ln in spec.get("lines", []) if ln]
        if extra:
            f = font(40)
            d.text((70, y - 10), "  ·  ".join(extra)[:60], font=f, fill=INK2)
            y += 60
        box_w, box_h = 760, 1080 - y - 120
        p = fit(prod, box_w, box_h)
        x0, y0 = (S - p.width) // 2 - 60, y + 20
        canvas = shadowed(canvas, p, x0, y0)
        d = ImageDraw.Draw(canvas)
        m = spec.get("measures", {})
        if m.get("altura"):
            dim_line(d, (x0 + p.width + 50, y0), (x0 + p.width + 50, y0 + p.height), m["altura"], accent, True)
        if m.get("largura"):
            dim_line(d, (x0, y0 + p.height + 40), (x0 + p.width, y0 + p.height + 40), m["largura"], accent, False)
    elif prod.width / max(prod.height, 1) >= 1.15:
        # produto largo (kit, secador com peças): textos em cima na largura toda, produto grande embaixo
        end = bullets(d, spec.get("lines", []), accent, 70, y + 10, 1060, size=48)
        top = int(end) + 10
        p = fit(prod, 1000, 1150 - top)
        canvas = shadowed(canvas, p, (S - p.width) // 2, top + (1150 - top - p.height) // 2)
    else:
        # produto alto: textos à esquerda, produto à direita ocupando a altura livre
        col_w = 580
        p = fit(prod, 540, 1150 - y)
        px, py = S - p.width - 50, y + (1150 - y - p.height) // 2
        canvas = shadowed(canvas, p, px, py)
        d = ImageDraw.Draw(canvas)
        bullets(d, spec.get("lines", []), accent, 70, y + 10, col_w)
    canvas.convert("RGB").save(out, "JPEG", quality=90, optimize=True)
    print(json.dumps({"accent": list(accent)}))


def cmd_accent(png):
    print(json.dumps({"accent": list(accent_of(Image.open(png)))}))


if __name__ == "__main__":
    cmd, *args = sys.argv[1:]
    {"compose": cmd_compose, "art": cmd_art, "accent": cmd_accent}[cmd](*args)
