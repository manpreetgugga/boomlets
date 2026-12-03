"""Render the Play Store listing video: landscape 1920x1080, 30 fps, H.264 +
AAC, -14 LUFS, under 30 s (Play autoplays only the first 30 s, muted).

    python marketing/reels/render_land.py            # the 16:9 gameplay clips
    python marketing/reels/make_store_video.py           # out/store-video.mp4 + out/store-video-cover.png
    python marketing/reels/make_store_video.py --stills  # out/_stills-store.png only

The launch Reel's edit (make_launch.py) at 16:9: the same pod -> pop moments
re-recorded wide, the same hit-stop on pops, shake on blasts, eased caption
pops, cross-fades and the game's own sound over its Sorbet Skies theme.
Play's preview-video rules shape the rest: gameplay from the first frame,
captions because autoplay is muted, and an end card with no call to action
("Download now", "Free", "Out now" stay out).
"""
import math
import sys
from functools import lru_cache

from PIL import Image, ImageDraw, ImageFilter

import make_launch as L
import make_reels as R

OUT = L.OUT
W, H, FPS = 1920, 1080, L.FPS
TITLE_Y, PILL_Y = 118, 222
END_LEN = 3.2

SHOTS = [  # facts checked in code for the launch Reel: 25 worlds x 6 levels, a boss per world, 3 stars a level
    dict(clip="meadow", hits=1, title="Plant a pod.", sub="Pop the critters!"),
    dict(clip="comet", hits=2, after=1.5, title="25 worlds", sub="each with its own twist"),
    dict(clip="slime", hits=1, title="150 levels", sub="450 stars to collect"),
    dict(clip="spooky", hits=1, title="Tap to walk", sub="double-tap to plant a pod"),
    # freeze_at: bosses blink out for a frame or two when hit, right where the
    # default hit-stop frame lands; hold a frame that shows boss and blast.
    dict(clip="boss_candy", hits=1, title="25 boss battles", sub="Blast them all!", freeze_at=5),
    dict(clip="boss_frost", hits=1, freeze_at=6),
]

# make_launch reads these as module globals at call time.
L.W, L.H = W, H
L.CLIPS = OUT / "_clips_land"
L.SHOTS = SHOTS
L.END_LEN = END_LEN


@lru_cache(None)
def top_shade():
    """Soft ink shade behind the captions, top 330 px."""
    g = Image.new("L", (1, H), 0)
    for y in range(H):
        g.putpixel((0, y), int(120 * R.clamp(1 - (y - 60) / 270)) if y < 330 else 0)
    shade = Image.new("RGBA", (W, H), R.INK + (0,))
    shade.putalpha(g.resize((W, H)))
    return shade


def caption_out(shot, lt):
    """0 -> 1 as the caption leaves: gone before the pop, so the blast and
    the critter or boss it hits (usually above Pip, near the top) read clean."""
    return R.prog(lt, shot["pop"] - 0.6, 0.3)


def captions(canvas, shot, lt):
    """Title and pill pop in (eased overshoot + squash), then lift away."""
    out = caption_out(shot, lt)
    lift = -30 * R.ease_in_out(out)
    fade = 1 - out
    u = R.prog(lt, 0.25, 0.5)
    sx, sy = R.squash(u, 0.16)
    R.put(canvas, L.title_img(shot["title"]), W / 2, TITLE_Y + lift + (1 - R.ease_out(u)) * 24,
          alpha=R.clamp(u * 3) * fade, scale=0.7 + 0.3 * R.ease_back(u), sx=sx, sy=sy)
    if shot.get("sub"):
        u2 = R.ease_out(R.prog(lt, 0.43, 0.4))
        R.put(canvas, R.pill(shot["sub"], 42, border=5), W / 2, PILL_Y + lift + (1 - u2) * 30, alpha=u2 * fade)


def shot_frame(shot, lt):
    k = min(len(shot["seq"]) - 1, max(0, int(lt * FPS + 1e-6)))
    img = L.src_frame(shot["clip"], shot["seq"][k])
    # Slow push-in across the shot with room for the shake.
    z = 1.03 + 0.03 * R.ease_in_out(lt / max(shot["len"], 0.1))
    zw, zh = round(W * z), round(H * z)
    big = img.resize((zw, zh), Image.BILINEAR)
    dx, dy = L.shake_offset(shot, k)
    x0 = int((zw - W) / 2 + dx)
    y0 = int((zh - H) / 2 + dy)
    fr = big.crop((x0, y0, x0 + W, y0 + H)).convert("RGBA")
    if shot.get("title"):
        # The shade fades in and out with its caption instead of popping.
        a = R.clamp(lt / 0.3) * (1 - caption_out(shot, lt))
        if a > 0.003:
            sh = top_shade()
            if a < 0.997:
                sh = sh.copy()
                sh.putalpha(sh.getchannel("A").point(lambda v: int(v * a)))
            fr.alpha_composite(sh)
        captions(fr, shot, lt)
    return fr


# ---------------------------------------------------------------- end card
@lru_cache(None)
def background():
    """make_reels' sky-to-cream wash with bubbles, laid out for 16:9."""
    small = Image.new("RGB", (96, 54))
    p = small.load()
    for y in range(54):
        for x in range(96):
            f = R.clamp((y / 54) * 1.15 - 0.05 + (x / 96 - 0.5) * 0.08)
            p[x, y] = tuple(int(R.SKY[i] + (R.CREAM[i] - R.SKY[i]) * f) for i in range(3))
    bg = small.resize((W, H), Image.BICUBIC).filter(ImageFilter.GaussianBlur(6)).convert("RGBA")
    dots = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(dots)
    for x, y, r, a in [(230, 240, 130, 60), (1700, 200, 100, 50), (1780, 820, 150, 45), (150, 880, 110, 50),
                       (1250, 980, 120, 40), (600, 140, 70, 40), (1420, 520, 60, 40)]:
        d.ellipse([x - r, y - r, x + r, y + r], fill=R.WHITE + (a,))
    bg.alpha_composite(dots.filter(ImageFilter.GaussianBlur(10)))
    return bg


STARS = [(420, 300, 34, 0.0), (1500, 280, 42, 0.25), (300, 640, 26, 0.5), (1640, 600, 30, 0.15),
         (540, 860, 32, 0.35), (1380, 850, 38, 0.6), (700, 200, 22, 0.45), (1230, 180, 24, 0.7)]


def end_card(t_local):
    c = background().copy()
    lt = t_local
    for i, (x, y, r, delay) in enumerate(STARS):  # stars to collect, drifting up
        u = R.prog(lt, 0.45 + delay, 0.35)
        if u <= 0:
            continue
        tw = 1 + 0.12 * math.sin((lt + i) * 4.0)
        R.put(c, R.star_img(r), x + 10 * math.sin(lt * 1.3 + i), y - lt * 14,
              alpha=R.ease_out(u), scale=R.ease_back(u) * tw)
    u = R.prog(lt, 0.0, 0.6)
    sx, sy = R.squash(u)
    R.put(c, R.icon(270), W / 2, 360, alpha=R.prog(lt, 0, 0.2), scale=0.45 + 0.55 * R.ease_back(u), sx=sx, sy=sy)
    u1 = R.ease_out(R.prog(lt, 0.25, 0.45))
    R.put(c, R.wordmark(140), W / 2, 680 + (1 - u1) * 50, alpha=u1)
    u2 = R.ease_out(R.prog(lt, 0.45, 0.45))
    R.put(c, R.text_img("Plant pods. Pop critters.", 54, 800, R.INK), W / 2, 800 + (1 - u2) * 36, alpha=u2)
    return c


_plan_shot = L.plan_shot


def plan_shot(s):
    """make_launch's plan_shot with the shot's own hit-stop frame."""
    keep = L.FREEZE_AT
    L.FREEZE_AT = s.get("freeze_at", keep)
    try:
        return _plan_shot(s)
    finally:
        L.FREEZE_AT = keep


L.plan_shot = plan_shot
L.top_shade = top_shade
L.captions = captions
L.shot_frame = shot_frame
L.end_card = end_card


# ---------------------------------------------------------------- main
def stills(shots, end_at, dur):
    """Each shot just after its captions land and at its pop, plus the end card."""
    times = []
    for s in shots:
        times += [s["start"] + 0.9, s["start"] + s["pop"] + 0.05]
    times += [end_at + 0.4, dur - 0.3]
    tw, th = 640, 360
    thumbs = []
    for t in times:
        f = L.frame_at(shots, end_at, t)
        ImageDraw.Draw(f).text((16, H - 70), f"t={t:.2f}", font=R.font(44, 900), fill=(230, 30, 30))
        thumbs.append(f.resize((tw, th), Image.LANCZOS))
    cols = 2
    rows = math.ceil(len(thumbs) / cols)
    sheet = Image.new("RGB", (cols * (tw + 10) - 10, rows * (th + 10) - 10), (0, 0, 0))
    for i, im in enumerate(thumbs):
        sheet.paste(im, ((i % cols) * (tw + 10), (i // cols) * (th + 10)))
    sheet.save(OUT / "_stills-store.png")
    print("wrote", OUT / "_stills-store.png")


def main():
    shots, end_at, dur = L.timeline()
    for s in shots:
        print(f"{s['clip']}: start {s['start']:.2f}s len {s['len']:.2f}s pod at +{s['pod']:.2f} pop at +{s['pop']:.2f}")
    print(f"end card at {end_at:.2f}s, total {dur:.2f}s")
    if "--stills" in sys.argv[1:]:
        stills(shots, end_at, dur)
        return
    video = OUT / "store-video.mp4"
    L.render_video(shots, end_at, dur, video)
    wav = OUT / "_store.wav"
    L.mix_audio(shots, end_at, dur, wav)
    L.mux(video, wav)
    wav.unlink()
    s0 = shots[0]   # cover: Pip beside the pod he just planted, captions in
    L.frame_at(shots, end_at, s0["start"] + s0["pod"] + 0.38).save(OUT / "store-video-cover.png")
    print("wrote", video)


if __name__ == "__main__":
    main()
