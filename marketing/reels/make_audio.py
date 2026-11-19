"""Original music bed + sound effects for the Boomlets teaser, muxed into
out/teaser.mp4 at -14 LUFS (two-pass loudnorm).

    python marketing/reels/make_audio.py

Adapted from the Scanaria Reel pipeline (teaser only). Everything is
synthesised here: no samples, no licensed music, no downloaded sound files.
Event times come from reel_timeline.py, the same timeline make_reels.py draws.
Music and effects are mixed on separate buffers; the music ducks about 6 dB
under each effect.
"""
import json
import math
import random
import re
import struct
import subprocess
import wave
from pathlib import Path

import reel_timeline as T

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
SR = 44100
BPM = 120
BEAT = 60 / BPM
KEY = 2  # semitones up from Scanaria's C: D major, a little brighter

CHORDS = [  # I - V - vi - IV, one bar (4 beats) each
    [48, 52, 55, 60],
    [43, 50, 55, 59],
    [45, 52, 57, 60],
    [41, 48, 53, 57],
]
ROOTS = [36, 43, 45, 41]


def hz(m):
    return 440.0 * 2 ** ((m + KEY - 69) / 12)


class Track:
    def __init__(self, dur):
        self.n = int(dur * SR)
        self.buf = [0.0] * self.n

    def add(self, start, samples, gain=1.0):
        i0 = int(start * SR)
        b = self.buf
        for k, s in enumerate(samples):
            i = i0 + k
            if 0 <= i < self.n:
                b[i] += s * gain


# ---------------------------------------------------------------- instruments
def pluck(freq, dur=0.45):
    n = int(dur * SR)
    out = []
    for i in range(n):
        t = i / SR
        env = math.exp(-t * 9) * min(1.0, t * 400)
        ph = 2 * math.pi * freq * t
        out.append(env * (math.sin(ph) + 0.4 * math.sin(2 * ph) + 0.15 * math.sin(3 * ph)))
    return out


def bass(freq, dur):
    n = int(dur * SR)
    out = []
    for i in range(n):
        t = i / SR
        env = min(1.0, t * 200) * math.exp(-t * 2.2) * min(1.0, (dur - t) * 40)
        x = math.sin(2 * math.pi * freq * t)
        out.append(env * math.tanh(1.8 * x))
    return out


def kick():
    n = int(0.32 * SR)
    out, ph = [], 0.0
    for i in range(n):
        t = i / SR
        f = 48 + 110 * math.exp(-t * 35)
        ph += 2 * math.pi * f / SR
        out.append(math.sin(ph) * math.exp(-t * 11))
    return out


def hat(rng):
    n = int(0.06 * SR)
    out, prev = [], 0.0
    for i in range(n):
        x = rng.uniform(-1, 1)
        hp = x - prev  # crude high-pass
        prev = x
        out.append(hp * math.exp(-i / SR * 70))
    return out


def pad(track, start, end, level):
    """Soft detuned-saw chords through a one-pole low-pass, bar by bar."""
    i0, i1 = int(start * SR), min(track.n, int(end * SR))
    y = 0.0
    a = 1 - math.exp(-2 * math.pi * 900 / SR)
    b = track.buf
    for i in range(i0, i1):
        t = i / SR
        bar = int(t / (4 * BEAT)) % 4
        s = 0.0
        for m in CHORDS[bar]:
            f = hz(m)
            s += ((t * f) % 1.0) * 2 - 1
            s += ((t * f * 1.004) % 1.0) * 2 - 1
        y += a * (s / 8 - y)
        fade = min(1.0, (t - start) / 1.2, max(0.0, (end - t) / 1.5))
        b[i] += y * level * fade


def music(track, dur, drums_from, drums_to, rng):
    pad(track, 0.0, dur, 0.22)
    nbeats = int(dur / BEAT) + 1
    pls = {}
    for k in range(nbeats * 2):  # 8th-note arpeggio
        t = k * BEAT / 2
        if t > dur - 1.2:
            break
        bar = int(t / (4 * BEAT)) % 4
        notes = CHORDS[bar]
        pat = [0, 1, 2, 3, 2, 1, 2, 3]
        m = notes[pat[k % 8]] + 12
        if m not in pls:
            pls[m] = pluck(hz(m))
        g = 0.10 if (k % 2 == 0) else 0.07
        track.add(t, pls[m], g)
    for k in range(nbeats):
        t = k * BEAT
        if drums_from <= t < drums_to:
            bar = int(t / (4 * BEAT)) % 4
            track.add(t, bass(hz(ROOTS[bar]), BEAT * 0.9), 0.20)
            if k % 2 == 0:
                track.add(t, kick(), 0.55)
            track.add(t + BEAT / 2, hat(rng), 0.10)


# ---------------------------------------------------------------- sound effects
def whoosh(rng, dur=0.42):
    n = int(dur * SR)
    out, lp, lp2 = [], 0.0, 0.0
    for i in range(n):
        u = i / n
        env = math.sin(math.pi * u) ** 2
        cut = 400 + 3500 * u  # filter sweeps upward
        a = 1 - math.exp(-2 * math.pi * cut / SR)
        x = rng.uniform(-1, 1)
        lp += a * (x - lp)
        lp2 += a * (lp - lp2)
        out.append((lp - lp2) * env * 2.2)
    return out


def pop(f0=700, f1=1300, dur=0.09):
    n = int(dur * SR)
    out, ph = [], 0.0
    for i in range(n):
        u = i / n
        ph += 2 * math.pi * (f0 + (f1 - f0) * u) / SR
        out.append(math.sin(ph) * (1 - u) ** 2 * min(1.0, i / 60))
    return out


def chime(freqs=(1046.5, 1568.0), gap=0.11):
    n = int(1.2 * SR)
    out = [0.0] * n
    for j, f in enumerate(freqs):
        o = int(j * gap * SR)
        for i in range(n - o):
            t = i / SR
            env = math.exp(-t * 4.5) * min(1.0, i / 80)
            out[o + i] += env * (math.sin(2 * math.pi * f * t) + 0.25 * math.sin(2 * math.pi * f * 2.76 * t))
    return out


def boom(rng, dur=0.9):
    """A soft, round pod pop: falling sine thump + low-passed noise burst +
    a fizzy top, to match the game's cosy blasts rather than a big explosion."""
    n = int(dur * SR)
    out, ph, lp, lp2 = [], 0.0, 0.0, 0.0
    for i in range(n):
        t = i / SR
        f = 42 + 140 * math.exp(-t * 18)
        ph += 2 * math.pi * f / SR
        thump = math.sin(ph) * math.exp(-t * 6) * min(1.0, i / 40)
        x = rng.uniform(-1, 1)
        cut = 300 + 2600 * math.exp(-t * 9)
        a = 1 - math.exp(-2 * math.pi * cut / SR)
        lp += a * (x - lp)
        lp2 += a * (lp - lp2)
        rumble = lp2 * 3.0 * math.exp(-t * 5)
        fizz = (x - lp) * 0.25 * math.exp(-t * 14)
        out.append(math.tanh(1.4 * (thump + rumble + fizz)))
    return out


def sparkle(rng, count=5, dur=0.6):
    """Tiny high blips for the end-card stars."""
    n = int(dur * SR)
    out = [0.0] * n
    for k in range(count):
        o = int(k * dur / count * SR)
        f = 2093 * 2 ** (rng.choice([0, 2, 4, 7, 9]) / 12)
        for i in range(int(0.12 * SR)):
            if o + i < n:
                t = i / SR
                out[o + i] += math.sin(2 * math.pi * f * t) * math.exp(-t * 30) * 0.6
    return out


# ---------------------------------------------------------------- mix
class Mix:
    """Music and effects on separate buffers so the music can duck."""

    def __init__(self, dur):
        self.music = Track(dur)
        self.sfx = Track(dur)
        self.ducks = []  # (start, length) of each effect

    def fx(self, start, samples, gain, duck=True):
        self.sfx.add(start, samples, gain)
        if duck:
            self.ducks.append((start, len(samples) / SR))

    def render(self, depth_db=-6.0, attack=0.015, release=0.3):
        floor = 10 ** (depth_db / 20)
        n = self.music.n
        env = [1.0] * n
        for start, length in self.ducks:
            hold = min(length * 0.6, 0.35)
            i0 = int((start - attack) * SR)
            i1 = int((start + hold + release) * SR)
            for i in range(max(0, i0), min(n, i1)):
                t = i / SR - start
                if t < 0:
                    g = 1 - (1 - floor) * (1 + t / attack)
                elif t < hold:
                    g = floor
                else:
                    g = floor + (1 - floor) * (t - hold) / release
                if g < env[i]:
                    env[i] = g
        m, s = self.music.buf, self.sfx.buf
        return [m[i] * env[i] + s[i] for i in range(n)]


def teaser():
    rng = random.Random(7)
    mx = Mix(T.DUR)
    music(mx.music, T.DUR, T.CAROUSEL, T.END, rng)
    mx.fx(0.08, pop(450, 900, 0.14), 0.32)                     # icon pops in
    mx.fx(0.55, whoosh(rng, 0.35), 0.14, duck=False)           # wordmark rises
    for i, t in enumerate(T.HOOK_TIMES):                       # Pop. Blast. Win!
        mx.fx(t, pop(650 + i * 140, 1200 + i * 180), 0.28 if i < 2 else 0.34)
    mx.fx(T.BLAST - 0.01, boom(rng), 0.55)                     # the blast wipe
    starts = T.screen_times()
    for t in starts[1:]:                                       # phone slides
        mx.fx(t - 0.04, whoosh(rng), 0.30)
    mx.fx(T.EXIT, whoosh(rng, 0.5), 0.30)                       # phone drops out
    mx.fx(T.END + 0.05, pop(500, 900, 0.12), 0.30)             # end-card icon
    mx.fx(T.END + 0.5, sparkle(rng), 0.10, duck=False)         # stars
    mx.fx(T.END + 0.85, chime((784.0 * 2 ** (KEY / 12), 1174.7 * 2 ** (KEY / 12))), 0.16)
    return mx.render()


# ---------------------------------------------------------------- output
def write_wav(path, buf):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        frames = bytearray()
        for s in buf:
            v = int(max(-1.0, min(1.0, math.tanh(s * 1.2))) * 30000)
            frames += struct.pack("<hh", v, v)
        w.writeframes(bytes(frames))


TARGET = "I=-14:TP=-2.5:LRA=11"  # -2.5 leaves room for AAC overshoot (measured -0.6 at -1.5)


def measure(wav):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-i", str(wav), "-af",
                        f"loudnorm={TARGET}:print_format=json", "-f", "null", "-"],
                       capture_output=True, text=True, check=True)
    return json.loads(re.search(r"\{[^{}]*\}", r.stderr[r.stderr.rfind("[Parsed_loudnorm"):]).group(0))


def build():
    buf = teaser()
    wav = OUT / "_teaser.wav"
    write_wav(wav, buf)
    m = measure(wav)  # pass 1
    af = (f"loudnorm={TARGET}:measured_I={m['input_i']}:measured_TP={m['input_tp']}"
          f":measured_LRA={m['input_lra']}:measured_thresh={m['input_thresh']}"
          f":offset={m['target_offset']}:linear=true")
    video = OUT / "teaser.mp4"
    tmp = OUT / "_teaser-av.mp4"
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(video), "-i", str(wav),
                    "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy",
                    "-af", af, "-ar", "48000",
                    "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart", str(tmp)],
                   check=True)
    tmp.replace(video)
    wav.unlink()
    print("audio added:", video, "| pass-1 input", m["input_i"], "LUFS")


if __name__ == "__main__":
    build()
