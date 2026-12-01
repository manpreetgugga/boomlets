# Boomlets: Google Play store listing

**App name** (30 max, 26 used): Boomlets: Pod Blast Puzzle

**Short description** (80 max, 78 used):

Drop pods, blast crates and outsmart critters in a cozy 3D puzzle arcade game.

**Full description** (4000 max, 1813 used):

Pop pods. Blast crates. Outsmart the critters!

Boomlets is a cozy 3D puzzle arcade game. Help Pip, a little sprout with a big fizz, clear 25 floating worlds. Drop a fizzy pod, step back, and watch it pop in a plus-shaped blast that breaks crates, sets off other pods and sends critters packing. Pop every critter to open the exit, then hop on it before the clock runs out.

WHY YOU'LL LIKE IT
• One-finger controls: tap a tile to walk, double-tap to drop a pod
• 150 handcrafted levels across 25 themed worlds
• 25 boss battles, from Captain Clawdia to the Star Owl
• 450 stars to collect: finish fast for three stars
• Short levels that fit a coffee break
• Plays offline with no account. Sign in to Google Play Games, if you like, to keep your stars in your Google account and earn 36 achievements

A NEW TWIST IN EVERY WORLD
• Conveyor belts, warp pads and springboards
• Tides that flood and drain, slippery ice and wind gusts
• Mirrors and prisms that bend blasts, light gates and turnstiles
• Lava vents, bramble hedges that grow back and spooky lanterns
• Magnets, toppling dominoes, splitting slimes and wrap-around arcade edges
• Orbiting asteroids, changing seasons, a mirrored shadow twin and starlight bridges

POWER-UPS
• Extra pods and longer blasts
• Speed boots and a kick to send pods sliding
• A shield and extra hearts
• A rare Pod Party: drop five pods at once

FRIENDLY FOR EVERY PLAYER
• A guided first level and a How to play page
• Large text option
• Colour-blind help: danger tiles get stripes, so they never rely on colour alone
• Vibration, sound and music on or off

COZY AND CRISP
Soft clay-and-glass 3D worlds and cheerful music for every world.

Boomlets is free to play with optional ads: watch a short ad for an extra life when you run out, plus an occasional ad between levels.

**Category:** Game > Arcade (or Puzzle)
**Tags:** Arcade, Casual, Puzzle
**Contact website:** https://manpreetgugga.github.io/boomlets/
**Privacy policy:** https://manpreetgugga.github.io/boomlets/privacy.html

## Graphics (store/graphics)

- App icon: `icon_512.png` (512×512, 32-bit PNG)
- Feature graphic: `feature_1024x500.png` (made by `tools/make_feature_graphic.py` from `source/board_w7.png`)
- Phone screenshots, in order: `screen_1.png` … `screen_8.png` (1080×1920), made by
  `tools/make_store_screens.py` from character close-ups rendered into `shots/`:
  - `f_<world>.png` (1080×1500): `--world=W --level=6 --size=1080x1500 "--do=0.1:nohud;5:stage:3,9,7[,pod|,blast];5.3:shot:f_W"`
    for worlds 1 (pod), 9 (blast), 5, 11 (pod), 22 (stage at 4, shot at 4.2), 25 (pod). (`f_17`, "Cozy 3D
    worlds", left the set in 0.6.0 to make room for the Play Games shot.)
  - `screen_8.png` (0.6.0, Play Games) is six achievement icons from `store/play_games/achievements`
    (made by `tools/make_achievements.gd`); no render needed.
  - `p_<world>.png` (540×540) boss portraits for the collage: `--size=540x540 "--do=0.1:nohud;5:stage:3,6,8,solo;5.08:shot:p_W"`
    for worlds 2, 3, 4, 7, 15, 23.
