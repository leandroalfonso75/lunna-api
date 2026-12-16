#!/usr/bin/env python3
"""Artes v3 do "Criar Produto com IA" (29/11/2026): o visual das galerias de referência do dono, desenhado por código.

  render SPEC.json OUT.jpg   uma página 1200x1200 a partir do projeto do diretor de arte (JSON) + recortes reais
  palette PRODUCT.png        paleta da galeria tirada do produto (fundo em degradê, destaque, tinta)

O produto é sempre o recorte REAL; o texto é sempre desenhado aqui (nunca pela IA de imagem). Identidade única na
galeria: a mesma paleta (derivada do produto), a mesma tipografia (Montserrat, geométrica), os mesmos cartões.
Moldes: hero, cards, callouts, zoom, numbers, compare, measures, whats_in. Depois de desenhar, confere: texto que não
coube, texto sobre o produto, fora da margem segura, textos sobrepostos -> "problems".
"""
import colorsys
import json
import math
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1200
M = 72
FONT = "/usr/share/fonts/truetype/montserrat/Montserrat-{}.ttf"
ICON_FONT = "/usr/share/fonts/truetype/material-design-icons-iconfont/MaterialIcons-Regular.ttf"
ICONS = {"check": 0xe5ca, "bolt": 0xea0b, "thermostat": 0xf076, "air": 0xefd8, "ruler": 0xe41c, "box": 0xe1a1,
         "help": 0xe887, "power": 0xe63c, "timer": 0xe425, "drop": 0xe798, "spa": 0xeb4c, "brush": 0xe3ae,
         "star": 0xe838, "heart": 0xe87d, "settings": 0xe8b8, "rotate": 0xe863, "shield": 0xe9e0, "eco": 0xea35,
         "palette": 0xe40a, "home": 0xe88a, "face": 0xe87c, "swap": 0xe8d5, "light": 0xe0f0, "tune": 0xe429,
         "speed": 0xe9e4, "weight": 0xeb5f, "build": 0xe869}
WHITE = (255, 255, 255)
PROBLEMS = []
_f = {}


def font(w, s):
    k = (w, s)
    if k not in _f:
        try:
            _f[k] = ImageFont.truetype(FONT.format(w), s)
        except OSError:
            _f[k] = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", s)
    return _f[k]


# ---------------- paleta

def palette_of(img):
    small = img.convert("RGBA").copy()
    small.thumbnail((120, 120))
    px = small.load()
    hues, lights = {}, []
    for y in range(small.height):
        for x in range(small.width):
            r, g, b, a = px[x, y]
            if a < 200:
                continue
            h, l, s = colorsys.rgb_to_hls(r / 255, g / 255, b / 255)
            lights.append(l)
            if s > 0.30 and 0.15 < l < 0.88:
                k = round(h * 36) % 36
                hues[k] = hues.get(k, 0) + s
    total = max(len(lights), 1)
    if hues and max(hues.values()) > total * 0.04:
        k = max(hues, key=hues.get)
        h = k / 36
        accent = hls(h, 0.42, 0.62)
        bg1, bg2 = hls(h, 0.965, 0.38), hls(h, 0.90, 0.30)
        ink = hls(h, 0.16, 0.18)
    else:
        # produto sem cor dominante (preto, cinza, branco): fundo cinza-pérola; o destaque vem de algum detalhe vivo do
        # produto (ex.: anel vermelho), senão grafite azulado
        accent, bg1, bg2, ink = (52, 70, 100), (246, 246, 248), (226, 228, 233), (28, 30, 36)
        if hues and max(hues.values()) > total * 0.008:
            accent = hls(max(hues, key=hues.get) / 36, 0.44, 0.66)
    return {"accent": accent, "bg1": bg1, "bg2": bg2, "ink": ink, "ink2": mix(ink, (150, 150, 155), 0.55)}


def hls(h, l, s):
    r, g, b = colorsys.hls_to_rgb(h, l, s)
    return (int(r * 255), int(g * 255), int(b * 255))


def mix(a, b, t):
    return tuple(int(a[i] * (1 - t) + b[i] * t) for i in range(3))


def tup(c):
    return tuple(c) if c else None


# ---------------- texto

def wrap(text, f, width):
    out, cur = [], ""
    for w in str(text).split():
        t = (cur + " " + w).strip()
        if f.getlength(t) <= width:
            cur = t
        else:
            if cur:
                out.append(cur)
            cur = w
    if cur:
        out.append(cur)
    return out


def fit(text, weight, size, min_size, width, max_lines):
    s = size
    while s >= min_size:
        f = font(weight, s)
        ls = wrap(text, f, width)
        if len(ls) <= max_lines and all(f.getlength(x) <= width for x in ls):
            return f, ls, s
        s -= 2
    f = font(weight, min_size)
    ls = wrap(text, f, width)
    if len(ls) > max_lines:
        PROBLEMS.append(f"texto não coube: \"{str(text)[:40]}\"")
    return f, ls[:max_lines], min_size


class C:
    def __init__(self, spec):
        self.spec = spec
        self.p = spec["palette"]
        self.style = spec.get("style") or "classico"
        self.img = background(self.p, self.style)
        self.d = ImageDraw.Draw(self.img)
        self.texts = []
        self.mask = Image.new("L", (S, S), 0)

    def refresh(self):
        self.d = ImageDraw.Draw(self.img)

    def text(self, xy, s, f, fill, check=True, spacing=0):
        if spacing:
            x, y = xy
            for ch in s:
                self.d.text((x, y), ch, font=f, fill=fill)
                x += f.getlength(ch) + spacing
            bb = (xy[0], xy[1], x, xy[1] + f.size)
        else:
            self.d.text(xy, s, font=f, fill=fill)
            bb = self.d.textbbox(xy, s, font=f)
        if check:
            self.texts.append((bb, s))
        return bb


# Estilos de arte (14/12/2026, pedido do dono: fugir do molde genérico): mesma identidade (fonte e paleta do produto),
# composição diferente entre as imagens da galeria.
#   classico  — fundo em degradê com luz de estúdio, sobretítulo e cartões (o de antes)
#   faixa     — faixa sólida na cor de destaque no alto, título branco e grande; itens em lista com barra lateral
#   editorial — fundo liso claro, barra grossa de destaque ao lado do título, itens numerados (01, 02…) com fios
#   minimal   — fundo branco, título centralizado, palavra de destaque sublinhada, itens numerados sem caixas
STYLES = ["classico", "faixa", "editorial", "minimal"]
BAND_H = 0.36


def background(p, style="classico"):
    img = Image.new("RGB", (S, S))
    d = ImageDraw.Draw(img)
    if style == "minimal":
        return Image.new("RGBA", (S, S), WHITE + (255,))
    if style == "editorial":
        img = Image.new("RGB", (S, S), mix(p["bg1"], WHITE, 0.55))
        return img.convert("RGBA")
    if style == "faixa":
        img = Image.new("RGB", (S, S), mix(p["bg2"], WHITE, 0.4))
        ImageDraw.Draw(img).rectangle([0, 0, S, int(S * BAND_H)], fill=tup(p["accent"]))
        return img.convert("RGBA")
    for y in range(S):
        t = y / S
        d.line([(0, y), (S, y)], fill=mix(p["bg1"], p["bg2"], t ** 1.4))
    # brilho suave no alto (luz de estúdio)
    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse([S * 0.15, -S * 0.35, S * 1.05, S * 0.55], fill=70)
    glow = glow.filter(ImageFilter.GaussianBlur(160))
    img.paste(Image.new("RGB", (S, S), WHITE), (0, 0), glow)
    return img.convert("RGBA")


def shadow_box(c, box, radius, alpha=40, blur=18, dy=10):
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    x0, y0, x1, y1 = box
    ImageDraw.Draw(sh).rounded_rectangle([x0, y0 + dy, x1, y1 + dy], radius=radius, fill=(30, 25, 20, alpha))
    c.img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(blur)))


def card(c, box, radius=24, fill=WHITE + (255,)):
    shadow_box(c, box, radius)
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(layer).rounded_rectangle(box, radius=radius, fill=fill)
    c.img.alpha_composite(layer)
    c.refresh()


def pill(c, x, y, text, bg, fg, size=24, pad=18, dot=None):
    f = font("SemiBold", size)
    w = f.getlength(text) + 2 * pad + (24 if dot else 0)
    h = size + 22
    card(c, (x, y, x + w, y + h), radius=h // 2, fill=tup(bg) + (255,))
    tx = x + pad
    if dot:
        c.d.ellipse([tx, y + h / 2 - 7, tx + 14, y + h / 2 + 7], fill=dot)
        tx += 24
    c.text((tx, y + 9), text, f, fg)
    return w, h


def icon(c, name, cx, cy, r, bg, fg=WHITE):
    c.d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=bg)
    try:
        f = ImageFont.truetype(ICON_FONT, int(r * 1.2))
    except OSError:
        return
    ch = chr(ICONS.get(name, ICONS["check"]))
    bb = c.d.textbbox((0, 0), ch, font=f)
    c.d.text((cx - (bb[2] - bb[0]) / 2 - bb[0], cy - (bb[3] - bb[1]) / 2 - bb[1]), ch, font=f, fill=fg)


def heading(c, x, y, width, align="left", title_size=70, max_lines=3):
    """Sobretítulo espaçado + título (destaque na 2ª linha ou nas palavras marcadas) + subtítulo; muda com o estilo."""
    sp, p = c.spec, c.p
    if c.style != "classico":
        return heading_styled(c, x, y, width, title_size, max_lines)
    if sp.get("overline"):
        f = font("SemiBold", 24)
        txt = sp["overline"].upper()
        w = sum(f.getlength(ch) + 5 for ch in txt)
        xx = x if align == "left" else x + (width - w) / 2
        c.text((xx, y), txt, f, p["accent"], spacing=5)
        y += 48
    title = sp.get("title", "")
    accent_words = set(str(sp.get("accent") or "").lower().split())
    f, lines, s = fit(title, "Bold", title_size, 44, width, max_lines)
    for i, ln in enumerate(lines):
        words = ln.split()
        line_w = f.getlength(ln)
        xx = x if align == "left" else x + (width - line_w) / 2
        whole_line_accent = sp.get("accent") == "line2" and i == len(lines) - 1 and len(lines) > 1
        for w in words:
            color = p["accent"] if whole_line_accent or w.lower().strip(",.!?:") in accent_words else p["ink"]
            c.text((xx, y), w, f, color)
            xx += f.getlength(w + " ")
        y += int(s * 1.12)
    if sp.get("subtitle"):
        f2, l2, s2 = fit(sp["subtitle"], "Medium", 30, 24, width, 2)
        y += 10
        for ln in l2:
            xx = x if align == "left" else x + (width - f2.getlength(ln)) / 2
            c.text((xx, y), ln, f2, p["ink2"])
            y += int(s2 * 1.35)
    return y


def heading_styled(c, x, y, width, title_size, max_lines):
    sp, p, st = c.spec, c.p, c.style
    title = sp.get("title", "")
    accent_words = set(str(sp.get("accent") or "").lower().split())
    align = "center" if st == "minimal" else "left"
    ink = WHITE if st == "faixa" else p["ink"]
    sub_ink = mix(WHITE, p["accent"], 0.15) if st == "faixa" else p["ink2"]
    weight = "Black" if st == "editorial" else ("ExtraBold" if st == "faixa" else "SemiBold")
    tx, tw = x, width
    if st == "editorial":  # barra grossa de destaque ao lado do título, sem sobretítulo
        tx, tw = x + 34, width - 34
    f, lines, s = fit(title, weight, int(title_size * (1.12 if st == "faixa" else 1.0)), 44, tw, max_lines)
    y0 = y
    for i, ln in enumerate(lines):
        words = ln.split()
        line_w = f.getlength(ln)
        xx = tx if align == "left" else tx + (tw - line_w) / 2
        for w in words:
            hit = w.lower().strip(",.!?:") in accent_words or (sp.get("accent") == "line2" and i == len(lines) - 1 and len(lines) > 1)
            color = ink if st in ("faixa", "minimal") or not hit else p["accent"]
            bb = c.text((xx, y), w, f, color)
            if hit and st == "minimal":  # destaque sublinhado, não colorido
                c.d.rectangle([bb[0], bb[3] + 6, bb[2], bb[3] + 12], fill=tup(p["accent"]))
            if hit and st == "faixa":
                c.d.rectangle([bb[0], bb[3] + 4, bb[2], bb[3] + 9], fill=WHITE)
            xx += f.getlength(w + " ")
        y += int(s * 1.1)
    if st == "editorial":
        c.d.rectangle([x, y0 + 6, x + 14, y - 10], fill=tup(p["accent"]))
    if sp.get("subtitle"):
        f2, l2, s2 = fit(sp["subtitle"], "Medium", 30, 24, tw, 2)
        y += 12
        for ln in l2:
            xx = tx if align == "left" else tx + (tw - f2.getlength(ln)) / 2
            c.text((xx, y), ln, f2, sub_ink)
            y += int(s2 * 1.35)
    if st == "faixa":  # o conteúdo começa abaixo da faixa
        y = max(y, int(S * BAND_H) + 10)
    return y


def list_items(c, items, x, y, col, area):
    """Itens sem cartões (faixa, editorial, minimal): número grande ou barra lateral, título e texto, com fios."""
    st, p = c.style, c.p
    meas = []
    for it in items:
        f1, l1, s1 = fit(it.get("title", ""), "Bold", 34, 24, col - 100, 2)
        f2, l2, s2 = fit(it.get("text", ""), "Regular", 25, 19, col - 100, 3) if it.get("text") else (None, [], 0)
        meas.append((f1, l1, s1, f2, l2, s2, 24 + len(l1) * int(s1 * 1.2) + len(l2) * int(s2 * 1.35)))
    gap = 26
    total = sum(m[-1] for m in meas) + gap * (len(meas) - 1)
    yy = y + max(0, (area - total) / 2)
    for n, (it, (f1, l1, s1, f2, l2, s2, h)) in enumerate(zip(items, meas), start=1):
        if st == "faixa":
            c.d.rectangle([x, yy, x + 10, yy + h - 14], fill=tup(p["accent"]))
        else:
            fn = font("Black" if st == "editorial" else "Light", 54)
            c.text((x, yy - 8), f"{n:02d}", fn, p["accent"], check=False)
        ty = yy
        for ln in l1:
            c.text((x + 96, ty), ln, f1, p["ink"])
            ty += int(s1 * 1.2)
        for ln in l2:
            c.text((x + 96, ty), ln, f2, p["ink2"])
            ty += int(s2 * 1.35)
        if n < len(items) and st != "faixa":
            c.d.line([(x + 96, yy + h + gap / 2 - 6), (x + col, yy + h + gap / 2 - 6)], fill=mix(p["ink2"], WHITE, 0.7), width=2)
        yy += h + gap


# ---------------- produto

def load(path):
    return Image.open(path).convert("RGBA")


def fit_img(img, w, h):
    k = min(w / img.width, h / img.height)
    return img.resize((max(1, int(img.width * k)), max(1, int(img.height * k))), Image.LANCZOS)


def place(c, prod, x, y, shadow=True):
    x, y = int(x), int(y)
    if shadow:
        sh = Image.new("L", (S, S), 0)
        d = ImageDraw.Draw(sh)
        cx, base, spread = x + prod.width / 2, y + prod.height, prod.width * 0.78
        d.ellipse([cx - spread / 2, base - prod.height * 0.03, cx + spread / 2, base + prod.height * 0.035], fill=95)
        sh = sh.filter(ImageFilter.GaussianBlur(max(10, prod.width // 22)))
        c.img.paste(Image.new("RGBA", (S, S), tup(c.p["ink"]) + (255,)), (0, 0), sh)
    c.img.alpha_composite(prod, (x, y))
    c.mask.paste(prod.getchannel("A"), (x, y), prod.getchannel("A"))
    c.refresh()
    return (x, y, x + prod.width, y + prod.height)


def badge(c):
    b = c.spec.get("badge")
    if b:
        pill(c, S - M - 10 - font("SemiBold", 26).getlength(b) - 60, M - 20, b, WHITE, c.p["ink"], size=26, dot=c.p["accent"])


def footnote(c):
    t = c.spec.get("footnote")
    if t:
        f = font("Medium", 18)
        c.text((M, S - 40), t, f, c.p["ink2"], check=False)


# ---------------- moldes

def t_hero(c, prod):
    tall = prod.height >= prod.width * 1.15
    if tall:
        y = heading(c, M, M + 20, 560, title_size=74, max_lines=4)
        p = fit_img(prod, 520, S - 2 * M - 20)
        place(c, p, S - M - p.width + 10, (S - p.height) / 2 + 30)
        tags = c.spec.get("tags", [])[:3]
        ty = y + 40
        for t in tags:
            pill(c, M, ty, t, WHITE, c.p["ink"], size=26, dot=c.p["accent"])
            ty += 70
    else:
        y = heading(c, M, M + 20, S - 2 * M, title_size=74, max_lines=2)
        tags = c.spec.get("tags", [])[:3]
        p = fit_img(prod, S - 2 * M, S - y - (130 if tags else 60))
        place(c, p, (S - p.width) / 2, y + 30)
        x = M
        for t in tags:
            w, _ = pill(c, x, S - M - 60, t, WHITE, c.p["ink"], size=26, dot=c.p["accent"])
            x += w + 14


def t_cards(c, prod):
    items = c.spec.get("items", [])[:4]
    y = heading(c, M, M + 20, S - 2 * M, title_size=62, max_lines=2)
    col = 560
    area = S - M - y - 30
    p = fit_img(prod, S - 2 * M - col - 20, area)
    flip = bool(c.spec.get("flip"))
    place(c, p, (M - 20) if flip else (S - M - p.width + 20), y + 30 + (area - p.height) / 2)
    if c.style != "classico":
        list_items(c, items, (S - M - col) if flip else M, y + 30, col, area)
        return
    gap = 20
    meas = []
    for it in items:
        f1, l1, s1 = fit(it.get("title", ""), "SemiBold", 32, 24, col - 120, 2)
        f2, l2, s2 = fit(it.get("text", ""), "Regular", 25, 19, col - 120, 3) if it.get("text") else (None, [], 0)
        meas.append((f1, l1, s1, f2, l2, s2, 48 + len(l1) * int(s1 * 1.2) + len(l2) * int(s2 * 1.35)))
    total = sum(m[-1] for m in meas) + gap * (len(meas) - 1)
    extra = max(0, min(40, (area - total) / max(len(meas), 1) - 0))
    yy = y + 30 + max(0, (area - total - extra * len(meas)) / 2)
    for it, (f1, l1, s1, f2, l2, s2, h) in zip(items, meas):
        h = h + extra
        card(c, (M, yy, M + col, yy + h))
        icon(c, it.get("icon") or "check", M + 52, yy + h / 2, 28, c.p["accent"])
        block = len(l1) * int(s1 * 1.2) + len(l2) * int(s2 * 1.35)
        ty = yy + (h - block) / 2
        for ln in l1:
            c.text((M + 102, ty), ln, f1, c.p["ink"])
            ty += int(s1 * 1.2)
        for ln in l2:
            c.text((M + 102, ty), ln, f2, c.p["ink2"])
            ty += int(s2 * 1.35)
        yy += h + gap


def t_callouts(c, prod):
    y = heading(c, M, M + 20, S - 2 * M, title_size=62, max_lines=2)
    items = c.spec.get("callouts", [])[:4]
    cw = 310
    p = fit_img(prod, S - 2 * (cw + M) + 160, S - y - M - 30)
    px, py = (S - p.width) / 2, y + 30 + (S - y - M - 30 - p.height) / 2
    box = place(c, p, px, py)
    left = [i for i, it in enumerate(items) if (it.get("point") or [500])[0] < 500]
    right = [i for i in range(len(items)) if i not in left]
    if not left and len(right) > 2:
        left, right = right[:len(right) // 2], right[len(right) // 2:]
    for side, idxs in (("L", left), ("R", right)):
        n = len(idxs)
        slot = (S - y - M - 30) / max(n, 1)
        for k, i in enumerate(sorted(idxs, key=lambda j: (items[j].get("point") or [0, 500])[1])):
            it = items[i]
            f1, l1, s1 = fit(it.get("title", ""), "SemiBold", 30, 22, cw - 40, 2)
            f2, l2, s2 = fit(it.get("text", ""), "Regular", 24, 18, cw - 40, 4) if it.get("text") else (None, [], 0)
            h = 36 + len(l1) * int(s1 * 1.2) + len(l2) * int(s2 * 1.35)
            cy = y + 30 + k * slot + (slot - h) / 2
            x = M if side == "L" else S - M - cw
            card(c, (x, cy, x + cw, cy + h), radius=20)
            ty = cy + 18
            for ln in l1:
                c.text((x + 20, ty), ln, f1, c.p["accent"])
                ty += int(s1 * 1.2)
            for ln in l2:
                c.text((x + 20, ty), ln, f2, c.p["ink2"])
                ty += int(s2 * 1.35)
            pt = it.get("point") or [300 if side == "L" else 700, 500]
            tx, ty2 = snap(p, pt)
            tx, ty2 = box[0] + tx, box[1] + ty2
            sx, sy = (x + cw, cy + h / 2) if side == "L" else (x, cy + h / 2)
            c.d.line([(sx, sy), (tx, ty2)], fill=c.p["ink2"], width=2)
            c.d.ellipse([tx - 9, ty2 - 9, tx + 9, ty2 + 9], fill=c.p["accent"], outline=WHITE, width=3)


def snap(p, pt):
    """Ponto (0-1000) -> pixel do produto mais próximo que é produto de verdade (alfa alto)."""
    x, y = int(pt[0] * p.width / 1000), int(pt[1] * p.height / 1000)
    a = p.getchannel("A")
    x, y = min(max(x, 0), p.width - 1), min(max(y, 0), p.height - 1)
    if a.getpixel((x, y)) > 128:
        return x, y
    best, dist = (x, y), None
    step = max(2, min(p.width, p.height) // 80)
    for r in range(step, max(p.width, p.height), step):
        for dx in range(-r, r + 1, step):
            for dy in (-r, r):
                for (xx, yy) in ((x + dx, y + dy), (x + dy, y + dx)):
                    if 0 <= xx < p.width and 0 <= yy < p.height and a.getpixel((xx, yy)) > 128:
                        d = (xx - x) ** 2 + (yy - y) ** 2
                        if dist is None or d < dist:
                            best, dist = (xx, yy), d
        if dist is not None:
            return best
    return best


def zoom_circle(c, prod, box01, cx, cy, r, prod_box):
    """Lupa: recorte ampliado de uma parte REAL do produto."""
    x0, y0, x1, y1 = [v / 1000 for v in box01]
    W, H = prod.width, prod.height
    bx0, by0, bx1, by1 = x0 * W, y0 * H, x1 * W, y1 * H
    side = max(bx1 - bx0, by1 - by0, min(W, H) * 0.30, 2 * r / 2.4)
    mx, my = (bx0 + bx1) / 2, (by0 + by1) / 2
    crop = prod.crop((int(mx - side / 2), int(my - side / 2), int(mx + side / 2), int(my + side / 2))).resize((2 * r, 2 * r), Image.LANCZOS)
    disc = Image.new("RGBA", (2 * r, 2 * r), tup(c.p["bg1"]) + (255,))
    disc.alpha_composite(crop)
    m = Image.new("L", (2 * r, 2 * r), 0)
    ImageDraw.Draw(m).ellipse([0, 0, 2 * r, 2 * r], fill=255)
    shadow_box(c, (cx - r, cy - r, cx + r, cy + r), r, alpha=55, blur=20, dy=12)
    c.d.ellipse([cx - r - 8, cy - r - 8, cx + r + 8, cy + r + 8], fill=WHITE)
    c.img.paste(disc, (int(cx - r), int(cy - r)), m)
    c.refresh()
    if prod_box:
        tx, ty = prod_box[0] + mx / W * (prod_box[2] - prod_box[0]), prod_box[1] + my / H * (prod_box[3] - prod_box[1])
        c.d.line([(tx, ty), (cx - r * 0.7 if cx > tx else cx + r * 0.7, cy)], fill=c.p["accent"], width=2)
        c.d.ellipse([tx - 7, ty - 7, tx + 7, ty + 7], fill=c.p["accent"])


def t_zoom(c, prod):
    y = heading(c, M, M + 20, S - 2 * M, title_size=62, max_lines=2)
    zooms = [z for z in c.spec.get("zooms", []) if z.get("box")][:2]
    p = fit_img(prod, 520, S - y - M - 20)
    pbox = place(c, p, M + 20, y + 20 + (S - y - M - 20 - p.height) / 2)
    r = 150
    slot = (S - y - M) / max(len(zooms), 1)
    for k, z in enumerate(zooms):
        cx, cy = S - M - 300 + r, y + k * slot + slot / 2 - 40
        zoom_circle(c, prod, z["box"], cx, cy, r, pbox)
        f1, l1, s1 = fit(z.get("title", ""), "SemiBold", 32, 24, 330, 2)
        f2, l2, s2 = fit(z.get("text", ""), "Regular", 25, 19, 330, 3) if z.get("text") else (None, [], 0)
        ty = cy + r + 22
        for ln in l1:
            c.text((cx - r - 10, ty), ln, f1, c.p["accent"])
            ty += int(s1 * 1.2)
        for ln in l2:
            c.text((cx - r - 10, ty), ln, f2, c.p["ink2"])
            ty += int(s2 * 1.35)


def number_grid(c, nums, x, y, w, h, cols):
    rows = math.ceil(len(nums) / cols)
    gap = 18
    cw = (w - gap * (cols - 1)) / cols
    ch = min(150, (h - gap * (rows - 1)) / max(rows, 1))
    for i, n in enumerate(nums):
        r, k = divmod(i, cols)
        bx, by = x + k * (cw + gap), y + r * (ch + gap)
        card(c, (bx, by, bx + cw, by + ch), radius=22)
        f1, l1, s1 = fit(n.get("value", ""), "Bold", 50, 30, cw - 40, 1)
        f2, l2, s2 = fit(n.get("label", ""), "Regular", 22, 17, cw - 40, 2)
        block = s1 * 1.1 + len(l2) * s2 * 1.3
        ty = by + (ch - block) / 2
        for ln in l1:
            c.text((bx + 24, ty), ln, f1, c.p["ink"])
            ty += s1 * 1.12
        for ln in l2:
            c.text((bx + 24, ty), ln, f2, c.p["ink2"])
            ty += s2 * 1.3


def t_numbers(c, prod):
    nums = c.spec.get("numbers", [])[:6]
    y = heading(c, M, M + 20, S - 2 * M, title_size=62, max_lines=2)
    cols = 3 if len(nums) in (3, 6) else 2
    rows = math.ceil(len(nums) / cols)
    grid_h = rows * 150 + (rows - 1) * 18
    p = fit_img(prod, S - 2 * M, S - y - grid_h - M - 70)
    place(c, p, (S - p.width) / 2, y + 30)
    number_grid(c, nums, M, S - M - grid_h, S - 2 * M, grid_h, cols)


def t_compare(c, prod):
    y = heading(c, M, M + 20, S - 2 * M, align="center", title_size=60, max_lines=2)
    cols = c.spec.get("compare", [])[:3]
    if not cols:
        return t_hero(c, prod)
    gap = 22
    cw = (S - 2 * M - gap * (len(cols) - 1)) / len(cols)
    top, bottom = y + 30, S - M
    for i, col in enumerate(cols):
        x = M + i * (cw + gap)
        card(c, (x, top, x + cw, bottom), radius=26)
        name = col.get("name", "")
        f = font("SemiBold", 24)
        pw = f.getlength(name) + 40
        pill(c, x + (cw - pw) / 2, top + 22, name, c.p["accent"], WHITE, size=24, pad=20)
        bullets = col.get("items", [])[:3]
        bh = len(bullets) * 44
        img = load(col["png"])
        p = fit_img(img, cw - 60, bottom - top - 120 - bh - 30)
        place(c, p, x + (cw - p.width) / 2, top + 90 + (bottom - top - 120 - bh - 30 - p.height) / 2, shadow=False)
        ty = bottom - 30 - bh
        for b in bullets:
            fb, lb, sb = fit(b, "Medium", 22, 17, cw - 60, 1)
            c.d.ellipse([x + 26, ty + 11, x + 36, ty + 21], fill=c.p["accent"])
            c.text((x + 46, ty), lb[0] if lb else "", fb, c.p["ink"])
            ty += 44


def t_measures(c, prod):
    y = heading(c, M, M + 20, S - 2 * M, title_size=62, max_lines=2)
    m = c.spec.get("measure") or {}
    nums = c.spec.get("numbers", [])[:3]
    grid_h = 150 if nums else 0
    img = straighten(prod)
    horiz = (m.get("orientation") or ("h" if img.width >= img.height else "v")) == "h"
    if horiz and img.height > img.width:
        img = img.rotate(90, expand=True)
    if not horiz and img.width > img.height:
        img = img.rotate(90, expand=True)
    area_top, area_bottom = y + 70, S - M - grid_h - 40
    if horiz:
        p = fit_img(img, S - 2 * M - 40, area_bottom - area_top - 80)
        box = place(c, p, (S - p.width) / 2, area_top + 70 + (area_bottom - area_top - 70 - p.height) / 2)
        ly = box[1] - 40
        ruler(c, (box[0], ly), (box[2], ly), m.get("value", ""), True)
    else:
        p = fit_img(img, S - 2 * M - 300, area_bottom - area_top)
        box = place(c, p, (S - p.width) / 2 - 80, area_top + (area_bottom - area_top - p.height) / 2)
        lx = box[2] + 60
        ruler(c, (lx, box[1]), (lx, box[3]), m.get("value", ""), False)
    if nums:
        number_grid(c, nums, M, S - M - grid_h, S - 2 * M, grid_h, len(nums))


def straighten(prod):
    """Gira o recorte para o eixo mais comprido ficar reto (a régua passa a medir o produto, não a diagonal)."""
    small = prod.getchannel("A").copy()
    small.thumbnail((200, 200))
    px = small.load()
    pts = [(x, y) for y in range(small.height) for x in range(small.width) if px[x, y] > 128]
    if len(pts) < 50:
        return prod
    mx = sum(p[0] for p in pts) / len(pts)
    my = sum(p[1] for p in pts) / len(pts)
    sxx = sum((p[0] - mx) ** 2 for p in pts)
    syy = sum((p[1] - my) ** 2 for p in pts)
    sxy = sum((p[0] - mx) * (p[1] - my) for p in pts)
    ang = 0.5 * math.degrees(math.atan2(2 * sxy, sxx - syy))  # eixo principal, em graus
    if abs(ang) < 8 or abs(abs(ang) - 90) < 8:
        return prod
    out = prod.rotate(ang, expand=True, resample=Image.BICUBIC)
    return out.crop(out.getchannel("A").point(lambda v: 255 if v > 20 else 0).getbbox() or (0, 0, out.width, out.height))


def ruler(c, a, b, label, horiz):
    col = c.p["accent"]
    c.d.line([a, b], fill=col, width=4)
    for p in (a, b):
        if horiz:
            c.d.line([(p[0], p[1] - 16), (p[0], p[1] + 16)], fill=col, width=4)
        else:
            c.d.line([(p[0] - 16, p[1]), (p[0] + 16, p[1])], fill=col, width=4)
    f = font("Bold", 38)
    w = f.getlength(label) + 44
    if horiz:
        x, y = (a[0] + b[0]) / 2 - w / 2, a[1] - 66
    else:
        x, y = a[0] + 26, (a[1] + b[1]) / 2 - 30
    card(c, (x, y, x + w, y + 60), radius=30)
    c.text((x + 22, y + 9), label, f, c.p["ink"])


def t_whats_in(c, prod):
    parts = c.spec.get("parts", [])
    items = c.spec.get("items", [])
    if not parts:
        return t_cards(c, prod)
    y = heading(c, M, M + 20, S - 2 * M, title_size=62, max_lines=2)
    n = len(parts)
    cols = 2 if n <= 4 else 3
    rows = math.ceil(n / cols)
    gap = 22
    cw = (S - 2 * M - gap * (cols - 1)) / cols
    chh = (S - M - y - 30 - gap * (rows - 1)) / rows
    for i, part in enumerate(parts):
        r, k = divmod(i, cols)
        x, yy = M + k * (cw + gap), y + 30 + r * (chh + gap)
        card(c, (x, yy, x + cw, yy + chh), radius=26)
        label = (items[i].get("title") if i < len(items) else None) or part.get("label", "")
        f, ls, s = fit(label, "SemiBold", 28, 20, cw - 50, 2)
        th = len(ls) * int(s * 1.25) + 34
        p = fit_img(load(part["png"]), cw - 70, chh - th - 70)
        place(c, p, x + (cw - p.width) / 2, yy + 40 + (chh - th - 70 - p.height) / 2, shadow=False)
        q = f"{part.get('qty', 1)}x"
        icon_r = 30
        c.d.ellipse([x + 20, yy + 20, x + 20 + 2 * icon_r, yy + 20 + 2 * icon_r], fill=c.p["accent"])
        fq = font("Bold", 26)
        c.text((x + 20 + icon_r - fq.getlength(q) / 2, yy + 20 + icon_r - 16), q, fq, WHITE, check=False)
        ty = yy + chh - th + 8
        for ln in ls:
            c.text((x + (cw - f.getlength(ln)) / 2, ty), ln, f, c.p["ink"])
            ty += int(s * 1.25)


def cover(img, w, h):
    k = max(w / img.width, h / img.height)
    img = img.resize((int(img.width * k) + 1, int(img.height * k) + 1), Image.LANCZOS)
    x, y = (img.width - w) // 2, (img.height - h) // 3
    return img.crop((x, y, x + w, y + h))


def t_person(c, prod):
    sp = c.spec
    photo = load(sp["photo"]).convert("RGB")
    kind = sp.get("person_kind", "uso")
    if kind == "antes_depois":
        # foto dividida ao meio (sem / com o produto), rótulos desenhados aqui
        top = 0
        c.img.paste(cover(photo, S, S).convert("RGBA"), (0, 0))
        c.refresh()
        c.d.line([(S // 2, 0), (S // 2, S)], fill=WHITE, width=5)
        labels = sp.get("labels") or ["Sem", "Com"]
        for i, lab in enumerate(labels[:2]):
            f = font("SemiBold", 28)
            w = f.getlength(lab) + 48
            x = (S // 4 if i == 0 else 3 * S // 4) - w / 2
            pill(c, x, M - 30, lab, WHITE, c.p["ink"], size=28, pad=24)
        if sp.get("title"):
            band_h = 230
            veil = Image.new("RGBA", (S, band_h), (0, 0, 0, 0))
            d = ImageDraw.Draw(veil)
            for yy in range(band_h):
                d.line([(0, yy), (S, yy)], fill=tup(c.p["bg1"]) + (int(235 * yy / band_h),))
            c.img.alpha_composite(veil, (0, S - band_h))
            c.refresh()
            f, ls, s2 = fit(sp["title"], "Bold", 54, 36, S - 2 * M - 260, 2)
            ty = S - 40 - len(ls) * int(s2 * 1.1) - 30
            for ln in ls:
                c.text((M, ty), ln, f, c.p["ink"])
                ty += int(s2 * 1.1)
        p = fit_img(prod, 200, 300)
        place(c, p, S - M - p.width, S - M - p.height - 30, shadow=False)
    else:
        # pessoa usando o produto: foto à direita, texto à esquerda sobre a paleta do produto
        pw = 700
        c.img.paste(cover(photo, pw, S).convert("RGBA"), (S - pw, 0))
        fade = Image.new("RGBA", (260, S), (0, 0, 0, 0))
        d = ImageDraw.Draw(fade)
        for xx in range(260):
            d.line([(xx, 0), (xx, S)], fill=tup(c.p["bg1"]) + (int(255 * (1 - xx / 260) ** 1.6),))
        c.img.alpha_composite(fade, (S - pw, 0))
        c.refresh()
        y = heading(c, M, M + 20, S - pw - M - 20, title_size=62, max_lines=4)
        tags = sp.get("tags", [])[:3]
        ty = y + 30
        for t in tags:
            pill(c, M, ty, t, WHITE, c.p["ink"], size=24, dot=c.p["accent"])
            ty += 64
        if sp.get("inset", True):
            p = fit_img(prod, S - pw - M - 40, S - ty - M - 60)
            if p.height > 140:
                place(c, p, M + (S - pw - M - 40 - p.width) / 2, S - M - p.height - 30)
    f = font("Medium", 18)
    txt = sp.get("ilustrativa") or "Imagem ilustrativa"
    w = f.getlength(txt) + 24
    card(c, (S - w - 24, S - 52, S - 24, S - 22), radius=15, fill=(255, 255, 255, 215))
    c.text((S - w - 12, S - 49), txt, f, c.p["ink2"], check=False)


TEMPLATES = {"person": t_person, "hero": t_hero, "cards": t_cards, "callouts": t_callouts, "zoom": t_zoom, "numbers": t_numbers,
             "compare": t_compare, "measures": t_measures, "whats_in": t_whats_in}


# ---------------- conferência

def review(c):
    boxes = c.texts
    for bb, s in boxes:
        x0, y0, x1, y1 = [int(v) for v in bb]
        if x0 < M - 40 or y0 < M - 52 or x1 > S - M + 40 or y1 > S - 24:
            PROBLEMS.append(f"texto fora da margem: \"{s[:30]}\"")
        area = c.mask.crop((x0, y0, max(x1, x0 + 1), max(y1, y0 + 1)))
        h = area.histogram()
        if sum(h[128:]) / max((x1 - x0) * (y1 - y0), 1) > 0.06:
            PROBLEMS.append(f"texto sobre o produto: \"{s[:30]}\"")
    for i in range(len(boxes)):
        for j in range(i + 1, len(boxes)):
            a, b = boxes[i][0], boxes[j][0]
            if a[0] < b[2] - 4 and b[0] < a[2] - 4 and a[1] < b[3] - 4 and b[1] < a[3] - 4:
                PROBLEMS.append(f"textos sobrepostos: \"{boxes[i][1][:20]}\" e \"{boxes[j][1][:20]}\"")


def cmd_render(spec_path, out):
    spec = json.load(open(spec_path, encoding="utf-8"))
    prod = load(spec["product"])
    pal = spec.get("palette") or palette_of(prod)
    spec["palette"] = {k: tup(v) for k, v in pal.items()}
    c = C(spec)
    TEMPLATES.get(spec.get("template"), t_hero)(c, prod)
    badge(c)
    footnote(c)
    review(c)
    c.img.convert("RGB").save(out, "JPEG", quality=91, optimize=True)
    print(json.dumps({"problems": sorted(set(PROBLEMS))}, ensure_ascii=False))


def axis_angle(prod):
    small = prod.getchannel("A").copy()
    small.thumbnail((200, 200))
    px = small.load()
    pts = [(x, y) for y in range(small.height) for x in range(small.width) if px[x, y] > 128]
    if len(pts) < 50:
        return 0.0
    mx = sum(q[0] for q in pts) / len(pts)
    my = sum(q[1] for q in pts) / len(pts)
    sxx = sum((q[0] - mx) ** 2 for q in pts)
    syy = sum((q[1] - my) ** 2 for q in pts)
    sxy = sum((q[0] - mx) * (q[1] - my) for q in pts)
    return 0.5 * math.degrees(math.atan2(2 * sxy, sxx - syy))


def upright(img):
    """Produto fino fica de pé; das duas posições, a que mantém em cima a ponta que estava mais alta na foto."""
    a = img.getchannel("A")
    bb = a.point(lambda v: 255 if v > 128 else 0).getbbox()
    if not bb:
        return img
    ty = bb[1]
    row = [x for x in range(bb[0], bb[2]) if a.getpixel((x, ty)) > 128]
    tx = row[len(row) // 2] if row else (bb[0] + bb[2]) / 2
    ang = axis_angle(img)  # eixo principal em graus (0 = deitado)
    best = None
    for rot in (ang + 90, ang - 90):
        r = img.rotate(rot, expand=True, resample=Image.BICUBIC)
        # onde a ponta foi parar (rotação anti-horária em torno do centro, com a imagem expandida)
        t = math.radians(rot)
        dx, dy = tx - img.width / 2, ty - img.height / 2
        ny = -math.sin(t) * dx + math.cos(t) * dy + r.height / 2
        if best is None or ny < best[0]:
            best = (ny, r)
    out = best[1]
    return out.crop(out.getchannel("A").point(lambda v: 255 if v > 20 else 0).getbbox() or (0, 0, out.width, out.height))


def cmd_straighten(src, out):
    img = load(src)
    st = straighten(img)
    if st is not img:
        major, minor = max(st.size), min(st.size)
        if major / max(minor, 1) >= 2.0:  # fino: fica de pé, com a ponta que estava mais alta na foto continuando em cima
            st = upright(img)
            st.save(out, "PNG")
            print(json.dumps({"changed": True}))
            return
    img.save(out, "PNG")
    print(json.dumps({"changed": False}))


def cmd_thumb(src, out, size="768"):
    img = load(src)
    img.thumbnail((int(size), int(size)))
    bg = Image.new("RGB", img.size, WHITE)
    bg.paste(img, (0, 0), img)
    bg.save(out, "JPEG", quality=85)


def cmd_upscale(src, out, min_side="1200"):
    """Foto para o Mercado Livre (16/12/2026): o ML recorta as margens brancas e recusa foto com menos de 500 px num
    lado; foto pequena (ex.: 500 x 467 do ERP) é ampliada para o lado maior ter min_side px. Grande: só vira JPEG."""
    img = Image.open(src)
    img.load()
    if img.mode in ("RGBA", "LA", "P"):
        img = img.convert("RGBA")
        bg = Image.new("RGB", img.size, WHITE)
        bg.paste(img, (0, 0), img)
        img = bg
    else:
        img = img.convert("RGB")
    target = int(min_side)
    w, h = img.size
    if max(w, h) < target:
        k = target / float(max(w, h))
        img = img.resize((max(1, round(w * k)), max(1, round(h * k))), Image.LANCZOS)
    img.save(out, "JPEG", quality=92)


def cmd_palette(png):
    print(json.dumps(palette_of(load(png))))


if __name__ == "__main__":
    cmd, *args = sys.argv[1:]
    {"render": cmd_render, "palette": cmd_palette, "thumb": cmd_thumb, "straighten": cmd_straighten, "upscale": cmd_upscale}[cmd](*args)
