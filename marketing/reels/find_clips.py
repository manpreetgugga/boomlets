"""Search for launch-video gameplay moments: runs the autoplay bot
(tools/record_clip.gd "hunt") on several worlds/levels/seeds without saving
frames, and lists pod drops that end in a critter pop or boss hit with Pip
unhurt around them.

    python marketing/reels/find_clips.py 1:3 2:2 11:2 --seeds 1-6 --dur 20
Writes out/_clips/_found.json (best moment per world:level first).
"""
import argparse
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
GODOT = r"C:\Users\Manpreet\Downloads\Godot_v4.7.1-stable_win64.exe\Godot_v4.7.1-stable_win64_console.exe"
SKIP = 1.5          # bot starts at 0.5, power-ups land, then the log starts
FUSE_MIN, FUSE_MAX = 1.9, 2.9
SETUP = "0.5:nohud;0.5:give:fire;0.6:give:fire;0.7:give:bomb;0.8:hunt;0.8:follow:{dist},{height}"


def plan(dist=7.5, height=8.0, hud=False):
    s = SETUP.format(dist=dist, height=height)
    return s if not hud else s.replace("0.5:nohud;", "")


def run(world, level, seed, dur, size="108x192", out=None, save=False, skip=SKIP, extra="", hud=False,
        dist=7.5, height=8.0):
    """dist/height: the follow camera. The game camera keeps its width, so a
    landscape size needs a larger dist to show the same play area."""
    out = out or HERE / "out" / "_clips" / f"_try_{world}_{level}_{seed}"
    cmd = [GODOT, "--path", str(ROOT), "--fixed-fps", "30", "--audio-driver", "Dummy",
           "--position", "-20000,-20000", "--resolution", "64x64",
           "-s", "res://tools/record_clip.gd", "--", f"--world={world}", f"--level={level}",
           f"--size={size}", f"--dur={dur}", f"--skip={skip}", f"--seed={seed}",
           f"--out={out}", f"--do={plan(dist, height, hud)}{extra}"]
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


def moments(cues):
    """Pod drops whose own blast ~fuse later pops a critter or hits the boss,
    with no hurt from 1 s before the drop to 1 s after the hit."""
    places = [t for t, c in cues if c == "place"]
    hits = [(t, c) for t, c in cues if c in ("pop", "boss_hit")]
    hurts = [t for t, c in cues if c in ("hurt", "fail")]
    found = []
    for p in places:
        for h, kind in hits:
            if FUSE_MIN <= h - p <= FUSE_MAX and not any(p - 1.0 <= x <= h + 1.0 for x in hurts):
                found.append({"place": p, "hit": h, "kind": kind})
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("levels", nargs="+")
    ap.add_argument("--seeds", default="1-6")
    ap.add_argument("--dur", type=float, default=20)
    ap.add_argument("--jobs", type=int, default=4)
    a = ap.parse_args()
    s0, s1 = (int(x) for x in a.seeds.split("-"))
    jobs = [(int(wl.split(":")[0]), int(wl.split(":")[1]), s) for wl in a.levels for s in range(s0, s1 + 1)]

    def one(job):
        w, l, s = job
        cues, _ = run(w, l, s, a.dur)
        return job, moments(cues)

    results = []
    with ThreadPoolExecutor(a.jobs) as ex:
        for (w, l, s), ms in ex.map(one, jobs):
            print(f"w{w} l{l} seed{s}: " + (", ".join(f"{m['kind']} {m['place']:.1f}->{m['hit']:.1f}" for m in ms) or "-"), flush=True)
            for m in ms:
                results.append({"world": w, "level": l, "seed": s, **m})
    results.sort(key=lambda r: (r["world"], r["level"], r["place"]))
    (HERE / "out" / "_clips" / "_found.json").write_text(json.dumps(results, indent=1))
    print(len(results), "moments")


if __name__ == "__main__":
    main()
