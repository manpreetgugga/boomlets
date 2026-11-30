"""Gameplay clips for the "2 seconds" Reel (make_two.py) that the launch
video's clips don't cover: staged twist shots (a domino chain, a prism split),
Pod Party moments found by the autoplay bot, and boss close-ups.

    python marketing/reels/render_two.py try prism 1-6      # tiny, no frames: print each seed's cues
    python marketing/reels/render_two.py render prism 3     # 1080x1920 frames + cues.json
    python marketing/reels/render_two.py party 1:2 11:2 --seeds 1-3   # search Pod Party moments
    python marketing/reels/render_two.py render party_w11 2 # a found party moment (see PARTY)
    python marketing/reels/render_two.py bosses             # boss close-ups (BOSSES)

Staged shots teleport Pip ("pos") before the first saved frame, so the clip
opens with him already in place. Times in --do count from launch; --skip is
where the saved frames start.
"""
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import find_clips as F

HERE = F.HERE
CLIPS = HERE / "out" / "_clips"

STAGED = {
    # World 18, Tumble Row: the pod at (7,8) knocks the domino at (7,7); the
    # line falls right, turns down the far column and burns the crate at (11,11).
    "dominoes": dict(world=18, level=1, skip=0.5, dur=5.0,
                     do="0.1:nohud;0.2:cam:8.8,7.9,8.4,8;0.3:pos:7,8;0.9:pod;0.97:tap:6,9"),
    # World 7, Prism Split: the pod at (6,9) blasts north into the prism at
    # (6,7), which splits it three ways (crates beside it, a bat to the north).
    "prism": dict(world=7, level=3, skip=0.5, dur=3.9,
                  do="0.1:nohud;0.12:give:fire;0.22:give:fire;0.3:cam:6,7.6,8,8.5;0.4:pos:6,9;0.8:pod;0.87:tap:5,8"),
    # World 7, Mirror, Mirror: the pod at (3,11) blasts north into the mirror
    # at (3,9), which turns it east along row 9 (crate at (8,9)).
    "mirror": dict(world=7, level=1, skip=0.5, dur=3.9,
                   do="0.1:nohud;0.12:give:fire;0.22:give:fire;0.3:cam:4.4,9.7,9.6,8.5;0.4:pos:3,11;0.8:pod;0.87:tap:1,12"),
    # Pod Party, World 2 Candy Coast level 3: with speed boots Pip runs right
    # along open row 3 dropping five pods (3,3)..(7,3), then ducks into (9,4).
    # The first pod sets the rest off; the down arms reach the critter row 5.
    "party_a": dict(world=2, level=3, skip=0.5, dur=4.4,
                    do="0.1:nohud;0.12:give:party;0.2:give:fire;0.28:give:speed;0.36:give:speed;0.44:give:speed;"
                       "0.5:cam:6,4.4,8.6,8.5;0.52:pos:3,3;0.9:pod;0.92:right;1.15:pod;1.39:pod;1.63:pod;1.87:pod;1.9:tap:9,4"),
    # Pod Party down a column (fits the 9:16 frame, all five pods in view):
    # World 3 level 2, column x=3 is open from row 2 to 9. Pip drops pods at
    # (3,3)..(3,7) going down, then ducks out to (1,9). Critters at (3,1) and (6,3).
    # One tap per tile, then the drop: running while dropping kicks each new pod
    # down the column.
    "party_b": dict(world=3, level=2, skip=0.5, dur=4.8,
                    do="0.1:nohud;0.12:give:party;0.2:give:fire;0.28:give:speed;0.36:give:speed;0.44:give:speed;"
                       "0.5:cam:3.8,5.6,9.4,9.2;0.52:pos:3,3;0.9:pod;0.92:tap:3,4;1.2:pod;1.22:tap:3,5;1.5:pod;"
                       "1.52:tap:3,6;1.8:pod;1.82:tap:3,7;2.1:pod;2.12:tap:1,9"),
    # party_b fails: a tap's path steps out of the pods' blast lines, so Pip
    # walks sideways. Here the five pods go down in the pre-roll (Pip set on
    # each tile in turn) and the clip opens on the lit column as he runs clear.
    "party_c": dict(world=3, level=2, skip=0.9, dur=4.3,
                    do="0.1:nohud;0.12:give:party;0.2:give:fire;0.28:give:speed;0.36:give:speed;0.44:give:speed;"
                       "0.5:cam:3.6,5.6,9.4,9.2;0.55:pos:3,3;0.56:pod;0.6:pos:3,4;0.61:pod;0.65:pos:3,5;0.66:pod;"
                       "0.7:pos:3,6;0.71:pod;0.75:pos:3,7;0.76:pod;0.8:tap:1,9"),
    # party_c also fails: Pip can kick in World 3 level 2 and knocks the pods
    # along. World 10 level 1: row 7 is open end to end; pods at (3,7)..(7,7),
    # Pip ducks down to (9,9). Critters on row 9 at (5,9) and (7,9).
    "party_d": dict(world=10, level=1, skip=1.1, dur=4.5,
                    do="0.1:nohud;0.12:give:party;0.2:give:fire;0.28:give:speed;0.36:give:speed;0.44:give:speed;"
                       "0.45:cam:5.2,7.4,12.5,12;0.5:pos:3,7;0.54:pod;0.6:pos:4,7;0.64:pod;0.7:pos:5,7;0.74:pod;"
                       "0.8:pos:6,7;0.84:pod;0.9:pos:7,7;0.94:pod;0.98:tap:9,9;1.0:dump"),
}

# Pod Party: the bot (hunt) with five pods and a long blast. "party" runs search
# these; render them by name with the seed and window the search printed.
PARTY_SETUP = ("0.5:nohud;0.5:give:fire;0.6:give:fire;0.7:give:party;0.8:hunt;0.8:follow:{dist},{height}")
PARTY = {  # name: (world, level, seed, window start (s after F.SKIP), length)
}

# Boss close-ups: Pip three rows in front of the boss with a fizzing pod, the
# store-screenshot staging (store/listing.md), here as a short live clip.
BOSSES = {"face_w9": 9, "face_w11": 11, "face_w17": 17, "face_w25": 25, "face_w5": 5}
BOSS_DO = "0.1:nohud;5:stage:3,8.4,7.4,pod"


def godot(world, level, seed, dur, skip, do, out, size="1080x1920", save=True):
    cmd = [F.GODOT, "--path", str(F.ROOT), "--fixed-fps", "30", "--audio-driver", "Dummy",
           "--position", "-20000,-20000", "--resolution", "64x64",
           "-s", "res://tools/record_clip.gd", "--", f"--world={world}", f"--level={level}",
           f"--size={size}", f"--dur={dur}", f"--skip={skip}", f"--seed={seed}",
           f"--out={out}", f"--do={do}"]
    if not save:
        cmd.append("--nosave")
    else:
        for f in Path(out).glob("f_*.png"):
            f.unlink()
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
    try:
        return json.loads((Path(out) / "cues.json").read_text())["cues"], r.stdout + r.stderr
    except Exception:
        print((r.stdout + r.stderr)[-2500:], file=sys.stderr)
        raise


def brief(cues):
    return " ".join(f"{t:.2f}:{c}" for t, c in cues if c not in ("step", "pickup"))


def seeds(arg):
    a, b = (int(x) for x in arg.split("-")) if "-" in arg else (int(arg), int(arg))
    return range(a, b + 1)


def try_staged(name, seed_arg):
    s = STAGED[name]

    def one(seed):
        out = CLIPS / f"_try_{name}_{seed}"
        cues, log = godot(s["world"], s["level"], seed, s["dur"], s["skip"], s["do"], out,
                          size="108x192", save=False)
        return seed, cues, [l for l in log.splitlines() if l.startswith(("boom", "hurt", "clip"))]

    with ThreadPoolExecutor(4) as ex:
        for seed, cues, lines in ex.map(one, seeds(seed_arg)):
            print(f"seed {seed}: {brief(cues)}")
            for l in lines:
                print("   ", l)


def party_windows(cues, win=3.6):
    """Best window with several pods down and pops in it, nobody hurt."""
    hurts = [t for t, c in cues if c == "hurt"]
    pops = [t for t, c in cues if c in ("pop", "boss_hit")]
    places = [t for t, c in cues if c == "place"]
    best = None
    for p in places:
        a, b = p - 0.4, p - 0.4 + win
        if a < 0 or any(a - 0.5 <= h <= b + 0.5 for h in hurts):
            continue
        n_place = sum(1 for t in places if a <= t <= b)
        n_pop = sum(1 for t in pops if a <= t <= b)
        score = n_pop * 2 + n_place
        if best is None or score > best[0]:
            best = (score, round(a, 2), n_place, n_pop)
    return best


def search_party(levels, seed_arg, dur=24.0):
    jobs = [(int(wl.split(":")[0]), int(wl.split(":")[1]), s) for wl in levels for s in seeds(seed_arg)]

    def one(job):
        w, l, s = job
        out = CLIPS / f"_try_party_{w}_{l}_{s}"
        cues, _ = godot(w, l, s, dur, F.SKIP, PARTY_SETUP.format(dist=7.5, height=8.0), out,
                        size="108x192", save=False)
        return job, cues

    found = []
    with ThreadPoolExecutor(4) as ex:
        for (w, l, s), cues in ex.map(one, jobs):
            b = party_windows(cues)
            print(f"w{w} l{l} seed{s}: {b}", flush=True)
            if b:
                found.append({"world": w, "level": l, "seed": s, "score": b[0], "start": b[1],
                              "places": b[2], "pops": b[3]})
    found.sort(key=lambda r: -r["score"])
    (CLIPS / "_found_party.json").write_text(json.dumps(found, indent=1))
    for r in found[:8]:
        print(r)


def render(name, seed=None):
    out = CLIPS / name
    if name in STAGED:
        s = STAGED[name]
        cues, _ = godot(s["world"], s["level"], int(seed), s["dur"], s["skip"], s["do"], out)
    elif name in PARTY:
        w, l, sd, start, length = PARTY[name]
        cues, _ = godot(w, l, sd, length, F.SKIP + start, PARTY_SETUP.format(dist=7.5, height=8.0), out)
    elif name in BOSSES:
        cues, _ = godot(BOSSES[name], 6, 1, 1.6, 5.0, BOSS_DO, out)
    else:
        raise SystemExit(f"unknown clip {name}")
    print(name, brief(cues), flush=True)


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[0] == "try":
        try_staged(a[1], a[2] if len(a) > 2 else "1-4")
    elif a[0] == "party":
        sd = a[a.index("--seeds") + 1] if "--seeds" in a else "1-3"
        search_party([x for x in a[1:] if ":" in x], sd)
    elif a[0] == "render":
        render(a[1], a[2] if len(a) > 2 else 1)
    elif a[0] == "bosses":
        with ThreadPoolExecutor(3) as ex:
            list(ex.map(render, BOSSES))
