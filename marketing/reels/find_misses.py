"""Search for "Pip plants it wrong" moments for the miss Reel: runs the
bad-on-purpose bot (tools/record_clip.gd "fumble") without saving frames and
lists pod drops whose blast pops nothing, hurts nobody and passes close to a
critter.

    python marketing/reels/find_misses.py 1:3 11:3 22:3 --seeds 1-6 --dur 16
Writes out/_clips/_misses.json.
"""
import argparse
import json
import math
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import find_clips as F

SKIP = 1.0
SETUP = "0.5:nohud;0.8:fumble;0.8:follow:{dist},{height}"


def run(world, level, seed, dur, size="108x192", out=None, save=False, skip=SKIP, dist=7.5, height=8.0):
    out = out or F.HERE / "out" / "_clips" / f"_trym_{world}_{level}_{seed}"
    cmd = [F.GODOT, "--path", str(F.ROOT), "--fixed-fps", "30", "--audio-driver", "Dummy",
           "--position", "-20000,-20000", "--resolution", "64x64",
           "-s", "res://tools/record_clip.gd", "--", f"--world={world}", f"--level={level}",
           f"--size={size}", f"--dur={dur}", f"--skip={skip}", f"--seed={seed}",
           f"--out={out}", f"--do={SETUP.format(dist=dist, height=height)}"]
    if not save:
        cmd.append("--nosave")
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
    log = r.stdout + r.stderr
    try:
        cues = json.loads((Path(out) / "cues.json").read_text())["cues"]
    except Exception:
        print(log[-2000:], file=sys.stderr)
        raise
    return cues, log


def misses(cues, log, track=()):
    """Pod drops whose blast ~fuse later pops nothing: no pop/hurt/refusal
    from the drop to 1.2 s after the blast. `near` is how close the blast
    came to a critter, in tiles."""
    near = {round(float(t), 1): float(n) for t, n in re.findall(r"boom t=([\d.]+) near=([\d.]+)", log)}
    places = [t for t, c in cues if c == "place"]
    booms = [t for t, c in cues if c == "boom"]
    bad = [t for t, c in cues if c in ("pop", "hurt", "fail", "boss_hit")]
    found = []
    for p in places:
        for b in booms:
            if 1.9 <= b - p <= 2.9 and not any(p - 0.5 <= x <= b + 1.2 for x in bad):
                n = min((v for k, v in near.items() if abs(k - b) <= 0.15), default=99.0)
                found.append({"place": p, "boom": b, "near": n, **framing(track, b)})
    return found


def framing(track, b, w=108, h=192):
    """How the pod and the critter nearest it sit in the picture just before
    the blast: `gap` between them (fraction of the width) and `framed` when
    both are well inside the part Instagram leaves clear."""
    f = round(b * 30) - 2
    m = track[f] if 0 <= f < len(track) else None
    if not m:
        return {"gap": 9.0, "framed": False}
    px, py, cx, cy = m[0] / w, m[1] / h, m[2] / w, m[3] / h
    ok = 0.12 <= cx <= 0.88 and 0.12 <= px <= 0.88 and 0.34 <= cy <= 0.72 and 0.36 <= py <= 0.74
    return {"gap": round(math.hypot(px - cx, (py - cy) * h / w), 2), "framed": ok}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("levels", nargs="+")
    ap.add_argument("--seeds", default="1-6")
    ap.add_argument("--dur", type=float, default=16)
    ap.add_argument("--jobs", type=int, default=4)
    a = ap.parse_args()
    s0, s1 = (int(x) for x in a.seeds.split("-"))
    jobs = [(int(wl.split(":")[0]), int(wl.split(":")[1]), s) for wl in a.levels for s in range(s0, s1 + 1)]

    def one(job):
        w, l, s = job
        cues, log = run(w, l, s, a.dur)
        track = json.loads((F.HERE / "out" / "_clips" / f"_trym_{w}_{l}_{s}" / "cues.json").read_text())["track"]
        return job, [m for m in misses(cues, log, track) if m["framed"] and m["near"] <= 1.8 and m["place"] >= 1.0]

    results = []
    with ThreadPoolExecutor(a.jobs) as ex:
        for (w, l, s), ms in ex.map(one, jobs):
            print(f"w{w} l{l} seed{s}: " + (", ".join(f"{m['place']:.1f}->{m['boom']:.1f} near {m['near']:.1f} gap {m['gap']}" for m in ms) or "-"), flush=True)
            for m in ms:
                results.append({"world": w, "level": l, "seed": s, **m})
    results.sort(key=lambda r: (r["world"], r["level"], r["gap"]))
    (F.HERE / "out" / "_clips" / "_misses.json").write_text(json.dumps(results, indent=1))
    print(len(results), "misses")


if __name__ == "__main__":
    main()
