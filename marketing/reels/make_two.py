"""Render the Boomlets "You have 2 seconds" Reel / Short (1080x1920, 30 fps,
H.264 + AAC, -14 LUFS), about 20 s, all real gameplay. Every pod is a
two-second countdown (fuse 2.1-2.4 s, game/Arena.gd); the video is cut to it.

    python marketing/reels/render_two.py render ...   # the extra clips (see that file)
    python marketing/reels/make_two.py               # out/two-seconds.mp4 + out/two-seconds-cover.png
    python marketing/reels/make_two.py --stills      # out/_stills-two.png only
    python marketing/reels/make_two.py --preview 3.6 # out/_two-preview.mp4: the first 3.6 s, with sound
    python marketing/reels/make_two.py --audio       # redo the sound on the rendered picture

Beats:
  hook      Pip drops a pod by Captain Clawdia; "You have / 2 seconds." counts
            down to "1 second." and the boss is hit
  meadow    "Plant." "Run." "Pop!"
  montage   three worlds, hard cuts, each built round its blast ("25 WORLDS")
  party     five pods at once, slowing to half speed into the first boom
  bosses    three boss close-ups, "25 bosses."
  end card  icon, BOOMLETS, "Free on Google Play"; the last frames fade into
            the first, so the Reel loops cleanly

Built on make_launch.py (clip frames, cue timing, shake, sound mix, loudness).
Game feel added in the edit: hard cuts with a punch-in zoom, a 3-frame
hit-stop on each pop (and on each montage shot's blast), a decaying shake and
a small zoom kick on every blast, eased caption pops with squash.
Facts checked in code / README: 25 worlds x 6 levels, a boss per world,
Party pickup = 5 pods at once (PARTY_PODS), fuse 2.1-2.4 s.
"""
import json
import math
import re
import subprocess
import sys
from functools import lru_cache

from PIL import Image, ImageDraw

import make_launch as L
import make_reels as R

OUT, CLIPS = L.OUT, L.CLIPS
W, H, FPS = L.W, L.H, L.FPS
FREEZE = 3            # hit-stop frames
SLOW = 0.5            # Pod Party: game speed just before the first boom
PUNCH, PUNCH_T = 0.10, 0.22   # zoom-in a hard cut starts with, and how fast it settles
XF_END = 0.3          # last shot into the end card
END_LEN = 3.3         # end card, including the loop fade
LOOP_XF = 0.3         # end card into the hook's first frame
DROP = {"fail", "pickup", "step"}
BOSS_FREEZE_AT = 6

SHOTS = [
    # focus near the top: the zoom keeps the board low, clear of the countdown
    dict(clip="boss_candy", a=2.0, b=4.95, kind="hook", punch=False, focus=(540, 150)),
    dict(clip="meadow", a=1.85, b=4.9, kind="words"),
    dict(clip="comet", a=3.55, b=4.95, kind="montage", title="Orbiting asteroids", freeze_boom=True),
    dict(clip="mirror", a=2.15, b=3.55, kind="montage", title="Mirrors bend blasts", freeze_boom=True),
    dict(clip="dominoes", a=2.2, b=4.45, kind="montage", title="Topple dominoes!", freeze_boom=True),
    dict(clip="party_d", a=0.0, after=1.2, kind="party", slow=0.6, freeze_boom=True),
    dict(clip="face_w9", a=0.45, b=1.05, kind="boss", star="star_1"),
    dict(clip="face_w11", a=0.45, b=1.05, kind="boss", star="star_2"),
    dict(clip="face_w25", a=0.45, b=1.05, kind="boss", star="star_3"),
]
BOSS_FOCUS = (540, 600)      # zoom centre on the boss close-ups (boss in the upper third)
BOSS_TEXT_Y = 1330


# ---------------------------------------------------------------- shots
def plan(s):
    d = json.loads((CLIPS / s["clip"] / "cues.json").read_text())
    n, cues = d["frames"], d["cues"]
    cues = [(t, c) for t, c in cues if t >= 0 and c not in DROP]
    if s["kind"] == "boss":
        cues = []                                  # the close-ups' own start-up cues are noise
    if s.get("b") is None:                          # Pod Party: run on past the first boom
        s = {**s, "b": min(t for t, c in cues if c == "boom") + s["after"]}
    fa, fb = round(s["a"] * FPS), min(n - 1, round(s["b"] * FPS))
    inside = [(t, c) for t, c in cues if fa <= L.cue_frame(t, c) <= fb]
    booms = [t for t, c in inside if c == "boom"]
    # Hit-stop frame: the blast at full size. A hit boss blinks (gone on cue
    # +3, +4 and +7), so its freeze waits for +6, where it shows in the blast.
    boss_t = [t for t, c in inside if c == "boss_hit"]
    freeze = {round(t * FPS) + (BOSS_FREEZE_AT if any(abs(t - b) < 0.05 for b in boss_t) else L.FREEZE_AT)
              for t, c in inside if c in ("pop", "boss_hit")}
    if s.get("freeze_boom") and booms:
        freeze.add(round(booms[0] * FPS) + L.FREEZE_AT)
    slow0 = slow1 = None
    if s.get("slow") and booms:                    # ease down to SLOW, back to full speed on the boom
        slow1 = L.cue_frame(booms[0], "boom")
        slow0 = slow1 - s["slow"] * FPS
    seq, pos, done = [], float(fa), set()
    while pos <= fb + 1e-6:
        seq.append(pos)
        f = round(pos)
        if f in freeze and f not in done:
            done.add(f)
            seq[-1] = float(f)
            seq += [float(f)] * FREEZE
        v = 1.0
        if slow0 is not None and slow0 <= pos < slow1:
            u = R.clamp((pos - slow0) / (0.35 * (slow1 - slow0)))
            v = 1 - (1 - SLOW) * u * u * (3 - 2 * u)
        nxt = pos + v
        if slow1 is not None and pos < slow1 < nxt:
            nxt = float(slow1)                     # land exactly on the boom frame
        pos = nxt

    def k_of(frame):
        return next((k for k, p in enumerate(seq) if p >= frame - 1e-6), len(seq) - 1)

    events = [(k_of(L.cue_frame(t, c)) / FPS, c) for t, c in inside]
    first = {}
    for t, c in reversed(inside):
        first[c] = k_of(L.cue_frame(t, c)) / FPS
    shakes = {}
    for t, c in inside:
        if c in ("boom", "boss_hit"):
            k = k_of(L.cue_frame(t, c))
            shakes[k] = max(shakes.get(k, 0), 16 if c == "boss_hit" else 9)
    out = {**s, "n": n, "seq": seq, "events": events, "first": first,
           "shakes": sorted(shakes.items()), "len": len(seq) / FPS}
    if s["kind"] == "hook":                        # the countdown's tick: halfway from the drop to the hit
        out["tick"] = first["place"] + (first["boss_hit"] - first["place"]) / 2
        out["events"].append((out["tick"], "click"))
    if s["kind"] == "boss":
        out["events"] = [(0.0, s["star"])]
    if s["kind"] == "party":
        out["boom_at"] = first["boom"]
        out["slow_at"] = k_of(slow0) / FPS if slow0 is not None else out["boom_at"]
    return out


@lru_cache(None)
def bottom_shade():
    g = Image.new("L", (1, H), 0)
    for y in range(H):
        g.putpixel((0, y), int(120 * R.clamp((y - 1080) / 300)) if y < 1560 else int(120 * R.clamp((1700 - y) / 140)))
    shade = Image.new("RGBA", (W, H), R.INK + (0,))
    shade.putalpha(g.resize((W, H)))
    return shade


def shot_frame(s, lt, t):
    k = min(len(s["seq"]) - 1, max(0, int(lt * FPS + 1e-6)))
    pos = s["seq"][k]
    f0 = int(math.floor(pos + 1e-6))
    img = L.src_frame(s["clip"], f0)
    if pos - f0 > 0.02 and f0 + 1 < s["n"]:        # slow motion: blend towards the next frame
        img = Image.blend(img, L.src_frame(s["clip"], f0 + 1), pos - f0)
    z = 1.04 + 0.035 * R.ease_in_out(lt / max(s["len"], 0.1))
    if s.get("punch", True):
        z += PUNCH * (1 - R.ease_out(lt / PUNCH_T))
    kick = 0.0
    for k0, amp in s["shakes"]:
        u = (k - k0) / FPS
        if 0 <= u < 0.3:
            kick += 0.0028 * amp * (1 - u / 0.3) ** 2
    z += min(kick, 0.05)
    focus = s.get("focus", (W / 2, H / 2))
    if s["kind"] == "boss":
        z += 0.10
        focus = BOSS_FOCUS
    zw, zh = round(W * z), round(H * z)
    big = img.resize((zw, zh), Image.BILINEAR)
    dx, dy = L.shake_offset(s, k)
    x0 = int(min(max(focus[0] * (z - 1) + dx, 0), zw - W))
    y0 = int(min(max(focus[1] * (z - 1) + dy, 0), zh - H))
    fr = big.crop((x0, y0, x0 + W, y0 + H)).convert("RGBA")
    fr.alpha_composite(bottom_shade() if s["kind"] == "boss" else L.top_shade())
    CAPTIONS[s["kind"]](fr, s, lt, t)
    return fr


# ---------------------------------------------------------------- captions
@lru_cache(None)
def txt(text, size, color=R.YELLOW, stroke=None):
    return R.text_img(text, size, 1000, color, stroke=stroke if stroke is not None else max(8, size // 9))


def pop_in(u, k=0.2):
    """(alpha, scale, sx, sy) for an eased overshoot pop with squash."""
    sx, sy = R.squash(u, k)
    return R.clamp(u * 4), 0.6 + 0.4 * R.ease_back(u), sx, sy


def cap_hook(fr, s, lt, t):
    p, hit, tick = s["first"]["place"], s["first"]["boss_hit"], s["tick"]
    out = R.prog(lt, hit - 0.02, 0.16)             # the words burst away on the hit
    if out >= 1:
        return
    grow, al = 1 + 0.3 * R.ease_out(out), 1 - out
    bump = 1 + 0.07 * (1 - R.ease_out(R.prog(lt, p, 0.25))) if lt >= p else 1.0   # a beat on the drop
    R.put(fr, txt("You have", 74, R.WHITE, 10), W / 2, 318, alpha=al, scale=grow * bump)
    if lt < tick:
        R.put(fr, txt("2 seconds.", 142), W / 2, 432, alpha=al, scale=grow * bump)
    else:
        a, sc, sx, sy = pop_in(R.prog(lt, tick, 0.3))
        R.put(fr, txt("1 second.", 142), W / 2, 432, alpha=al * a, scale=grow * sc, sx=sx, sy=sy)


def cap_words(fr, s, lt, t):
    p = s["first"]["place"]
    cur = None
    for w, t0 in (("Plant.", p), ("Run.", p + 0.62), ("Pop!", s["first"]["pop"])):
        if lt >= t0:
            cur = (w, t0)
    if cur:
        a, sc, sx, sy = pop_in(R.prog(lt, cur[1], 0.3))
        R.put(fr, txt(cur[0], 170), W / 2, 470, alpha=a, scale=sc, sx=sx, sy=sy)


def cap_montage(fr, s, lt, t):
    a, sc, sx, sy = pop_in(R.prog(t - GROUPS["montage"], 0.05, 0.4))
    R.put(fr, R.pill("25 WORLDS", 46, fg=R.YELLOW, bg=R.INK), W / 2, L.BADGE_Y, alpha=a, scale=sc, sx=sx, sy=sy)
    u = R.prog(lt, 0.03, 0.26)
    sx, sy = R.squash(u, 0.16)
    R.put(fr, L.title_img(s["title"]), W / 2, L.TITLE_Y + 20 + (1 - R.ease_out(u)) * 26,
          alpha=R.clamp(u * 3), scale=0.75 + 0.25 * R.ease_back(u), sx=sx, sy=sy)


def cap_party(fr, s, lt, t):
    a, sc, sx, sy = pop_in(R.prog(lt, 0.08, 0.36))
    R.put(fr, txt("Pod Party!", 140), W / 2, 420, alpha=a, scale=sc, sx=sx, sy=sy)
    u = R.ease_out(R.prog(lt, 0.32, 0.36))
    R.put(fr, R.pill("5 pods at once", 46, border=5), W / 2, 560 + (1 - u) * 34, alpha=u)


def cap_boss(fr, s, lt, t):
    a, sc, sx, sy = pop_in(R.prog(t - GROUPS["boss"], 0.04, 0.36))
    beat = 1 + 0.06 * (1 - R.ease_out(R.prog(lt, 0.0, 0.2)))   # a bump on every face
    R.put(fr, txt("25 bosses.", 150), W / 2, BOSS_TEXT_Y, alpha=a, scale=sc * beat, sx=sx, sy=sy)


CAPTIONS = {"hook": cap_hook, "words": cap_words, "montage": cap_montage, "party": cap_party, "boss": cap_boss}
GROUPS = {}


# ---------------------------------------------------------------- timeline
def timeline():
    shots = [plan(s) for s in SHOTS]
    t = 0.0
    for s in shots:
        s["start"] = t
        GROUPS.setdefault(s["kind"], t)
        t += s["len"]                                  # hard cuts
    end_at = t - XF_END
    return shots, end_at, end_at + END_LEN


DUR = None


def frame_at(shots, end_at, t):
    img = None
    for s in shots:
        lt = t - s["start"]
        if 0 <= lt < s["len"]:
            img = shot_frame(s, lt, t)
            break
    if t >= end_at:
        ec = L.end_card(t - end_at)
        a = R.ease_in_out((t - end_at) / XF_END)
        img = ec if img is None or a >= 1 else Image.blend(img, ec, a)
    if DUR is not None and t >= DUR - LOOP_XF:       # loop: fade into the hook's first frame
        a = R.ease_in_out((t - (DUR - LOOP_XF)) / LOOP_XF)
        img = Image.blend(img, shot_frame(shots[0], 0.0, 0.0), a)
    return img.convert("RGB")


# ---------------------------------------------------------------- output
# make_launch's mux lands about 2 dB short of -14 LUFS: the blasts are short
# peaks some 20 dB over the average, so loudnorm can't apply its gain linearly
# and falls back, and a limiter alone just flattens the blasts without lifting
# the average. Here: a fast compressor (4:1 over -20 dBFS, 0.2 ms attack) to
# tame the blast transients, gain found by measuring, then a peak limiter at
# -3 dBFS sample peak (AAC adds a few tenths on top).
TARGET_I = -14.0
COMP = "acompressor=threshold=0.1:ratio=4:attack=0.2:release=150"


def loudness(path, af=""):
    """(integrated LUFS, true peak dBTP) of path, after the filter chain af."""
    chain = (af + "," if af else "") + "loudnorm=I=-14:TP=-2.5:LRA=11:print_format=json"
    r = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(path), "-af", chain, "-f", "null", "-"],
                       capture_output=True, text=True, check=True)
    m = json.loads(re.search(r"\{[^{}]*\}", r.stderr[r.stderr.rfind("[Parsed_loudnorm"):]).group(0))
    return float(m["input_i"]), float(m["input_tp"])


def mux(video, wav):
    def chain(gain):
        return f"{COMP},volume={gain:.2f}dB,alimiter=limit=0.7:attack=2:release=80:level=0"

    raw_i, raw_tp = loudness(wav)
    gain = 16.0
    for _ in range(2):                     # under the limiter 1 dB of gain gives ~0.65 dB of loudness
        got, _ = loudness(wav, chain(gain))
        gain += (TARGET_I - got) / 0.65
    tmp = video.with_name("_two-av.mp4")
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(video), "-i", str(wav),
                    "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy", "-af", chain(gain), "-ar", "48000", "-ac", "2",
                    "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart", str(tmp)], check=True)
    tmp.replace(video)
    print(f"audio: mix {raw_i:.1f} LUFS (peak {raw_tp:.1f}), gain {gain:+.1f} dB into the limiter")


def stills(shots, end_at, dur):
    times = []
    for s in shots:
        st, f = s["start"], s["first"]
        if s["kind"] == "hook":
            times += [st, st + f["place"] + 0.3, st + s["tick"] + 0.15, st + f["boss_hit"] + 0.13]
        elif s["kind"] == "words":
            times += [st + f["place"] + 0.3, st + f["place"] + 1.0, st + f["pop"] + 0.12]
        elif s["kind"] == "montage":
            times += [st + 0.25, st + min(f.get("boom", 9), f.get("pop", 9)) + 0.15]
        elif s["kind"] == "party":
            times += [st + 0.5, st + s["slow_at"] + 0.4, st + s["boom_at"] + 0.15, st + s["boom_at"] + 0.7]
        else:
            times += [st + 0.3]
    times += [end_at + 1.2, dur - LOOP_XF / 2]
    thumbs = []
    for t in times:
        f = frame_at(shots, end_at, t)
        d = ImageDraw.Draw(f)
        for y in (R.SAFE_TOP, R.SAFE_BOT):
            d.line([(0, y), (W, y)], fill=(230, 30, 30), width=5)
        d.text((16, R.SAFE_TOP + 8), f"t={t:.2f}", font=R.font(44, 900), fill=(230, 30, 30))
        thumbs.append(f.resize((324, 576), Image.LANCZOS))
    cols = 6
    rows = math.ceil(len(thumbs) / cols)
    sheet = Image.new("RGB", (cols * 334 - 10, rows * 586 - 10), (0, 0, 0))
    for i, th in enumerate(thumbs):
        sheet.paste(th, ((i % cols) * 334, (i // cols) * 586))
    sheet.save(OUT / "_stills-two.png")
    print("wrote", OUT / "_stills-two.png")


def main():
    global DUR
    shots, end_at, dur = timeline()
    DUR = dur
    for s in shots:
        print(f"{s['clip']}: start {s['start']:.2f}s len {s['len']:.2f}s cues {s['first']}")
    print(f"end card at {end_at:.2f}s, total {dur:.2f}s")
    a = sys.argv[1:]
    if "--stills" in a:
        stills(shots, end_at, dur)
        return
    L.XF, L.XF_END = 0.0, XF_END           # the sound mix splits shots at these
    L.frame_at = frame_at                  # render_video draws through this
    L.SKIP_CUES = set(DROP)
    preview = float(a[a.index("--preview") + 1]) if "--preview" in a else None
    video = OUT / ("_two-preview.mp4" if preview else "two-seconds.mp4")
    if "--audio" not in a:                 # --audio: keep the rendered picture, redo the sound
        L.render_video(shots, end_at, preview or dur, video)
    wav = OUT / "_two.wav"
    events = L.mix_audio(shots, end_at, dur, wav)
    mux(video, wav)                        # -shortest trims the sound to a preview's length
    wav.unlink()
    if not preview:
        (OUT / "_two-events.json").write_text(json.dumps(events))
        s0 = shots[0]                      # cover: the pod fizzing by the boss, "2 seconds." up
        frame_at(shots, end_at, s0["start"] + s0["first"]["place"] + 0.45).save(OUT / "two-seconds-cover.png")
    print("wrote", video)


if __name__ == "__main__":
    main()
