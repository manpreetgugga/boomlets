extends SceneTree
## Renders the Google Play Games achievement icons (512 px PNGs) from the
## game's own models, lit like the app icon (tools/make_icon.gd), and writes
## Play Console's three import files next to them. Everything comes from
## Achievements.list(), so the icons, names and points never drift apart.
## Needs a renderer:
##   godot --path . -s res://tools/make_achievements.gd
## Output: store/play_games/achievements/ (key.png per achievement plus
## AchievementsMetadata.csv, AchievementsIconsMappings.csv and an empty
## AchievementsLocalizations.csv). Zip those files with no folder inside for
## Play Console > Play Games Services > Achievements > Import.
## Pass -- --only=boss_3,first_pop to render just those (no CSVs then).
##
## Play shows the icons cropped to a circle, so every subject stays inside the
## middle of the square.

const OUT_DIR := "res://store/play_games/achievements/"
const SIZE := 512
const BLUE := Color("#8EC5EC")
## Star milestones warm from the app icon's sky blue to gold, smallest first.
const WARM: Array[Color] = [Color("#8EC5EC"), Color("#A3D5D3"), Color("#C6E1AF"), Color("#EEDD94"), Color("#F8C96F"), Color("#F5AE4C")]
## Stars in each milestone's pile, smallest first (stacked in rows).
const PILES: Array[int] = [1, 3, 6, 10, 15, 21]
const PERFECT_BG := Color("#F6B9D0")
const STAR_GOLD := Color("#F7C531")

var _levels: GDScript
var _achievements: GDScript
var _vp: SubViewport
var _env: Environment
var _stage: Node3D
var _cam: Camera3D
var _jobs: Array[Dictionary] = []
var _job: int = -1
var _wait: int = 0
var _only: PackedStringArray = []
## Star meshes by size (shared between icons).
var _stars: Dictionary = {}
## Stand-in arenas (see _boss_model), freed at the end.
var _spare: Array[Node] = []


func _initialize() -> void:
	# Loaded at run time: these name autoloads, which a -s script can't see
	# while it compiles.
	_levels = load("res://core/Levels.gd")
	_achievements = load("res://core/Achievements.gd")
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			_only = arg.trim_prefix("--only=").split(",", false)
	DisplayServer.window_set_size(Vector2i(64, 64))
	DisplayServer.window_set_position(Vector2i(-20000, -20000))
	_vp = SubViewport.new()
	_vp.size = Vector2i(SIZE, SIZE)
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.transparent_bg = false
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = BLUE
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color("#AFC8EA")
	_env.ambient_light_energy = 0.6
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	_env.glow_enabled = true
	var we := WorldEnvironment.new()
	we.environment = _env
	_vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	_vp.add_child(sun)
	_stage = Node3D.new()
	_vp.add_child(_stage)
	_cam = Camera3D.new()
	_cam.fov = 30
	_vp.add_child(_cam)
	for a: Dictionary in _achievements.list():
		if _only.is_empty() or _only.has(a.key):
			_jobs.append(a)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))


func _process(_d: float) -> bool:
	if _wait > 0:
		_wait -= 1
		return false
	if _job >= 0:
		var img: Image = _vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		img.save_png(ProjectSettings.globalize_path(OUT_DIR + str(_jobs[_job].key) + ".png"))
		print("icon ", _jobs[_job].key)
	_job += 1
	if _job >= _jobs.size():
		if _only.is_empty():
			_write_import_files()
		for a: Node in _spare:
			a.free()
		quit(0)
		return true
	for c: Node in _stage.get_children():
		c.free()
	_build(_jobs[_job].key)
	# The first icon also waits for the shaders to compile.
	_wait = 40 if _job == 0 else 10
	return false


# --- Scenes ----------------------------------------------------------------------

func _build(key: String) -> void:
	Models.use_palette({})
	Models.meshes_for(0)
	_env.background_color = BLUE
	if key.begins_with("boss_") and key.get_slice("_", 1).is_valid_int():
		_boss_icon(key.get_slice("_", 1).to_int())
		return
	match key:
		"first_pop":
			_island(1.15)
			var hero := Models.hero()
			hero.position = Vector3(-0.3, 0, 0.05)
			hero.rotation.y = 0.4
			_stage.add_child(hero)
			var pod := Models.pod()
			pod.position = Vector3(0.42, 0, 0.1)
			pod.scale = Vector3.ONE * 0.95
			_stage.add_child(pod)
			# About to pop: glowing red.
			Models.heat_pod(pod, 0.75, 0.0)
			_frame([hero, pod], [], 1.15)
		"triple_pop":
			_island(0.95)
			var pod := Models.pod()
			pod.scale = Vector3.ONE * 1.3
			_stage.add_child(pod)
			var top: float = 1.3
			_star(Vector3(-0.66, top - 0.14, 0), 0.32, 0.25)
			_star(Vector3(0, top + 0.06, 0), 0.4, 0.0)
			_star(Vector3(0.66, top - 0.14, 0), 0.32, -0.25)
			_frame([pod], [Vector3(-1.0, top + 0.45, 0), Vector3(1.0, top + 0.45, 0)], 0.95)
		"boss_blitz":
			var boss := _boss_model(1)
			var box: AABB = _bounds([boss])
			var r: float = maxf(box.size.x, box.size.z) * 0.62
			_island(r)
			var top: float = box.end.y + 0.3 * r
			var s: float = 0.28 * r
			_star(Vector3(-1.9 * s, top - 0.3 * s, 0), s * 0.85, 0.25)
			_star(Vector3(0, top + 0.2 * s, 0), s, 0.0)
			_star(Vector3(1.9 * s, top - 0.3 * s, 0), s * 0.85, -0.25)
			_frame([boss], [Vector3(-2.8 * s, top + s, 0), Vector3(2.8 * s, top + s, 0)], r)
		"perfect_world":
			_env.background_color = PERFECT_BG
			_island(1.0)
			_dress_island(Vector3.ZERO, 1.0, 7)
			var ring: Array[Vector3] = []
			for k in 7:
				var a: float = TAU * k / 7.0 - PI * 0.5
				var p := Vector3(cos(a) * 1.2, 0.42, sin(a) * 1.2)
				_star(p, 0.27, 0.0)
				ring.append(p + Vector3(0, 0.3, 0))
			_frame([], ring + [Vector3(0, 1.0, 0)], 1.2)
		"five_perfect_worlds":
			_env.background_color = PERFECT_BG
			var points: Array[Vector3] = []
			for k in 5:
				# Five worlds' own grass, a star on each.
				Models.use_palette(_levels.make_kit(k + 1).palette())
				var a: float = -PI * 0.5 + TAU * k / 5.0
				var at := Vector3(cos(a) * 0.95, 0, sin(a) * 0.95 + 0.1)
				_island(0.48, at)
				_star(at + Vector3(0, 0.34, 0), 0.3, 0.0)
				points.append(at + Vector3(0, 0.7, 0))
				points.append(at + Vector3(0.5, 0, 0.5))
				points.append(at - Vector3(0.5, 0, 0.5))
			Models.use_palette({})
			_frame([], points, 1.4)
		_:
			if key.begins_with("stars_"):
				var goals: Array = _achievements.get_script_constant_map()["STAR_GOALS"]
				_star_pile(goals.map(func(g: Array) -> String: return "stars_%d" % g[0]).find(key))
			else:
				push_error("No icon for %s" % key)


## World [param world]'s boss on a disc of its grass, against its sky.
func _boss_icon(world: int) -> void:
	var boss := _boss_model(world)
	_env.background_color = Models.SKY_TOP
	var box: AABB = _bounds([boss])
	var r: float = maxf(box.size.x, box.size.z) * 0.62
	_island(r)
	_frame([boss], [], r)


## The boss of [param world] as its arena builds it, in its world's colours.
func _boss_model(world: int) -> Node3D:
	var kit: Object = _levels.make_kit(world)
	Models.meshes_for(world)
	Models.use_palette(kit.palette())
	# Some worlds read their arena's level while building (Seasons Grove
	# picks its season): a bare one holding the boss level, never shown.
	var arena: Node = load("res://game/Arena.gd").new()
	var levels: Array = kit.levels()
	arena.world_id = world
	arena.level_id = levels.size()
	arena.data = levels[levels.size() - 1]
	kit.arena = arena
	_spare.append(arena)
	var boss: Node3D = kit.critter_model(&"boss")
	if boss == null:
		boss = Models.boss()
	boss.rotation.y = 0.35
	_stage.add_child(boss)
	return boss


## Milestone [param i] (0 = the smallest): a pile of stars on an island that
## grows from one star, against a sky that warms towards gold.
func _star_pile(i: int) -> void:
	_env.background_color = WARM[i]
	var n: int = PILES[i]
	var rows: int = 1
	while rows * (rows + 1) / 2 < n:
		rows += 1
	var s: float = 0.4
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var placed: int = 0
	var points: Array[Vector3] = []
	for row in rows:
		var in_row: int = rows - row
		for k in in_row:
			if placed >= n:
				break
			var x: float = (k - (in_row - 1) * 0.5) * s * 1.45
			# Rows alternate forward and back, so the stars overlap like a heap.
			var z: float = (0.14 if row % 2 == 0 else -0.14) + rng.randf_range(-0.08, 0.08)
			var p := Vector3(x, s * 0.9 + row * s * 1.2, z)
			_star(p, s * rng.randf_range(0.92, 1.06), rng.randf_range(-0.45, 0.45), rng.randf_range(-0.35, 0.35))
			points.append(p + Vector3(s, s, 0))
			points.append(p - Vector3(s, s, 0))
			placed += 1
	var biggest: float = s * 1.45 * 6 * 0.5 + s
	var r: float = maxf(s * 1.45 * rows * 0.5 + s * 0.2, 0.6)
	_island(r)
	# Small piles are framed a little wider, so the pile visibly grows.
	_frame([], points, maxf(r, biggest * 0.5))


# --- Pieces -------------------------------------------------------------------------

## A round island of grass on a dirt base, its top at y = 0.
func _island(r: float, at: Vector3 = Vector3.ZERO) -> void:
	if r <= 0.0:
		return
	Models.part(_stage, Models.cylinder(r, r, 0.22, 48), Models.GRASS_A, at + Vector3(0, -0.11, 0))
	Models.part(_stage, Models.cylinder(r * 0.97, r * 0.5, 0.6, 48), Models.DIRT, at + Vector3(0, -0.52, 0))


## A tree and a bush on an island, varied by [param which].
func _dress_island(at: Vector3, r: float, which: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = which
	var tree := Models.tree(true, rng)
	tree.position = at + Vector3(-0.3 * r, 0, -0.25 * r)
	tree.scale = Vector3.ONE * r * 1.1
	_stage.add_child(tree)
	var bush := Models.bush(rng)
	bush.position = at + Vector3(0.35 * r, 0, 0.1 * r)
	bush.scale = Vector3.ONE * r * 0.9
	_stage.add_child(bush)


## A puffy clay star standing up at [param at], facing the camera.
func _star(at: Vector3, size: float, tilt: float, turn: float = 0.0) -> void:
	var key: String = "%.3f" % size
	if not _stars.has(key):
		var pts := PackedVector2Array()
		for k in 10:
			var a: float = PI * 0.5 + TAU * k / 10.0
			pts.append(Vector2(cos(a), sin(a)) * (size if k % 2 == 0 else size * 0.48))
		# The bevel stays under the corners' rounding: a deeper one folds the
		# inner corners over and the faces fail to fill (a hollow star).
		_stars[key] = ClayShapes.extrusion(ClayShapes.rounded_polygon(pts, size * 0.14, 4), size * 0.34, size * 0.09, 3)
	var star := Models.part(_stage, _stars[key], STAR_GOLD, at, 0.12)
	star.rotation = Vector3(0, turn, tilt)


func _bounds(nodes: Array) -> AABB:
	var box := AABB()
	var first: bool = true
	for n: Node in nodes:
		for mi: Node in n.find_children("*", "VisualInstance3D", true, false) + [n]:
			if not mi is VisualInstance3D:
				continue
			var b: AABB = (mi as VisualInstance3D).global_transform * (mi as VisualInstance3D).get_aabb()
			if b.size == Vector3.ZERO:
				continue
			box = b if first else box.merge(b)
			first = false
	return box


## Points the camera (from the app icon's angle) at [param nodes] and
## [param points] together with an island of [param r], filling about the
## middle of the square.
func _frame(nodes: Array, points: Array, r: float) -> void:
	var box: AABB = _bounds(nodes) if not nodes.is_empty() else AABB(Vector3.ZERO, Vector3.ZERO)
	var empty: bool = nodes.is_empty()
	for p: Vector3 in points + [Vector3(-r, 0, -r), Vector3(r, -0.2, r)]:
		if empty:
			box = AABB(p, Vector3.ZERO)
			empty = false
		else:
			box = box.expand(p)
	var center: Vector3 = box.get_center()
	var radius: float = box.size.length() * 0.5
	var dir: Vector3 = Vector3(0, 1.5, 2.7).normalized()
	var dist: float = radius / sin(deg_to_rad(_cam.fov * 0.5)) * 0.8
	_cam.look_at_from_position(center + dir * dist, center, Vector3.UP)


# --- Play Console import files -------------------------------------------------------

## AchievementsMetadata.csv (name, description, incremental, steps, initial
## state, points, order), AchievementsIconsMappings.csv (name, icon file) and
## an empty AchievementsLocalizations.csv (the game is in English only). No
## header rows; no field may hold a comma.
func _write_import_files() -> void:
	var meta := PackedStringArray()
	var icons := PackedStringArray()
	var order: int = 0
	var points: int = 0
	for a: Dictionary in _achievements.list():
		order += 1
		points += int(a.points)
		for field: String in [a.name, a.about]:
			if field.contains(","):
				push_error("A comma in \"%s\" would break the import file" % field)
		meta.append("%s,%s,False,,%s,%d,%d" % [a.name, a.about, "Hidden" if a.hidden else "Revealed", a.points, order])
		icons.append("%s,%s.png" % [a.name, a.key])
	_write(OUT_DIR + "AchievementsMetadata.csv", "\n".join(meta) + "\n")
	_write(OUT_DIR + "AchievementsIconsMappings.csv", "\n".join(icons) + "\n")
	_write(OUT_DIR + "AchievementsLocalizations.csv", "")
	print("import files: %d achievements, %d points" % [order, points])


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.WRITE)
	f.store_string(text)
	f.close()
