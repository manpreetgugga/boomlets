class_name Hud
extends Control
## The in-level interface: timer, star meter, critter count, power-up
## chips, the boss's health and the pause / win / lose cards. No on-screen
## controls: tap a tile to walk there, double-tap anywhere to drop a pod.
## Keyboard: arrows or WASD to move, Space to drop a pod, Esc or P to pause.

signal restart_requested
signal next_requested
signal map_requested
signal home_requested

## Taps above this line belong to the HUD, not the arena.
const TOP_ZONE: float = 240.0
## A second tap this soon and this close to the first makes a double tap.
const DOUBLE_TAP_MS: int = 300
const DOUBLE_TAP_DIST: float = 120.0
## "Out of lives!" offers a rewarded ad for one more life up to this many
## times per try.
const AD_LIVES: int = 3
## Seconds the "Pod Party!" call-out shows after one is picked up.
const PARTY_SHOW: float = 2.6
## Seconds the "Exit open!" call-out shows once the last critter pops.
const EXIT_SHOW: float = 2.4
## The first-run coach on 1-1: one step at a time, each waiting for the
## player to do it (see _update_coach).
const COACH: Array[String] = [
	"Tap a tile to walk there",
	"Double-tap to drop a fizz pod!",
	"Lit tiles are about to blast.\nStay clear!",
	"Pop every critter\nto open the exit!",
]
## A coach step shows at least this long, so one that is done at once
## (a double tap does steps 1 and 2) still gets read.
const COACH_MIN: float = 0.8

var arena: Arena
## Whether the win card offers Next: another level in this world, or the
## next world after its last level.
var has_next: bool = false
## Off when a test script drives the arena directly.
var auto_input: bool = true

var _last_tap_ms: int = -100000
var _last_tap_pos: Vector2
## Pip's goal and tile at the first tap, restored by a double tap.
var _goal_before: Vector2i = Arena.NO_CELL
var _cell_before: Vector2i = Arena.NO_CELL
var _ripples: Array[Dictionary] = []
var _keys_held: bool = false
var _tip_t: float = 0.0
## Seconds since a Pod Party was picked up.
var _party_t: float = 99.0
var _card: Control
var _card_stars: int = -1
var _card_t: float = 0.0
var _star_ctrl: Control
var _confetti: Control
var _pause_btn: Btn
var _clock: float = 0.0
## Extra lives from rewarded ads taken this try: offered up to AD_LIVES times,
## after that the only way on is to try again.
var _ad_lives: int = 0
## What the HUD showed last time it was drawn; it is only redrawn when this
## changes (or while a ripple, tip or hurry blink is animating).
var _shown: Array = []
## Panel styles by colour, radius and shadow, made once instead of per draw.
var _styles: Dictionary = {}
## The coach step showing (-1: none), how long it has shown, the tile the
## first step points at and whether Pip has been sent walking yet.
var coach_step: int = -1
var _coach_t: float = 0.0
var _coach_cell: Vector2i = Arena.NO_CELL
var _coach_walked: bool = false
## Seconds since the exit opened (its call-out), the critter count last
## seen and the seconds since it last went down (the counter's bounce).
var _exit_t: float = 99.0
var _exit_seen: bool = false
var _critters_seen: int = -1
var _crit_pop_t: float = 99.0
## Stars on the clear card that have chimed so far.
var _chimed: int = 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_mode = Node.PROCESS_MODE_ALWAYS
	if Models.GLASS:
		material = Ui.glass_ui()
	_pause_btn = Btn.make("", &"pause", Vector2(96, 96))
	_pause_btn.position = Vector2(24, 30)
	_pause_btn.pressed.connect(open_pause)
	add_child(_pause_btn)
	arena.won.connect(_on_won)
	arena.lost.connect(_on_lost)
	arena.powered_up.connect(_on_powered_up)
	_critters_seen = arena.critters_left()
	if arena.world_id == 1 and arena.level_id == 1 and not Save.coach_done and Save.total_stars() == 0:
		_start_coach()


func _on_powered_up(kind: StringName) -> void:
	if kind == &"party":
		_party_t = 0.0
		_tip_t = maxf(_tip_t, 4.5)


func _controls_on() -> bool:
	return _card == null and arena != null and arena.state == &"play"


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE, KEY_ENTER, KEY_X:
				if _controls_on():
					_press_pod()
			KEY_ESCAPE, KEY_P:
				if _card == null:
					open_pause()
		return
	if not _controls_on() or not auto_input:
		return
	if event is InputEventScreenTouch and event.pressed and event.position.y >= TOP_ZONE:
		tap(event.position)


## One tap on the arena: walk there, or, as the second tap of a double tap,
## drop a pod. Pip starts walking on the first tap so it never feels slow;
## the double tap then puts the pod where he stood and takes the walk back.
func tap(pos: Vector2) -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_tap_ms < DOUBLE_TAP_MS and pos.distance_to(_last_tap_pos) < DOUBLE_TAP_DIST:
		_last_tap_ms = -100000
		var pods_before: int = arena.pods_out
		arena.drop_pod(_cell_before)
		if _goal_before != Arena.NO_CELL:
			arena.set_walk_goal(_goal_before)
		elif arena.pods_out > pods_before:
			# Pip steps clear of his new pod on his own (see Arena's
			# auto-dodge) and then stays put.
			arena.set_walk_goal(Arena.NO_CELL)
		else:
			arena.set_walk_goal(_cell_before)
		_ripples.append({"pos": pos, "t": 0.0, "pod": true})
		return
	_last_tap_ms = now
	_last_tap_pos = pos
	_goal_before = arena.walk_goal
	_cell_before = arena.hero_cell()
	arena.walk_to_screen(pos)
	_ripples.append({"pos": pos, "t": 0.0, "pod": false})
	_tip_t = maxf(_tip_t, 3.6)
	_coach_walked = true


func _press_pod() -> void:
	arena.drop_pod()


func _process(delta: float) -> void:
	_clock += delta
	_tip_t += delta
	_party_t += delta
	_exit_t += delta
	_crit_pop_t += delta
	if arena != null:
		if arena.exit_open and not _exit_seen:
			_exit_seen = true
			if arena.state == &"play":
				_exit_t = 0.0
		var left: int = arena.critters_left()
		if left < _critters_seen:
			_crit_pop_t = 0.0
		_critters_seen = left
	_update_coach(delta)
	_chime_stars()
	var live: Array[Dictionary] = []
	for r: Dictionary in _ripples:
		r["t"] += delta
		if r["t"] < 0.45:
			live.append(r)
	_ripples = live
	if _card != null:
		_card_t += delta
		if _star_ctrl != null:
			_star_ctrl.queue_redraw()
		if _confetti != null:
			_confetti.queue_redraw()
	_feed_input()
	if _needs_redraw():
		queue_redraw()


func _needs_redraw() -> bool:
	if arena == null:
		return false
	if not _ripples.is_empty() or (_tip_t < 4.6 and arena.data.has("tip")) or _party_t < PARTY_SHOW + 0.1:
		return true
	if coach_step >= 0 or _exit_t < EXIT_SHOW + 0.1 or _crit_pop_t < 0.4:
		return true
	var left: float = arena.time_left()
	var blink: bool = left < 30.0 and arena.state == &"play" and fmod(_clock, 0.5) < 0.3
	var now: Array = [int(ceil(left)), blink, arena.stars_for_time(arena.elapsed), arena.exit_open,
		arena.critters_left(), arena.lives, arena.max_pods - arena.pods_out, arena.max_pods, arena.fire,
		arena.speed, arena.can_kick, arena.shield, arena.boss.hp if arena.boss != null else -1, size]
	if now == _shown:
		return false
	_shown = now
	return true


func _feed_input() -> void:
	if arena == null or not auto_input:
		return
	if not _controls_on():
		arena.set_input(Vector2i.ZERO, Vector2i.ZERO)
		return
	var kx: int = int(Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D)) - int(Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A))
	var ky: int = int(Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S)) - int(Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W))
	if kx != 0 or ky != 0:
		_tip_t = maxf(_tip_t, 3.6)
		_coach_walked = true
		var h := Vector2i(kx, 0)
		var v := Vector2i(0, ky)
		if kx != 0:
			arena.set_input(h, v)
		else:
			arena.set_input(v, h)
		_keys_held = true
		return
	if _keys_held:
		_keys_held = false
		arena.set_input(Vector2i.ZERO, Vector2i.ZERO)


# --- Drawing ----------------------------------------------------------------

func _pill(rect: Rect2, color: Color, radius: float = -1.0, shadow: bool = true) -> void:
	var corner: int = int(rect.size.y * 0.5 if radius < 0.0 else radius)
	var key: Array = [color, corner, shadow]
	var sb: StyleBoxFlat = _styles.get(key)
	if sb == null:
		sb = StyleBoxFlat.new()
		sb.bg_color = color
		sb.set_corner_radius_all(corner)
		sb.anti_aliasing = true
		if shadow:
			sb.shadow_color = Ui.SHADOW
			sb.shadow_size = 10
			sb.shadow_offset = Vector2(0, 6)
		Ui.glassify(sb)
		if _styles.size() > 64:
			_styles.clear()
		_styles[key] = sb
	draw_style_box(sb, rect)


func _text(t: String, at: Vector2, font_size: int, color: Color, weight: int = 900, centered: bool = true) -> void:
	var f: Font = Ui.font(weight)
	var w: float = f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var x: float = at.x - w * 0.5 if centered else at.x
	draw_string(f, Vector2(x, at.y + font_size * 0.36), t, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


## The biggest size up to [param font_size] at which [param t] fits in
## [param max_w] (the Large text setting can make a line too long).
func _fit(t: String, font_size: int, max_w: float, weight: int = 900) -> int:
	var f: Font = Ui.font(weight)
	var fs: int = font_size
	while fs > 14 and f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > max_w:
		fs -= 1
	return fs


## A centred banner sized to its text (at least 600 wide, never past the
## screen edges); [param extra] adds room under the lines. Returns its rect.
func _banner(lines: PackedStringArray, y: float, font_size: int, fill: Color, ink: Color, extra: float = 0.0) -> Rect2:
	var f: Font = Ui.font(800)
	var tw: float = 0.0
	for l: String in lines:
		tw = maxf(tw, f.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var line_h: float = round(font_size * 1.43)
	var bw: float = minf(maxf(600.0, tw + 60.0), size.x - 24.0)
	var r := Rect2(Vector2(size.x * 0.5 - bw * 0.5, y), Vector2(bw, 30.0 + lines.size() * line_h + extra))
	_pill(r, fill, 30, false)
	for i in lines.size():
		_text(lines[i], r.position + Vector2(bw * 0.5, 15.0 + line_h * (i + 0.5)), _fit(lines[i], font_size, bw - 40.0, 800), ink, 800)
	return r


func _draw() -> void:
	if arena == null:
		return
	var w: float = size.x
	# Info card: level, timer and the stars a finish now would earn.
	var card := Rect2(Vector2(w * 0.5 - 190, 30), Vector2(380, 124))
	_pill(card, Ui.CREAM, 34)
	var head: String = "%d-%d  %s" % [arena.world_id, arena.level_id, arena.data["name"]]
	_text(head, card.position + Vector2(190, 26), _fit(head, Ui.ts(24), 356.0, 800), Ui.INK_SOFT, 800)
	var left: float = arena.time_left()
	var hurry: bool = left < 30.0 and arena.state == &"play"
	var tcol: Color = Ui.RED if hurry and fmod(_clock, 0.5) < 0.3 else Ui.INK
	_text(Ui.time_text(left), card.position + Vector2(105, 78), 52, tcol)
	var now: int = arena.stars_for_time(arena.elapsed)
	for k in 3:
		var sc: Color = Ui.STAR if k < now else Color(Ui.INK, 0.15)
		Ui.draw_icon(self, &"star", card.position + Vector2(232 + k * 44, 66), 40, sc)
	var par: float = float(arena.data.get("par", 90))
	var goal: float = par if now >= 3 else par * 1.6
	var note: String = "3 stars to %s" % Ui.time_text(par) if now >= 3 else ("2 stars to %s" % Ui.time_text(goal) if now == 2 else "finish for 1 star")
	_text(note, card.position + Vector2(276, 102), _fit(note, Ui.ts(19), 196.0, 800), Ui.INK_SOFT, 800)

	# Critters left, or the open exit.
	var cc := Rect2(Vector2(w - 124, 30), Vector2(100, 96))
	if arena.exit_open:
		_pill(cc, Ui.MINT, 34)
		_text("EXIT", cc.get_center() + Vector2(0, -12), 26, Ui.INK)
		_text("open!", cc.get_center() + Vector2(0, 18), 20, Ui.INK, 800)
	else:
		# A little bounce each time a critter pops.
		var bump: float = 1.0 + 0.22 * sin(clampf(_crit_pop_t / 0.35, 0.0, 1.0) * PI)
		draw_set_transform(cc.get_center() * (1.0 - bump), 0.0, Vector2(bump, bump))
		_pill(cc, Ui.CREAM, 34)
		Ui.draw_icon(self, &"critter", cc.get_center() + Vector2(-22, 0), 40, Ui.PINK)
		_text(str(arena.critters_left()), cc.get_center() + Vector2(24, 2), 40, Ui.INK)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Power-up chips.
	var speed_level: int = int(round((arena.speed - Arena.BASE_SPEED) / Arena.SPEED_STEP)) + 1
	var chips: Array = [[&"heart", str(arena.lives), Ui.RED], [&"pod", "%d/%d" % [arena.max_pods - arena.pods_out, arena.max_pods], Ui.INK],
		[&"fire", str(arena.fire), Models.FLAME], [&"speed", str(speed_level), Color("#4FB477")]]
	if arena.can_kick:
		chips.append([&"kick", "", Ui.RED])
	if arena.shield:
		chips.append([&"shield", "", Color("#8FB8F0")])
	var cw: float = 0.0
	for ch: Array in chips:
		cw += 92.0 if ch[1] != "" else 58.0
	var x: float = w * 0.5 - (cw + (chips.size() - 1) * 8.0) * 0.5
	for ch: Array in chips:
		var cwid: float = 92.0 if ch[1] != "" else 58.0
		var r := Rect2(Vector2(x, 168), Vector2(cwid, 52))
		_pill(r, Color(Ui.CREAM, 0.92), -1, false)
		Ui.draw_icon(self, ch[0], r.position + Vector2(29, 26), 30, ch[2])
		if ch[1] != "":
			_text(ch[1], r.position + Vector2(66, 26), 28, Ui.INK)
		x += cwid + 8.0

	# The boss's health.
	if arena.boss != null:
		var bar := Rect2(Vector2(w * 0.5 - 200, 262), Vector2(400, 30))
		_pill(bar, Ui.INK, -1, false)
		var seg: float = (bar.size.x - 12.0) / arena.boss_max_hp
		for k in arena.boss.hp:
			_pill(Rect2(bar.position + Vector2(6 + k * seg, 5), Vector2(seg - 4, 20)), Ui.RED, -1, false)
		_text(arena.kit.boss_name(), bar.position + Vector2(200, -16), Ui.ts(20), Ui.INK, 900)

	# The level's tip, for the first few seconds.
	var callout: bool = _exit_t < EXIT_SHOW or _party_t < PARTY_SHOW
	if _tip_t < 4.5 and arena.data.has("tip") and coach_step < 0 and not callout:
		var a: float = clampf((4.5 - _tip_t) / 0.5, 0.0, 1.0) * clampf(_tip_t / 0.3, 0.0, 1.0)
		_banner(String(arena.data["tip"]).split("\n"), 250.0, Ui.ts(28), Color(Ui.CREAM, 0.95 * a), Color(Ui.INK, a))

	if coach_step >= 0 and _party_t >= PARTY_SHOW:
		_draw_coach()

	# "Exit open!" for a moment once the last critter pops.
	if _exit_t < EXIT_SHOW:
		var a: float = clampf((EXIT_SHOW - _exit_t) / 0.4, 0.0, 1.0)
		var pop: float = 1.0 + 0.18 * sin(clampf(_exit_t / 0.3, 0.0, 1.0) * PI)
		var at := Vector2(w * 0.5, 360.0 if arena.boss != null else 300.0)
		var sub: String = "Walk onto the glowing pad"
		var sub_size: int = Ui.ts(26)
		var bw: float = maxf(Ui.font(800).get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size).x + 64.0, 380.0)
		_pill(Rect2(at - Vector2(bw * 0.5, 62) * pop, Vector2(bw, 124) * pop), Color(Ui.MINT, 0.96 * a), 40.0 * pop, false)
		_text("Exit open!", at + Vector2(0, -20) * pop, int(44 * pop), Color(Ui.INK, a), 900)
		_text(sub, at + Vector2(0, 32) * pop, int(sub_size * pop), Color(Ui.INK, a), 800)

	# "Pod Party!" for a moment after one is picked up: pops in, fades out.
	if _party_t < PARTY_SHOW:
		var a: float = clampf((PARTY_SHOW - _party_t) / 0.4, 0.0, 1.0)
		var pop: float = 1.0 + 0.18 * sin(clampf(_party_t / 0.3, 0.0, 1.0) * PI)
		var at := Vector2(w * 0.5, 360.0 if arena.boss != null else 300.0)
		_pill(Rect2(at - Vector2(210, 66) * pop, Vector2(420, 132) * pop), Color(Ui.YELLOW, 0.96 * a), 40.0 * pop, false)
		for i in Arena.PARTY_PODS:
			Ui.draw_icon(self, &"pod", at + Vector2((i - (Arena.PARTY_PODS - 1) * 0.5) * 48.0, -26) * pop, 40.0 * pop, Color(Ui.INK, a))
		var party: String = "Pod Party!  %d pods at once" % Arena.PARTY_PODS
		_text(party, at + Vector2(0, 34) * pop, int(_fit(party, Ui.ts(28), 400.0, 900) * pop), Color(Ui.INK, a), 900)

	# A soft ripple where the finger landed: white for a walk, a bigger
	# apricot one for a pod.
	for r: Dictionary in _ripples:
		var u: float = r["t"] / 0.45
		var big: bool = r["pod"]
		var rad: float = lerpf(18.0, 70.0 if big else 48.0, 1.0 - pow(1.0 - u, 3.0))
		var col: Color = Ui.YELLOW if big else Color.WHITE
		draw_arc(r["pos"], rad, 0.0, TAU, 40, Color(col, (1.0 - u) * 0.9), 6.0 if big else 4.0, true)


# --- First-run coach (1-1 only, until it is finished once) ------------------

func _start_coach() -> void:
	coach_step = 0
	_coach_t = 0.0
	_coach_walked = false
	_coach_cell = _pick_coach_cell()


## A floor tile a couple of steps from Pip for the first step to point at.
func _pick_coach_cell() -> Vector2i:
	var h: Vector2i = arena.hero_cell()
	for o: Vector2i in [Vector2i(0, -2), Vector2i(0, -3), Vector2i(1, -2), Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, -1), Vector2i(1, 0)]:
		if arena.tile(h + o) == Arena.FLOOR:
			return h + o
	return Arena.NO_CELL


## Moves the coach on once the player has done what the step asks: walk,
## drop a pod, let it blast, then a last word on the goal.
func _update_coach(delta: float) -> void:
	if coach_step < 0 or arena == null:
		return
	if arena.state == &"won":
		_finish_coach()
		return
	if arena.state == &"lost":
		# Shown again on the next try; only a finished run counts.
		coach_step = -1
		return
	if arena.state != &"play" or _card != null:
		return
	_coach_t += delta
	match coach_step:
		0:
			if arena.pods_out > 0:
				_next_coach(2)
			elif _coach_walked and _coach_t > COACH_MIN:
				_next_coach(1)
		1:
			if arena.pods_out > 0:
				_next_coach(2)
		2:
			if arena.exit_open:
				_finish_coach()
			elif arena.pods_out == 0 and _coach_t > COACH_MIN:
				_next_coach(3)
		3:
			if arena.exit_open or _coach_t > 4.0:
				_finish_coach()


func _next_coach(step: int) -> void:
	coach_step = step
	_coach_t = 0.0


func _finish_coach() -> void:
	coach_step = -1
	if not Save.coach_done:
		Save.coach_done = true
		Save.write()


func _draw_coach() -> void:
	var a: float = clampf(_coach_t / 0.25, 0.0, 1.0)
	var r: Rect2 = _banner(COACH[coach_step].split("\n"), 250.0, Ui.ts(30), Color(Ui.YELLOW, 0.96 * a), Color(Ui.INK, a), 18.0)
	# Which step of four this is.
	for k in COACH.size():
		var dc := Vector2(size.x * 0.5 + (k - (COACH.size() - 1) * 0.5) * 22.0, r.end.y - 22.0)
		draw_circle(dc, 5.0, Color(Ui.INK, (0.8 if k == coach_step else 0.22) * a))
	if arena.camera == null:
		return
	var pulse: float = 0.5 + 0.5 * sin(_clock * 5.0)
	if coach_step == 0 and _coach_cell != Arena.NO_CELL:
		# A finger tapping on a tile near Pip.
		var p: Vector2 = arena.camera.unproject_position(Vector3(_coach_cell.x, 0.3, _coach_cell.y))
		draw_arc(p, 30.0 + pulse * 10.0, 0.0, TAU, 40, Color(Ui.YELLOW, 0.95 * a), 6.0, true)
		Ui.draw_icon(self, &"tap", p + Vector2(22, 34 - pulse * 10.0), 64, Color(Ui.INK, a))
	elif coach_step == 1:
		# Rings round Pip: drop it here.
		var p: Vector2 = arena.camera.unproject_position(arena._to3(arena.hero_pos, 0.3))
		for k in 2:
			var u: float = fmod(_clock * 1.2 + k * 0.5, 1.0)
			draw_arc(p, lerpf(30.0, 80.0, u), 0.0, TAU, 40, Color(Ui.YELLOW, (1.0 - u) * 0.95 * a), 6.0, true)


# --- Cards ------------------------------------------------------------------

func _open_card(title: String, buttons: Array, stars: int = -1, lines: Array = []) -> void:
	_close_card()
	_card_t = 0.0
	_card_stars = stars
	_chimed = 0
	var dim := ColorRect.new()
	dim.color = Color(0.16, 0.12, 0.25, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	_card = dim
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.add_child(center)
	var panel := Ui.card(Ui.CREAM, 44)
	panel.custom_minimum_size = Vector2(520, 0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 18)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(box)
	box.add_child(Ui.label(title, 54, Ui.INK, 900))
	if stars >= 0:
		_star_ctrl = Control.new()
		_star_ctrl.custom_minimum_size = Vector2(400, 120)
		_star_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_star_ctrl.draw.connect(_draw_card_stars)
		box.add_child(_star_ctrl)
	for line: String in lines:
		box.add_child(Ui.label(line, 28, Ui.INK_SOFT, 800))
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 6)
	box.add_child(spacer)
	for spec: Array in buttons:
		var b := Btn.make(spec[0], spec[1], Vector2(400, 100), spec[3] if spec.size() > 3 else Ui.CREAM.darkened(0.06))
		b.font_size = 38
		b.pressed.connect(spec[2])
		var holder := CenterContainer.new()
		holder.add_child(b)
		box.add_child(holder)
	panel.pivot_offset = Vector2(260, 300)
	panel.scale = Vector2(0.85, 0.85)
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(panel, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## When star k (0-2) starts to grow on the clear card; it lands (and
## chimes, and bursts) STAR_LAND later.
const STAR_LAND: float = 0.1


func _star_start(k: int) -> float:
	return 0.3 + k * 0.25


func _draw_card_stars() -> void:
	for k in 3:
		var appear: float = clampf((_card_t - _star_start(k)) / 0.2, 0.0, 1.0)
		var c := Vector2(200 + (k - 1) * 120, 60 - (14 if k == 1 else 0))
		Ui.draw_icon(_star_ctrl, &"star", c, 100, Color(Ui.INK, 0.12))
		if k < _card_stars and appear > 0.0:
			_draw_star_burst(c, (_card_t - _star_start(k) - STAR_LAND) / 0.6)
			var s: float = 100.0 * (1.0 + sin(appear * PI) * 0.35) * appear
			Ui.draw_icon(_star_ctrl, &"star", c, s, Ui.STAR)


## A soft burst behind a star as it lands, for u from 0 to 1: a white flash,
## a gold ring that grows and thins, and eight twinkles flying out.
func _draw_star_burst(c: Vector2, u: float) -> void:
	if u <= 0.0 or u >= 1.0:
		return
	var ci: Control = _star_ctrl
	var out: float = 1.0 - pow(1.0 - u, 3.0)
	var fade: float = 1.0 - u
	ci.draw_circle(c, lerpf(34.0, 62.0, out), Color(1, 1, 1, 0.6 * fade * fade))
	ci.draw_arc(c, lerpf(40.0, 88.0, out), 0.0, TAU, 48, Color(Ui.STAR, 0.9 * fade), lerpf(10.0, 1.5, u), true)
	var tw: Color = Color(Ui.STAR.lightened(0.45), fade)
	for i in 8:
		var p: Vector2 = c + Vector2.from_angle(i * TAU / 8.0 + 0.2) * lerpf(50.0, 108.0, out)
		var s: float = lerpf(14.0, 4.0, u)
		var q: float = s * 0.28
		ci.draw_colored_polygon(PackedVector2Array([p + Vector2(0, -s), p + Vector2(q, -q), p + Vector2(s, 0), p + Vector2(q, q),
			p + Vector2(0, s), p + Vector2(-q, q), p + Vector2(-s, 0), p + Vector2(-q, -q)]), tw)


## A rising bell for each star as it lands on the clear card.
func _chime_stars() -> void:
	if _card == null or _card_stars <= 0:
		return
	while _chimed < _card_stars and _card_t >= _star_start(_chimed) + STAR_LAND:
		_chimed += 1
		Sfx.play(StringName("star_%d" % _chimed), 0.0)


func _close_card() -> void:
	if _card != null:
		_card.queue_free()
		_card = null
		_star_ctrl = null
		_confetti = null


func open_pause() -> void:
	if _card != null or arena == null or arena.state != &"play":
		return
	get_tree().paused = true
	_pause_btn.visible = false
	_open_card("Paused", [
		["Resume", &"play", _resume, Ui.YELLOW],
		["Restart", &"restart", func() -> void: restart_requested.emit()],
		["Levels", &"list", func() -> void: map_requested.emit()],
		["Home", &"home", func() -> void: home_requested.emit()],
	])


func _resume() -> void:
	_close_card()
	_pause_btn.visible = true
	get_tree().paused = false


func _on_won(stars: int, seconds: float) -> void:
	var w: int = arena.world_id
	var world_done: bool = arena.level_id >= Levels.count(w)
	var first_clear: bool = Save.stars_for(w, arena.level_id) == 0
	var better: bool = Save.record(w, arena.level_id, stars, seconds)
	_pause_btn.visible = false
	var best: float = float(Save.best_time.get(Save.key(w, arena.level_id), seconds))
	var lines: Array = ["Time %s   Best %s" % [Ui.time_text(seconds), Ui.time_text(best)]]
	if better:
		lines.append("New best!")
	var title: String = "Cleared!"
	var buttons: Array = []
	if world_done:
		# The boss is down: the world is done and the next one opens.
		title = "World cleared!" if w < Levels.WORLD_COUNT else "You did it!"
		if w < Levels.WORLD_COUNT:
			var next_name: String = Levels.world_name(w + 1)
			lines.append("%s unlocked!" % next_name if first_clear else "On to %s!" % next_name)
		else:
			lines.append("Every world cleared!")
			lines.append("★ %d / %d" % [Save.total_stars(), Levels.WORLD_COUNT * 6 * 3])
	if has_next:
		buttons.append(["Next world" if world_done else "Next", &"next", func() -> void: next_requested.emit(), Ui.YELLOW])
	buttons.append(["Replay", &"restart", func() -> void: restart_requested.emit()])
	buttons.append(["Levels", &"list", func() -> void: map_requested.emit()])
	if world_done and not has_next:
		buttons.append(["Home", &"home", func() -> void: home_requested.emit()])
	_open_card(title, buttons, stars, lines)
	if world_done:
		_add_confetti()


## Paper confetti tumbling down over the card, for finishing a world.
func _add_confetti() -> void:
	var cols: Array[Color] = [Ui.YELLOW, Ui.PINK, Ui.MINT, Ui.ORANGE, Color("#8FB8F0"), Ui.STAR]
	var bits: Array[Dictionary] = []
	var r := RandomNumberGenerator.new()
	r.seed = 7
	for k in 90:
		bits.append({"x": r.randf(), "y": -r.randf_range(0.02, 0.9), "v": r.randf_range(0.16, 0.3),
			"sway": r.randf_range(10.0, 40.0), "ph": r.randf() * TAU, "spin": r.randf_range(2.0, 7.0),
			"s": r.randf_range(12.0, 22.0), "c": cols[k % cols.size()]})
	var layer := Control.new()
	layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.add_child(layer)
	layer.draw.connect(func() -> void:
		var t: float = _card_t
		for b: Dictionary in bits:
			var y: float = (float(b["y"]) + t * float(b["v"])) * layer.size.y
			if y < -30.0 or y > layer.size.y + 30.0:
				continue
			var x: float = float(b["x"]) * layer.size.x + sin(t * 2.0 + float(b["ph"])) * float(b["sway"])
			var a: float = t * float(b["spin"]) + float(b["ph"])
			var s: float = float(b["s"])
			layer.draw_set_transform(Vector2(x, y), a, Vector2(1.0, absf(cos(a * 0.7)) * 0.8 + 0.2))
			layer.draw_rect(Rect2(-s * 0.5, -s * 0.3, s, s * 0.6), b["c"])
		layer.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE))
	_confetti = layer


func _on_lost(reason: String) -> void:
	_pause_btn.visible = false
	var buttons: Array = []
	var offer: bool = reason == "Out of lives!" and _ad_lives < AD_LIVES and Services.has_rewarded()
	if offer:
		buttons.append(["Extra life (ad)", &"heart", _watch_for_life, Ui.YELLOW])
	buttons.append(["Try again", &"restart", func() -> void: restart_requested.emit(), Ui.CREAM.darkened(0.06) if offer else Ui.YELLOW])
	buttons.append(["Levels", &"list", func() -> void: map_requested.emit()])
	_open_card(reason, buttons, -1, ["Critters left: %d" % arena.critters_left()])


## Plays a rewarded ad and, if it was watched, carries on with one life.
func _watch_for_life() -> void:
	Services.show_rewarded("extra_life", func(earned: bool) -> void:
		if not earned or arena == null:
			return
		_ad_lives += 1
		_close_card()
		_pause_btn.visible = true
		arena.revive())
