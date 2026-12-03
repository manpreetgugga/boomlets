"""Render the landscape store video's gameplay clips at 1920x1080 (frames +
sound-cue log per clip). Same moments and seeds as the launch Reel
(render_clips.py), so the bot plays them the same way; only the frame and
the follow camera change. The game camera keeps its width, so at 16:9 the
follow camera sits further back (DIST) to show a similar play area.

    python marketing/reels/render_land.py [name ...]
"""
import sys
from concurrent.futures import ThreadPoolExecutor

import find_clips as F
from render_clips import CLIPS, PRE, POST

OUT = F.HERE / "out" / "_clips_land"
SIZE = "1920x1080"
DIST = 14.0     # 12 framed the target (above Pip) at the top edge, under the captions
NAMES = ["meadow", "comet", "slime", "spooky", "boss_candy", "boss_frost"]


def render(name):
    w, l, s, p, h, hud = CLIPS[name]
    start = max(0.0, p - PRE)
    dur = round(h + POST - start, 2)
    out = OUT / name
    for f in out.glob("f_*.png"):
        f.unlink()
    cues, _ = F.run(w, l, s, dur, size=SIZE, out=out, save=True, skip=F.SKIP + start, hud=hud, dist=DIST)
    return name, [c for c in cues if c[1] in ("place", "pop", "boss_hit", "boom", "hurt")]


if __name__ == "__main__":
    names = sys.argv[1:] or NAMES
    with ThreadPoolExecutor(3) as ex:
        for n, c in ex.map(render, names):
            print(n, c, flush=True)
