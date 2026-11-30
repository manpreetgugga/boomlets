"""Render the Boomlets launch Reel (1080x1920, 30 fps, H.264 + AAC, -14 LUFS)
from real gameplay clips.

    python marketing/reels/find_clips.py ...      # find pod -> pop moments (optional)
    python marketing/reels/render_clips.py        # render the clips (frames + cue logs)
    python marketing/reels/make_launch.py         # out/launch.mp4 + out/launch-cover.png
    python marketing/reels/make_launch.py --stills   # out/_stills-launch.png only

Each shot is cut from its clip's own sound-cue log: from LEAD seconds before
the pod drop to TAIL after the critter pops (or the boss is hit). Game feel
added in the edit: a short freeze on each pop, a decaying shake on each
blast, eased caption pops and soft cross-fades. Sound is the game's own: the
cues it played (tools/record_clip.gd logs them) placed on their frames, over
its Sorbet Skies theme, which ducks under blasts.

Instagram covers the top 250 px and bottom 450 px, so text stays between
SAFE_TOP and SAFE_BOT (make_reels.py).
"""
import json
import math
import random
import re
import struct
import subprocess
import sys
import wave
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

import make_reels as R

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OUT = HERE / "out"
CLIPS = OUT / "_clips"
W, H, FPS = 1080, 1920, 30

LEAD, TAIL = 1.0, 0.9      # seconds kept before the pod drop and after the pop
XF = 0.45                  # cross-fade between shots
XF_END = 0.55              # last shot into the end card
END_LEN = 3.5
FREEZE = 3                 # frames held on each pop (hit-stop)
BADGE_Y, TITLE_Y, PILL_Y = 330, 440, 548

SHOTS = [  # facts checked in code: 25 worlds x 6 levels, a boss per world, 3 stars a level
    dict(clip="meadow", hits=1, badge="OUT NOW", title="Plant a pod.", sub="Pop the critters!"),
    dict(clip="comet", hits=2, after=1.5, title="25 worlds", sub="each with its own twist"),
    dict(clip="slime", hits=1, title="150 levels", sub="450 stars to collect"),
    dict(clip="boss_candy", hits=1, title="25 boss battles", sub="Blast them all!"),
]
CTA = "Free on Google Play"


# ---------------------------------------------------------------- shots
# Saved frames lag the cue log (render latency): measured on the clips, a pod
# shows 2 frames after its "place" cue, a blast's first flames 3 frames after
# "boom"/"pop", and the blast is at full size 4 frames after.
LAG = {"place": 2, "step": 2}
LAG_DEFAULT = 3
FREEZE_AT = 4


def cue_frame(t, cue=""):
    """The saved frame where a cue logged at t (s) shows."""
    return round(t * FPS) + LAG.get(cue, LAG_DEFAULT)


def plan_shot(s):
    d = json.loads((CLIPS / s["clip"] / "cues.json").read_text())
    n, cues = d["frames"], d["cues"]
    places = [t for t, c in cues if c == "place"]
    hits = [t for t, c in cues if c in ("pop", "boss_hit")]
    hurts = [t for t, c in cues if c == "hurt"]
    for p in places:
        if p < s.get("after", 0.0):
            continue
        mine = [h for h in hits if 1.9 <= h - p <= 2.9]
        if not mine:
            continue
        last = mine[0]
        a = max(0.0, p - LEAD)
        if s["hits"] > 1:  # another pop inside the shot (an earlier pod's, say)
            more = [h for h in hits if a + 0.4 <= h <= last + 2.6 and abs(h - mine[0]) > 0.2]
            if len(more) >= s["hits"] - 1:
                last = max(last, sorted(more)[s["hits"] - 2])
        b = min((n - 1) / FPS, last + TAIL)
        if any(a - 0.3 <= x <= b for x in hurts):
            continue
        fa, fb = round(a * FPS), min(n - 1, round(b * FPS))
        hit_frames = {round(t * FPS) + FREEZE_AT for t in hits if a <= t <= b}
        seq = []      # source frame per output frame, pops held FREEZE extra frames
        first = {}
        for f in range(fa, fb + 1):
            first.setdefault(f, len(seq))
            seq.append(f)
            if f in hit_frames:
                seq += [f] * FREEZE
        inside = [(t, c) for t, c in cues if t >= 0 and fa <= cue_frame(t, c) <= fb]
        events = [(first[cue_frame(t, c)] / FPS, c) for t, c in inside]   # (local time, cue)
        shakes = {}   # one shake per frame: a boom and a boss hit together don't add up
        for t, c in inside:
            if c in ("boom", "boss_hit"):
                k = first[cue_frame(t, c)]
                shakes[k] = max(shakes.get(k, 0), 16 if c == "boss_hit" else 9)
        shakes = sorted(shakes.items())
        return {**s, "seq": seq, "events": events, "shakes": shakes, "len": len(seq) / FPS,
                "pod": first[cue_frame(p, "place")] / FPS, "pop": first[cue_frame(mine[0], "pop")] / FPS}
    raise SystemExit(f"{s['clip']}: no clean pod -> pop moment in its cue log")


@lru_cache(8)
def src_frame(clip, f):
    return Image.open(CLIPS / clip / f"f_{f:05d}.png").convert("RGB")


@lru_cache(None)
def top_shade():
    """Soft ink shade behind the captions so they read over any world."""
    g = Image.new("L", (1, H), 0)
    for y in range(H):
        g.putpixel((0, y), int(115 * R.clamp(1 - (y - 120) / 640)) if y < 760 else 0)
    shade = Image.new("RGBA", (W, H), R.INK + (0,))
    shade.putalpha(g.resize((W, H)))
    return shade


def shake_offset(shot, k):
    dx = dy = 0.0
    for k0, amp in shot["shakes"]:
        lt = (k - k0) / FPS
        if 0 <= lt < 0.28:
            d = (1 - lt / 0.28) ** 2
            dx += amp * d * math.sin(lt * 90)
            dy += amp * 0.7 * d * math.cos(lt * 71)
    return dx, dy


def captions(canvas, shot, lt):
    """Badge, title and pill pop in (eased overshoot + squash), then lift away."""
    end = shot["len"] - XF - 0.05
    out = R.prog(lt, end - 0.3, 0.3)
    lift = -40 * R.ease_in_out(out)
    fade = 1 - out
    if shot.get("badge"):
        u = R.prog(lt, 0.1, 0.45)
        sx, sy = R.squash(u, 0.18)
        put_on(canvas, R.pill(shot["badge"], 46, fg=R.YELLOW, bg=R.INK), W / 2, BADGE_Y + lift,
               alpha=R.clamp(u * 3) * fade, scale=0.5 + 0.5 * R.ease_back(u), sx=sx, sy=sy)
    t0 = 0.3 if shot.get("badge") else 0.25
    u = R.prog(lt, t0, 0.5)
    sx, sy = R.squash(u, 0.16)
    put_on(canvas, title_img(shot["title"]), W / 2, TITLE_Y + lift + (1 - R.ease_out(u)) * 30,
           alpha=R.clamp(u * 3) * fade, scale=0.7 + 0.3 * R.ease_back(u), sx=sx, sy=sy)
    u2 = R.ease_out(R.prog(lt, t0 + 0.18, 0.4))
    put_on(canvas, R.pill(shot["sub"], 42, border=5), W / 2, PILL_Y + lift + (1 - u2) * 36, alpha=u2 * fade)


@lru_cache(None)
def title_img(text):
    return R.text_img(text, 96, 1000, R.YELLOW, stroke=13)


def put_on(canvas, img, cx, cy, **kw):
    R.put(canvas, img, cx, cy, **kw)


def shot_frame(shot, lt):
    k = min(len(shot["seq"]) - 1, max(0, int(lt * FPS + 1e-6)))
    img = src_frame(shot["clip"], shot["seq"][k])
    # Slow push-in across the shot (smooth, not snappy) with room for the shake.
    z = 1.04 + 0.035 * R.ease_in_out(lt / max(shot["len"], 0.1))
    zw, zh = round(W * z), round(H * z)
    big = img.resize((zw, zh), Image.BILINEAR)
    dx, dy = shake_offset(shot, k)
    x0 = int((zw - W) / 2 + dx)
    y0 = int((zh - H) / 2 + dy)
    fr = big.crop((x0, y0, x0 + W, y0 + H)).convert("RGBA")
    fr.alpha_composite(top_shade())
    captions(fr, shot, lt)
    return fr


# ---------------------------------------------------------------- end card
def end_card(t_local):
    c = R.background().copy()
    lt = t_local
    for i, (x, y, r, delay) in enumerate(R.STARS):
        u = R.prog(lt, 0.45 + delay, 0.35)
        if u <= 0:
            continue
        tw = 1 + 0.12 * math.sin((lt + i) * 4.0)
        R.put(c, R.star_img(r), x + 10 * math.sin(lt * 1.3 + i), y - lt * 14,
              alpha=R.ease_out(u), scale=R.ease_back(u) * tw)
    u = R.prog(lt, 0.0, 0.6)
    sx, sy = R.squash(u)
    R.put(c, R.icon(300), W / 2, 700, alpha=R.prog(lt, 0, 0.2), scale=0.45 + 0.55 * R.ease_back(u), sx=sx, sy=sy)
    u0 = R.prog(lt, 0.15, 0.4)
    R.put(c, R.pill("OUT NOW", 44, fg=R.YELLOW, bg=R.INK), W / 2, 450, alpha=R.clamp(u0 * 3),
          scale=0.5 + 0.5 * R.ease_back(u0))
    u1 = R.ease_out(R.prog(lt, 0.25, 0.45))
    R.put(c, R.wordmark(140), W / 2, 970 + (1 - u1) * 50, alpha=u1)
    u2 = R.ease_out(R.prog(lt, 0.45, 0.45))
    R.put(c, R.text_img("Plant pods. Pop critters.", 50, 800, R.INK), W / 2, 1078 + (1 - u2) * 36, alpha=u2)
    u3 = R.prog(lt, 0.8, 0.5)
    R.put(c, R.pill(CTA, 52, border=6), W / 2, 1250, alpha=R.clamp(u3 * 2), scale=0.6 + 0.4 * R.ease_back(u3))
    if lt > 1.6:  # gentle pulse on the button to hold the eye
        pulse = 0.5 - 0.5 * math.cos((lt - 1.6) * 2 * math.pi / 1.4)
        R.put(c, R.pill(CTA, 52, border=6), W / 2, 1250, alpha=0.22 * (1 - pulse), scale=1 + 0.12 * pulse)
    return c


# ---------------------------------------------------------------- timeline
def timeline():
    shots = [plan_shot(s) for s in SHOTS]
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


def render_video(shots, end_at, dur, path):
    cmd = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
           "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
           "-c:v", "libx264", "-preset", "slow", "-crf", "17", "-pix_fmt", "yuv420p",
           "-profile:v", "high", "-r", str(FPS), "-movflags", "+faststart", str(path)]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
    n = round(dur * FPS)
    for i in range(n):
        proc.stdin.write(frame_at(shots, end_at, i / FPS).tobytes())
        if i % 60 == 0:
            print(f"launch: {i}/{n}", flush=True)
    proc.stdin.close()
    if proc.wait() != 0:
        raise SystemExit("ffmpeg failed")


# ---------------------------------------------------------------- sound
SR = 44100
SFX_DIR = CLIPS / "_sfx"
FILES = {  # core/Sfx.gd FILES; the rest are synthesised there and dumped by record_clip --dump-sfx
    "pickup": "pickup.wav", "click": "ui_click.wav", "win": "level_complete.wav", "step": "step.wav",
    "error": "error.wav", "whoosh": "whoosh.wav", "teleport": "bounce.wav", "snap": "snap.wav",
}
GAIN = {"crunch": -1.0, "boom": -3.0, "place": -4.0, "step": -16.0, "pop": -5.0}  # core/Sfx.gd GAIN (step a bit lower)
SKIP_CUES = {"fail"}   # the autoplay's refused drops (Pip shakes his head): noise in a trailer
MUSIC = ROOT / "audio" / "music" / "sorbet_skies.wav"
MUSIC_DB = -9.0
DUCK_DB = -5.0
LOUD = "I=-14:TP=-2.5:LRA=11"


def db(x):
    return 10 ** (x / 20)


def read_wav(path):
    with wave.open(str(path)) as w:
        sr, ch, sw, n = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.getnframes()
        raw = w.readframes(n)
    assert sw == 2, path
    vals = struct.unpack(f"<{n * ch}h", raw)
    mono = [sum(vals[i:i + ch]) / (ch * 32768.0) for i in range(0, len(vals), ch)] if ch > 1 else [v / 32768.0 for v in vals]
    return sr, mono


@lru_cache(None)
def cue_sound(cue):
    p = ROOT / "audio" / "sfx" / FILES[cue] if cue in FILES else SFX_DIR / f"{cue}.wav"
    if not p.exists():
        return None
    return read_wav(p)


def resampled(sr, data, pitch=1.0):
    step = sr / SR * pitch
    n = int((len(data) - 1) / step)
    out = [0.0] * n
    for i in range(n):
        x = i * step
        j = int(x)
        f = x - j
        out[i] = data[j] * (1 - f) + data[j + 1] * f
    return out


def mix_audio(shots, end_at, dur, wav_path, extra_ducks=()):
    n = int(dur * SR) + 1
    sfx = [0.0] * n
    rnd = random.Random(5)
    duck_times = list(extra_ducks)   # (time, hold, depth dB) from the caller
    events = []
    for i, s in enumerate(shots):
        lo = s["start"] + (XF / 2 if i > 0 else -1)       # each shot owns its sound from mid cross-fade
        hi = s["start"] + s["len"] - ((XF if i < len(shots) - 1 else XF_END) / 2)
        last_step = -9.0
        for lt, cue in s["events"]:
            t = s["start"] + lt
            if not (lo <= t < hi) or cue in SKIP_CUES:
                continue
            if cue == "step":
                if t - last_step < 0.24:
                    continue
                last_step = t
            events.append((t, cue))
    events.append((end_at + 0.12, "win"))
    for t, cue in events:
        snd = cue_sound(cue)
        if snd is None:
            print("no sound for cue", cue)
            continue
        sr, data = snd
        jitter = 0.0 if cue in ("win", "gate") else 0.06
        samples = resampled(sr, data, 1.0 + rnd.uniform(-jitter, jitter))
        g = db(GAIN.get(cue, -2.0))
        i0 = int(t * SR)
        for k, v in enumerate(samples):
            if i0 + k < n:
                sfx[i0 + k] += v * g
        if cue in ("boom", "pop", "boss_hit", "crunch"):
            duck_times.append((t, 0.35, DUCK_DB))
        if cue == "win":
            duck_times.append((t, 2.4, -8.0))
    # Music: the game's theme, ducked under blasts, faded at both ends.
    msr, mdata = read_wav(MUSIC)
    music = resampled(msr, mdata)
    ctl = 100  # duck envelope at 100 Hz, smoothed
    m = int(dur * ctl) + 2
    target = [0.0] * m
    for t, hold, depth in duck_times:
        for k in range(int((t - 0.02) * ctl), int((t + hold) * ctl)):
            if 0 <= k < m:
                target[k] = min(target[k], depth)
    env = [0.0] * m
    cur = 0.0
    for k in range(m):
        rate = 0.5 if target[k] < cur else 0.06  # fast attack, slow release
        cur += (target[k] - cur) * rate
        env[k] = cur
    out = [0.0] * n
    fade_out_at = dur - 1.3
    for i in range(n):
        t = i / SR
        v = music[i % len(music)] * db(MUSIC_DB + env[min(m - 1, int(t * ctl))])
        v *= R.clamp(t / 0.25) * (1 - R.clamp((t - fade_out_at) / 1.3))
        out[i] = v + sfx[i]
    peak = max(1e-6, max(abs(x) for x in out))
    scale = 0.89 / peak if peak > 0.89 else 1.0
    with wave.open(str(wav_path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, x * scale)) * 32767)) for x in out))
    return events


def measure(wav):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(wav), "-af", f"loudnorm={LOUD}:print_format=json",
                        "-f", "null", "-"], capture_output=True, text=True, check=True)
    return json.loads(re.search(r"\{[^{}]*\}", r.stderr[r.stderr.rfind("[Parsed_loudnorm"):]).group(0))


def mux(video, wav):
    m = measure(wav)
    af = (f"loudnorm={LOUD}:measured_I={m['input_i']}:measured_TP={m['input_tp']}"
          f":measured_LRA={m['input_lra']}:measured_thresh={m['input_thresh']}"
          f":offset={m['target_offset']}:linear=true")
    tmp = video.with_name("_launch-av.mp4")
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(video), "-i", str(wav),
                    "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy", "-af", af, "-ar", "48000", "-ac", "2",
                    "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart", str(tmp)], check=True)
    tmp.replace(video)
    print("audio: pass-1 input", m["input_i"], "LUFS")


# ---------------------------------------------------------------- main
def stills(shots, end_at, dur):
    times = []
    for s in shots:
        times += [s["start"] + 0.9, s["start"] + s["pop"] + 0.05]
    times += [end_at + 0.4, dur - 0.3]
    thumbs = []
    for t in times:
        f = frame_at(shots, end_at, t)
        d = ImageDraw.Draw(f)
        for y in (R.SAFE_TOP, R.SAFE_BOT):
            d.line([(0, y), (W, y)], fill=(230, 30, 30), width=5)
        d.text((16, R.SAFE_TOP + 8), f"t={t:.2f}", font=R.font(44, 900), fill=(230, 30, 30))
        thumbs.append(f.resize((324, 576), Image.LANCZOS))
    cols = 5
    rows = math.ceil(len(thumbs) / cols)
    sheet = Image.new("RGB", (cols * 334 - 10, rows * 586 - 10), (0, 0, 0))
    for i, th in enumerate(thumbs):
        sheet.paste(th, ((i % cols) * 334, (i // cols) * 586))
    sheet.save(OUT / "_stills-launch.png")
    print("wrote", OUT / "_stills-launch.png")


def main():
    shots, end_at, dur = timeline()
    for s in shots:
        print(f"{s['clip']}: start {s['start']:.2f}s len {s['len']:.2f}s pod at +{s['pod']:.2f} pop at +{s['pop']:.2f}")
    print(f"end card at {end_at:.2f}s, total {dur:.2f}s")
    if "--stills" in sys.argv[1:]:
        stills(shots, end_at, dur)
        return
    OUT.mkdir(exist_ok=True)
    video = OUT / "launch.mp4"
    render_video(shots, end_at, dur, video)
    wav = OUT / "_launch.wav"
    events = mix_audio(shots, end_at, dur, wav)
    mux(video, wav)
    wav.unlink()
    (OUT / "_launch-events.json").write_text(json.dumps(events))
    s0 = shots[0]   # cover: Pip beside the pod he just planted, captions in, a critter in view
    frame_at(shots, end_at, s0["start"] + s0["pod"] + 0.38).save(OUT / "launch-cover.png")
    print("wrote", video)


if __name__ == "__main__":
    main()
