#!/usr/bin/env python3
"""Artes com texto e montagem de kit do "Criar Produto com IA" (29/11/2026; visual novo no mesmo dia, pedido do dono).

  compose SPEC.json OUT.png   junta os recortes dos componentes de um kit (tamanhos relativos e quantidades) -> PNG
  art SPEC.json OUT.jpg       arte 1200x1200: o recorte REAL do produto sobre o cenário + textos desenhados aqui

Os textos chegam prontos (conferidos com a ficha do produto ou editados pelo usuário): a IA nunca escreve na imagem.
Identidade única na galeria: o mesmo cenário de fundo, a mesma cor de destaque (tirada do produto) e a mesma tipografia
(Montserrat, pesos contrastantes). Um layout por tipo de arte. Depois de desenhar, a arte é conferida aqui: texto que
não coube, texto sobre o produto, texto fora da margem segura e contraste baixo voltam em "problems".

spec: { kind, title, support, items: [{text, detail, icon}], product, background, accent, measures, parts, points }
"""
import colorsys
import json
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

S = 1200
M = 64  # margem segura
FONTS = "/usr/share/fonts/truetype/montserrat/Montserrat-{}.ttf"
FALLBACK = "/usr/share/fonts/truetype/dejavu/DejaVuSans{}.ttf"
ICON_FONT = "/usr/share/fonts/truetype/material-design-icons-iconfont/MaterialIcons-Regular.ttf"
ICONS = {"bolt": 0xea0b, "thermostat": 0xf076, "air": 0xefd8, "check": 0xe86c, "ruler": 0xe41c, "box": 0xe1a1,
         "help": 0xe887, "power": 0xe63c, "timer": 0xe425, "drop": 0xe798, "spa": 0xeb4c, "brush": 0xe3ae,
         "star": 0xe838, "heart": 0xe87d, "settings": 0xe8b8, "rotate": 0xe863, "shield": 0xe9e0, "eco": 0xea35,
         "palette": 0xe40a, "home": 0xe88a, "face": 0xe87c, "swap": 0xe8d5, "light": 0xe0f0, "tune": 0xe429,
         "speed": 0xe9e4, "weight": 0xeb5f, "build": 0xe869}
INK = (20, 22, 31)
INK2 = (70, 75, 92)
WHITE = (255, 255, 255)
PROBLEMS = []
_fonts = {}


def font(weight, size):
    key = (weight, size)
    if key not in _fonts:
        try:
            _fonts[key] = ImageFont.truetype(FONTS.format(weight), size)
        except OSError:
            _fonts[key] = ImageFont.truetype(FALLBACK.format("-Bold" if weight in ("Black", "ExtraBold", "Bold", "SemiBold") else ""), size)
    return _fonts[key]


def icon_font(size):
    try:
        return ImageFont.truetype(ICON_FONT, size)
    except OSError:
        return None


# ---------- cores

def accent_of(img):
    small = img.convert("RGBA").copy()
    small.thumbnail((96, 96))
    px = small.load()
    counts = {}
    for y in range(small.height):
        for x in range(small.width):
            r, g, b, a = px[x, y]
            if a < 200:
                continue
            h, l, s = colorsys.rgb_to_hls(r / 255, g / 255, b / 255)
            if s < 0.35 or l < 0.18 or l > 0.82:
                continue
            k = round(h * 24) % 24
            counts[k] = counts.get(k, 0) + 1
    if counts:
        k, n = max(counts.items(), key=lambda kv: kv[1])
        if n > 25:
            r, g, b = colorsys.hls_to_rgb(k / 24, 0.42, 0.66)
            return (int(r * 255), int(g * 255), int(b * 255))
    return (37, 72, 160)


def lum(c):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * ch(c[0]) + 0.7152 * ch(c[1]) + 0.0722 * ch(c[2])


def contrast(a, b):
    la, lb = sorted([lum(a), lum(b)], reverse=True)
    return (la + 0.05) / (lb + 0.05)


def mix(a, b, t):
    return tuple(int(a[i] * (1 - t) + b[i] * t) for i in range(3))


# ---------- texto

def wrap(text, fnt, width):
    words, lines, cur = str(text).split(), [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if fnt.getlength(t) <= width:
            cur = t
        else:
            if cur:
                lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def fit(text, weight, size, min_size, width, max_lines):
    """Maior tamanho em que o texto cabe em max_lines linhas de largura width."""
    s = size
    while s >= min_size:
        f = font(weight, s)
        lines = wrap(text, f, width)
        if len(lines) <= max_lines and all(f.getlength(ln) <= width for ln in lines):
            return f, lines, s
        s -= 2
    f = font(weight, min_size)
    lines = wrap(text, f, width)
    if len(lines) > max_lines:
        PROBLEMS.append(f"texto não coube: \"{text[:40]}\"")
    return f, lines[:max_lines], min_size


class Canvas:
    def __init__(self, img):
        self.img = img
        self.draw = ImageDraw.Draw(img)
        self.texts = []  # (bbox, cor, texto)
        self.product_box = None
        self.product_mask = None

    def text(self, xy, s, fnt, fill, check=True):
        self.draw.text(xy, s, font=fnt, fill=fill)
        if check:
            bb = self.draw.textbbox(xy, s, font=fnt)
            self.texts.append((bb, fill, s))

    def rich(self, xy, line, fnt, fill, accent):
        """*palavra* em destaque (cor de acento)."""
        x, y = xy
        parts = line.split("*")
        for i, part in enumerate(parts):
            if not part:
                continue
            self.text((x, y), part, fnt, accent if i % 2 else fill)
            x += fnt.getlength(part)


def title_lines(title, width, size, max_lines=3, min_size=52):
    plain = title.replace("*", "")
    f, lines, s = fit(plain, "Black", size, min_size, width, max_lines)
    # reaplica os destaques palavra a palavra
    marked = set()
    for seg in title.split("*")[1::2]:
        marked.update(seg.split())
    out = []
    for ln in lines:
        out.append(" ".join(f"*{w}*" if w in marked else w for w in ln.split()).replace("* *", " "))
    return f, out, s


def draw_title(c, title, x, y, width, accent, size=92, max_lines=3, align="left"):
    f, lines, s = title_lines(title, width, size, max_lines)
    for ln in lines:
        w = f.getlength(ln.replace("*", ""))
        xx = x if align == "left" else x + (width - w) / 2
        c.rich((xx, y), ln, f, INK, accent)
        y += int(s * 1.08)
    return y


def draw_support(c, text, x, y, width, size=36, max_lines=2, align="left"):
    if not text:
        return y
    f, lines, s = fit(text, "Medium", size, 28, width, max_lines)
    for ln in lines:
        xx = x if align == "left" else x + (width - f.getlength(ln)) / 2
        c.text((xx, y), ln, f, INK2)
        y += int(s * 1.3)
    return y


def icon(c, name, cx, cy, r, bg, fg=WHITE):
    c.draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=bg)
    f = icon_font(int(r * 1.15))
    ch = chr(ICONS.get(name, ICONS["check"]))
    if f:
        bb = c.draw.textbbox((0, 0), ch, font=f)
        c.draw.text((cx - (bb[2] - bb[0]) / 2 - bb[0], cy - (bb[3] - bb[1]) / 2 - bb[1]), ch, font=f, fill=fg)


def card(c, box, radius=26, fill=(255, 255, 255, 235), outline=None):
    layer = Image.new("RGBA", c.img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    x0, y0, x1, y1 = box
    sh = Image.new("RGBA", c.img.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([x0 + 4, y0 + 10, x1 + 4, y1 + 14], radius=radius, fill=(0, 0, 0, 55))
    sh = sh.filter(ImageFilter.GaussianBlur(14))
    c.img.alpha_composite(sh)
    d.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=3 if outline else 0)
    c.img.alpha_composite(layer)
    c.draw = ImageDraw.Draw(c.img)


# ---------- fundo e produto

def backdrop(spec, accent):
    bg_path = spec.get("background")
    if bg_path:
        try:
            bg = ImageOps.fit(Image.open(bg_path).convert("RGB"), (S, S), Image.LANCZOS)
            bg = bg.filter(ImageFilter.GaussianBlur(3))
            # véu claro: dá contraste ao texto sem esconder o cenário
            veil = Image.new("RGBA", (S, S))
            d = ImageDraw.Draw(veil)
            for y in range(S):
                d.line([(0, y), (S, y)], fill=(255, 255, 255, int(150 - 60 * y / S)))
            out = bg.convert("RGBA")
            out.alpha_composite(veil)
            return out
        except OSError:
            pass
    top, bottom = mix(WHITE, accent, 0.10), WHITE
    img = Image.new("RGB", (S, S))
    d = ImageDraw.Draw(img)
    for y in range(S):
        d.line([(0, y), (S, y)], fill=mix(top, bottom, y / S))
    return img.convert("RGBA")


def fit_img(img, w, h):
    k = min(w / img.width, h / img.height)
    return img.resize((max(1, int(img.width * k)), max(1, int(img.height * k))), Image.LANCZOS)


def place_product(c, prod, x, y):
    """Recorte real com sombra de contato (integração com o cenário)."""
    sh = Image.new("L", c.img.size, 0)
    d = ImageDraw.Draw(sh)
    cx, base, spread = x + prod.width // 2, y + prod.height, int(prod.width * 0.82)
    d.ellipse([cx - spread // 2, base - int(prod.height * 0.035), cx + spread // 2, base + int(prod.height * 0.04)], fill=110)
    sh = sh.filter(ImageFilter.GaussianBlur(max(10, prod.width // 20)))
    c.img.paste(Image.new("RGBA", c.img.size, (25, 25, 32, 255)), (0, 0), sh)
    c.img.alpha_composite(prod, (x, y))
    c.draw = ImageDraw.Draw(c.img)
    c.product_box = (x, y, x + prod.width, y + prod.height)
    mask = Image.new("L", c.img.size, 0)
    mask.paste(prod.getchannel("A"), (x, y))
    c.product_mask = mask


def band(c, accent):
    c.draw.rectangle([0, S - 16, S, S], fill=accent)


# ---------- layouts

def layout_diferencial(c, spec, prod, accent):
    wide = prod.width / max(prod.height, 1) >= 1.15
    items = spec.get("items", [])[:3]
    if wide:
        y = draw_title(c, spec["title"], M, M + 6, S - 2 * M, accent, size=96, max_lines=2)
        y = draw_support(c, spec.get("support"), M, y + 8, S - 2 * M)
        # selos em fileiras (quebra para a segunda fileira quando não cabe)
        f = font("Bold", 30)
        rows, row, x = [], [], M
        for it in items:
            w = int(f.getlength(it.get("text", ""))) + 110
            if row and x + w > S - M:
                rows.append(row)
                row, x = [], M
            row.append((it, w))
            x += w + 18
        if row:
            rows.append(row)
        rows = rows[:2]
        chips_h = len(rows) * 96
        p = fit_img(prod, int(S * 0.78), S - y - chips_h - 110)
        place_product(c, p, (S - p.width) // 2, y + 30)
        for r, row in enumerate(rows):
            x = M
            top = S - M - 80 - (len(rows) - 1 - r) * 96
            for it, w in row:
                card(c, (x, top, x + w, top + 76), radius=38)
                icon(c, it.get("icon", "check"), x + 40, top + 38, 24, accent)
                c.text((x + 76, top + 18), it.get("text", ""), f, INK)
                x += w + 18
    else:
        col = 600
        y = draw_title(c, spec["title"], M, M + 6, col, accent, size=96, max_lines=4)
        y = draw_support(c, spec.get("support"), M, y + 10, col, max_lines=3)
        p = fit_img(prod, int(S * 0.5), int(S * 0.74))
        place_product(c, p, S - p.width - M + 10, (S - p.height) // 2 + 40)
        y += 30
        for it in items:
            f, lines, s = fit(it.get("text", ""), "Bold", 32, 26, col - 120, 2)
            h = max(84, len(lines) * int(s * 1.25) + 36)
            card(c, (M, y, M + col, y + h), radius=24)
            icon(c, it.get("icon", "check"), M + 46, y + h // 2, 26, accent)
            ty = y + (h - len(lines) * int(s * 1.25)) // 2
            for ln in lines:
                c.text((M + 92, ty), ln, f, INK)
                ty += int(s * 1.25)
            y += h + 16


def layout_beneficio(c, spec, prod, accent):
    """Chamadas com linhas apontando para as partes do produto (pontos achados na foto; sem ponto, as laterais)."""
    y0 = draw_title(c, spec["title"], M, M + 6, S - 2 * M, accent, size=80, max_lines=2)
    y0 = draw_support(c, spec.get("support"), M, y0 + 4, S - 2 * M, size=32, max_lines=1)
    items = spec.get("items", [])[:4]
    points = spec.get("points") or []
    if prod.width / max(prod.height, 1) >= 1.15:
        return callouts_wide(c, spec, prod, accent, y0, items, points)
    p = fit_img(prod, int(S * 0.5), S - y0 - 110)
    px, py = (S - p.width) // 2, y0 + 30 + (S - y0 - 110 - p.height) // 2
    place_product(c, p, px, py)
    card_w, gap = 330, 22
    left = [i for i in range(len(items)) if i % 2 == 0]
    right = [i for i in range(len(items)) if i % 2 == 1]
    for side, idxs in (("L", left), ("R", right)):
        n = len(idxs)
        if not n:
            continue
        slot = (S - y0 - 140) // max(n, 1)
        for k, i in enumerate(idxs):
            it = items[i]
            f1, l1, s1 = fit(it.get("text", ""), "ExtraBold", 30, 24, card_w - 40, 2)
            f2, l2, s2 = fit(it.get("detail", ""), "Medium", 25, 21, card_w - 40, 3) if it.get("detail") else (None, [], 0)
            h = 70 + len(l1) * int(s1 * 1.2) + len(l2) * int(s2 * 1.3)
            cy = y0 + 50 + k * slot + (slot - h) // 2
            x = M - 20 if side == "L" else S - M + 20 - card_w
            card(c, (x, cy, x + card_w, cy + h), radius=24)
            icon(c, it.get("icon", "check"), x + 44, cy + 44, 24, accent)
            ty = cy + 22
            for ln in l1:
                c.text((x + 82, ty), ln, f1, INK)
                ty += int(s1 * 1.2)
            ty = max(ty, cy + 76)
            for ln in l2:
                c.text((x + 24, ty), ln, f2, INK2)
                ty += int(s2 * 1.3)
            # ponto no produto
            pt = points[i] if i < len(points) and points[i] else None
            if pt:
                tx, ty2 = px + pt[0] * p.width / 1000, py + pt[1] * p.height / 1000
            else:
                tx = px + p.width * (0.3 if side == "L" else 0.7)
                ty2 = py + p.height * (0.25 + 0.5 * k / max(n - 1, 1))
            sx = x + card_w if side == "L" else x
            sy = cy + h // 2
            c.draw.line([(sx, sy), (tx, ty2)], fill=accent, width=4)
            c.draw.ellipse([tx - 11, ty2 - 11, tx + 11, ty2 + 11], fill=WHITE, outline=accent, width=5)


def callout_card(c, it, x, y, w, accent):
    f1, l1, s1 = fit(it.get("text", ""), "ExtraBold", 30, 24, w - 100, 2)
    f2, l2, s2 = fit(it.get("detail", ""), "Medium", 25, 21, w - 48, 2) if it.get("detail") else (None, [], 0)
    h = 64 + max(len(l1) - 1, 0) * int(s1 * 1.2) + len(l2) * int(s2 * 1.3) + (12 if l2 else 0)
    card(c, (x, y, x + w, y + h), radius=24)
    icon(c, it.get("icon", "check"), x + 44, y + 40, 24, accent)
    ty = y + 20
    for ln in l1:
        c.text((x + 82, ty), ln, f1, INK)
        ty += int(s1 * 1.2)
    ty = max(ty + 4, y + 70)
    for ln in l2:
        c.text((x + 24, ty), ln, f2, INK2)
        ty += int(s2 * 1.3)
    return h


def callouts_wide(c, spec, prod, accent, y0, items, points):
    """Produto largo (kit): 2 chamadas em cima e 2 embaixo, produto no meio, linhas até as partes."""
    w = (S - 2 * M - 30) // 2
    top_items, bottom_items = items[:2], items[2:4]
    heights = []
    top_y = y0 + 20
    hs = [callout_card(c, it, M + k * (w + 30), top_y, w, accent) for k, it in enumerate(top_items)]
    top_end = top_y + (max(hs) if hs else 0)
    # mede as de baixo antes de desenhar (para reservar o espaço)
    bottom_h = 0
    for it in bottom_items:
        _, l2, s2 = fit(it.get("detail", ""), "Medium", 25, 21, w - 48, 2) if it.get("detail") else (None, [], 0)
        bottom_h = max(bottom_h, 64 + len(l2) * int(s2 * 1.3) + 12 + 30)
    area_top, area_bottom = top_end + 40, S - M - 10 - bottom_h - 30
    p = fit_img(prod, S - 2 * M - 40, area_bottom - area_top)
    px, py = (S - p.width) // 2, area_top + (area_bottom - area_top - p.height) // 2
    place_product(c, p, px, py)
    for k, it in enumerate(bottom_items):
        callout_card(c, it, M + k * (w + 30), area_bottom + 40, w, accent)
    # linhas de cada chamada até o ponto do produto
    for i, it in enumerate(items):
        pt = points[i] if i < len(points) and points[i] else None
        col = i % 2
        if pt:
            tx, ty = px + pt[0] * p.width / 1000, py + pt[1] * p.height / 1000
        else:
            tx, ty = px + p.width * (0.3 if col == 0 else 0.7), py + p.height * (0.25 if i < 2 else 0.75)
        sx = M + col * (w + 30) + w // 2
        sy = top_end if i < 2 else area_bottom + 40
        c.draw.line([(sx, sy), (tx, ty)], fill=accent, width=4)
        c.draw.ellipse([tx - 11, ty - 11, tx + 11, ty + 11], fill=WHITE, outline=accent, width=5)
    return None


def layout_acompanha(c, spec, prod, accent):
    y = draw_title(c, spec["title"], M, M + 6, S - 2 * M, accent, size=84, max_lines=2)
    y = draw_support(c, spec.get("support"), M, y + 4, S - 2 * M, size=32, max_lines=1)
    parts = spec.get("parts") or []
    items = spec.get("items", [])
    if parts:
        n = len(parts)
        cols = 2 if n <= 4 else 3
        rows = (n + cols - 1) // cols
        gw = (S - 2 * M - (cols - 1) * 26) // cols
        gh = min(820 if rows == 1 else 520, (S - y - 70 - (rows - 1) * 26) // rows)
        for i, part in enumerate(parts):
            r, k = divmod(i, cols)
            x0 = M + k * (gw + 26)
            y0 = y + 30 + r * (gh + 26)
            card(c, (x0, y0, x0 + gw, y0 + gh), radius=30)
            img = Image.open(part["png"]).convert("RGBA")
            f, lines, s = fit(part.get("label", ""), "Bold", 30, 22, gw - 50, 2)
            text_h = len(lines) * int(s * 1.25) + 30
            im = fit_img(img, gw - 70, gh - text_h - 60)
            ix, iy = x0 + (gw - im.width) // 2, y0 + 30 + (gh - text_h - 60 - im.height) // 2
            c.img.alpha_composite(im, (ix, iy))
            c.draw = ImageDraw.Draw(c.img)
            q = f"{part.get('qty', 1)}x"
            icon_r = 34
            c.draw.ellipse([x0 + 18, y0 + 18, x0 + 18 + 2 * icon_r, y0 + 18 + 2 * icon_r], fill=accent)
            fq = font("Black", 30)
            c.text((x0 + 18 + icon_r - fq.getlength(q) / 2, y0 + 18 + icon_r - 19), q, fq, WHITE, check=False)
            ty = y0 + gh - text_h + 6
            for ln in lines:
                c.text((x0 + (gw - f.getlength(ln)) / 2, ty), ln, f, INK)
                ty += int(s * 1.25)
    else:
        p = fit_img(prod, int(S * 0.42), int(S * 0.6))
        place_product(c, p, S - p.width - M, (S - p.height) // 2 + 60)
        yy = y + 30
        for it in items[:5]:
            f, lines, s = fit(it.get("text", ""), "Bold", 32, 24, 520, 2)
            h = max(84, len(lines) * int(s * 1.25) + 36)
            card(c, (M, yy, M + 620, yy + h), radius=24)
            icon(c, it.get("icon", "box"), M + 46, yy + h // 2, 26, accent)
            ty = yy + (h - len(lines) * int(s * 1.25)) // 2
            for ln in lines:
                c.text((M + 92, ty), ln, f, INK)
                ty += int(s * 1.25)
            yy += h + 16


def arrow(c, a, b, accent):
    c.draw.line([a, b], fill=accent, width=5)
    for p, q in ((a, b), (b, a)):
        dx, dy = q[0] - p[0], q[1] - p[1]
        ln = max((dx * dx + dy * dy) ** 0.5, 1)
        ux, uy = dx / ln, dy / ln
        c.draw.polygon([p, (p[0] + ux * 26 - uy * 13, p[1] + uy * 26 + ux * 13), (p[0] + ux * 26 + uy * 13, p[1] + uy * 26 - ux * 13)], fill=accent)


def tag(c, center, text, accent):
    f = font("ExtraBold", 40)
    w = f.getlength(text) + 44
    x, y = center[0] - w / 2, center[1] - 34
    card(c, (x, y, x + w, y + 68), radius=34, fill=accent + (255,))
    c.text((x + 22, y + 11), text, f, WHITE)


def layout_medidas(c, spec, prod, accent):
    y = draw_title(c, spec["title"], M, M + 6, S - 2 * M, accent, size=84, max_lines=2)
    items = spec.get("items", [])
    m = dict(spec.get("measures") or {})
    # cotas só quando o formato do recorte bate com as medidas (produto inclinado na foto engana): senão, só os fatos
    m["cotas"] = bool(m.get("altura") and m.get("largura") and shape_matches(prod, m["altura"], m["largura"]))
    chips = [it for it in items if it.get("key") not in ("altura", "largura")] if m["cotas"] else items
    chips_h = 100 if chips else 0
    py = y + 60
    p = fit_img(prod, int(S * 0.56), S - py - chips_h - M - (170 if m["cotas"] else 40))
    px = (S - p.width) // 2 - (40 if m["cotas"] else 0)
    place_product(c, p, px, py)
    if m.get("cotas"):
        if m.get("altura"):
            x = px + p.width + 60
            arrow(c, (x, py), (x, py + p.height), accent)
            tag(c, (x + 90, py + p.height // 2), m["altura"], accent)
        if m.get("largura"):
            yy = py + p.height + 50
            arrow(c, (px, yy), (px + p.width, yy), accent)
            tag(c, (px + p.width // 2, yy + 56), m["largura"], accent)
    x = M
    for it in chips[:4]:
        label = f"{it.get('text', '')}: {it.get('detail', '')}".strip(": ")
        f = font("Bold", 30)
        w = int(f.getlength(label)) + 110
        if x + w > S - M:
            break
        card(c, (x, S - M - 84, x + w, S - M - 6), radius=39)
        icon(c, it.get("icon", "ruler"), x + 42, S - M - 45, 25, accent)
        c.text((x + 80, S - M - 64), label, f, INK)
        x += w + 16


def number(text):
    import re
    found = re.search(r"\d+(?:[.,]\d+)?", str(text))
    return float(found.group(0).replace(",", ".")) if found else None


def shape_matches(prod, altura, largura):
    import math
    a, l = number(altura), number(largura)
    if not a or not l:
        return False
    return abs(math.log((prod.height / max(prod.width, 1)) / (a / l))) < 0.35


def layout_duvidas(c, spec, prod, accent):
    col = 640
    y = draw_title(c, spec["title"], M, M + 6, S - 2 * M, accent, size=84, max_lines=2)
    y = draw_support(c, spec.get("support"), M, y + 4, S - 2 * M, size=32, max_lines=1)
    p = fit_img(prod, int(S * 0.38), S - y - 120)
    place_product(c, p, S - p.width - M + 20, y + 40 + (S - y - 120 - p.height) // 2)
    items = spec.get("items", [])[:4]
    avail = S - y - 60 - 16 * (len(items) - 1)
    h = min(200, avail // max(len(items), 1))
    yy = y + 30
    for it in items:
        card(c, (M, yy, M + col, yy + h - 10), radius=26)
        icon(c, it.get("icon", "help"), M + 52, yy + (h - 10) // 2, 30, accent)
        f1, l1, s1 = fit(it.get("text", ""), "SemiBold", 28, 22, col - 140, 1)
        f2, l2, s2 = fit(it.get("detail", ""), "ExtraBold", 38, 26, col - 140, 2)
        block = s1 * 1.3 + len(l2) * s2 * 1.2
        ty = yy + (h - 10 - block) / 2
        for ln in l1:
            c.text((M + 104, ty), ln, f1, INK2)
            ty += s1 * 1.3
        for ln in l2:
            c.text((M + 104, ty), ln, f2, INK)
            ty += s2 * 1.2
        yy += h + 6


def layout_sintese(c, spec, prod, accent):
    y = draw_title(c, spec["title"], M, M + 6, S - 2 * M, accent, size=88, max_lines=2, align="center")
    y = draw_support(c, spec.get("support"), M, y + 4, S - 2 * M, size=32, max_lines=1, align="center")
    items = spec.get("items", [])[:4]
    band_h = 230 if items else 0
    p = fit_img(prod, int(S * 0.72), S - y - band_h - 80)
    place_product(c, p, (S - p.width) // 2, y + 20 + (S - y - band_h - 60 - p.height) // 2)
    if items:
        top = S - band_h
        c.draw.rectangle([0, top, S, S], fill=accent)
        w = (S - 2 * M) // len(items)
        for i, it in enumerate(items):
            x = M + i * w
            if i:
                c.draw.line([(x, top + 40), (x, S - 40)], fill=mix(accent, WHITE, 0.4), width=2)
            f1, l1, s1 = fit(it.get("text", ""), "Black", 54, 30, w - 30, 1)
            f2, l2, s2 = fit(it.get("detail", ""), "SemiBold", 26, 20, w - 30, 2)
            ty = top + 50
            for ln in l1:
                c.text((x + (w - f1.getlength(ln)) / 2, ty), ln, f1, WHITE)
                ty += int(s1 * 1.15)
            for ln in l2:
                c.text((x + (w - f2.getlength(ln)) / 2, ty + 6), ln, f2, WHITE)
                ty += int(s2 * 1.25)


LAYOUTS = {"diferencial": layout_diferencial, "beneficio": layout_beneficio, "acompanha": layout_acompanha,
           "medidas": layout_medidas, "duvidas": layout_duvidas, "sintese": layout_sintese}


# ---------- conferência da arte desenhada

def review(c):
    for bb, color, s in c.texts:
        x0, y0, x1, y1 = bb
        if x0 < M - 24 or y0 < M - 24 or x1 > S - M + 24 or y1 > S - 10:
            PROBLEMS.append(f"texto fora da margem segura: \"{s[:30]}\"")
        if c.product_mask is not None:
            area = c.product_mask.crop((int(x0), int(y0), int(x1), int(y1)))
            hist = area.histogram()
            covered = sum(hist[128:])
            total = max((int(x1) - int(x0)) * (int(y1) - int(y0)), 1)
            if covered / total > 0.06:
                PROBLEMS.append(f"texto sobre o produto: \"{s[:30]}\"")
        region = c.img.crop((int(x0), int(y0), int(x1), int(y1))).convert("RGB").resize((8, 8))
        px = [region.getpixel((i, j)) for j in range(8) for i in range(8)]
        # cor de fundo = a mais distante da cor do texto entre as amostras
        if px:
            bg = max(px, key=lambda p: abs(lum(p) - lum(color)))
            if contrast(bg, color) < 3.0:
                PROBLEMS.append(f"contraste baixo: \"{s[:30]}\"")


def overlaps(c):
    boxes = [(bb, s) for bb, _, s in c.texts]
    for i in range(len(boxes)):
        for j in range(i + 1, len(boxes)):
            a, b = boxes[i][0], boxes[j][0]
            if a[0] < b[2] - 4 and b[0] < a[2] - 4 and a[1] < b[3] - 4 and b[1] < a[3] - 4:
                PROBLEMS.append(f"textos sobrepostos: \"{boxes[i][1][:20]}\" e \"{boxes[j][1][:20]}\"")


def cmd_art(spec_path, out):
    spec = json.load(open(spec_path, encoding="utf-8"))
    prod = Image.open(spec["product"]).convert("RGBA")
    accent = tuple(spec["accent"]) if spec.get("accent") else accent_of(prod)
    c = Canvas(backdrop(spec, accent))
    LAYOUTS.get(spec.get("kind"), layout_diferencial)(c, spec, prod, accent)
    band(c, accent)
    review(c)
    overlaps(c)
    c.img.convert("RGB").save(out, "JPEG", quality=91, optimize=True)
    print(json.dumps({"accent": list(accent), "problems": sorted(set(PROBLEMS))}, ensure_ascii=False))


def cmd_compose(spec_path, out):
    """Kit: recortes lado a lado; 'scale' = tamanho relativo real (maior medida), 'qty' = quantidade."""
    spec = json.load(open(spec_path, encoding="utf-8"))
    parts = []
    biggest = max(p.get("scale") or 1 for p in spec["parts"])
    for p in spec["parts"]:
        img = Image.open(p["path"]).convert("RGBA")
        rel = max((p.get("scale") or biggest) / biggest, 0.28)
        h = int(900 * rel)
        img = img.resize((max(1, int(img.width * h / img.height)), h), Image.LANCZOS)
        parts.append((img, max(1, int(p.get("qty") or 1))))
    gap = 60
    widths = [img.width + (min(q, 3) - 1) * int(img.width * 0.35) for img, q in parts]
    W = sum(widths) + gap * (len(parts) - 1)
    H = max(img.height for img, _ in parts) + 40
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    x = 0
    for (img, q), w in zip(parts, widths):
        for i in range(min(q, 3) - 1, -1, -1):
            canvas.alpha_composite(img, (x + i * int(img.width * 0.35), H - img.height - 20 - i * 12))
        if q > 3:
            ImageDraw.Draw(canvas).text((x, 0), f"{q}x", font=font("Black", 60), fill=INK)
        x += w + gap
    canvas.crop(canvas.getbbox() or (0, 0, W, H)).save(out, "PNG")


if __name__ == "__main__":
    cmd, *args = sys.argv[1:]
    {"compose": cmd_compose, "art": cmd_art}[cmd](*args)
