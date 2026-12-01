extends Node
## Google Play Games: automatic sign-in, achievements, and the cloud copy of
## the progress. The game's Android plugin (android/games_plugin, singleton
## "BoomletsGames") talks to Google; this decides what to send and when.
## Without the plugin (desktop, test runs, a build without a Play Games id)
## every call is a quiet no-op and available() is false.
##
## The cloud copy (CloudSave) is merged level by level and never asks:
## - Nothing is written before this run has read the cloud, so a copy the
##   phone couldn't see (offline, a stale list) is never written over.
## - Every write names the copy this phone last saw. When another phone wrote
##   in between, the plugin hands that copy back; it is merged in here and
##   the write goes again.
## - Only progress travels: no settings, no explore-mode wins (Save.progress).
## - A copy from a later game version is left alone for the rest of the run.
## Achievements are worked out from the progress, so everything earned goes
## again at every sign-in: progress from before Play Games counts, and an
## unlock that once failed is sent again.

## Play Games became usable, or the player signed in or out.
signal changed
## The cloud brought progress this phone didn't have.
signal restored
## The achievements screen couldn't open (offline, or sign-in refused).
signal achievements_failed

const SINGLETON: String = "BoomletsGames"
## A cloud write waits this long after the last progress change, so a few
## quick changes go up together.
const SAVE_DELAY: float = 3.0
## Coming back to the game reads the cloud again after this long away, to
## pick up progress made on another phone.
const RELOAD_GAP_MS: int = 60000
## Writes held back in a row (another phone kept writing) before giving up
## until the next change.
const MAX_RETRIES: int = 3
## Debug builds only, for clearing a test account: with this file present the
## next sign-in deletes the account's cloud copy instead of reading it, and
## nothing is written for the rest of the run. Create it with
##   adb shell run-as com.manpreetgugga.boomlets touch files/cloud_delete
const DELETE_FLAG: String = "user://cloud_delete"

## The save this works on: the Save autoload, or a test's own.
var save: Node = null
## Play Games ids per achievement key (tests give their own).
var ids: Dictionary = Achievements.IDS

var _p: Object = null
var _signed_in: bool = false
var _name: String = ""
## This sign-in has read the cloud, so writing is allowed.
var _loaded: bool = false
## Write nothing more during this sign-in (a later version's copy found).
var _hold: bool = false
## A test delete ran: nothing is written until the game restarts.
var _test_delete: bool = false
## The check of the cloud copy this phone last saw ("" for none).
var _sum: String = ""
## The cloud call waiting for its answer: "", "load", "save" or "delete".
var _busy: String = ""
var _want_load: bool = false
var _want_save: bool = false
var _writing: String = ""
var _retries: int = 0
## "u:<id>" and "r:<id>" sent during this sign-in.
var _sent: Dictionary = {}
var _loaded_at_ms: int = -RELOAD_GAP_MS
var _timer: Timer = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if OS.get_name() != "Android" or not Engine.has_singleton(SINGLETON):
		return
	var p: Object = Engine.get_singleton(SINGLETON)
	if not p.isReady():
		print("[Play Games] not available on this phone or build")
		return
	attach(p)


## Starts Play Games on [param plugin]: the Android plugin, or a test's fake
## (tests/fake_games.gd) with the same calls and signals.
func attach(plugin: Object) -> void:
	if save == null:
		save = Save
	_p = plugin
	_p.connect("signed_in", _on_signed_in)
	_p.connect("loaded", _on_loaded)
	_p.connect("saved", _on_saved)
	_p.connect("show_failed", _on_show_failed)
	_p.connect("deleted", _on_deleted)
	save.progress_changed.connect(_on_progress_changed)
	changed.emit()
	_p.start()


# --- For the menus -------------------------------------------------------------

## Whether this build and phone have Play Games (the button shows only then).
func available() -> bool:
	return _p != null


func is_signed_in() -> bool:
	return _signed_in


## The player's Play Games name, "" when signed out or unknown.
func player_name() -> String:
	return _name


## The Sign in button: Play Games' own sign-in screen.
func sign_in() -> void:
	if _p != null:
		_p.signIn()


## The Achievements button: Play Games' achievements screen (it signs the
## player in first when needed).
func show_achievements() -> void:
	if _p == null:
		achievements_failed.emit()
		return
	_p.showAchievements()


# --- Sign-in -------------------------------------------------------------------

func _on_signed_in(ok: bool, player: String) -> void:
	_signed_in = ok
	_name = player if ok else ""
	if ok:
		print("[Play Games] signed in")
		# A new sign-in may be another account: read its cloud before any
		# write, and send every achievement again.
		_sent.clear()
		_loaded = false
		_hold = _test_delete
		_sum = ""
		_retries = 0
		_send_achievements()
		if _delete_requested():
			_delete()
		else:
			_load()
	else:
		print("[Play Games] signed out")
		_loaded = false
		_want_load = false
		_want_save = false
	changed.emit()


func _on_show_failed(_what: String) -> void:
	achievements_failed.emit()


# --- Achievements ----------------------------------------------------------------

func _send_achievements() -> void:
	if _p == null or not _signed_in:
		return
	var out: Dictionary = Achievements.to_send(save.progress(), _sent, ids)
	var unlock: PackedStringArray = out.unlock
	var reveal: PackedStringArray = out.reveal
	if not unlock.is_empty():
		_p.unlock(",".join(unlock))
		for id: String in unlock:
			_sent["u:" + id] = true
	if not reveal.is_empty():
		_p.reveal(",".join(reveal))
		for id: String in reveal:
			_sent["r:" + id] = true


# --- The cloud copy --------------------------------------------------------------

func _on_progress_changed() -> void:
	_send_achievements()
	_save_soon()


func _save_soon() -> void:
	if _p == null or not _signed_in:
		return
	if not is_inside_tree():
		_save_now()
		return
	if _timer == null:
		_timer = Timer.new()
		_timer.one_shot = true
		_timer.timeout.connect(_save_now)
		add_child(_timer)
	_timer.start(SAVE_DELAY)


func _notification(what: int) -> void:
	if _p == null or not _signed_in:
		return
	if what == NOTIFICATION_APPLICATION_PAUSED:
		# Leaving the game: a write still waiting goes now.
		if _timer != null and not _timer.is_stopped():
			_timer.stop()
			_save_now()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		if Time.get_ticks_msec() - _loaded_at_ms >= RELOAD_GAP_MS:
			_load()
		else:
			_save_now()


func _load() -> void:
	if _p == null or not _signed_in:
		return
	if _busy != "":
		_want_load = true
		return
	_want_load = false
	_busy = "load"
	_loaded_at_ms = Time.get_ticks_msec()
	_p.cloudLoad()


func _on_loaded(ok: bool, code: String) -> void:
	if _busy != "load":
		return
	_busy = ""
	if not ok or not _signed_in:
		print("[Play Games] cloud: couldn't read it, nothing written")
		_next()
		return
	_loaded = true
	_take(code, true)
	_next()


## Brings the cloud's copy [param code] ("" for none) together with this
## phone's progress. [param write] asks for a write when the cloud lacks
## anything this phone has.
func _take(code: String, write: bool) -> void:
	var plan: Dictionary = CloudSave.plan(save.progress(), code)
	_sum = plan.sum
	print("[Play Games] cloud: %s, action %s, brought %s" % [plan.reason, plan.action, plan.brought])
	if plan.action == "hold":
		_hold = true
	if plan.brought:
		save.take_progress(plan.merged)
		restored.emit()
	if plan.action == "write" and write:
		_want_save = true


func _save_now() -> void:
	_want_save = false
	if _p == null or not _signed_in or _hold:
		return
	if not _loaded:
		# A write waits for a read of the cloud, which then plans the write
		# with the newest progress.
		if _busy != "load":
			_load()
		return
	var p: Dictionary = save.progress()
	if CloudSave.is_empty(p):
		return
	var code: String = CloudSave.encode(p)
	if CloudSave.sum_of(code) == _sum:
		return
	if _busy != "":
		_want_save = true
		return
	_busy = "save"
	_writing = code
	_p.cloudSave(code, "Stars: %d, levels: %d" % [CloudSave.total_stars(p), CloudSave.levels_cleared(p)], _sum)


func _on_saved(ok: bool, held: bool, code: String) -> void:
	if _busy != "save":
		return
	_busy = ""
	# Taken first: merging below may send the next write straight away.
	var wrote: String = _writing
	_writing = ""
	if ok:
		print("[Play Games] cloud: saved")
		_sum = CloudSave.sum_of(wrote)
		_retries = 0
	elif held:
		# Another phone wrote since this one last read: take its progress,
		# then write the two together.
		_retries += 1
		_take(code, _retries <= MAX_RETRIES)
		if _retries > MAX_RETRIES:
			print("[Play Games] cloud: still changing, next try at the next change")
			_retries = 0
	else:
		print("[Play Games] cloud: save failed, next try at the next change")
	_next()


func _next() -> void:
	if _want_load:
		_load()
	elif _want_save:
		_save_now()


# --- Test accounts -------------------------------------------------------------------

func _delete_requested() -> bool:
	return OS.is_debug_build() and FileAccess.file_exists(DELETE_FLAG)


func _delete() -> void:
	_test_delete = true
	_hold = true
	if _busy != "":
		print("[Play Games] delete waits for the next start")
		return
	DirAccess.remove_absolute(DELETE_FLAG)
	_busy = "delete"
	print("[Play Games] deleting this account's cloud copy (debug build)")
	_p.cloudDelete()


func _on_deleted(ok: bool) -> void:
	if _busy != "delete":
		return
	_busy = ""
	print("[Play Games] cloud copy deleted: %s" % ok)
	# Read again, so the log shows what is left.
	_load()
