class_name Achievements
extends RefCounted
## The Google Play Games achievements: what each one is and when it is
## earned, worked out from the saved progress alone (CloudSave's shape). So a
## player who made progress before signing in, or before this version, gets
## every achievement they have earned on their first sign-in, and the game
## can send all earned ones again at each launch (Google ignores repeats).
##
## LIST is the one source for the Play Console import files
## (tools/make_achievements.gd) as well as the game. Never define one as "all
## worlds" or "every star": the game keeps adding worlds, and a published
## achievement can never be changed or deleted.

## Play Games' id for each achievement, from Play Console after the import
## (project 604500213042, 2026-12-01). An empty id is skipped.
const IDS: Dictionary = {
	"first_pop": "CgkIsvqU-MsREAIQIA",
	"triple_pop": "CgkIsvqU-MsREAIQHA",
	"boss_1": "CgkIsvqU-MsREAIQJw",
	"boss_2": "CgkIsvqU-MsREAIQIQ",
	"boss_3": "CgkIsvqU-MsREAIQFQ",
	"boss_4": "CgkIsvqU-MsREAIQCA",
	"boss_5": "CgkIsvqU-MsREAIQGg",
	"boss_6": "CgkIsvqU-MsREAIQCg",
	"boss_7": "CgkIsvqU-MsREAIQDA",
	"boss_8": "CgkIsvqU-MsREAIQBw",
	"boss_9": "CgkIsvqU-MsREAIQFg",
	"boss_10": "CgkIsvqU-MsREAIQEw",
	"boss_11": "CgkIsvqU-MsREAIQCw",
	"boss_12": "CgkIsvqU-MsREAIQFw",
	"boss_13": "CgkIsvqU-MsREAIQJA",
	"boss_14": "CgkIsvqU-MsREAIQDg",
	"boss_15": "CgkIsvqU-MsREAIQGQ",
	"boss_16": "CgkIsvqU-MsREAIQHQ",
	"boss_17": "CgkIsvqU-MsREAIQBQ",
	"boss_18": "CgkIsvqU-MsREAIQEA",
	"boss_19": "CgkIsvqU-MsREAIQDw",
	"boss_20": "CgkIsvqU-MsREAIQJg",
	"boss_21": "CgkIsvqU-MsREAIQDQ",
	"boss_22": "CgkIsvqU-MsREAIQEg",
	"boss_23": "CgkIsvqU-MsREAIQBg",
	"boss_24": "CgkIsvqU-MsREAIQHg",
	"boss_25": "CgkIsvqU-MsREAIQIg",
	"stars_25": "CgkIsvqU-MsREAIQEQ",
	"stars_75": "CgkIsvqU-MsREAIQKA",
	"stars_150": "CgkIsvqU-MsREAIQHw",
	"stars_250": "CgkIsvqU-MsREAIQFA",
	"stars_350": "CgkIsvqU-MsREAIQCQ",
	"stars_450": "CgkIsvqU-MsREAIQJQ",
	"boss_blitz": "CgkIsvqU-MsREAIQIw",
	"perfect_world": "CgkIsvqU-MsREAIQGw",
	"five_perfect_worlds": "CgkIsvqU-MsREAIQGA",
}

## Worlds with a boss achievement. Fixed: later worlds get new ones.
const BOSS_WORLDS: int = 25
## The bosses, by world, as the achievements name them.
const BOSSES: Array[String] = [
	"Thornback", "Captain Clawdia", "Baron Burrow", "Big Brrr", "Gigabolt",
	"Sir Cuckoo", "Geode Golem", "Big Bluster", "Cinderclank", "Old Thornroot",
	"King Gourdy", "Bonkers", "Maestro", "Magnamole", "Origami Dragon",
	"Professor Inkle", "Brushbot", "Cleopawtra", "King Slime", "Mega Cabinet",
	"Grand Clam", "Moon Whale", "Season Stag", "Great Heron", "Star Owl",
]
const BOSS_TITLES: Array[String] = [
	"Thornback Toppled", "Clawdia Capsized", "Baron Unburrowed", "Brrr No More", "Gigabolt Grounded",
	"Cuckoo Clocked Out", "Golem Cracked", "Bluster Blown Away", "Cinderclank Cooled", "Thornroot Uprooted",
	"Gourdy Smashed", "Bonkers Bonked", "Maestro Silenced", "Magnamole Unstuck", "Dragon Unfolded",
	"Inkle Blotted", "Brushbot Washed Up", "Cleopawtra Dethroned", "King Slime Squished", "Cabinet Unplugged",
	"Clam Shut", "Moon Whale Waved Off", "Stag Out of Season", "Heron Outfoxed", "Owl Outshone",
]
const WORLD_NAMES: Array[String] = [
	"Meadow Isles", "Candy Coast", "Cocoa Canyon", "Frost Peaks", "Neon Nightway",
	"Clockwork Keep", "Prism Caverns", "Gale Heights", "Ember Forge", "Bramblewood",
	"Spooky Hollow", "Toybox Town", "Rhythm Cloudway", "Magnet Mines", "Origami Valley",
	"Inkwell Library", "Paint Plaza", "Domino Dunes", "Slime Lab", "Pixel Arcade",
	"Echo Grotto", "Comet Orbit", "Seasons Grove", "Mirror Marsh", "Starlight Summit",
]
## Star milestones: [stars, name, points].
const STAR_GOALS: Array = [
	[25, "Star Pocket", 5], [75, "Star Jar", 10], [150, "Star Sack", 15],
	[250, "Star Chest", 20], [350, "Star Vault", 25], [450, "Star Hoard", 40],
]
## Star Hoard shows once the player is this close.
const HOARD_REVEAL: int = 400
## Stars needed per world before it (Save.STARS_PER_WORLD), without
## needing the Save autoload.
const _SAVE := preload("res://core/Save.gd")


## Every achievement in Play Console's order: key, name, about (no commas:
## the import files are comma-separated), points, hidden.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = [
		{"key": "first_pop", "name": "First Pop", "about": "Clear your first level.", "points": 5},
		{"key": "triple_pop", "name": "Triple Pop", "about": "Earn 3 stars on a level.", "points": 5},
	]
	for w in BOSS_WORLDS:
		out.append({
			"key": "boss_%d" % (w + 1), "name": BOSS_TITLES[w],
			"about": "Beat %s in %s." % [BOSSES[w], WORLD_NAMES[w]],
			"points": 20 if w + 1 == BOSS_WORLDS else 10, "hidden": w + 1 == BOSS_WORLDS,
		})
	for g: Array in STAR_GOALS:
		out.append({
			"key": "stars_%d" % g[0], "name": g[1], "about": "Collect %d stars." % g[0],
			"points": g[2], "hidden": g[0] == 450,
		})
	out.append({"key": "boss_blitz", "name": "Boss Blitz", "about": "Earn 3 stars on a boss level.", "points": 10})
	out.append({"key": "perfect_world", "name": "Perfect World", "about": "Earn all 18 stars in one world.", "points": 15})
	out.append({"key": "five_perfect_worlds", "name": "Five Perfect Worlds", "about": "Earn all 18 stars in five worlds.", "points": 25})
	for a: Dictionary in out:
		a["hidden"] = bool(a.get("hidden", false))
	return out


## The boss level of [param world] (its last).
static func boss_level(world: int) -> int:
	return Levels.count(world)


static func _world_perfect(stars: Dictionary, world: int) -> bool:
	var n: int = Levels.count(world)
	for l in n:
		if int(stars.get("%d-%d" % [world, l + 1], 0)) < 3:
			return false
	return n > 0


## The keys of every achievement [param p] has earned.
static func earned(p: Dictionary) -> PackedStringArray:
	var stars: Dictionary = p.stars
	var out := PackedStringArray()
	if stars.is_empty():
		return out
	out.append("first_pop")
	if stars.values().has(3):
		out.append("triple_pop")
	var blitz: bool = false
	for w in range(1, BOSS_WORLDS + 1):
		var k: String = "%d-%d" % [w, boss_level(w)]
		if stars.has(k):
			out.append("boss_%d" % w)
			blitz = blitz or int(stars[k]) >= 3
	var total: int = CloudSave.total_stars(p)
	for g: Array in STAR_GOALS:
		if total >= int(g[0]):
			out.append("stars_%d" % g[0])
	if blitz:
		out.append("boss_blitz")
	var perfect: int = 0
	var worlds: Dictionary = {}
	for k: String in stars:
		worlds[int(k.get_slice("-", 0))] = true
	for w: int in worlds:
		if w <= Levels.WORLD_COUNT and _world_perfect(stars, w):
			perfect += 1
	if perfect >= 1:
		out.append("perfect_world")
	if perfect >= 5:
		out.append("five_perfect_worlds")
	return out


## Whether [param world] is open on progress [param p] alone, the way
## Save.world_unlocked opens it, but without explore mode.
static func world_open(p: Dictionary, world: int) -> bool:
	if world <= 1:
		return true
	var stars: Dictionary = p.stars
	var before: int = world - 1
	if not stars.has("%d-1" % before) or not stars.has("%d-%d" % [before, boss_level(before)]):
		return false
	return (p.ad_opened as Dictionary).has(str(world)) or stars.has("%d-1" % world) \
		or CloudSave.total_stars(p) >= _SAVE.STARS_PER_WORLD * (world - 1)


## The hidden achievements whose condition has come into view.
static func revealed(p: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if world_open(p, BOSS_WORLDS):
		out.append("boss_%d" % BOSS_WORLDS)
	if CloudSave.total_stars(p) >= HOARD_REVEAL:
		out.append("stars_450")
	return out


## Play Games ids to send for [param p]: {"unlock": [...], "reveal": [...]}.
## [param sent] holds "u:<id>" and "r:<id>" for what already went this run.
## A hidden achievement being unlocked needs no reveal first.
static func to_send(p: Dictionary, sent: Dictionary = {}, ids: Dictionary = IDS) -> Dictionary:
	var unlock := PackedStringArray()
	var reveal := PackedStringArray()
	var got: PackedStringArray = earned(p)
	for k: String in got:
		var id: String = ids.get(k, "")
		if id != "" and not sent.has("u:" + id):
			unlock.append(id)
	for k: String in revealed(p):
		var id: String = ids.get(k, "")
		if id != "" and not got.has(k) and not sent.has("r:" + id):
			reveal.append(id)
	return {"unlock": unlock, "reveal": reveal}
