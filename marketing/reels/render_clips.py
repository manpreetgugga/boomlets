"""Render the launch video's gameplay clips at 1080x1920 (frames + sound-cue
log per clip) from moments found by find_clips.py. Each clip is rendered with
slack around its moment; make_launch.py cuts the final window from the
clip's own cue log.

    python marketing/reels/render_clips.py [name ...]
"""
import sys
from concurrent.futures import ThreadPoolExecutor

import find_clips as F

PRE, POST = 2.0, 2.5
# name: (world, level, seed, pod drop, hit, hud)   times from find_clips (after SKIP)
CLIPS = {
    "meadow": (1, 3, 3, 3.2, 5.6, False),
    "comet": (22, 3, 3, 4.3, 6.5, False),
    "slime": (19, 2, 1, 3.0, 5.2, False),
    "spooky": (11, 3, 1, 4.7, 7.0, False),
    "boss_spooky": (11, 6, 1, 7.9, 10.7, False),
    "boss_spooky_hud": (11, 6, 1, 7.9, 10.7, True),
    "boss_candy": (2, 6, 1, 2.3, 4.7, False),
    "boss_frost": (4, 6, 1, 4.9, 7.3, False),
}


def render(name):
    w, l, s, p, h, hud = CLIPS[name]
    start = max(0.0, p - PRE)
    dur = round(h + POST - start, 2)
    out = F.HERE / "out" / "_clips" / name
    for f in out.glob("f_*.png"):
        f.unlink()
    cues, _ = F.run(w, l, s, dur, size="1080x1920", out=out, save=True, skip=F.SKIP + start, hud=hud)
    return name, [c for c in cues if c[1] in ("place", "pop", "boss_hit", "boom", "hurt")]


if __name__ == "__main__":
    names = sys.argv[1:] or list(CLIPS)
    with ThreadPoolExecutor(3) as ex:
        for n, c in ex.map(render, names):
            print(n, c, flush=True)
