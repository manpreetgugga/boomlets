"""Render the miss Reel's gameplay clips at 1080x1920 (frames + cue log +
marker track per clip) from moments found by find_misses.py. make_miss.py
cuts the final window from each clip's own cue log.

    python marketing/reels/render_misses.py [name ...]
"""
import sys
from concurrent.futures import ThreadPoolExecutor

import find_clips as F
import find_misses as M

PRE, POST = 1.6, 2.0
# name: (world, level, seed, pod drop, blast)   times from find_misses (after SKIP)
CLIPS = {
    "miss_meadow": (1, 2, 3, 10.7, 13.1),
    "miss_spooky": (11, 3, 2, 7.5, 9.8),
    "miss_frost": (4, 2, 2, 6.2, 8.6),
    "miss_comet": (22, 3, 3, 8.9, 11.0),
}


def render(name):
    w, l, s, p, b = CLIPS[name]
    start = max(0.0, p - PRE)
    dur = round(b + POST - start, 2)
    out = F.HERE / "out" / "_clips" / name
    for f in out.glob("f_*.png"):
        f.unlink()
    cues, _ = M.run(w, l, s, dur, size="1080x1920", out=out, save=True, skip=M.SKIP + start)
    return name, [c for c in cues if c[1] in ("place", "pop", "boom", "hurt", "fail")]


if __name__ == "__main__":
    names = sys.argv[1:] or list(CLIPS)
    with ThreadPoolExecutor(3) as ex:
        for n, c in ex.map(render, names):
            print(n, c, flush=True)
