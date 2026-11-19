"""Render the Boomlets teaser Reel (1080x1920, 30 fps, H.264 yuv420p).

    python marketing/reels/make_reels.py            # out/teaser.mp4 (silent) + out/teaser-cover.png
    python marketing/reels/make_reels.py --stills   # out/_stills-teaser.png contact sheet + full-size key frames

Adapted from the Scanaria Reel pipeline (teaser only). Inputs: the close-up
renders in shots/f_*.png (the art behind the store screenshots), icons/icon.png,
fonts/Nunito.ttf and the store palette. Run make_audio.py afterwards to add the
music and sound effects (re-rendering here drops them again).

Instagram covers the top 250 px and bottom 450 px with its own UI, so text and
characters stay between SAFE_TOP and SAFE_BOT.
"""
import math
import subprocess
import sys
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

import reel_timeline as T

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SHOTS = ROOT / "shots"
OUT = HERE / "out"
FONT = str(ROOT / "fonts" / "Nunito.ttf")

W, H, FPS = 1080, 1920, 30
SAFE_TOP, SAFE_BOT = 250, 1470

# Store palette (tools/make_store_screens.py, feature graphic)
INK = (46, 42, 74)
CREAM = (255, 244, 226)
YELLOW = (255, 209, 102)
SKY = (206, 228, 240)
WHITE = (255, 255, 255)

# Phone mockup: the screen shows a 1:1 crop of a 1080x1500 close-up render.
SCREEN_W, SCREEN_H = 760, 1140
BEZEL = 18
PHONE_Y = 490          # top of the phone (bezel) in the Reel
TITLE_Y = 330          # centre of the headline's first line
PILL_Y = 426           # centre of the yellow sub-line pill


# ---------------------------------------------------------------- helpers
def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def ease_out(u):
    u = clamp(u)
    return 1 - (1 - u) ** 3


def ease_out_expo(u):
    u = clamp(u)
    return 1.0 if u >= 1 else 1 - 2 ** (-10 * u)


def ease_in_out(u):
    u = clamp(u)
    return 4 * u ** 3 if u < 0.5 else 1 - (-2 * u + 2) ** 3 / 2


def ease_back(u, s=1.6):
    u = clamp(u)
    return 1 + (s + 1) * (u - 1) ** 3 + s * (u - 1) ** 2


def prog(t, start, dur):
    return clamp((t - start) / dur)


def squash(u, k=0.16):
    """Squash-and-stretch for a pop-in: tall while it flies, flat as it lands,
    then settles. Returns (sx, sy) multipliers."""
    if u <= 0 or u >= 1:
        return 1.0, 1.0
    wob = math.sin(u * math.pi * 2.2) * (1 - u) * k
    return 1 - wob, 1 + wob


@lru_cache(None)
def font(size, weight):
    f = ImageFont.truetype(FONT, size)
    try:
        f.set_variation_by_axes([weight])
    except Exception:
        pass
    return f


@lru_cache(None)
def text_img(text, size, weight, color, stroke=0, stroke_color=INK, spacing=1.12):
    """Centred multi-line text as RGBA, cropped to its box."""
    f = font(size, weight)
    lines = text.split("\n")
    lh = int(size * spacing)
    widths = [int(f.getlength(l)) for l in lines]
    pad = stroke * 2 + 40
    img = Image.new("RGBA", (max(widths) + pad * 2, lh * len(lines) + int(size * 0.5) + pad * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for i, l in enumerate(lines):
        d.text((img.width // 2, pad + int(size * 0.15) + i * lh + lh // 2), l, font=f, fill=color,
               anchor="mm", stroke_width=stroke, stroke_fill=stroke_color)
    return img.crop(img.getbbox())


def put(canvas, img, cx, cy, alpha=1.0, scale=1.0, sx=1.0, sy=1.0):
    """Paste RGBA img centred at (cx, cy) with extra opacity, scale and squash."""
    if alpha <= 0.003 or scale <= 0.01:
        return
    fx, fy = scale * sx, scale * sy
    if abs(fx - 1) > 1e-3 or abs(fy - 1) > 1e-3:
        img = img.resize((max(1, int(img.width * fx)), max(1, int(img.height * fy))), Image.BILINEAR)
    if alpha < 0.997:
        a = img.getchannel("A").point(lambda v: int(v * alpha))
        img = img.copy()
        img.putalpha(a)
    comp(canvas, img, int(cx - img.width / 2), int(cy - img.height / 2))


def comp(canvas, img, x, y):
    """alpha_composite that accepts offsets partly or fully off the canvas."""
    x0, y0 = max(0, -x), max(0, -y)
    x1, y1 = min(img.width, canvas.width - x), min(img.height, canvas.height - y)
    if x1 <= x0 or y1 <= y0:
        return
    if (x0, y0, x1, y1) != (0, 0, img.width, img.height):
        img = img.crop((x0, y0, x1, y1))
    canvas.alpha_composite(img, (x + x0, y + y0))


def rounded_mask(size, r, ss=3):
    w, h = size
    m = Image.new("L", (w * ss, h * ss), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, w * ss - 1, h * ss - 1], r * ss, fill=255)
    return m.resize(size, Image.LANCZOS)


@lru_cache(None)
def background():
    """Soft sky-to-cream wash (the icon's sky over the store cream) with a few
    out-of-focus bubbles."""
    small = Image.new("RGB", (54, 96))
    p = small.load()
    for y in range(96):
        for x in range(54):
            f = clamp((y / 96) * 1.15 - 0.05 + (x / 54 - 0.5) * 0.08)
            p[x, y] = tuple(int(SKY[i] + (CREAM[i] - SKY[i]) * f) for i in range(3))
    bg = small.resize((W, H), Image.BICUBIC).filter(ImageFilter.GaussianBlur(6)).convert("RGBA")
    dots = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(dots)
    for x, y, r, a in [(140, 420, 120, 60), (960, 300, 90, 50), (980, 1250, 150, 45), (90, 1500, 110, 50),
                       (860, 1780, 130, 40), (200, 1050, 60, 45), (700, 160, 70, 40)]:
        d.ellipse([x - r, y - r, x + r, y + r], fill=WHITE + (a,))
    bg.alpha_composite(dots.filter(ImageFilter.GaussianBlur(10)))
    return bg


# ---------------------------------------------------------------- brand parts
@lru_cache(None)
def icon(size):
    ic = Image.open(ROOT / "icons" / "icon.png").convert("RGBA").resize((size, size), Image.LANCZOS)
    r = int(size * 0.23)
    ic.putalpha(rounded_mask((size, size), r))
    pad = 70
    out = Image.new("RGBA", (size + pad * 2, size + pad * 2), (0, 0, 0, 0))
    sh = Image.new("RGBA", out.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([pad, pad + 22, pad + size, pad + size + 22], r, fill=INK + (110,))
    out.alpha_composite(sh.filter(ImageFilter.GaussianBlur(24)))
    out.alpha_composite(ic, (pad, pad))
    return out


def wordmark(size=150):
    return text_img("BOOMLETS", size, 1000, YELLOW, stroke=max(6, size // 11))


@lru_cache(None)
def pill(text, size, fg=INK, bg=YELLOW, border=0):
    f = font(size, 900)
    tw = int(f.getlength(text))
    w, h = tw + int(size * 1.6), int(size * 1.95)
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, w - 1, h - 1], h // 2, fill=bg + (255,),
                        outline=INK if border else None, width=border)
    d.text((w // 2, h // 2 + 1), text, font=f, fill=fg, anchor="mm")
    return img


def headline(canvas, title, sub, alpha, dx=0.0):
    put(canvas, text_img(title, 78, 900, INK), W / 2 + dx, TITLE_Y, alpha)
    put(canvas, pill(sub, 42), W / 2 + dx * 0.8, PILL_Y, alpha)


# ---------------------------------------------------------------- phone
@lru_cache(None)
def phone(shot, crop_x, crop_y):
    """A phone with an ink bezel around a 1:1 crop of a close-up render."""
    src = Image.open(SHOTS / f"{shot}.png").convert("RGB")
    scr = src.crop((crop_x, crop_y, crop_x + SCREEN_W, crop_y + SCREEN_H)).convert("RGBA")
    scr.putalpha(rounded_mask(scr.size, 52))
    pw, ph = SCREEN_W + BEZEL * 2, SCREEN_H + BEZEL * 2
    body = Image.new("RGBA", (pw, ph), (0, 0, 0, 0))
    ImageDraw.Draw(body).rounded_rectangle([0, 0, pw - 1, ph - 1], 70, fill=INK + (255,))
    body.putalpha(ImageChops.multiply(body.getchannel("A"), rounded_mask((pw, ph), 70)))
    body.alpha_composite(scr, (BEZEL, BEZEL))
    d = ImageDraw.Draw(body)
    cx = pw // 2
    d.ellipse([cx - 11, BEZEL + 16, cx + 11, BEZEL + 38], fill=INK + (255,))  # punch-hole camera
    # thin highlight on the bezel's top-left, lit like the clay art
    d.rounded_rectangle([3, 3, pw - 4, ph - 4], 68, outline=(110, 104, 150, 255), width=2)
    return body


@lru_cache(None)
def phone_shadow(w, h):
    s = Image.new("RGBA", (w + 120, h + 120), (0, 0, 0, 0))
    ImageDraw.Draw(s).rounded_rectangle([60, 84, w + 60, h + 60], 80, fill=INK + (80,))
    return s.filter(ImageFilter.GaussianBlur(26))


def paste_phone(canvas, ph, dx=0, dy=0):
    x = (W - ph.width) // 2 + int(dx)
    y = PHONE_Y + int(dy)
    if x > W or x + ph.width < 0 or y > H:
        return
    comp(canvas, phone_shadow(ph.width, ph.height), x - 60, y - 60)
    comp(canvas, ph, x, y)


# ---------------------------------------------------------------- scenes
def logo_intro(canvas, t, t_out):
    """Icon pops in with a squash, wordmark rises under it; all fades by t_out."""
    fade = 1 - prog(t, t_out - 0.3, 0.3)
    u = prog(t, 0.05, 0.6)
    sx, sy = squash(u)
    put(canvas, icon(340), W / 2, 760, alpha=prog(t, 0.05, 0.2) * fade,
        scale=0.45 + 0.55 * ease_back(u), sx=sx, sy=sy)
    u1 = ease_out(prog(t, 0.5, 0.45))
    put(canvas, wordmark(150), W / 2, 1060 + (1 - u1) * 50, alpha=u1 * fade)
    u2 = ease_out(prog(t, 0.8, 0.45))
    put(canvas, text_img("A cozy 3D arena game", 50, 800, INK), W / 2, 1172 + (1 - u2) * 36, alpha=u2 * fade)


def hook(canvas, t):
    """Pop. Blast. Win! — words pop in, the first two squash just before the
    last one lands (anticipation), then the blast throws them outward."""
    size, lh = 175, 200
    y0 = 900 - lh
    out = prog(t, T.BLAST, 0.12)
    for i, (wd, start) in enumerate(zip(T.HOOK_WORDS, T.HOOK_TIMES)):
        u = prog(t, start, 0.4)
        if u <= 0:
            continue
        last = i == len(T.HOOK_WORDS) - 1
        img = text_img(wd, size, 1000, YELLOW, stroke=16) if last else text_img(wd, size, 1000, INK)
        sx, sy = squash(u, 0.2)
        if not last:  # anticipation: crouch before "Win!"
            a = prog(t, T.HOOK_TIMES[-1] - 0.22, 0.22) * (1 - prog(t, T.HOOK_TIMES[-1], 0.12))
            sx, sy = sx * (1 + 0.06 * a), sy * (1 - 0.1 * a)
        scale = (0.8 + 0.2 * ease_back(u)) * (1 + 0.6 * ease_out(out))
        put(canvas, img, W / 2, y0 + i * lh + (1 - ease_out(u)) * 40 + (i - 1) * 180 * ease_out(out),
            alpha=ease_out(u) * (1 - out), scale=scale, sx=sx, sy=sy)


@lru_cache(None)
def blast_tile(size, color):
    """A soft clay-like blast cube seen from above: rounded square, lighter top."""
    ss = 2
    s = size * ss
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    r = int(s * 0.26)
    dark = tuple(int(c * 0.86) for c in color)
    light = tuple(min(255, int(c + (255 - c) * 0.55)) for c in color)
    d.rounded_rectangle([0, int(s * 0.06), s - 1, s - 1], r, fill=dark + (235,))
    d.rounded_rectangle([0, 0, s - 1, int(s * 0.9)], r, fill=color + (235,))
    d.rounded_rectangle([int(s * 0.14), int(s * 0.1), int(s * 0.62), int(s * 0.3)], int(s * 0.1), fill=light + (200,))
    return img.resize((size, size), Image.LANCZOS)


ORANGE = (255, 170, 80)


def blast(canvas, t, t0):
    """The game's plus-shaped pod blast as a transition: cubes burst out along
    the four arms, a cream flash fills the frame, then it all clears."""
    lt = t - t0
    if lt < 0 or lt > 0.9:
        return
    cx, cy = W / 2, 900
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    step = 150
    reach = 6
    for k in range(reach + 1):
        delay = k * 0.03
        u = prog(lt, delay, 0.16)
        if u <= 0:
            continue
        grow = ease_back(u, 2.2)
        fade = 1 - prog(lt, 0.42 + k * 0.02, 0.3)
        size = int((190 if k == 0 else 170 - k * 6) * grow * (1 + 0.5 * prog(lt, 0.35, 0.4)))
        if size < 4 or fade <= 0:
            continue
        col = YELLOW if (k % 2 == 0) else ORANGE
        tile = blast_tile(max(8, size), col)
        for dx, dy in ([(0, 0)] if k == 0 else [(1, 0), (-1, 0), (0, 1), (0, -1)]):
            put(layer, tile, cx + dx * k * step, cy + dy * k * step, alpha=fade)
    # cream flash: a disc that swells from the centre and fades
    fu = prog(lt, 0.1, 0.25)
    if fu > 0:
        fa = (1 - prog(lt, 0.4, 0.4))
        r = 1400 * ease_out_expo(fu)
        flash = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ImageDraw.Draw(flash).ellipse([cx - r, cy - r, cx + r, cy + r], fill=CREAM + (int(235 * fa),))
        layer = Image.alpha_composite(flash, layer) if lt < 0.3 else Image.alpha_composite(layer, flash)
    canvas.alpha_composite(layer)


def shake(t, t0, amp=11, dur=0.24):
    lt = t - t0
    if lt < 0 or lt > dur:
        return 0, 0
    d = (1 - lt / dur) ** 2
    return int(amp * d * math.sin(lt * 95)), int(amp * 0.7 * d * math.cos(lt * 77))


FEATURES = [  # checked in code: 25 worlds x 6 levels, one boss (map "K") per world, 25*6*3 stars
    (("f_1", 160, 360), "Pop pods.", "Outsmart the critters!"),
    (("f_9", 160, 200), "Blast through", "25 boss battles"),
    (("f_11", 160, 200), "25 worlds,", "each with its own twist"),
    (("f_22", 160, 220), "150 levels", "450 stars to collect"),
]


def carousel(canvas, t, items, start, seg, exit_at, trans=0.5, enter=0.6):
    """Phones slide sideways between features; headline cross-fades with them."""
    lt = t - start
    if lt < 0:
        return
    k = int(lt // seg)
    within = lt - k * seg
    if k >= len(items):
        p = len(items) - 1
    elif k == 0:
        p = 0.0
    else:
        p = k - 1 + ease_in_out(within / trans)
    enter_dy = (1 - ease_out(lt / enter)) * 1400
    exit_dy = ease_in_out(prog(t, exit_at, 0.5)) * 1500 if t > exit_at else 0
    head_fade = 1 - prog(t, exit_at - 0.05, 0.3)
    for i, (shot, title, sub) in enumerate(items):
        d = i - p
        if abs(d) >= 1:
            continue
        paste_phone(canvas, phone(*shot), dx=d * 1150, dy=enter_dy + exit_dy)
        a = clamp(1 - abs(d) * 2.2) * ease_out(prog(lt, 0.3, 0.4)) * head_fade
        headline(canvas, title, sub, a, dx=d * 260)


@lru_cache(None)
def star_img(r):
    ss = 3
    s = int(r * 2 * ss + 20 * ss)
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    c = s / 2
    pts = []
    for i in range(10):
        rr = (r if i % 2 == 0 else r * 0.48) * ss
        a = -math.pi / 2 + i * math.pi / 5
        pts.append((c + rr * math.cos(a), c + rr * math.sin(a)))
    d = ImageDraw.Draw(img)
    d.polygon(pts, fill=YELLOW + (255,), outline=INK + (255,), width=4 * ss)
    return img.resize((s // ss, s // ss), Image.LANCZOS)


STARS = [(170, 560, 34, 0.0), (905, 520, 42, 0.25), (120, 900, 26, 0.5), (960, 860, 30, 0.15),
         (200, 1400, 32, 0.35), (880, 1390, 38, 0.6), (330, 420, 22, 0.45), (760, 400, 24, 0.7)]


def end_card(canvas, t, start, cta):
    lt = t - start
    if lt < 0:
        return
    for i, (x, y, r, delay) in enumerate(STARS):  # stars to collect, drifting up
        u = prog(lt, 0.5 + delay, 0.35)
        if u <= 0:
            continue
        tw = 1 + 0.12 * math.sin((lt + i) * 4.0)
        put(canvas, star_img(r), x + 10 * math.sin(lt * 1.3 + i), y - lt * 14,
            alpha=ease_out(u), scale=ease_back(u) * tw)
    u = prog(lt, 0.0, 0.6)
    sx, sy = squash(u)
    put(canvas, icon(300), W / 2, 680, alpha=prog(lt, 0, 0.2), scale=0.45 + 0.55 * ease_back(u), sx=sx, sy=sy)
    u1 = ease_out(prog(lt, 0.25, 0.45))
    put(canvas, wordmark(140), W / 2, 950 + (1 - u1) * 50, alpha=u1)
    u2 = ease_out(prog(lt, 0.45, 0.45))
    put(canvas, text_img("Pop pods. Blast crates.", 50, 800, INK), W / 2, 1058 + (1 - u2) * 36, alpha=u2)
    u3 = prog(lt, 0.8, 0.5)
    put(canvas, pill(cta, 50, border=6), W / 2, 1230, alpha=clamp(u3 * 2), scale=0.6 + 0.4 * ease_back(u3))
    if lt > 1.6:  # gentle pulse on the button to hold the eye
        pulse = 0.5 - 0.5 * math.cos((lt - 1.6) * 2 * math.pi / 1.4)
        put(canvas, pill(cta, 50, border=6), W / 2, 1230, alpha=0.22 * (1 - pulse), scale=1 + 0.12 * pulse)


# ---------------------------------------------------------------- the reel
def reel_teaser(t):
    c = background().copy()
    fg = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    if t < T.LOGO_OUT:
        logo_intro(fg, t, T.LOGO_OUT)
    if T.HOOK_TIMES[0] <= t < T.BLAST + 0.3:
        hook(fg, t)
    if T.CAROUSEL <= t < T.END + 0.2:
        carousel(fg, t, FEATURES, T.CAROUSEL, T.SEG, exit_at=T.EXIT)
    end_card(fg, t, T.END, "Coming soon on Google Play")
    blast(fg, t, T.BLAST)
    dx, dy = shake(t, T.BLAST + 0.05)
    comp(c, fg, dx, dy)
    return c.convert("RGB")


def render():
    OUT.mkdir(exist_ok=True)
    path = OUT / "teaser.mp4"
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
           "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
           "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-pix_fmt", "yuv420p",
           "-profile:v", "high", "-r", str(FPS), "-movflags", "+faststart", str(path)]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
    n = round(T.DUR * FPS)
    for i in range(n):
        proc.stdin.write(reel_teaser(i / FPS).tobytes())
        if i % 60 == 0:
            print(f"teaser: {i}/{n}", flush=True)
    proc.stdin.close()
    proc.wait()
    reel_teaser(T.COVER).save(OUT / "teaser-cover.png")
    print("wrote", path)


STILL_TIMES = [0.9, 1.8, 3.4, 3.9, 4.6, 6.6, 8.4, 10.3, 11.0, 13.6]


def stills():
    OUT.mkdir(exist_ok=True)
    thumbs = []
    for t in STILL_TIMES:
        f = reel_teaser(t)
        d = ImageDraw.Draw(f)
        for y in (SAFE_TOP, SAFE_BOT):  # Instagram UI guides
            d.line([(0, y), (W, y)], fill=(230, 30, 30), width=5)
        d.text((16, SAFE_TOP + 8), f"t={t:.1f}", font=font(44, 900), fill=(230, 30, 30))
        thumbs.append(f.resize((324, 576), Image.LANCZOS))
    cols = 5
    rows = math.ceil(len(thumbs) / cols)
    sheet = Image.new("RGB", (cols * 334 - 10, rows * 586 - 10), (0, 0, 0))
    for i, th in enumerate(thumbs):
        sheet.paste(th, ((i % cols) * 334, (i // cols) * 586))
    sheet.save(OUT / "_stills-teaser.png")
    for t, name in [(T.BLAST + 0.12, "blast"), (4.9, "screen1"), (13.6, "end")]:
        reel_teaser(t).save(OUT / f"_still-{name}.png")
    print("wrote", OUT / "_stills-teaser.png")


if __name__ == "__main__":
    if "--stills" in sys.argv[1:]:
        stills()
    else:
        render()
