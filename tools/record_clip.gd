extends SceneTree
## Marketing utility: plays a scripted sequence in a level (same actions as
## play_shot.gd) and saves every frame as a PNG, plus a log of the sound cues
## the game played, for the launch video (marketing/reels/make_launch.py).
## Run with --fixed-fps so game time does not depend on how long a save takes:
##   godot --path . --fixed-fps 30 --audio-driver Dummy --position -20000,-20000 \
##       --resolution 64x64 -s res://tools/record_clip.gd -- --world=1 --level=1 \
##       --size=1080x1920 --dur=3 --out=marketing/reels/out/_clips/hook \
##       --do="0.0:nohud;0.0:cam:7,9,9,11;0.4:pod;0.45:up"
## --seed=N fixes the critters' dice so a clip plays the same way each run.
## --skip=S plays S seconds before the first saved frame (so the level's
## fade-in and settling are not in the clip); --do times count from launch.
## --dump-sfx also writes every Sfx cue as a .wav into <out>/../_sfx/.
## --nosave skips the PNGs (for trying seeds quickly at a tiny --size).
## Extra actions: hunt (Pip plays by himself: walks to a spot in line with a
## critter, drops a pod, gets clear; breaks crates when no critter is in
## reach), follow:distance,height (a close camera that glides after Pip and
## his target) and dump (prints the board).

var _steps: Array = []
var _t: float = 0.0
var _vp: SubViewport
var _main: Node
var _out: String = ""
var _dur: float = 3.0
var _skip: float = 0.0
var _seed: int = 7
var _frame: int = 0
var _cues: Array = []
var _last: Dictionary = {}
var _dump_sfx: bool = false
var _nosave: bool = false
var _hunting: bool = false
var _think: float = 0.0
var _crate_goal: Vector2i = Vector2i(-1, -1)
var _follow: Vector2 = Vector2.ZERO
var _focus: Vector2 = Vector2.INF
var _dist: float = 0.0
var _fumbling: bool = false
var _track: Array = []
var _last_pod: Vector2 = Vector2.INF


func _initialize() -> void:
	AudioServer.set_bus_mute(0, true)
	DisplayServer.window_set_size(Vector2i(64, 64))
	DisplayServer.window_set_position(Vector2i(-20000, -20000))
	var size := Vector2i(1080, 1920)
	var plan: String = ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--do="):
			plan = arg.trim_prefix("--do=")
		elif arg.begins_with("--size="):
			var p: PackedStringArray = arg.trim_prefix("--size=").split("x")
			size = Vector2i(p[0].to_int(), p[1].to_int())
		elif arg.begins_with("--out="):
			_out = arg.trim_prefix("--out=")
		elif arg.begins_with("--dur="):
			_dur = arg.trim_prefix("--dur=").to_float()
		elif arg.begins_with("--skip="):
			_skip = arg.trim_prefix("--skip=").to_float()
		elif arg.begins_with("--seed="):
			_seed = arg.trim_prefix("--seed=").to_int()
		elif arg == "--dump-sfx":
			_dump_sfx = true
		elif arg == "--nosave":
			_nosave = true
	if not _out.is_absolute_path():
		_out = ProjectSettings.globalize_path("res://").path_join(_out)
	DirAccess.make_dir_recursive_absolute(_out)
	for item: String in plan.split(";", false):
		var parts: PackedStringArray = item.split(":")
		_steps.append([parts[0].to_float(), parts[1], parts[2] if parts.size() > 2 else ""])
	_vp = SubViewport.new()
	_vp.size = size
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)


func _process(delta: float) -> bool:
	if _main == null:
		# Seed before the level is built (crate power-ups are rolled there with
		# the global dice), then again after: setup ends with rng.randomize().
		seed(_seed)
		_main = (load("res://ui/Main.tscn") as PackedScene).instantiate()
		_vp.add_child(_main)
		if _main.arena != null:
			_main.arena.rng.seed = _seed
		seed(_seed + 1)
		if _dump_sfx:
			_write_sfx()
		return false
	# The texture holds the frame drawn after the previous _process.
	if _t >= _skip - 0.0001 and _frame < roundi(_dur * 30.0):
		if not _nosave:
			var img: Image = _vp.get_texture().get_image()
			img.save_png(_out.path_join("f_%05d.png" % _frame))
		_track.append(_marks())
		_frame += 1
	_t += delta
	while not _steps.is_empty() and _t >= float(_steps[0][0]):
		var s: Array = _steps.pop_front()
		_act(s[1], s[2])
	if _hunting:
		_hunt(_main.arena, delta)
	if _fumbling:
		_fumble(_main.arena, delta)
	if _follow != Vector2.ZERO:
		_glide(_main.arena, delta)
	_log_cues()
	if _frame >= roundi(_dur * 30.0):
		var f := FileAccess.open(_out.path_join("cues.json"), FileAccess.WRITE)
		f.store_string(JSON.stringify({"fps": Engine.physics_ticks_per_second, "delta": delta, "skip": _skip, "frames": _frame, "cues": _cues, "track": _track}))
		f.close()
		var a = _main.arena
		print("clip %s frames=%d hero=%s critters=%d lives=%d state=%s boss=%s" % [_out.get_file(), _frame, a.hero_pos, a.critters.size(), a.lives, a.state, "%d" % a.boss.hp if a.boss != null else "-"])
		quit(0)
	return false


## Notes each cue the game played this frame, timed from the first saved frame.
func _log_cues() -> void:
	var lp: Dictionary = root.get_node("Sfx")._last_play
	for cue in lp:
		if _last.get(cue, -1) != lp[cue]:
			_last[cue] = lp[cue]
			_cues.append([snappedf(_t - _skip, 0.001), String(cue)])
			if cue == &"boom":
				var ar = _main.arena
				var near: float = 99.0
				for cr in ar.critters:
					for fc: Vector2i in ar.flames:
						near = minf(near, cr.pos.distance_to(Vector2(fc)))
				print("boom t=%.2f near=%.2f pip=%s crit=%s" % [_t - _skip, near, ar.hero_cell(), ar._critter_cells().keys()])
			if cue == &"hurt":
				var a = _main.arena
				print("hurt t=%.2f pip=%s flame=%s crit=%s" % [_t - _skip, a.hero_cell(), a.flames.has(a.hero_cell()), a._critter_cells().keys()])


func _write_sfx() -> void:
	var dir: String = _out.get_base_dir().path_join("_sfx")
	DirAccess.make_dir_recursive_absolute(dir)
	var sfx: Node = root.get_node("Sfx")
	for cue in sfx._streams:
		var s = sfx._streams[cue]
		if s is AudioStreamWAV:
			(s as AudioStreamWAV).save_to_wav(dir.path_join("%s.wav" % cue))
	var gain := FileAccess.open(dir.path_join("gain.json"), FileAccess.WRITE)
	gain.store_string(JSON.stringify(sfx.GAIN))
	gain.close()


# --- Autoplay ------------------------------------------------------------------

const NO_CELL := Vector2i(-1, -1)
const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]


## Whether a pod at [param from] would reach [param to]: same row or column,
## within the fire range, nothing but floor between.
func _in_line(arena, from: Vector2i, to: Vector2i) -> bool:
	if from == to:
		return true
	if from.x != to.x and from.y != to.y:
		return false
	var d: Vector2i = (to - from).sign()
	var n: int = maxi(absi(to.x - from.x), absi(to.y - from.y))
	if n > arena.fire:
		return false
	for i in range(1, n):
		if arena.tile(from + d * i) != 0:
			return false
	return true


## Tiles Pip can walk to from his own, nearest first (breadth-first), keeping
## off pods, blast lines and critters' own tiles.
func _reach(arena) -> Array:
	var danger: Dictionary = arena._hero_danger()
	var crit: Dictionary = arena._critter_cells()
	var start: Vector2i = arena.hero_cell()
	var seen: Dictionary = {start: true}
	var order: Array = [start]
	var i: int = 0
	while i < order.size():
		var c: Vector2i = order[i]
		i += 1
		for d: Vector2i in DIRS:
			var n: Vector2i = c + d
			if seen.has(n) or arena.tile(n) != 0 or arena.pod_at.has(n) or danger.has(n) or crit.has(n):
				continue
			seen[n] = true
			order.append(n)
	return order


func _hunt(arena, delta: float) -> void:
	if arena.state != &"play" or not arena.hero_alive:
		return
	var here: Vector2i = arena.hero_cell()
	var danger: Dictionary = arena._hero_danger()
	if danger.has(here):
		# Get clear of the blast first, to one spot (no dithering between two).
		if arena.walk_goal == NO_CELL or danger.has(arena.walk_goal):
			var away: Vector2i = arena._safe_spot()
			if away != NO_CELL:
				arena.walk_goal = away
		return
	_think -= delta
	if _think > 0.0:
		return
	_think = 0.15
	var settled: bool = arena.hero_pos.distance_to(Vector2(here)) < 0.2
	var free_pod: bool = arena.pods_out < arena.max_pods
	# A critter in reach from here: drop a pod (the game refuses one Pip
	# could not get away from).
	if free_pod and settled:
		for cr in arena.critters:
			if _in_line(arena, here, cr.cell) and here.distance_to(cr.cell) >= 1.0:
				arena.drop_pod()
				_crate_goal = NO_CELL
				return
		if here == _crate_goal:
			arena.drop_pod()
			_crate_goal = NO_CELL
			return
	if not free_pod:
		return
	# Walk to the nearest tile with a critter in reach (not right beside it).
	var spots: Array = _reach(arena)
	for c: Vector2i in spots:
		for cr in arena.critters:
			var gap: float = Vector2(c).distance_to(Vector2(cr.cell))
			if gap >= 2.0 and _in_line(arena, c, cr.cell):
				arena.walk_goal = c
				return
	# None: open the way by blasting the nearest crate.
	if _crate_goal == NO_CELL or not spots.has(_crate_goal):
		_crate_goal = NO_CELL
		for c: Vector2i in spots:
			for d: Vector2i in DIRS:
				if arena.tile(c + d) == 2 and arena._can_escape(c):
					_crate_goal = c
					break
			if _crate_goal != NO_CELL:
				break
	if _crate_goal != NO_CELL:
		arena.walk_goal = _crate_goal


## Where the first pod and the critter nearest to it are on screen (pixels of
## the saved frame), for markers added in the edit: [pod x, pod y, critter x,
## critter y], or [] before the first pod or with no critter out.
func _marks() -> Array:
	var arena = _main.arena
	if arena == null or arena.camera == null:
		return []
	if not arena.pods.is_empty():
		_last_pod = Vector2(arena.pods[0].cell)
	if _last_pod == Vector2.INF or arena.critters.is_empty():
		return []
	var pc: Vector2 = _last_pod   # kept after the pod goes off, so the edit can mark the miss
	var best = arena.critters[0]
	for cr in arena.critters:
		if cr.pos.distance_to(pc) < best.pos.distance_to(pc):
			best = cr
	var a: Vector2 = arena.camera.unproject_position(Vector3(pc.x, 0.5, pc.y))
	var b: Vector2 = arena.camera.unproject_position(Vector3(best.pos.x, 0.9, best.pos.y))
	return [roundi(a.x), roundi(a.y), roundi(b.x), roundi(b.y)]


## A tile where a pod looks like a try but misses: a critter close by, none
## in the blast's line.
func _near_miss(arena, c: Vector2i) -> bool:
	var close: bool = false
	for cr in arena.critters:
		if _in_line(arena, c, cr.cell):
			return false
		var gap: float = Vector2(c).distance_to(Vector2(cr.cell))
		if gap >= 1.4 and gap <= 3.2:
			close = true
	return close


## Pip plays badly on purpose (the "where would you plant it?" video): walks
## to a near-miss tile, drops a pod there and gets clear.
func _fumble(arena, delta: float) -> void:
	if arena.state != &"play" or not arena.hero_alive:
		return
	var here: Vector2i = arena.hero_cell()
	var danger: Dictionary = arena._hero_danger()
	if danger.has(here):
		if arena.walk_goal == NO_CELL or danger.has(arena.walk_goal):
			var away: Vector2i = arena._safe_spot()
			if away != NO_CELL:
				arena.walk_goal = away
		return
	_think -= delta
	if _think > 0.0:
		return
	_think = 0.15
	if arena.pods_out >= arena.max_pods or not arena.flames.is_empty():
		return
	var settled: bool = arena.hero_pos.distance_to(Vector2(here)) < 0.2
	if settled and _near_miss(arena, here) and arena._can_escape(here):
		arena.drop_pod()
		return
	for c: Vector2i in _reach(arena):
		if _near_miss(arena, c) and arena._can_escape(c):
			arena.walk_goal = c
			return


## Close camera that glides after the action: Pip, his pods and the critters
## near them (weighted), easing back a little when they spread wide, so the
## pop is in frame. Pip is always kept in view.
func _glide(arena, delta: float) -> void:
	var pts: Array[Vector2] = [arena.hero_pos]
	var wts: Array[float] = [1.4]
	for p in arena.pods:
		var pc := Vector2(p.cell)
		pts.append(pc)
		wts.append(1.0)
		if _fumbling and not arena.critters.is_empty():
			# The miss video is about the critter that got away: keep the one
			# nearest the pod in frame however far it wanders.
			var miss = arena.critters[0]
			for cr in arena.critters:
				if cr.pos.distance_to(pc) < miss.pos.distance_to(pc):
					miss = cr
			pts.append(miss.pos)
			wts.append(1.6)
		for cr in arena.critters:
			if cr.pos.distance_to(pc) <= float(arena.fire) + 1.5:
				pts.append(cr.pos)
				wts.append(0.9)
	if arena.pods.is_empty():
		var best: float = 5.0
		var near := Vector2.INF
		for cr in arena.critters:
			var d: float = arena.hero_pos.distance_to(cr.pos)
			if d < best:
				best = d
				near = cr.pos
		if near != Vector2.INF:
			pts.append(near)
			wts.append(0.5)
	var aim := Vector2.ZERO
	var tw: float = 0.0
	for i in pts.size():
		aim += pts[i] * wts[i]
		tw += wts[i]
	aim /= tw
	var off: Vector2 = arena.hero_pos - aim
	aim += Vector2(off.x - clampf(off.x, -1.7, 1.7), off.y - clampf(off.y, -2.6, 2.6))
	var spread: float = 0.0
	for q: Vector2 in pts:
		spread = maxf(spread, maxf(absf(q.x - aim.x), absf(q.y - aim.y) * 0.6))
	var want: float = _follow.x + clampf(spread - 1.8, 0.0, 2.6) * 0.9
	if _focus == Vector2.INF:
		_focus = aim
		_dist = want
	var k: float = 1.0 - exp(-2.2 * delta)
	_focus = _focus.lerp(aim, k)
	_dist = lerpf(_dist, want, 1.0 - exp(-1.4 * delta))
	arena.shot_cam = Vector4(_focus.x, _focus.y, _dist, _follow.y)


## Prints the live board for planning moves: # wall, c crate, B barrel,
## . floor, P Pip, b critter, K boss, o pod.
func _dump(arena) -> void:
	var crit: Dictionary = {}
	for cr in arena.critters:
		crit[cr.cell] = "b"
	if arena.boss != null:
		crit[arena.boss.cell] = "K"
	var pods: Dictionary = {}
	for p in arena.pods:
		pods[p.cell] = true
	print("board t=%.2f %dx%d" % [_t, arena.W, arena.H])
	for z in arena.H:
		var row: String = ""
		for x in arena.W:
			var c := Vector2i(x, z)
			var ch: String = "."
			var t: int = arena.tile(c)
			if t == 1:
				ch = "#"
			elif t == 2:
				ch = "c"
			elif t == 3:
				ch = "B"
			elif t != 0:
				ch = str(t)
			if pods.has(c):
				ch = "o"
			if crit.has(c):
				ch = crit[c]
			if c == arena.hero_cell():
				ch = "P"
			row += ch
		print("  %2d %s" % [z, row])


## Same actions as play_shot.gd (copied; "shot" is not needed here), plus dump.
func _act(what: String, arg: String) -> void:
	var arena = _main.arena
	if _main.hud != null:
		_main.hud.auto_input = false
	match what:
		"dump":
			_dump(arena)
		"hunt":
			_hunting = true
		"fumble":
			_fumbling = true
		"follow":
			var f: PackedStringArray = arg.split(",")
			_follow = Vector2(f[0].to_float(), f[1].to_float())
		"pod":
			arena.drop_pod()
		"up":
			arena.set_input(Vector2i(0, -1), Vector2i.ZERO)
		"down":
			arena.set_input(Vector2i(0, 1), Vector2i.ZERO)
		"left":
			arena.set_input(Vector2i(-1, 0), Vector2i.ZERO)
		"right":
			arena.set_input(Vector2i(1, 0), Vector2i.ZERO)
		"stop":
			arena.set_input(Vector2i.ZERO, Vector2i.ZERO)
		"kill":
			for cr in arena.critters.duplicate():
				arena._kill_critter(cr)
		"give":
			arena._spawn_pickup(arena.hero_cell(), StringName(arg))
		"pos":
			var p: PackedStringArray = arg.split(",")
			arena.hero_pos = Vector2(p[0].to_float(), p[1].to_float())
		"blast":
			var b: PackedStringArray = arg.split(",")
			arena._blast(Vector2i(b[0].to_int(), b[1].to_int()), 2)
		"tap", "dtap":
			# Taps the screen over tile x,z the way a finger would.
			var t: PackedStringArray = arg.split(",")
			var at: Vector2 = arena.camera.unproject_position(Vector3(t[0].to_float(), 0.3, t[1].to_float()))
			_main.hud.tap(at)
			if what == "dtap":
				_main.hud.tap(at + Vector2(6, 4))
		"maptest":
			# Every inner tile's screen spot must map back to that tile.
			var bad: int = 0
			for z in range(1, arena.H - 1):
				for x in range(1, arena.W - 1):
					var sp: Vector2 = arena.camera.unproject_position(Vector3(x, 0.3, z))
					if arena.cell_at_screen(sp) != Vector2i(x, z):
						bad += 1
			var tl: Vector2 = arena.camera.unproject_position(Vector3(-0.5, 0, -0.5))
			var br: Vector2 = arena.camera.unproject_position(Vector3(arena.W - 0.5, 0, arena.H - 0.5))
			var bl: Vector2 = arena.camera.unproject_position(Vector3(-0.5, 0, arena.H - 0.5))
			print("maptest: %d tiles map wrong; arena top-left %s bottom-left %s bottom-right %s" % [bad, tl, bl, br])
		"die":
			# Loses every life at once: the "Out of lives!" card follows.
			arena.lives = 1
			arena.hero_invuln = 0.0
			arena.shield = false
			arena._hurt_hero()
		"fakead":
			root.get_node("Services").fake_rewarded = true
		"extralife":
			_main.hud._watch_for_life()
		"privacy":
			_main._show_privacy(_main._ui.get_child(0))
		"back":
			# The Android back key.
			_main._back()
		"settings":
			_main._show_settings(_main._menu_root)
		"howto":
			_main._show_how_to(_main._menu_root)
		"exitask":
			_main._ask_leave(_main._menu_root)
		"coach":
			_main.hud._start_coach()
			if arg != "":
				_main.hud.coach_step = arg.to_int()
		"card":
			_main.hud._open_card("Cleared!", [["Next", &"next", func() -> void: pass, Ui.YELLOW],
				["Replay", &"restart", func() -> void: pass], ["Levels", &"list", func() -> void: pass]],
				arg.to_int(), ["Time 0:42   Best 0:42", "New best!"])
		"cam":
			# Close-up for store shots: cam:x,z,distance,height (height 11 = normal tilt).
			var c: PackedStringArray = arg.split(",")
			arena.shot_cam = Vector4(c[0].to_float(), c[1].to_float(), c[2].to_float(), c[3].to_float() if c.size() > 3 else 11.0)
		"stage":
			# stage:gap,distance,height - Pip on the free tile nearest to `gap`
			# rows in front of the boss (or first critter), camera framing both.
			var s: PackedStringArray = arg.split(",")
			var foe = arena.boss if arena.boss != null else (arena.critters[0] if not arena.critters.is_empty() else null)
			if foe == null:
				return
			var want: Vector2i = foe.cell + Vector2i(0, s[0].to_int())
			var best: Vector2i = arena.hero_cell()
			var best_d: float = INF
			for z in range(1, arena.H - 1):
				for x in range(1, arena.W - 1):
					var c := Vector2i(x, z)
					if arena.tile(c) == 0 and c.y > foe.cell.y and Vector2(c - want).length() < best_d:
						best_d = Vector2(c - want).length()
						best = c
			arena.hero_pos = Vector2(best)
			var mid: Vector2 = (Vector2(foe.cell) + Vector2(best)) * 0.5
			var fx: String = s[3] if s.size() > 3 else ""
			if fx == "pod":
				# A fizzy pod where Pip stood, Pip one step to the side.
				arena.drop_pod()
				for side: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1)]:
					if arena.tile(best + side) == 0:
						arena.hero_pos = Vector2(best + side)
						break
			elif fx == "solo":
				# Boss portrait: Pip back at the start, camera on the foe alone.
				arena.hero_pos = Vector2(arena.start_cell)
				arena.shot_cam = Vector4(foe.cell.x, foe.cell.y - 0.7, s[1].to_float(), s[2].to_float())
			elif fx == "blast":
				arena._blast(foe.cell + Vector2i(-2, 0) if foe.cell.x > 3 else foe.cell + Vector2i(2, 0), 2)
			arena.shot_cam = Vector4(mid.x, mid.y, s[1].to_float(), s[2].to_float())
			print("stage foe=%s pip=%s" % [foe.cell, best])
		"nohud":
			# Hides the HUD and any world overlay (timers and the like).
			for layer in root.find_children("*", "CanvasLayer", true, false):
				layer.visible = false
		"bosshit":
			if arena.boss != null:
				arena.flames[arena.hero_cell()] = 0.0
				arena.boss.invuln = 0.0
				arena._hit_critter(arena.boss)
