"""Render the Boomlets "Where would YOU plant it?" Reel (1080x1920, 30 fps):
Pip plants pods in the wrong tile, the picture holds just before each blast
so the viewer can work out the right one, then the blast misses. No hit is
shown: the answer is the viewer's to try. The default cut has no text over the
gameplay and never shows a blast: each shot eases into
slow motion and is cut off just before the pod goes off (--blast keeps the
misses in, --marks adds captions and the pixelfx marks on top of that).

    python marketing/reels/find_misses.py ...      # find misses (optional)
    python marketing/reels/render_misses.py        # render the clips
    python marketing/reels/make_miss.py            # out/miss.mp4 + out/miss-cover.png
    python marketing/reels/make_miss.py --stills   # out/_stills-miss.png only
    python marketing/reels/make_miss.py --marks    # spelled-out cut: captions per shot + pixelfx marks
    python marketing/reels/make_miss.py --audio    # redo the sound on the rendered picture

Built on make_launch.py (frames, shake, sound mix). Added here: the thinking
time before each blast (the game eases down to near-still, with a push-in and
the music ducked; no hard freeze), the question caption, and
two pixelfx sprite sheets in fx/ (status/confused over the critter during the
hold, ui/damage-number spelling MISS after the blast), placed with the
on-screen track record_clip.gd writes into cues.json.
"""
import json
import math
import sys
from functools import lru_cache

from PIL import Image, ImageDraw

import make_launch as L
import make_reels as R

HERE = L.HERE
OUT = L.OUT
CLIPS = L.CLIPS
W, H, FPS = L.W, L.H, L.FPS
XF, XF_END, END_LEN = 0.35, 0.5, 3.4
MARKS = "--marks" in sys.argv[1:]     # the spelled-out cut: a caption per shot and the pixelfx marks
USE_FX = MARKS
# Default cut: every shot is interrupted just before its pod goes off. The
# viewer already knows how it ends, so the outcome is never shown.
INTERRUPT = not MARKS and "--blast" not in sys.argv[1:]

SHOTS = [
    dict(clip="miss_meadow", lead=0.7, hold=2.2, title="Pip keeps missing.", sub="Can you do better?",
         ask="Where would YOU\nplant it?", verdict="Missed!"),
    dict(clip="miss_spooky", run=1.3, hold=1.6, title="Try again, Pip...", sub="",
         ask="Not there!", verdict="Missed again!"),
    dict(clip="miss_frost", run=1.3, hold=1.6, title="One more...", sub="",
         ask="Seriously?!", verdict="Nope.", freeze=0.55),
]
if not MARKS:
    # Default cut: no text at all over the gameplay. The viewer reads the board
    # and asks the question themselves.
    for _s in SHOTS:
        _s.update(title="", sub="", ask="", hold=2.2, run=1.6)
    SHOTS[0].update(hold=3.6)
    del SHOTS[0]["run"]
    del SHOTS[1:]                        # one world only: a single placement, left open
    # Before it, Pip gets one right (the launch video's Meadow clip), so the
    # wrong one that follows is plainly wrong.
    SHOTS.insert(0, dict(kind="hit", clip="meadow", hits=1))
TAIL = 0.85            # kept after the blast
HOLD_BEFORE = 3        # the slow-down ends this many frames before the blast shows
SLOW_TO = 0.07 if MARKS else 0.5    # game speed the slow-down settles at (1 = normal)
CTA = "Free on Google Play"


# ---------------------------------------------------------------- shots
def plan_shot(s):
    d = json.loads((CLIPS / s["clip"] / "cues.json").read_text())
    n, cues, track = d["frames"], d["cues"], d.get("track", [])
    places = [t for t, c in cues if c == "place"]
    booms = [t for t, c in cues if c == "boom"]
    bad = [t for t, c in cues if c in ("pop", "hurt", "boss_hit")]
    for p in places:
        mine = [b for b in booms if 1.9 <= b - p <= 2.9]
        if not mine:
            continue
        b = mine[0]
        if b < 2.5:        # an earlier pod's blast in the clip's run-up, not the moment it was rendered for
            continue
        a = max(0.0, p - s["lead"]) if "lead" in s else max(0.0, b - s["run"])
        e = min((n - 1) / FPS, b + TAIL)
        if any(a <= x <= e for x in bad):
            continue
        fa, fb = round(a * FPS), min(n - 1, round(e * FPS))
        boom_f = L.cue_frame(b, "boom")
        hold_f = boom_f - HOLD_BEFORE
        if INTERRUPT:
            fb = hold_f
        # Thinking time: no hard freeze. Over `hold` seconds the game eases from
        # full speed down to SLOW_TO of it, reaching the frame just before the
        # blast, which then goes off at full speed. seq holds source positions
        # (fractions are blended between two frames in shot_frame).
        hold_n = round(s["hold"] * FPS)
        # Speed per output frame: a smoothstep from 1x down to SLOW_TO over the
        # first half, then steady. Gentle enough that it is not noticed.
        speeds = []
        for i in range(hold_n):
            u = min(1.0, (i + 0.5) / (hold_n * 0.5))
            speeds.append(1 - (1 - SLOW_TO) * u * u * (3 - 2 * u))
        cover = min(round(sum(speeds)), hold_f - fa)              # source frames the slow part spans
        slow_a = hold_f - cover
        fit = cover / sum(speeds)                                 # so it lands exactly on hold_f
        seq = [float(f) for f in range(fa, slow_a + 1)]
        slow_k = len(seq) - 1
        pos = float(slow_a)
        for v in speeds:
            pos += v * fit
            seq.append(min(pos, float(hold_f)))
        seq += [float(f) for f in range(hold_f + 1, fb + 1)]
        first = {}
        for f in range(fa, fb + 1):
            first[f] = next(k for k, pos in enumerate(seq) if pos >= f - 1e-6)
        # Hold the aftermath a moment so MISS can be read (the clip itself can't
        # run on: Pip plants his next pod soon after).
        seq += [fb] * round(s.get("freeze", 0.25) * FPS)
        inside = [(t, c) for t, c in cues if t >= 0 and fa <= L.cue_frame(t, c) <= fb]
        events = [(first[L.cue_frame(t, c)] / FPS, c) for t, c in inside if c != "fail"]
        if INTERRUPT:
            boom_k = len(seq) + 9999                           # never reached: the shot is cut first
            events.append((len(seq) / FPS - 0.3, "whoosh"))    # the cut away
        else:
            boom_k = first[boom_f]
            events.append(((boom_k + 14) / FPS, "fail"))       # the game's own "nope" sting on the miss
        shakes = [(first[L.cue_frame(t, c)], 9) for t, c in inside if c == "boom"]
        # Where the critter nearest the pod is on screen, per source frame (kept
        # from the last frame that had a pod once it has gone off).
        marks, last = {}, None
        for f in range(fa, fb + 1):
            m = track[f] if f < len(track) and track[f] else None
            last = m or last
            marks[f] = last
        return {**s, "seq": seq, "events": events, "shakes": shakes, "len": len(seq) / FPS,
                "hold_k": slow_k, "hold_n": hold_n, "boom_k": boom_k, "marks": marks,
                "hold_at": slow_k / FPS, "boom_at": boom_k / FPS,
                "pod": first.get(L.cue_frame(p, "place"), 0) / FPS}
    raise SystemExit(f"{s['clip']}: no clean miss in its cue log")


# ---------------------------------------------------------------- pixelfx sheets
@lru_cache(None)
def sheet(name, scale, crop_bottom=0):
    """Frames of a pixelfx sprite sheet (fx/<name>.png + .json), scaled up with
    hard pixels. Returns (frames, pivot in scaled px, fps, loop)."""
    meta = json.loads((HERE / "fx" / f"{name}.json").read_text())["meta"]["pixelfx"]
    img = Image.open(HERE / "fx" / f"{name}.png").convert("RGBA")
    fw, fh = meta["frameSize"]
    cells = []
    for i in range(meta["frames"]):
        x, y = (i % meta["columns"]) * fw, (i // meta["columns"]) * fh
        cells.append(img.crop((x, y, x + fw, y + fh - crop_bottom)))
    # Anchor on what is drawn (bottom centre of all frames' pixels), not on the
    # sheet's pivot: that is the feet of pixelfx's own character, who is not here.
    boxes = [c.getbbox() for c in cells if c.getbbox()]
    x0, y0 = min(b[0] for b in boxes), min(b[1] for b in boxes)
    x1, y1 = max(b[2] for b in boxes), max(b[3] for b in boxes)
    frames = [c.crop((x0, y0, x1, y1)).resize(((x1 - x0) * scale, (y1 - y0) * scale), Image.NEAREST) for c in cells]
    return frames, ((x1 - x0) * scale / 2, (y1 - y0) * scale), meta["fps"], meta["loop"]


def put_fx(canvas, name, scale, at, t, crop_bottom=0, alpha=1.0):
    frames, (px, py), fps, loop = sheet(name, scale, crop_bottom)
    i = int(t * fps)
    if loop:
        i %= len(frames)
    if t < 0 or i >= len(frames) or alpha <= 0.01:
        return
    fr = frames[i]
    if alpha < 0.99:
        fr = fr.copy()
        fr.putalpha(fr.getchannel("A").point(lambda v: int(v * alpha)))
    R.comp(canvas, fr, int(at[0] - px), int(at[1] - py))


# ---------------------------------------------------------------- frame
@lru_cache(None)
def ask_img(text):
    return R.text_img(text, 104, 1000, R.YELLOW, stroke=14)


@lru_cache(None)
def dim_layer(a):
    return Image.new("RGBA", (W, H), R.INK + (a,))


def hit_frame(shot, lt):
    """A plain gameplay shot (the pop that goes right): push-in and shake, no text."""
    k = min(len(shot["seq"]) - 1, max(0, int(lt * FPS + 1e-6)))
    img = L.src_frame(shot["clip"], shot["seq"][k])
    z = 1.04 + 0.03 * R.ease_in_out(lt / max(shot["len"], 0.1))
    zw, zh = round(W * z), round(H * z)
    big = img.resize((zw, zh), Image.BILINEAR)
    dx, dy = L.shake_offset(shot, k)
    x0, y0 = int((zw - W) / 2 + dx), int((zh - H) / 2 + dy)
    return big.crop((x0, y0, x0 + W, y0 + H)).convert("RGBA")


def shot_frame(shot, lt):
    if shot.get("kind") == "hit":
        return hit_frame(shot, lt)
    k = min(len(shot["seq"]) - 1, max(0, int(lt * FPS + 1e-6)))
    pos = shot["seq"][k]
    f = int(round(pos))
    f0 = int(math.floor(pos + 1e-6))
    img = L.src_frame(shot["clip"], f0)
    if pos - f0 > 0.02:                                          # slow motion: blend towards the next frame
        img = Image.blend(img, L.src_frame(shot["clip"], f0 + 1), pos - f0)
    hk, hn = shot["hold_k"], shot["hold_n"]
    hold_u = R.clamp((k - hk) / max(1, hn))                      # 0..1 through the hold
    in_hold = hk <= k <= hk + hn
    after = (k - shot["boom_k"]) / FPS                           # seconds since the blast showed
    # Slow push-in across the shot; it tightens through the hold and lets go on the blast.
    z = 1.04 + 0.03 * R.ease_in_out(lt / max(shot["len"], 0.1))
    grip = R.ease_in_out(hold_u) if after < 0 else 1 - R.ease_out(R.clamp(after / 0.25))
    z += (0.07 if MARKS else 0.025) * grip
    zw, zh = round(W * z), round(H * z)
    big = img.resize((zw, zh), Image.BILINEAR)
    dx, dy = L.shake_offset(shot, k)
    # The push-in leans towards the critter that is about to be missed.
    m = shot["marks"].get(f)
    lean_x = lean_y = 0.0
    if m:
        lean_x = (m[2] - W / 2) * 0.35 * grip
        lean_y = (m[3] - H * 0.48) * 0.35 * grip
    x0 = int(min(max((zw - W) / 2 + lean_x * (z - 1) * 4 + dx, 0), zw - W))
    y0 = int(min(max((zh - H) / 2 + lean_y * (z - 1) * 4 + dy, 0), zh - H))
    fr = big.crop((x0, y0, x0 + W, y0 + H)).convert("RGBA")
    if MARKS and grip > 0.02 and after < 0.1:                    # the dim is felt, so only in the spelled-out cut
        fr.alpha_composite(dim_layer(int(70 * grip)))
    if shot["title"] or shot["ask"]:
        fr.alpha_composite(L.top_shade())                        # shade behind captions, only when there are any
    crit = (m[2] * z - x0, m[3] * z - y0) if m else None

    # pixelfx: question marks over the critter through the hold, MISS after the blast
    if USE_FX and crit:
        if in_hold or (hk + hn < k and after < 0):
            put_fx(fr, "confused", 7, (crit[0], crit[1] - 30), (k - hk) / FPS, crop_bottom=10,
                   alpha=R.clamp((k - hk) / 4))
        put_fx(fr, "miss", 7, (crit[0], crit[1] - 20), after - 0.08)

    # captions
    hold_at, boom_at = shot["hold_at"], shot["boom_at"]
    pre = R.prog(lt, hold_at - 0.2, 0.2)                          # the opening title leaves for the question
    if pre < 1 and hold_at > 0.5 and shot["title"]:
        u = R.prog(lt, 0.12, 0.45)
        sx, sy = R.squash(u, 0.16)
        R.put(fr, L.title_img(shot["title"]), W / 2, L.TITLE_Y - 40 * R.ease_in_out(pre) + (1 - R.ease_out(u)) * 30,
              alpha=R.clamp(u * 3) * (1 - pre), scale=0.7 + 0.3 * R.ease_back(u), sx=sx, sy=sy)
        if shot["sub"]:
            u2 = R.ease_out(R.prog(lt, 0.32, 0.4))
            R.put(fr, R.pill(shot["sub"], 42, border=5), W / 2, L.PILL_Y - 40 * R.ease_in_out(pre) + (1 - u2) * 36,
                  alpha=u2 * (1 - pre))
    ask_t = lt - shot.get("ask_from", hold_at)
    if shot["ask"] and ask_t > 0 and after < 0.12:
        u = R.prog(ask_t, 0.0, 0.38)
        sx, sy = R.squash(u, 0.2)
        beat = 1 + 0.035 * math.sin(max(0.0, lt - hold_at) * 2 * math.pi * 1.6) if lt > hold_at else 1.0   # a slow pulse through the hold
        out = R.clamp(after / 0.12) if after > 0 else 0.0
        R.put(fr, ask_img(shot["ask"]), W / 2, L.TITLE_Y - 10, alpha=R.clamp(u * 3) * (1 - out),
              scale=(0.6 + 0.4 * R.ease_back(u)) * beat, sx=sx, sy=sy)
    if False:                           # verdict pill: off in both cuts (MISS says it with --marks, nothing without)
        end = shot["len"] - shot["boom_at"] - XF
        u = R.prog(after, 0.3, 0.35)
        gone = R.prog(after, end - 0.2, 0.2)
        sx, sy = R.squash(u, 0.18)
        R.put(fr, R.pill(shot["verdict"], 64, fg=R.YELLOW, bg=R.INK), W / 2, L.TITLE_Y,
              alpha=R.clamp(u * 3) * (1 - gone), scale=0.5 + 0.5 * R.ease_back(u), sx=sx, sy=sy)
    return fr


# ---------------------------------------------------------------- end card
def end_card(lt):
    c = R.background().copy()
    for i, (x, y, r, delay) in enumerate(R.STARS):
        u = R.prog(lt, 0.45 + delay, 0.35)
        if u <= 0:
            continue
        tw = 1 + 0.12 * math.sin((lt + i) * 4.0)
        R.put(c, R.star_img(r), x + 10 * math.sin(lt * 1.3 + i), y - lt * 14, alpha=R.ease_out(u), scale=R.ease_back(u) * tw)
    u = R.prog(lt, 0.0, 0.6)
    sx, sy = R.squash(u)
    R.put(c, R.icon(300), W / 2, 700, alpha=R.prog(lt, 0, 0.2), scale=0.45 + 0.55 * R.ease_back(u), sx=sx, sy=sy)
    u0 = R.prog(lt, 0.15, 0.4) if MARKS else 0.0
    R.put(c, R.pill("YOUR TURN", 44, fg=R.YELLOW, bg=R.INK), W / 2, 450, alpha=R.clamp(u0 * 3), scale=0.5 + 0.5 * R.ease_back(u0))
    u1 = R.ease_out(R.prog(lt, 0.25, 0.45))
    R.put(c, R.wordmark(140), W / 2, 970 + (1 - u1) * 50, alpha=u1)
    if MARKS:
        u2 = R.ease_out(R.prog(lt, 0.45, 0.45))
        R.put(c, R.text_img("You'd plant it right.", 54, 800, R.INK), W / 2, 1078 + (1 - u2) * 36, alpha=u2)
    u3 = R.prog(lt, 0.8, 0.5)
    R.put(c, R.pill(CTA, 52, border=6), W / 2, 1250, alpha=R.clamp(u3 * 2), scale=0.6 + 0.4 * R.ease_back(u3))
    if lt > 1.6:
        pulse = 0.5 - 0.5 * math.cos((lt - 1.6) * 2 * math.pi / 1.4)
        R.put(c, R.pill(CTA, 52, border=6), W / 2, 1250, alpha=0.22 * (1 - pulse), scale=1 + 0.12 * pulse)
    return c


# ---------------------------------------------------------------- timeline
def plan_hit(s):
    h = L.plan_shot(s)
    h["events"] = [(t, c) for t, c in h["events"] if c != "fail"]   # the bot's refused drops: noise here
    return {**h, "hold_at": h["pod"], "boom_at": h["pop"], "hold": 0.0}


def timeline():
    shots = [plan_hit(s) if s.get("kind") == "hit" else plan_shot(s) for s in SHOTS]
    t = 0.0
    for i, s in enumerate(shots):
        s["start"] = t
        t += s["len"] - (XF if i < len(shots) - 1 else XF_END)
    return shots, t, t + END_LEN


def frame_at(shots, end_at, t):
    img = None
    for i, s in enumerate(shots):
        lt = t - s["start"]
        if lt < 0 or lt >= s["len"]:
            continue
        fr = shot_frame(s, lt)
        a = 1.0 if i == 0 else R.ease_in_out(lt / XF)
        img = fr if img is None or a >= 1 else Image.blend(img, fr, a)
    if t >= end_at:
        ec = end_card(t - end_at)
        a = R.ease_in_out((t - end_at) / XF_END)
        img = ec if img is None or a >= 1 else Image.blend(img, ec, a)
    return img.convert("RGB")


def stills(shots, end_at, dur):
    times = []
    for s in shots:
        times += [s["start"] + min(0.9, s["hold_at"] * 0.6), s["start"] + s["hold_at"] + s["hold"] * 0.5,
                  s["start"] + min(s["len"] - 0.45, s["boom_at"] + 0.17), s["start"] + min(s["len"] - 0.05, s["boom_at"] + 0.75)]
    times += [end_at + 0.5, dur - 0.3]
    thumbs = []
    for t in times:
        f = frame_at(shots, end_at, t)
        d = ImageDraw.Draw(f)
        for y in (R.SAFE_TOP, R.SAFE_BOT):
            d.line([(0, y), (W, y)], fill=(230, 30, 30), width=5)
        d.text((16, R.SAFE_TOP + 8), f"t={t:.2f}", font=R.font(44, 900), fill=(230, 30, 30))
        thumbs.append(f.resize((324, 576), Image.LANCZOS))
    cols = 4
    rows = math.ceil(len(thumbs) / cols)
    sheet_img = Image.new("RGB", (cols * 334 - 10, rows * 586 - 10), (0, 0, 0))
    for i, th in enumerate(thumbs):
        sheet_img.paste(th, ((i % cols) * 334, (i // cols) * 586))
    sheet_img.save(OUT / "_stills-miss.png")
    print("wrote", OUT / "_stills-miss.png")


def main():
    shots, end_at, dur = timeline()
    for s in shots:
        print(f"{s['clip']}: start {s['start']:.2f}s len {s['len']:.2f}s hold at +{s['hold_at']:.2f} blast at +{min(s['boom_at'], 99):.2f}")
    print(f"end card at {end_at:.2f}s, total {dur:.2f}s")
    if "--stills" in sys.argv[1:]:
        stills(shots, end_at, dur)
        return
    L.XF, L.XF_END = XF, XF_END          # the sound mix splits shots at these cross-fades
    L.frame_at = frame_at                # render_video draws through this
    L.SKIP_CUES = set()                  # "fail" is this video's miss sting (Pip's own refusals are dropped in plan_shot)
    video = OUT / "miss.mp4"
    if "--audio" not in sys.argv[1:]:    # --audio: keep the picture, redo the sound
        L.render_video(shots, end_at, dur, video)
    wav = OUT / "_miss.wav"
    # Music drops away through each hold and comes back on the blast.
    ducks = [(s["start"] + s["hold_at"], s["hold"] + HOLD_BEFORE / FPS, -10.0) for s in shots] if MARKS else []
    events = L.mix_audio(shots, end_at, dur, wav, extra_ducks=ducks)
    L.mux(video, wav)
    wav.unlink()
    (OUT / "_miss-events.json").write_text(json.dumps(events))
    s0 = shots[-1]  # cover: the wrong pod, fuse lit
    frame_at(shots, end_at, s0["start"] + s0["hold_at"] + s0["hold"] * 0.75).save(OUT / "miss-cover.png")
    print("wrote", video)


if __name__ == "__main__":
    main()
