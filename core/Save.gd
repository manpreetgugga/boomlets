extends Node
## Saved progress (best stars and times per level) and settings, kept in
## user://boomlets.json. Written to a temporary file first, then moved into
## place, so a crash mid-write never loses the save.

const PATH: String = "user://boomlets.json"
## Worlds after the first also need stars, this many per world before them
## (World 2 opens at 10, World 3 at 20, ...), on top of beating the boss
## before them. One rewarded ad opens a world without the stars.
const STARS_PER_WORLD: int = 10

var stars: Dictionary = {}      # "1-3" -> 0..3
var best_time: Dictionary = {}  # "1-3" -> seconds
## Worlds opened with a rewarded ad instead of stars: "3" -> true.
var ad_opened: Dictionary = {}
var music_on: bool = true
var sound_on: bool = true
var haptics_on: bool = true
## The player's own switch for anonymous play stats (Privacy card).
var stats_on: bool = true
## The player's own switch for crash reports (Privacy card). On by default.
var crash_reports_on: bool = true
## The world played last; the menu's Play button opens its map.
var last_world: int = 1
## Play reminders (core/Reminders.gd): the player's own switch (the bell on
## the menu), this install's random seed for picking lines and times, and how
## often and when (unix time) the map last offered them.
var reminders_on: bool = true
var reminder_seed: int = 0
var reminder_asks: int = 0
var reminder_asked_at: int = 0
## Admin "explore" mode (hold the star counter on the menu for 3 seconds):
## every world and level is open, and a frame-rate counter shows.
var explore_all: bool = false
## Settings card: bigger small text (Ui.ts), stripes on blast tiles for
## colour-blind players, and whether the first-run coach on 1-1 has run.
var large_text: bool = false
var colour_help: bool = false
var coach_done: bool = false
## Google Play's in-app review sheet: how often and when (unix time) the game
## last asked Play for it (Services.maybe_ask_review).
var review_asks: int = 0
var review_asked_at: int = 0


func _ready() -> void:
	_load()


func key(world: int, level: int) -> String:
	return "%d-%d" % [world, level]


func stars_for(world: int, level: int) -> int:
	return int(stars.get(key(world, level), 0))


func is_unlocked(world: int, level: int) -> bool:
	if explore_all:
		return true
	if level <= 1:
		return world_unlocked(world)
	return stars.has(key(world, level - 1))


## World 1 is always open; every other world opens once the one before it
## has its last level (the boss) cleared and its star lock is open.
func world_unlocked(world: int) -> bool:
	return explore_all or world <= 1 or (world_cleared(world - 1) and stars_open(world))


## Stars needed in all to open [param world].
func stars_to_open(world: int) -> int:
	return STARS_PER_WORLD * (world - 1)


## Whether [param world]'s star lock is open: enough stars, an ad watched for
## it, or levels played there already (saves from before the lock existed).
func stars_open(world: int) -> bool:
	return world <= 1 or ad_opened.has(str(world)) or stars.has(key(world, 1)) \
		or total_stars() >= stars_to_open(world)


## Opens [param world]'s star lock after a rewarded ad, for good.
func open_with_ad(world: int) -> void:
	ad_opened[str(world)] = true
	write()


func world_cleared(world: int) -> bool:
	# A world never started cannot be cleared; checking that first means the
	# world map's dots do not load every world's script just to draw.
	if not stars.has(key(world, 1)):
		return false
	return stars.has(key(world, Levels.count(world)))


func world_stars(world: int) -> int:
	var total: int = 0
	for n in Levels.count(world):
		total += stars_for(world, n + 1)
	return total


func total_stars() -> int:
	var total: int = 0
	for v: Variant in stars.values():
		total += int(v)
	return total


## Records a finished level; returns true when it beat the old best.
func record(world: int, level: int, earned: int, seconds: float) -> bool:
	var k: String = key(world, level)
	var better: bool = earned > int(stars.get(k, 0)) or not best_time.has(k) or seconds < float(best_time[k])
	stars[k] = maxi(earned, int(stars.get(k, 0)))
	best_time[k] = minf(seconds, float(best_time.get(k, 99999.0)))
	write()
	return better


func write() -> void:
	var data: Dictionary = {
		"version": 1, "stars": stars, "best_time": best_time, "ad_opened": ad_opened,
		"music": music_on, "sound": sound_on, "haptics": haptics_on, "stats": stats_on,
		"crash_reports": crash_reports_on, "world": last_world, "explore_all": explore_all,
		"reminders": reminders_on, "reminder_seed": reminder_seed,
		"reminder_asks": reminder_asks, "reminder_asked_at": reminder_asked_at,
		"large_text": large_text, "colour_help": colour_help, "coach_done": coach_done,
		"review_asks": review_asks, "review_asked_at": review_asked_at,
	}
	var tmp: String = PATH + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data))
	f.close()
	DirAccess.rename_absolute(tmp, PATH)


func _load() -> void:
	if not FileAccess.file_exists(PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var d: Dictionary = parsed
	stars = d.get("stars", {})
	best_time = d.get("best_time", {})
	var opened: Variant = d.get("ad_opened", {})
	ad_opened = opened if opened is Dictionary else {}
	music_on = bool(d.get("music", true))
	sound_on = bool(d.get("sound", true))
	haptics_on = bool(d.get("haptics", true))
	stats_on = bool(d.get("stats", true))
	crash_reports_on = bool(d.get("crash_reports", true))
	explore_all = bool(d.get("explore_all", false))
	reminders_on = bool(d.get("reminders", true))
	reminder_seed = int(d.get("reminder_seed", 0))
	reminder_asks = int(d.get("reminder_asks", 0))
	reminder_asked_at = int(d.get("reminder_asked_at", 0))
	large_text = bool(d.get("large_text", false))
	colour_help = bool(d.get("colour_help", false))
	coach_done = bool(d.get("coach_done", false))
	review_asks = int(d.get("review_asks", 0))
	review_asked_at = int(d.get("review_asked_at", 0))
	last_world = clampi(int(d.get("world", 1)), 1, Levels.WORLD_COUNT)


func buzz(ms: int) -> void:
	if haptics_on and OS.has_feature("mobile"):
		Input.vibrate_handheld(ms)
