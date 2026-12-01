extends RefCounted
## The test cases (tests/run_tests.gd runs them). Loaded at run time, after
## the autoloads exist, because the world scripts use them.

var passed: int = 0
var failed: int = 0

const TESTS: Array[String] = [
	"test_fnv1a",
	"test_clean",
	"test_code_round_trip",
	"test_code_damaged_and_newer",
	"test_merge_keeps_everything",
	"test_plan",
	"test_achievement_list",
	"test_achievement_ids",
	"test_achievements_earned",
	"test_achievements_reveal_and_send",
	"test_save_old_format",
	"test_save_explore_kept_apart",
	"test_save_backup",
	"test_save_take_progress",
	"test_games_off_without_plugin",
	"test_games_sign_in",
	"test_games_no_write_before_read",
	"test_games_first_write_and_next",
	"test_games_cloud_brings_progress",
	"test_games_held_write_merges",
	"test_games_held_write_bounded",
	"test_games_one_call_at_a_time",
	"test_games_newer_copy_left_alone",
	"test_games_explore_never_sent",
	"test_games_sign_out_and_back",
	"test_games_resume",
	"test_export_id_check",
]


func eq(actual: Variant, expected: Variant, label: String) -> void:
	if typeof(actual) == typeof(expected) and actual == expected:
		passed += 1
	else:
		failed += 1
		push_error("FAIL %s: expected %s (%s), got %s (%s)" % [label, expected, type_string(typeof(expected)), actual, type_string(typeof(actual))])


func ok(cond: bool, label: String) -> void:
	eq(cond, true, label)


func _p(stars: Dictionary, times: Dictionary = {}, opened: Dictionary = {}) -> Dictionary:
	return CloudSave.progress(stars, times, opened)


## Stars for every level of worlds 1..[param last] at [param n] stars.
func _worlds(last: int, n: int = 1) -> Dictionary:
	var s: Dictionary = {}
	for w in range(1, last + 1):
		for l in range(1, Levels.count(w) + 1):
			s["%d-%d" % [w, l]] = n
	return s


# --- CloudSave -----------------------------------------------------------------

func test_fnv1a() -> bool:
	eq(CloudSave.fnv1a(""), "811c9dc5", "fnv1a empty")
	eq(CloudSave.fnv1a("a"), "e40c292c", "fnv1a a")
	eq(CloudSave.fnv1a("foobar"), "bf9cf968", "fnv1a foobar")
	return true


func test_clean() -> bool:
	var s: Dictionary = CloudSave.clean_stars({"1-1": 3.0, "1-2": 2.0, "x": 3, "1-3": 0, "2-1": "3", "3-1": 7.0})
	eq(s, {"1-1": 3, "1-2": 2, "3-1": 3}, "stars made whole, junk dropped, capped at 3")
	eq(typeof(s["1-1"]), TYPE_INT, "stars are ints")
	eq(CloudSave.clean_times({"1-1": 41.2349, "1-2": -1, "1-3": "9"}), {"1-1": 41.23}, "times rounded, junk dropped")
	eq(CloudSave.clean_times({"1-1": 41.2349}, false), {"1-1": 41.2349}, "times unrounded on request")
	eq(CloudSave.clean_opened({"3": true, "1": true, "x": true, "4.0": true, "5": false}), {"3": true}, "opened worlds")
	return true


func test_code_round_trip() -> bool:
	var p: Dictionary = _p({"1-1": 3, "1-2": 1, "12-6": 2}, {"1-1": 30.5, "1-2": 99.99, "12-6": 120.25}, {"3": true})
	var code: String = CloudSave.encode(p)
	ok(code.begins_with("BL1."), "code prefix")
	eq(code.split(".").size(), 3, "code has three parts")
	ok(not code.contains("+") and not code.contains("/") and not code.contains("="), "code is base64url")
	var back: Dictionary = CloudSave.decode(code)
	ok(back.ok, "code reads back")
	ok(CloudSave.same(back.progress, p), "code holds the same progress")
	eq(CloudSave.encode(back.progress), code, "same progress gives the same code")
	eq(CloudSave.sum_of(code), code.get_slice(".", 2), "sum is the last part")
	eq(CloudSave.sum_of(""), "", "no code, no sum")
	return true


func test_code_damaged_and_newer() -> bool:
	var code: String = CloudSave.encode(_p({"1-1": 3}))
	var parts: PackedStringArray = code.split(".")
	var flipped: String = parts[0] + "." + parts[1].substr(0, parts[1].length() - 1) + ("A" if not parts[1].ends_with("A") else "B") + "." + parts[2]
	eq(CloudSave.decode(flipped).reason, "damaged", "a changed body fails the check")
	eq(CloudSave.decode("hello").reason, "damaged", "not a code")
	eq(CloudSave.decode("").reason, "empty", "empty")
	eq(CloudSave.decode("BL2.abc.123").reason, "newer", "later prefix is newer")
	# A later progress format inside a BL1 code.
	var body: String = Marshalls.utf8_to_base64(JSON.stringify({"f": 2, "stars": {}})).replace("+", "-").replace("/", "_").replace("=", "")
	var later: String = "BL1.%s.%s" % [body, CloudSave.fnv1a("BL1." + body)]
	eq(CloudSave.decode(later).reason, "newer", "later format is newer")
	return true


func test_merge_keeps_everything() -> bool:
	var a: Dictionary = _p({"1-1": 3, "1-2": 1}, {"1-1": 50.0, "1-2": 80.0}, {"3": true})
	var b: Dictionary = _p({"1-2": 2, "2-1": 1}, {"1-1": 40.0, "1-2": 90.0, "2-1": 70.0}, {"4": true})
	var m: Dictionary = CloudSave.merge(a, b)
	eq(m.stars, {"1-1": 3, "1-2": 2, "2-1": 1}, "merge: higher stars")
	eq(m.best_time, {"1-1": 40.0, "1-2": 80.0, "2-1": 70.0}, "merge: faster times")
	eq(m.ad_opened, {"3": true, "4": true}, "merge: opened worlds combine")
	ok(CloudSave.same(CloudSave.merge(b, a), m), "merge is symmetric")
	ok(CloudSave.same(CloudSave.merge(m, a), m), "merging again changes nothing")
	ok(CloudSave.same(CloudSave.merge(CloudSave.empty(), a), a), "merge with empty")
	return true


func test_plan() -> bool:
	var here: Dictionary = _p({"1-1": 3, "1-2": 2}, {"1-1": 30.0, "1-2": 50.0})
	# Nothing in the cloud yet (every player's first launch after the update).
	var none: Dictionary = CloudSave.plan(here, "")
	eq(none.action, "write", "empty cloud: write")
	ok(CloudSave.same(none.merged, here), "empty cloud: this phone's progress goes up unchanged")
	eq(none.brought, false, "empty cloud: nothing brought")
	# Cloud behind: write the phone's.
	var behind: Dictionary = CloudSave.plan(here, CloudSave.encode(_p({"1-1": 1}, {"1-1": 60.0})))
	eq(behind.action, "write", "cloud behind: write")
	eq(behind.brought, false, "cloud behind: nothing brought")
	ok(CloudSave.same(behind.merged, here), "cloud behind: phone keeps its progress")
	# Same progress: nothing to do.
	var same: Dictionary = CloudSave.plan(here, CloudSave.encode(here))
	eq(same.action, "none", "same: nothing to write")
	# Fresh phone, cloud has progress: it comes down.
	var cloud: Dictionary = _p({"1-1": 3, "1-2": 3, "1-3": 1}, {"1-1": 25.0, "1-2": 45.0, "1-3": 90.0}, {"2": true})
	var fresh: Dictionary = CloudSave.plan(CloudSave.empty(), CloudSave.encode(cloud))
	eq(fresh.action, "none", "fresh phone: cloud already has it all")
	eq(fresh.brought, true, "fresh phone: progress brought")
	ok(CloudSave.same(fresh.merged, cloud), "fresh phone: gets the cloud's progress")
	# Both ahead somewhere: merged, written back.
	var both: Dictionary = CloudSave.plan(_p({"1-1": 1, "5-1": 2}, {"1-1": 70.0, "5-1": 40.0}), CloudSave.encode(cloud))
	eq(both.action, "write", "both ahead: write merged")
	eq(both.brought, true, "both ahead: brought")
	eq(both.merged.stars, {"1-1": 3, "1-2": 3, "1-3": 1, "5-1": 2}, "both ahead: merged stars")
	eq(both.sum, CloudSave.sum_of(CloudSave.encode(cloud)), "write names the cloud copy's check")
	# Damaged copy: replaced by this phone's. Newer copy: held.
	eq(CloudSave.plan(here, "BL1.zzzz.00000000").action, "write", "damaged: replace")
	eq(CloudSave.plan(here, "BL2.abc.123").action, "hold", "newer: hold")
	return true


# --- Achievements --------------------------------------------------------------

func test_achievement_list() -> bool:
	var list: Array[Dictionary] = Achievements.list()
	eq(list.size(), 36, "36 achievements")
	var points: int = 0
	var names: Dictionary = {}
	var keys: Array = []
	var hidden: Array = []
	for a: Dictionary in list:
		points += int(a.points)
		ok(int(a.points) % 5 == 0 and int(a.points) > 0, "points in fives: %s" % a.key)
		ok(not (a.name as String).contains(",") and not (a.about as String).contains(","), "no commas: %s" % a.key)
		ok((a.name as String).length() <= 100 and (a.about as String).length() <= 500, "length: %s" % a.key)
		names[a.name] = true
		keys.append(a.key)
		if a.hidden:
			hidden.append(a.key)
	eq(points, 435, "435 points")
	eq(names.size(), 36, "names unique")
	var id_keys: Array = Achievements.IDS.keys()
	keys.sort()
	id_keys.sort()
	eq(keys, id_keys, "every achievement has an id slot and no extra")
	eq(hidden, ["boss_25", "stars_450"], "hidden ones")
	eq(Achievements.BOSSES.size(), Achievements.BOSS_WORLDS, "a boss per world")
	for w in Achievements.BOSS_WORLDS:
		eq(Levels.world_name(w + 1), Achievements.WORLD_NAMES[w], "world name %d" % (w + 1))
		eq(Levels.kit(w + 1).boss_name().to_upper(), Achievements.BOSSES[w].to_upper(), "boss name %d" % (w + 1))
	return true


## The ids Play Console gave on import: one per achievement, all from the
## Boomlets project, none twice, kept in Play Console's list order.
func test_achievement_ids() -> bool:
	var order: Array = []
	for a: Dictionary in Achievements.list():
		order.append(a.key)
	eq(Achievements.IDS.keys(), order, "ids in Play Console's order")
	var seen: Dictionary = {}
	for k: String in Achievements.IDS:
		var id: String = Achievements.IDS[k]
		ok(id.begins_with("CgkIsvqU-MsREAIQ") and id.length() == 18, "Boomlets id: %s" % k)
		ok(not seen.has(id), "id used once: %s" % k)
		seen[id] = true
	eq(seen.size(), 36, "36 ids")
	eq(Achievements.IDS.first_pop, "CgkIsvqU-MsREAIQIA", "First Pop's id")
	eq(Achievements.IDS.boss_25, "CgkIsvqU-MsREAIQIg", "Owl Outshone's id")
	eq(Achievements.IDS.stars_450, "CgkIsvqU-MsREAIQJQ", "Star Hoard's id")
	return true


func test_achievements_earned() -> bool:
	eq(Achievements.earned(CloudSave.empty()), PackedStringArray(), "nothing earned on an empty save")
	eq(Achievements.earned(_p({"1-1": 1})), PackedStringArray(["first_pop"]), "first level")
	var e: PackedStringArray = Achievements.earned(_p({"1-1": 3}))
	ok(e.has("triple_pop"), "3 stars")
	# World 1 cleared with 1 star each: boss 1, not blitz.
	e = Achievements.earned(_p(_worlds(1)))
	ok(e.has("boss_1") and not e.has("boss_2") and not e.has("boss_blitz"), "boss 1 only")
	ok(not e.has("stars_25"), "6 stars is not 25")
	# World 1 perfect: blitz and perfect world, 18 stars.
	e = Achievements.earned(_p(_worlds(1, 3)))
	ok(e.has("boss_blitz") and e.has("perfect_world") and not e.has("five_perfect_worlds"), "perfect world 1")
	# Five perfect worlds = 90 stars.
	e = Achievements.earned(_p(_worlds(5, 3)))
	ok(e.has("five_perfect_worlds") and e.has("stars_75") and not e.has("stars_150"), "five perfect worlds")
	# Every world at 3 stars: everything.
	e = Achievements.earned(_p(_worlds(25, 3)))
	eq(e.size(), 36, "all 36 with every level at 3 stars")
	# A level a perfect world doesn't have breaks it.
	var s: Dictionary = _worlds(1, 3)
	s["1-4"] = 2
	ok(not Achievements.earned(_p(s)).has("perfect_world"), "one 2-star level: not perfect")
	return true


func test_achievements_reveal_and_send() -> bool:
	# World 25 needs world 24's boss and 240 stars (or an ad, or a level there).
	var s: Dictionary = _worlds(24, 1)
	ok(not Achievements.revealed(_p(s)).has("boss_25"), "144 stars: world 25 still locked")
	ok(Achievements.revealed(_p(s, {}, {"25": true})).has("boss_25"), "opened with an ad: revealed")
	ok(Achievements.revealed(_p(_worlds(24, 2))).has("boss_25"), "288 stars: revealed")
	ok(not Achievements.revealed(_p(_worlds(20, 3))).has("stars_450"), "360 stars: hoard hidden")
	ok(Achievements.revealed(_p(_worlds(23, 3))).has("stars_450"), "414 stars: hoard revealed")
	var ids: Dictionary = {}
	for k: String in Achievements.IDS:
		ids[k] = "CgkI_" + k
	var send: Dictionary = Achievements.to_send(_p(_worlds(24, 2)), {}, ids)
	ok((send.unlock as PackedStringArray).has("CgkI_boss_24"), "send: boss 24 unlock")
	eq(send.reveal, PackedStringArray(["CgkI_boss_25"]), "send: reveal boss 25 only")
	var again: Dictionary = Achievements.to_send(_p(_worlds(24, 2)), {"u:CgkI_boss_24": true, "r:CgkI_boss_25": true}, ids)
	ok(not (again.unlock as PackedStringArray).has("CgkI_boss_24"), "sent ones are not sent twice")
	eq(again.reveal, PackedStringArray(), "revealed ones not again")
	var all: Dictionary = Achievements.to_send(_p(_worlds(25, 3)), {}, ids)
	eq(all.reveal, PackedStringArray(), "unlocked hidden ones need no reveal")
	eq((all.unlock as PackedStringArray).size(), 36, "all 36 unlocks")
	eq((Achievements.to_send(_p(_worlds(25, 3))).unlock as PackedStringArray).size(), 36, "real ids: all 36 sent")
	eq(Achievements.to_send(_p(_worlds(25, 3)), {}, {}).unlock, PackedStringArray(), "no ids: nothing sent")
	return true


# --- Save.gd ------------------------------------------------------------------

func _save_in(name: String) -> Node:
	DirAccess.make_dir_recursive_absolute("user://tests")
	var s: Node = (load("res://core/Save.gd") as GDScript).new()
	s._path = "user://tests/%s.json" % name
	s._backup = "user://tests/%s.json.bak" % name
	for p: String in [s._path, s._backup, s._path + ".tmp", s._path + ".broken"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	return s


func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func test_save_old_format() -> bool:
	var s: Node = _save_in("old")
	# A 0.5.18 save as JSON stores it: version 1, numbers as floats.
	_put(s._path, '{"version":1,"stars":{"1-1":3.0,"1-2":2.0},"best_time":{"1-1":41.2349,"1-2":77.5},"ad_opened":{"3":true},"music":false,"explore_all":true,"world":2.0,"reminder_seed":12345.0}')
	s._load()
	eq(s.stars, {"1-1": 3, "1-2": 2}, "old save: stars whole")
	eq(s.best_time, {"1-1": 41.2349, "1-2": 77.5}, "old save: times kept as they were")
	eq(s.ad_opened, {"3": true}, "old save: opened worlds")
	eq(s.explore_stars, {}, "old save: no explore list")
	eq(s.music_on, false, "old save: settings")
	eq(s.explore_all, true, "old save: explore switch")
	eq(s.last_world, 2, "old save: last world")
	eq(s.reminder_seed, 12345, "old save: reminder seed")
	eq(s.total_stars(), 5, "old save: total stars")
	s.write()
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(s._path))
	eq(int(d.version), 2, "written as version 2")
	eq(d.reminder_seed, 12345.0, "seed written back")
	s.free()
	return true


func test_save_explore_kept_apart() -> bool:
	var s: Node = _save_in("explore")
	s.record(1, 1, 2, 60.0)
	s.explore_all = true
	ok(s.record(5, 1, 3, 30.0), "explore win counts as better")
	s.record(1, 1, 3, 20.0)
	eq(s.stars, {"1-1": 2}, "explore wins stay out of stars")
	eq(s.explore_stars, {"1-1": 3, "5-1": 3}, "explore wins kept apart")
	eq(s.stars_for(1, 1), 3, "shown: the best of both")
	eq(s.best_time_for(1, 1), 20.0, "best time: the best of both")
	eq(s.total_stars(), 6, "total counts explore wins")
	eq(s.levels_cleared(), 2, "cleared counts explore wins")
	ok(s.cleared(5, 1), "explore win clears the level")
	eq(s.progress().stars, {"1-1": 2}, "cloud progress has no explore wins")
	eq(Achievements.earned(s.progress()).has("triple_pop"), false, "explore 3 stars earn nothing")
	s.explore_all = false
	s.record(1, 1, 3, 25.0)
	eq(s.progress().stars, {"1-1": 3}, "won again with explore off: counts")
	# The explore lists survive a reload.
	var t: Node = _save_in("explore2")
	t._path = s._path
	t._backup = s._backup
	t._load()
	eq(t.explore_stars, {"1-1": 3, "5-1": 3}, "explore list reloads")
	eq(t.stars, {"1-1": 3}, "stars reload")
	s.free()
	t.free()
	return true


func test_save_backup() -> bool:
	var s: Node = _save_in("bak")
	s.record(1, 1, 3, 30.0)
	s.record(1, 2, 2, 40.0)
	ok(FileAccess.file_exists(s._backup), "a backup exists after two writes")
	# The file gets damaged; the backup (one write behind) is loaded.
	_put(s._path, '{"version":2,"stars":{"1-1":3')
	var t: Node = _save_in("bak2")
	t._path = s._path
	t._backup = s._backup
	t._load()
	eq(t.stars, {"1-1": 3}, "damaged file: backup loaded")
	var good_backup: String = FileAccess.get_file_as_string(s._backup)
	t.record(1, 3, 1, 50.0)
	eq(FileAccess.get_file_as_string(s._backup), good_backup, "damaged file never copied over the backup")
	t.record(1, 4, 1, 50.0)
	ok(FileAccess.get_file_as_string(s._backup).contains("1-3"), "backup moves on after a good write")
	# Neither readable: kept aside, not lost.
	_put(s._path, "nonsense")
	_put(s._backup, "nonsense")
	var u: Node = _save_in("bak3")
	u._path = s._path
	u._backup = s._backup
	u._load()
	eq(u.stars, {}, "nothing readable: empty")
	ok(FileAccess.file_exists(s._path + ".broken"), "unreadable file kept aside")
	s.free()
	t.free()
	u.free()
	return true


func test_save_take_progress() -> bool:
	var s: Node = _save_in("take")
	s.record(1, 1, 1, 80.0)
	var fired: Array = [0]
	s.progress_changed.connect(func() -> void: fired[0] += 1)
	eq(s.take_progress(_p({"1-1": 1}, {"1-1": 90.0})), false, "nothing new: no change")
	eq(fired[0], 0, "nothing new: no signal")
	ok(s.take_progress(_p({"1-1": 3, "2-1": 2}, {"1-1": 50.0, "2-1": 40.0}, {"2": true})), "cloud progress taken")
	eq(s.stars, {"1-1": 3, "2-1": 2}, "taken: stars")
	eq(s.best_time, {"1-1": 50.0, "2-1": 40.0}, "taken: times")
	eq(s.ad_opened, {"2": true}, "taken: opened")
	eq(fired[0], 1, "taken: signal")
	s.free()
	return true


# --- Play Games (core/PlayGames.gd on tests/fake_games.gd) ---------------------

const _IDS: Dictionary = {"first_pop": "A_FIRST", "triple_pop": "A_TRIPLE"}


## A PlayGames on a fresh test save, attached to a fake plugin:
## [play_games, fake, save].
func _games(name: String) -> Array:
	var s: Node = _save_in(name)
	var pg: Node = (load("res://core/PlayGames.gd") as GDScript).new()
	pg.save = s
	pg.ids = _IDS
	var fake: RefCounted = (load("res://tests/fake_games.gd") as GDScript).new()
	pg.attach(fake)
	return [pg, fake, s]


func _games_done(g: Array) -> void:
	(g[0] as Node).free()
	(g[2] as Node).free()


func test_games_off_without_plugin() -> bool:
	var pg: Node = (load("res://core/PlayGames.gd") as GDScript).new()
	ok(not pg.available(), "no plugin: not available")
	ok(not pg.is_signed_in(), "no plugin: signed out")
	var shown: Array = [0]
	pg.achievements_failed.connect(func() -> void: shown[0] += 1)
	pg.sign_in()
	pg.show_achievements()
	eq(shown[0], 1, "no plugin: an achievements tap says it failed")
	ok(not PlayGames.available(), "desktop autoload: not available")
	pg.free()
	return true


func test_games_sign_in() -> bool:
	var g: Array = _games("g_sign")
	var pg: Node = g[0]
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	eq(fake.calls, [["start"]], "attach starts the automatic sign-in")
	ok(pg.available(), "available with the plugin")
	s.record(1, 1, 3, 30.0)
	eq(fake.of("unlock"), [], "signed out: no unlocks")
	eq(fake.of("load"), [], "signed out: no cloud read")
	var seen: Array = [0]
	pg.changed.connect(func() -> void: seen[0] += 1)
	fake.sign_in_as("Pip")
	ok(pg.is_signed_in(), "signed in")
	eq(pg.player_name(), "Pip", "player name")
	eq(seen[0], 1, "changed on sign-in")
	eq(fake.of("unlock"), [["unlock", "A_FIRST,A_TRIPLE"]], "sign-in sends what was earned before")
	eq(fake.of("load"), [["load"]], "sign-in reads the cloud")
	pg.show_achievements()
	eq(fake.of("show"), [["show"]], "achievements button opens Play Games' screen")
	_games_done(g)
	return true


func test_games_no_write_before_read() -> bool:
	var g: Array = _games("g_read")
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	fake.sign_in_as("Pip")
	fake.calls.clear()
	fake.loaded.emit(false, "")
	eq(fake.of("save"), [], "unread cloud: nothing written")
	s.record(1, 2, 2, 40.0)
	eq(fake.of("save"), [], "still unread: nothing written")
	eq(fake.of("load"), [["load"]], "a change tries the read again")
	fake.loaded.emit(true, "")
	eq(fake.of("save").size(), 1, "read, none there: written")
	_games_done(g)
	return true


func test_games_first_write_and_next() -> bool:
	var g: Array = _games("g_write")
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "")
	var saves: Array = fake.of("save")
	eq(saves.size(), 1, "no cloud copy: this phone's progress goes up")
	var first: String = saves[0][1]
	eq(first, CloudSave.encode(s.progress()), "the code is this phone's progress")
	eq(saves[0][2], "Stars: 2, levels: 1", "description")
	eq(saves[0][3], "", "first write expects no copy")
	fake.saved.emit(true, false, "")
	fake.calls.clear()
	s.record(1, 1, 1, 50.0)
	eq(fake.of("save"), [], "nothing new: no write")
	s.record(1, 2, 3, 20.0)
	saves = fake.of("save")
	eq(saves.size(), 1, "new best: written")
	eq(saves[0][3], CloudSave.sum_of(first), "the next write expects the copy written before")
	_games_done(g)
	return true


func test_games_cloud_brings_progress() -> bool:
	var g: Array = _games("g_bring")
	var pg: Node = g[0]
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 1, 60.0)
	s.record(1, 3, 2, 50.0)
	fake.sign_in_as("Pip")
	var restored: Array = [0]
	pg.restored.connect(func() -> void: restored[0] += 1)
	fake.calls.clear()
	var cloud: String = CloudSave.encode(_p({"1-1": 3, "1-2": 2}, {"1-1": 30.0, "1-2": 45.5}, {"2": true}))
	fake.loaded.emit(true, cloud)
	eq(s.stars, {"1-1": 3, "1-2": 2, "1-3": 2}, "cloud stars taken, phone's kept")
	eq(s.best_time, {"1-1": 30.0, "1-2": 45.5, "1-3": 50.0}, "faster times taken")
	eq(s.ad_opened, {"2": true}, "cloud's ad-opened world taken")
	eq(restored[0], 1, "restored signal")
	eq(fake.of("unlock"), [["unlock", "A_TRIPLE"]], "cloud progress unlocks too")
	var saves: Array = fake.of("save")
	eq(saves.size(), 1, "the phone's extra level goes up")
	eq(saves[0][1], CloudSave.encode(s.progress()), "as the merged progress")
	eq(saves[0][3], CloudSave.sum_of(cloud), "over the copy just read")
	# A cloud copy that already holds everything: nothing to write.
	var g2: Array = _games("g_bring2")
	(g2[2] as Node).record(1, 1, 1, 60.0)
	g2[1].sign_in_as("Pip")
	g2[1].loaded.emit(true, cloud)
	eq(g2[1].of("save"), [], "cloud holds it all: no write")
	_games_done(g2)
	_games_done(g)
	return true


func test_games_held_write_merges() -> bool:
	var g: Array = _games("g_held")
	var pg: Node = g[0]
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "")
	fake.calls.clear()
	var other: String = CloudSave.encode(_p({"2-1": 3}, {"2-1": 20.0}))
	fake.saved.emit(false, true, other)
	eq(s.stars, {"1-1": 2, "2-1": 3}, "the other phone's progress merged in")
	var saves: Array = fake.of("save")
	eq(saves.size(), 1, "written again")
	eq(saves[0][1], CloudSave.encode(s.progress()), "with both phones' progress")
	eq(saves[0][3], CloudSave.sum_of(other), "expecting the other phone's copy")
	fake.saved.emit(true, false, "")
	eq(pg._sum, CloudSave.sum_of(saves[0][1]), "remembers its own copy")
	_games_done(g)
	return true


func test_games_held_write_bounded() -> bool:
	var g: Array = _games("g_bound")
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	s.record(1, 2, 2, 40.0)
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "")
	var older: String = CloudSave.encode(_p({"1-1": 1}))
	for i in 6:
		fake.saved.emit(false, true, older)
	var tries: int = 1 + (load("res://core/PlayGames.gd") as GDScript).MAX_RETRIES
	eq(fake.of("save").size(), tries, "held writes retried a few times, then left")
	s.record(1, 3, 1, 50.0)
	var saves: Array = fake.of("save")
	eq(saves.size(), tries + 1, "the next change tries again")
	eq(saves[-1][3], CloudSave.sum_of(older), "expecting the copy last seen")
	_games_done(g)
	return true


func test_games_one_call_at_a_time() -> bool:
	var g: Array = _games("g_busy")
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	fake.sign_in_as("Pip")
	s.record(1, 2, 2, 40.0)
	eq(fake.of("save"), [], "no write while the read is out")
	eq(fake.of("load").size(), 1, "and no second read")
	fake.loaded.emit(true, "")
	eq(fake.of("save").size(), 1, "one write after the read")
	ok(CloudSave.decode(fake.of("save")[0][1]).progress.stars.has("1-2"), "holding the change made during the read")
	s.record(1, 3, 2, 40.0)
	eq(fake.of("save").size(), 1, "no second write while one is out")
	fake.saved.emit(true, false, "")
	var saves: Array = fake.of("save")
	eq(saves.size(), 2, "the waiting change goes next")
	eq(saves[1][3], CloudSave.sum_of(saves[0][1]), "expecting the first write")
	ok(CloudSave.decode(saves[1][1]).progress.stars.has("1-3"), "with the newest progress")
	_games_done(g)
	return true


func test_games_newer_copy_left_alone() -> bool:
	var g: Array = _games("g_newer")
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "BL2.abc.123")
	eq(fake.of("save"), [], "a later version's copy is never written over")
	s.record(1, 2, 3, 20.0)
	eq(fake.of("save"), [], "not even after new progress")
	eq(fake.of("unlock"), [["unlock", "A_FIRST"], ["unlock", "A_TRIPLE"]], "achievements still go")
	eq(s.stars, {"1-1": 2, "1-2": 3}, "the phone's progress untouched")
	_games_done(g)
	return true


func test_games_explore_never_sent() -> bool:
	var g: Array = _games("g_explore")
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "")
	eq(fake.of("save"), [], "no progress: nothing written")
	s.explore_all = true
	s.record(1, 1, 3, 20.0)
	s.record(2, 1, 3, 20.0)
	eq(fake.of("unlock"), [], "explore wins unlock nothing")
	eq(fake.of("save"), [], "explore wins never reach the cloud")
	s.explore_all = false
	s.record(1, 1, 1, 70.0)
	eq(fake.of("unlock"), [["unlock", "A_FIRST"]], "a real win does")
	eq(CloudSave.decode(fake.of("save")[0][1]).progress.stars, {"1-1": 1}, "and only the real win goes up")
	_games_done(g)
	return true


func test_games_sign_out_and_back() -> bool:
	var g: Array = _games("g_out")
	var pg: Node = g[0]
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 3, 40.0)
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "")
	fake.saved.emit(true, false, "")
	fake.calls.clear()
	fake.signed_in.emit(false, "")
	ok(not pg.is_signed_in(), "signed out")
	eq(pg.player_name(), "", "no name when signed out")
	s.record(1, 2, 3, 20.0)
	eq(fake.calls, [], "signed out: nothing sent")
	fake.sign_in_as("Kit")
	eq(fake.of("load").size(), 1, "back in: reads the cloud first")
	eq(fake.of("save"), [], "and writes nothing before")
	eq(fake.of("unlock"), [["unlock", "A_FIRST,A_TRIPLE"]], "and sends every achievement again")
	_games_done(g)
	return true


func test_games_resume() -> bool:
	var g: Array = _games("g_resume")
	var pg: Node = g[0]
	var fake: RefCounted = g[1]
	var s: Node = g[2]
	s.record(1, 1, 2, 40.0)
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, "")
	fake.saved.emit(true, false, "")
	fake.calls.clear()
	pg._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	eq(fake.calls, [], "back soon after a read: nothing to do")
	pg._loaded_at_ms -= pg.RELOAD_GAP_MS
	pg._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	eq(fake.of("load").size(), 1, "back after a while: reads the cloud again")
	var other: String = CloudSave.encode(_p({"1-1": 2, "3-1": 1}, {"1-1": 40.0, "3-1": 70.0}))
	fake.loaded.emit(true, other)
	eq(s.stars, {"1-1": 2, "3-1": 1}, "another phone's progress arrives on resume")
	eq(fake.of("save"), [], "the cloud has it all: no write")
	# A later version's copy holds writes only for that sign-in.
	fake.signed_in.emit(false, "")
	fake.sign_in_as("Kit")
	fake.loaded.emit(true, "BL2.abc.123")
	fake.calls.clear()
	s.record(1, 2, 1, 60.0)
	eq(fake.of("save"), [], "newer copy: held")
	fake.signed_in.emit(false, "")
	fake.sign_in_as("Pip")
	fake.loaded.emit(true, other)
	eq(fake.of("save").size(), 1, "another sign-in writes again")
	_games_done(g)
	return true


func test_export_id_check() -> bool:
	var export_plugin: GDScript = load("res://addons/boomlets_games/export_plugin.gd")
	var check: Variant = export_plugin.AndroidExport
	eq(check.problem(""), "", "no id: left out, no error")
	eq(check.problem("604500213042"), "", "the project number passes")
	ok(check.problem("60450021304x") != "", "letters stop the build")
	ok(check.problem(" 604500213042") != "", "spaces stop the build")
	ok(check.problem("-604500213042") != "", "a sign stops the build")
	ok(check.problem("1234") != "", "too short stops the build")
	ok(check.problem("CgkIxxxxxxxxxxEAIQAQ") != "", "an achievement id stops the build")
	var presets := ConfigFile.new()
	eq(presets.load("res://export_presets.cfg"), OK, "presets readable")
	for i in 3:
		eq(str(presets.get_value("preset.%d.options" % i, "play_games/app_id", "")), "604500213042",
			"preset %d (%s) has the Play Games id" % [i, presets.get_value("preset.%d" % i, "name", "?")])
	return true


func clear_dir(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f: String in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(dir)
