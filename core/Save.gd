extends Node
## Saved progress (best stars and times per level) and settings, kept in
## user://boomlets.json. Written to a temporary file first, then moved into
## place, so a crash mid-write never loses the save; the copy before the last
## write stays as boomlets.json.bak, which loading falls back to.
##
## Progress made with the admin explore mode on is kept apart (explore_stars,
## explore_time): the game shows and counts it as before, but it never earns
## Play Games achievements or goes to the cloud (core/PlayGames.gd).

## A level's best improved without explore mode, or progress came in from the
## cloud.
signal progress_changed

const PATH: String = "user://boomlets.json"
const BACKUP: String = "user://boomlets.json.bak"
## The file's format: 1 up to 0.5.18; 2 adds explore_stars and explore_time.
const VERSION: int = 2
## Worlds after the first also need stars, this many per world before them
## (World 2 opens at 10, World 3 at 20, ...), on top of beating the boss
## before them. One rewarded ad opens a world without the stars.
const STARS_PER_WORLD: int = 10

var stars: Dictionary = {}      # "1-3" -> 1..3, present once cleared
var best_time: Dictionary = {}  # "1-3" -> seconds
## Wins made while explore mode was on, the same way. Shown and counted on
## this phone like the rest, but never achievements and never in the cloud.
var explore_stars: Dictionary = {}
var explore_time: Dictionary = {}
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

## True once boomlets.json is known to be good (loaded or written), so a
## damaged one is never copied over the backup.
var _file_good: bool = false
## Where the file lives (tests point these elsewhere).
var _path: String = PATH
var _backup: String = BACKUP


func _ready() -> void:
	_load()


func key(world: int, level: int) -> String:
	return "%d-%d" % [world, level]


## Best stars on a level, explore wins included (0 = not cleared).
func stars_for(world: int, level: int) -> int:
	var k: String = key(world, level)
	return maxi(int(stars.get(k, 0)), int(explore_stars.get(k, 0)))


func cleared(world: int, level: int) -> bool:
	var k: String = key(world, level)
	return stars.has(k) or explore_stars.has(k)


## Best time on a level in seconds, explore wins included; [param fallback]
## when it has none.
func best_time_for(world: int, level: int, fallback: float = -1.0) -> float:
	var k: String = key(world, level)
	if not best_time.has(k) and not explore_time.has(k):
		return fallback
	return minf(float(best_time.get(k, INF)), float(explore_time.get(k, INF)))


## How many levels have been cleared, explore wins included.
func levels_cleared() -> int:
	var n: int = stars.size()
	for k: String in explore_stars:
		if not stars.has(k):
			n += 1
	return n


func is_unlocked(world: int, level: int) -> bool:
	if explore_all:
		return true
	if level <= 1:
		return world_unlocked(world)
	return cleared(world, level - 1)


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
	return world <= 1 or ad_opened.has(str(world)) or cleared(world, 1) \
		or total_stars() >= stars_to_open(world)


## Opens [param world]'s star lock after a rewarded ad, for good.
func open_with_ad(world: int) -> void:
	ad_opened[str(world)] = true
	write()
	progress_changed.emit()


func world_cleared(world: int) -> bool:
	# A world never started cannot be cleared; checking that first means the
	# world map's dots do not load every world's script just to draw.
	if not cleared(world, 1):
		return false
	return cleared(world, Levels.count(world))


func world_stars(world: int) -> int:
	var total: int = 0
	for n in Levels.count(world):
		total += stars_for(world, n + 1)
	return total


## Stars on every level, explore wins included.
func total_stars() -> int:
	var total: int = 0
	for k: String in stars:
		total += maxi(int(stars[k]), int(explore_stars.get(k, 0)))
	for k: String in explore_stars:
		if not stars.has(k):
			total += int(explore_stars[k])
	return total


## Records a finished level; returns true when it beat the old best. With
## explore mode on, the win goes in the explore lists instead.
func record(world: int, level: int, earned: int, seconds: float) -> bool:
	var k: String = key(world, level)
	var old_time: float = best_time_for(world, level)
	var better: bool = earned > stars_for(world, level) or old_time < 0.0 or seconds < old_time
	var s: Dictionary = explore_stars if explore_all else stars
	var t: Dictionary = explore_time if explore_all else best_time
	s[k] = clampi(maxi(earned, int(s.get(k, 0))), 1, 3)
	t[k] = minf(seconds, float(t.get(k, 99999.0)))
	write()
	if not explore_all:
		progress_changed.emit()
	return better


## The progress that may go to the cloud and earn achievements: no explore
## wins, no settings. See CloudSave.
func progress() -> Dictionary:
	return CloudSave.progress(stars, best_time, ad_opened)


## Takes in progress merged with the cloud's (CloudSave.merge, so it holds
## everything this phone had); returns true when anything changed.
func take_progress(p: Dictionary) -> bool:
	var merged: Dictionary = CloudSave.merge(progress(), p)
	if CloudSave.same(merged, progress()):
		return false
	stars = merged.stars
	best_time = merged.best_time
	ad_opened = merged.ad_opened
	write()
	progress_changed.emit()
	return true


func write() -> void:
	var data: Dictionary = {
		"version": VERSION, "stars": stars, "best_time": best_time, "ad_opened": ad_opened,
		"explore_stars": explore_stars, "explore_time": explore_time,
		"music": music_on, "sound": sound_on, "haptics": haptics_on, "stats": stats_on,
		"crash_reports": crash_reports_on, "world": last_world, "explore_all": explore_all,
		"reminders": reminders_on, "reminder_seed": reminder_seed,
		"reminder_asks": reminder_asks, "reminder_asked_at": reminder_asked_at,
		"large_text": large_text, "colour_help": colour_help, "coach_done": coach_done,
		"review_asks": review_asks, "review_asked_at": review_asked_at,
	}
	var tmp: String = _path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data))
	f.close()
	# Keep the last good file as the backup before replacing it.
	if _file_good and FileAccess.file_exists(_path):
		DirAccess.copy_absolute(_path, _backup)
	if DirAccess.rename_absolute(tmp, _path) == OK:
		_file_good = true


## Loads boomlets.json, or the backup when it is missing or damaged. A file
## neither can read is kept aside as boomlets.json.broken, never written over
## unseen.
func _load() -> void:
	for path: String in [_path, _backup]:
		if not FileAccess.file_exists(path):
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			_apply(parsed)
			_file_good = path == _path
			return
	if FileAccess.file_exists(_path):
		DirAccess.copy_absolute(_path, _path + ".broken")


func _apply(d: Dictionary) -> void:
	# Format 1 (up to 0.5.18) had no explore lists; JSON numbers load as
	# floats, so the stars are made whole again here. Times load unrounded.
	stars = CloudSave.clean_stars(d.get("stars", {}))
	best_time = CloudSave.clean_times(d.get("best_time", {}), false)
	ad_opened = CloudSave.clean_opened(d.get("ad_opened", {}))
	if int(d.get("version", 1)) >= 2:
		explore_stars = CloudSave.clean_stars(d.get("explore_stars", {}))
		explore_time = CloudSave.clean_times(d.get("explore_time", {}), false)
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
