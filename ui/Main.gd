extends Node
## The front end: main menu, a map per world (swipe or use the arrows to go
## between worlds) over a slowly turning arena of that world, and the levels
## themselves. Swaps screens under a soft cream fade (worlds on the map slide
## in instead), pauses on Android's back button and when the app goes to the
## background.
##
## Dev arguments: --world=N, --level=N (straight into a level),
## --screen=map (straight onto the map of --world).

## The world being shown on the map or played.
var world: int = 1

var arena: Arena
var hud: Hud
var screen: StringName = &""
var level: int = 1

var _ui: CanvasLayer
var _fade: ColorRect
var _busy: bool = false
var _title: Label
var _swipe_from: Vector2 = Vector2.INF
## Started by a dev argument (--world, --level, --screen): stay on that
## world and leave the saved one be.
var _dev: bool = false
## Cards open over the menu (Settings, How to play, Privacy, the exit
## card), newest last; Android's back closes the top one.
var _overlays: Array[Control] = []
## The menu's root control, while the menu is up.
var _menu_root: Control = null
## The menu's reminders bell, while the menu is up.
var _bell: Btn = null
## Phones: the 3D scene's render scale, and how long the game has run slow.
var _scale_3d: float = 1.0
var _slow_for: float = 0.0
## Losses in a row on each level ("world-level"); from the second, the next
## try quietly gives Pip a helping hand (see Arena.assist).
var _losses: Dictionary = {}
## The menu's star counter, while the menu is up.
var _menu_stars: Label = null
## The Play Games card's content, while the card is open.
var _games_body: VBoxContainer = null
## Progress came from Play Games during a level or a screen change: the next
## menu or map says so.
var _restored_note: bool = false

## Phones draw the 3D scene at this share of the screen's resolution (the
## interface stays sharp) and step down to MIN_SCALE_3D if they still cannot
## keep up.
const PHONE_SCALE_3D: float = 0.75
const MIN_SCALE_3D: float = 0.55
## The dim over the old world's arena while browsing to the next world, and
## how long after a browse the new world's arena is built (once the map has
## slid in, and long enough that flipping through worlds builds none of the
## ones passed on the way).
const BACKDROP_DIM := Color(0.16, 0.12, 0.25)
const BACKDROP_WAIT: float = 0.45


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ui = CanvasLayer.new()
	add_child(_ui)
	var top := CanvasLayer.new()
	top.layer = 20
	add_child(top)
	_fade = ColorRect.new()
	_fade.color = Color(Ui.CREAM, 1.0)
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(_fade)
	Sfx.music(true)
	Reminders.changed.connect(_update_bell)
	PlayGames.changed.connect(_fill_play_games)
	PlayGames.restored.connect(_on_progress_restored)
	PlayGames.achievements_failed.connect(_toast.bind("Achievements couldn't open. Try again when you're online.", Ui.CREAM, true))
	_tune_for_phone()
	world = Save.last_world
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for a: String in args:
		if a.begins_with("--world="):
			world = clampi(int(a.get_slice("=", 1)), 1, Levels.WORLD_COUNT)
		if a.begins_with("--world=") or a.begins_with("--level=") or a.begins_with("--screen="):
			_dev = true
	for a: String in args:
		if a.begins_with("--level="):
			_start_level(int(a.get_slice("=", 1)))
			_fade_in()
			return
		if a == "--screen=map":
			_show_map()
			_fade_in()
			return
	_show_menu()
	_fade_in()


func _fade_in() -> void:
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", 0.0, 0.45)


func _go(next: Callable) -> void:
	if _busy:
		return
	_busy = true
	_fade.mouse_filter = Control.MOUSE_FILTER_STOP
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", 1.0, 0.22)
	tw.tween_callback(func() -> void:
		get_tree().paused = false
		next.call())
	tw.tween_property(_fade, "color:a", 0.0, 0.32)
	tw.tween_callback(func() -> void:
		_busy = false
		_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE)


func _clear_ui() -> void:
	for c: Node in _ui.get_children():
		c.queue_free()
	hud = null
	_title = null


## The slowly turning arena behind the menu and the map, built from
## [member world]; rebuilt (under the fade) when the world changes.
func _ensure_demo() -> void:
	if arena != null and arena.demo and arena.world_id == world:
		return
	if arena != null:
		arena.queue_free()
	arena = Arena.new()
	add_child(arena)
	arena.setup(world, 1, true)
	arena.process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	if _title != null:
		var t: float = Time.get_ticks_msec() / 1000.0
		_title.rotation = sin(t * 1.3) * 0.03
		_title.scale = Vector2.ONE * (1.0 + sin(t * 2.6) * 0.02)
	_watch_speed(delta)


# --- Speed -------------------------------------------------------------------

## Phones (high-refresh screens like the Pixel's 120 Hz) get a steady 60 fps
## instead of a frame rate that jumps between 60 and 120, which looks like
## stutter, and draw the 3D scene below full resolution.
func _tune_for_phone() -> void:
	if not OS.has_feature("mobile"):
		return
	Engine.max_fps = 60
	_scale_3d = PHONE_SCALE_3D
	get_viewport().scaling_3d_scale = _scale_3d


## If a phone stays under ~50 fps for 4 seconds, draw the 3D a step smaller.
func _watch_speed(delta: float) -> void:
	if not OS.has_feature("mobile") or _scale_3d <= MIN_SCALE_3D or _busy or get_tree().paused:
		_slow_for = 0.0
		return
	_slow_for = _slow_for + delta if Engine.get_frames_per_second() < 50 else 0.0
	if _slow_for >= 4.0:
		_slow_for = 0.0
		_scale_3d = maxf(MIN_SCALE_3D, _scale_3d - 0.1)
		get_viewport().scaling_3d_scale = _scale_3d


# --- Explore mode (admin) ----------------------------------------------------

## Holding the star counter on the menu for 3 seconds opens every world and
## level; holding it again turns that off.
func _hold_to_explore(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	var hold: Array[int] = [0]
	c.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb == null or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		hold[0] += 1
		if not mb.pressed:
			return
		var id: int = hold[0]
		get_tree().create_timer(3.0).timeout.connect(func() -> void:
			if hold[0] == id and screen == &"menu" and is_instance_valid(c):
				_toggle_explore()))


func _toggle_explore() -> void:
	Save.explore_all = not Save.explore_all
	Save.write()
	Save.buzz(80)
	Sfx.play(&"gate" if Save.explore_all else &"fail")
	_show_menu()


# --- Menu -------------------------------------------------------------------

func _show_menu() -> void:
	screen = &"menu"
	if not _dev:
		world = Save.last_world
	_clear_ui()
	_ensure_demo()
	Sfx.track("")
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(root)
	_menu_root = root

	_title = Ui.outlined(Ui.label("BOOMLETS", 118, Ui.YELLOW, 900), Ui.INK, 30)
	_title.add_theme_color_override(&"font_shadow_color", Color(Ui.INK, 0.35))
	_title.add_theme_constant_override(&"shadow_offset_y", 10)
	_title.add_theme_constant_override(&"shadow_offset_x", 0)
	_title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_title.size = Vector2(700, 170)
	_title.position = Vector2(-350, 150)
	_title.pivot_offset = Vector2(350, 85)
	root.add_child(_title)

	var tag := Ui.card(Color(Ui.CREAM, 0.94), 30)
	tag.set_anchors_preset(Control.PRESET_CENTER_TOP)
	tag.position = Vector2(-250, 325)
	tag.size = Vector2(500, 0)
	tag.add_child(Ui.label("Pop pods. Blast crates.\nOutsmart the critters!", 30, Ui.INK, 800))
	root.add_child(tag)

	var stars := Ui.card(Color(Ui.CREAM, 0.94), 30)
	stars.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	stars.position = Vector2(-230, 40)
	_menu_stars = Ui.label(_stars_text(), 32, Ui.INK, 900)
	stars.add_child(_menu_stars)
	root.add_child(stars)
	_hold_to_explore(stars)
	# Play Games (only in builds and on phones that have it): mirrors the
	# star counter in the other corner.
	if PlayGames.available():
		var games := Btn.make("", &"trophy", Vector2(104, 104))
		games.set_anchors_preset(Control.PRESET_TOP_LEFT)
		games.position = Vector2(40, 33)
		games.pressed.connect(_show_play_games.bind(root))
		root.add_child(games)
	if Save.explore_all:
		var badge := Ui.card(Color(Ui.MINT, 0.94), 24)
		badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		badge.position = Vector2(-230, 112)
		badge.add_child(Ui.label("All worlds open", 22, Ui.INK, 900))
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(badge)

	var play := Btn.make("PLAY", &"play", Vector2(440, 140), Ui.YELLOW)
	play.font_size = 56
	play.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	play.position = Vector2(-220, -390)
	play.pressed.connect(func() -> void:
		_go(func() -> void:
			if not _dev:
				world = Save.last_world
			_show_map()))
	root.add_child(play)

	var sound := Btn.make("", &"sound", Vector2(104, 104))
	sound.dimmed = not Save.sound_on
	sound.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	sound.position = Vector2(-312, -200)
	sound.pressed.connect(func() -> void:
		Save.sound_on = not Save.sound_on
		sound.dimmed = not Save.sound_on
		Save.write())
	root.add_child(sound)

	var music := Btn.make("", &"music", Vector2(104, 104))
	music.dimmed = not Save.music_on
	music.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	music.position = Vector2(-182, -200)
	music.pressed.connect(func() -> void:
		Save.music_on = not Save.music_on
		music.dimmed = not Save.music_on
		Sfx.music(Save.music_on)
		Save.write())
	root.add_child(music)

	# Play reminders: dimmed while they are off (or not allowed by the phone).
	_bell = Btn.make("", &"bell", Vector2(104, 104))
	_bell.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_bell.position = Vector2(-52, -200)
	_bell.pressed.connect(func() -> void:
		if Reminders.bell_on():
			Reminders.turn_off()
		else:
			Reminders.turn_on())
	root.add_child(_bell)
	_update_bell()

	var privacy := Btn.make("", &"privacy", Vector2(104, 104))
	privacy.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	privacy.position = Vector2(78, -200)
	privacy.pressed.connect(_show_privacy.bind(root))
	root.add_child(privacy)

	var settings := Btn.make("", &"gear", Vector2(104, 104))
	settings.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	settings.position = Vector2(208, -200)
	settings.pressed.connect(_show_settings.bind(root))
	root.add_child(settings)
	_show_restored_note()


func _stars_text() -> String:
	return "★ %d / %d" % [Save.total_stars(), Levels.WORLD_COUNT * 6 * 3]


func _update_bell() -> void:
	if is_instance_valid(_bell):
		_bell.dimmed = not Reminders.bell_on()


## The Privacy card: what the game collects, the player's own switches for
## play stats and crash reports, Google's ad-consent choices (where they apply) and the policy.
func _show_privacy(root: Control) -> void:
	var box := _overlay(root, "Privacy")
	var text: String = ("Boomlets has no accounts and never asks for your name. "
		+ "It shows ads from Google AdMob, and sends anonymous play stats "
		+ "(like which levels are tricky) and crash reports to Google Firebase. "
		+ "Your progress stays on this phone.")
	if PlayGames.available():
		text = ("Boomlets has no accounts of its own and never asks for your name. "
			+ "It shows ads from Google AdMob, and sends anonymous play stats "
			+ "(like which levels are tricky) and crash reports to Google Firebase. "
			+ "Your progress is saved on this phone and, if you sign in to "
			+ "Google Play Games, also in your Google account.")
	var about := Ui.label(text, 26, Ui.INK_SOFT, 800)
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size = Vector2(480, 0)
	box.add_child(about)
	var buttons: Array[Btn] = []
	var stats := Btn.make("", &"", Vector2(440, 88), Ui.MINT if Save.stats_on else Ui.CREAM.darkened(0.06))
	stats.text = "Play stats: On" if Save.stats_on else "Play stats: Off"
	stats.pressed.connect(func() -> void:
		Services.set_stats_on(not Save.stats_on)
		stats.text = "Play stats: On" if Save.stats_on else "Play stats: Off"
		stats.color = Ui.MINT if Save.stats_on else Ui.CREAM.darkened(0.06)
		stats.queue_redraw())
	buttons.append(stats)
	var crash := Btn.make("", &"", Vector2(440, 88), Ui.MINT if Save.crash_reports_on else Ui.CREAM.darkened(0.06))
	crash.text = "Crash reports: On" if Save.crash_reports_on else "Crash reports: Off"
	crash.pressed.connect(func() -> void:
		Services.set_crash_reports_on(not Save.crash_reports_on)
		crash.text = "Crash reports: On" if Save.crash_reports_on else "Crash reports: Off"
		crash.color = Ui.MINT if Save.crash_reports_on else Ui.CREAM.darkened(0.06)
		crash.queue_redraw())
	buttons.append(crash)
	if Services.privacy_options_required():
		var ads := Btn.make("Ad choices", &"", Vector2(440, 88))
		ads.pressed.connect(Services.show_privacy_options)
		buttons.append(ads)
	var policy := Btn.make("Privacy policy", &"", Vector2(440, 88))
	policy.pressed.connect(Services.open_privacy_policy)
	buttons.append(policy)
	var close := Btn.make("Close", &"", Vector2(440, 88), Ui.YELLOW)
	close.pressed.connect(_close_top)
	buttons.append(close)
	_add_buttons(box, buttons)
	box.add_child(_studio_credit())


## The Play Games card (trophy on the menu): a Sign in button, or who is
## signed in, and Play Games' achievements screen. It refreshes itself when
## the player signs in or out.
func _show_play_games(root: Control) -> void:
	var box := _overlay(root, "Play Games")
	_games_body = VBoxContainer.new()
	_games_body.add_theme_constant_override(&"separation", 14)
	box.add_child(_games_body)
	_fill_play_games()


func _fill_play_games() -> void:
	if not is_instance_valid(_games_body) or _games_body.is_queued_for_deletion():
		return
	for c: Node in _games_body.get_children():
		_games_body.remove_child(c)
		c.queue_free()
	var signed_in: bool = PlayGames.is_signed_in()
	var text: String = "Sign in to keep your progress in your Google account and earn achievements."
	if signed_in:
		var who: String = PlayGames.player_name()
		text = ("Signed in as %s. " % who if who != "" else "Signed in to Google Play Games. ") \
			+ "Your progress is saved to your Google account, so it comes back on a new phone."
	var about := Ui.label(text, 26, Ui.INK_SOFT, 800)
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size = Vector2(460, 0)
	_games_body.add_child(about)
	var buttons: Array[Btn] = []
	if not signed_in:
		var sign_in := Btn.make("Sign in", &"", Vector2(440, 88), Ui.MINT)
		sign_in.pressed.connect(PlayGames.sign_in)
		buttons.append(sign_in)
	var achievements := Btn.make("Achievements", &"trophy", Vector2(440, 88))
	achievements.pressed.connect(PlayGames.show_achievements)
	buttons.append(achievements)
	var close := Btn.make("Close", &"", Vector2(440, 88), Ui.YELLOW)
	close.pressed.connect(_close_top)
	buttons.append(close)
	_add_buttons(_games_body, buttons)


## Play Games brought progress this phone didn't have: the menu's star
## counter or the whole map is refreshed and a note says so. During a level
## (or a screen change) the note waits for the next menu or map.
func _on_progress_restored() -> void:
	_restored_note = true
	while _busy:
		await get_tree().create_timer(0.1).timeout
	if not _restored_note:
		return
	match screen:
		&"menu":
			if is_instance_valid(_menu_stars):
				_menu_stars.text = _stars_text()
			_show_restored_note()
		&"map":
			_show_map()


func _show_restored_note() -> void:
	if not _restored_note:
		return
	_restored_note = false
	# Below an open card (say, right after Sign in), not over its text.
	_toast("Progress restored from Play Games", Ui.MINT, not _overlays.is_empty())


## A short note that fades in, stays a moment and fades out; it never takes
## a tap. Near the top of the screen, or [param low] near the bottom (below
## an open card).
func _toast(text: String, color: Color, low: bool = false) -> void:
	var note := Ui.card(Color(color, 0.96), 26)
	note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	note.set_anchors_preset(Control.PRESET_CENTER_BOTTOM if low else Control.PRESET_CENTER_TOP)
	note.position = Vector2(-260, -190 if low else 470)
	note.size = Vector2(520, 0)
	var l := Ui.label(text, 28, Ui.INK, 900)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(464, 0)
	note.add_child(l)
	note.modulate.a = 0.0
	_ui.add_child(note)
	var tw := note.create_tween()
	tw.tween_property(note, "modulate:a", 1.0, 0.2)
	tw.tween_interval(2.6)
	tw.tween_property(note, "modulate:a", 0.0, 0.4)
	tw.tween_callback(note.queue_free)


## A dimmed card over [param root] with [param title]; returns its column for
## the content. Android's back (or [method _close_top]) closes it.
func _overlay(root: Control, title: String, width: float = 560.0) -> VBoxContainer:
	var dim := ColorRect.new()
	dim.color = Color(BACKDROP_DIM, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)
	_overlays.append(dim)
	dim.tree_exiting.connect(func() -> void: _overlays.erase(dim))
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.add_child(center)
	var panel := Ui.card(Ui.CREAM, 44)
	panel.custom_minimum_size = Vector2(width, 0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 14)
	panel.add_child(box)
	box.add_child(Ui.label(title, 54, Ui.INK, 900))
	panel.resized.connect(func() -> void: panel.pivot_offset = panel.size * 0.5)
	panel.scale = Vector2(0.92, 0.92)
	panel.create_tween().tween_property(panel, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	return box


## Closes the card on top; false when none was open.
func _close_top() -> bool:
	while not _overlays.is_empty():
		var top: Control = _overlays.pop_back()
		if is_instance_valid(top) and not top.is_queued_for_deletion():
			top.queue_free()
			return true
	return false


func _add_buttons(box: VBoxContainer, buttons: Array[Btn]) -> void:
	for b: Btn in buttons:
		b.font_size = 34
		var holder := CenterContainer.new()
		holder.add_child(b)
		box.add_child(holder)


## An On/Off row for the Settings card: mint while on.
func _toggle(icon: StringName, what: String, is_on: Callable, set_on: Callable) -> Btn:
	var b := Btn.make("", icon, Vector2(460, 84))
	var show := func() -> void:
		var on: bool = is_on.call()
		b.text = "%s: %s" % [what, "On" if on else "Off"]
		b.color = Ui.MINT if on else Ui.CREAM.darkened(0.06)
		b.queue_redraw()
	show.call()
	b.pressed.connect(func() -> void:
		set_on.call(not bool(is_on.call()))
		if is_instance_valid(b) and not b.is_queued_for_deletion():
			show.call())
	return b


## The Settings card (gear on the menu): vibration, text size, colour-blind
## help, how to play, and rating, sharing or emailing about the game.
func _show_settings(root: Control) -> void:
	var box := _overlay(root, "Settings")
	var buttons: Array[Btn] = []
	buttons.append(_toggle(&"vibrate", "Vibration", func() -> bool: return Save.haptics_on, func(on: bool) -> void:
		Save.haptics_on = on
		Save.write()
		Save.buzz(40)))
	buttons.append(_toggle(&"text", "Large text", func() -> bool: return Save.large_text, func(on: bool) -> void:
		Save.large_text = on
		Save.write()
		# Rebuild the menu and this card at the new size.
		_show_menu()
		_show_settings(_menu_root)))
	buttons.append(_toggle(&"eye", "Colour-blind help", func() -> bool: return Save.colour_help, func(on: bool) -> void:
		Save.colour_help = on
		Save.write()))
	var how := Btn.make("How to play", &"help", Vector2(460, 84))
	how.pressed.connect(func() -> void: _show_how_to(root))
	buttons.append(how)
	var rate := Btn.make("Rate Boomlets", &"star", Vector2(460, 84))
	rate.pressed.connect(Services.open_store_page)
	buttons.append(rate)
	var share := Btn.make("Share Boomlets", &"share", Vector2(460, 84))
	share.pressed.connect(Services.share_game)
	buttons.append(share)
	var mail := Btn.make("Send feedback", &"mail", Vector2(460, 84))
	mail.pressed.connect(Services.send_feedback)
	buttons.append(mail)
	var close := Btn.make("Close", &"", Vector2(460, 84), Ui.YELLOW)
	close.pressed.connect(_close_top)
	buttons.append(close)
	_add_buttons(box, buttons)
	var note := Ui.label("Colour-blind help puts stripes on the tiles a pod will blast.", 22, Ui.INK_SOFT, 800)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(480, 0)
	box.add_child(note)


## How to play (Settings card): the rules and the power-ups.
func _show_how_to(root: Control) -> void:
	var box := _overlay(root, "How to play", 600.0)
	var rules: Array = [
		[&"tap", Ui.INK, "Tap a tile and Pip walks there."],
		[&"pod", Ui.INK, "Double-tap anywhere to drop a fizz pod."],
		[&"fire", Models.FLAME, "Pods pop in a plus shape. Lit tiles are about to blast: stay clear!"],
		[&"critter", Ui.PINK, "Pop every critter, then walk onto the open exit."],
		[&"star", Ui.STAR, "Finish quickly for three stars."],
	]
	for r: Array in rules:
		box.add_child(_icon_row(r[0], r[1], r[2], 28, 470.0))
	var head := Ui.label("Power-ups from crates", 32, Ui.INK, 900)
	box.add_child(head)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 12)
	grid.add_theme_constant_override(&"v_separation", 6)
	var ups: Array = [
		[&"pod", Ui.INK, "Extra pod"], [&"fire", Models.FLAME, "Longer blasts"],
		[&"speed", Color("#4FB477"), "Faster Pip"], [&"kick", Ui.RED, "Kick pods"],
		[&"shield", Color("#8FB8F0"), "Blocks a hit"], [&"heart", Ui.RED, "Extra life"],
	]
	for u: Array in ups:
		grid.add_child(_icon_row(u[0], u[1], u[2], 24, 190.0))
	var holder := CenterContainer.new()
	holder.add_child(grid)
	box.add_child(holder)
	var close := Btn.make("Got it", &"", Vector2(440, 88), Ui.YELLOW)
	close.pressed.connect(_close_top)
	var list: Array[Btn] = [close]
	_add_buttons(box, list)


## An icon in a soft circle and a line of text beside it.
func _icon_row(icon: StringName, tint: Color, text: String, size: int, text_w: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge := Control.new()
	var d: float = 56.0 if size >= 28 else 46.0
	badge.custom_minimum_size = Vector2(d, d)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.draw.connect(func() -> void:
		badge.draw_circle(badge.size * 0.5, d * 0.5, Ui.CREAM.darkened(0.08))
		Ui.draw_icon(badge, icon, badge.size * 0.5, d * 0.62, tint))
	row.add_child(badge)
	var l := Ui.label(text, size, Ui.INK, 800)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(text_w, 0)
	row.add_child(l)
	return row


## Back on the menu: asks before leaving, so a stray back press does not
## close the game.
func _ask_leave(root: Control) -> void:
	var box := _overlay(root, "Leave Boomlets?")
	box.add_child(Ui.label("Your progress is saved.", 28, Ui.INK_SOFT, 800))
	var stay := Btn.make("Cancel", &"", Vector2(440, 92), Ui.YELLOW)
	stay.pressed.connect(_close_top)
	var go := Btn.make("Exit", &"", Vector2(440, 92))
	go.pressed.connect(func() -> void:
		_close_top()
		_leave())
	var list: Array[Btn] = [stay, go]
	_add_buttons(box, list)


## The studio line at the foot of the Privacy card: the Kpstn Studios mark,
## "Made by Kpstn Studios" and the game version.
func _studio_credit() -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := TextureRect.new()
	mark.texture = preload("res://ui/kpstn-studios-mark.svg")
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(36, 36)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(mark)
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	row.add_child(Ui.label("Made by Kpstn Studios · v%s" % version, 24, Ui.INK_SOFT, 800))
	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_top", 8)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)
	return margin


# --- Level map ---------------------------------------------------------------

## Builds the map of [member world]. [param from_dir] (-1 or 1) slides it in
## from that side after browsing between worlds.
func _show_map(from_dir: int = 0, quick: bool = false) -> void:
	screen = &"map"
	_clear_ui()
	# A quick switch (browsing worlds) leaves the old world's arena up for a
	# moment, dimmed, and builds the new one just after (_catch_up_backdrop).
	var dim: ColorRect = null
	if quick and arena != null and arena.demo and arena.world_id != world:
		dim = ColorRect.new()
		dim.color = Color(BACKDROP_DIM, 0.0)
		dim.set_anchors_preset(Control.PRESET_FULL_RECT)
		dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_ui.add_child(dim)
	else:
		_ensure_demo()
		Sfx.track(Levels.kit(world).music())
	var open_world: bool = Save.world_unlocked(world)
	var count: int = Levels.count(world)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(root)

	if not open_world:
		var veil := ColorRect.new()
		veil.color = Color(0.36, 0.34, 0.42, 0.42)
		veil.set_anchors_preset(Control.PRESET_FULL_RECT)
		veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(veil)

	var back := Btn.make("", &"home", Vector2(96, 96))
	back.position = Vector2(24, 30)
	back.pressed.connect(func() -> void: _go(_show_menu))
	root.add_child(back)

	var head := Ui.card(Color(Ui.CREAM, 0.95), 34)
	head.set_anchors_preset(Control.PRESET_CENTER_TOP)
	head.position = Vector2(-220, 40)
	head.size = Vector2(440, 0)
	var hb := VBoxContainer.new()
	hb.add_theme_constant_override(&"separation", 0)
	hb.add_child(Ui.label(Levels.world_name(world), 46, Ui.INK, 900))
	hb.add_child(Ui.label("★ %d / %d" % [Save.world_stars(world), count * 3], 28, Ui.INK_SOFT, 900))
	head.add_child(hb)
	root.add_child(head)

	# Six badges on a winding trail, first level at the bottom.
	var trail := Control.new()
	trail.set_anchors_preset(Control.PRESET_CENTER)
	trail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(trail)
	var spots: Array[Vector2] = [Vector2(-150, 330), Vector2(130, 200), Vector2(-120, 65), Vector2(150, -65), Vector2(-120, -195), Vector2(110, -330)]
	var shown: int = mini(count, spots.size())
	var dot: Color = Color(Ui.CREAM, 0.9 if open_world else 0.55)
	trail.draw.connect(func() -> void:
		for i in shown - 1:
			var a: Vector2 = spots[i]
			var b: Vector2 = spots[i + 1]
			for k in 8:
				var p: Vector2 = a.lerp(b, (k + 0.5) / 8.0) + Vector2(0, sin((k + 0.5) / 8.0 * PI) * -28.0)
				trail.draw_circle(p, 8, dot))
	var next_level: int = 1
	for i in count:
		if Save.stars_for(world, i + 1) > 0:
			next_level = mini(i + 2, count)
	var lock_card: Control = _lock_card() if not open_world else null
	for i in shown:
		var n: int = i + 1
		var open: bool = Save.is_unlocked(world, n)
		var info: Dictionary = Levels.get_level(world, n)
		var fill: Color = Ui.YELLOW if n == next_level else (Ui.MINT if Save.stars_for(world, n) > 0 else Ui.CREAM)
		if not open:
			fill = Color("#CFC6BC")
		var b := Btn.make("" if not open else str(n), &"lock" if not open else &"", Vector2(128, 128), fill)
		b.font_size = 58
		b.ink = Ui.INK if open else Ui.INK_SOFT
		b.caption = info["name"]
		b.stars = Save.stars_for(world, n) if open else -1
		b.position = spots[i] - Vector2(64, 64)
		if open:
			b.pressed.connect(func() -> void: _go(_start_level.bind(n)))
		else:
			b.pressed.connect(func() -> void:
				Sfx.play(&"error")
				if lock_card != null:
					_wiggle(lock_card))
		trail.add_child(b)
	if lock_card != null:
		root.add_child(lock_card)

	_build_world_nav(root)
	# Get the worlds either side ready while the player looks at this one.
	Levels.warm(world + 1)
	Levels.warm(world - 1)
	if from_dir == 0 and Reminders.should_offer():
		_offer_reminders(root)

	if from_dir != 0:
		root.position.x = 80.0 * from_dir
		# Tied to this map, so browsing on mid-slide simply drops it.
		var tw := root.create_tween()
		tw.tween_property(root, "position:x", 0.0, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if dim != null:
		_catch_up_backdrop(dim)
	_show_restored_note()


## Offers play reminders over the map, once the map has settled. Android 13+
## lets a game post notifications only after asking, so this asks nicely
## first and Android's own prompt follows a "yes" (see Reminders.should_offer).
func _offer_reminders(root: Control) -> void:
	await get_tree().create_timer(0.7).timeout
	if not is_instance_valid(root) or root.is_queued_for_deletion() or screen != &"map" or _busy:
		return
	Reminders.note_offered()
	var dim := ColorRect.new()
	dim.color = Color(BACKDROP_DIM, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.add_child(center)
	var panel := Ui.card(Ui.CREAM, 44)
	panel.custom_minimum_size = Vector2(560, 0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 16)
	panel.add_child(box)
	var bell := Control.new()
	bell.custom_minimum_size = Vector2(0, 96)
	bell.draw.connect(func() -> void:
		bell.draw_circle(bell.size * 0.5, 46, Ui.YELLOW)
		Ui.draw_icon(bell, &"bell", bell.size * 0.5, 64, Ui.INK))
	box.add_child(bell)
	box.add_child(Ui.label("Can Pip nudge you?", 46, Ui.INK, 900))
	var about := Ui.label("A friendly reminder to play in the morning, the evening and at night. "
		+ "Turn it off any time with the bell on the menu.", 28, Ui.INK_SOFT, 800)
	about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.custom_minimum_size = Vector2(480, 0)
	box.add_child(about)
	var yes := Btn.make("Yes, remind me", &"", Vector2(440, 96), Ui.YELLOW)
	yes.pressed.connect(func() -> void:
		dim.queue_free()
		Services.event("reminders_offer", {"answer": "yes"})
		Reminders.turn_on(func(on: bool) -> void:
			if on:
				Sfx.play(&"gate")))
	var later := Btn.make("Not now", &"", Vector2(440, 88))
	later.pressed.connect(func() -> void:
		dim.queue_free()
		Services.event("reminders_offer", {"answer": "later"}))
	for b: Btn in [yes, later]:
		b.font_size = 34
		var holder := CenterContainer.new()
		holder.add_child(b)
		box.add_child(holder)
	panel.resized.connect(func() -> void: panel.pivot_offset = panel.size * 0.5)
	panel.scale = Vector2(0.9, 0.9)
	panel.create_tween().tween_property(panel, "scale", Vector2.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## The second half of a quick world switch: dims the old world's arena
## behind the new map, builds this world's (and switches the music), then
## lifts the dim, so the screen never fades out. Browsing on before the
## build frees the dim, which skips it: only the world the player stops on
## is built.
func _catch_up_backdrop(dim: ColorRect) -> void:
	dim.create_tween().tween_property(dim, "color:a", 0.45, 0.2)
	await get_tree().create_timer(BACKDROP_WAIT).timeout
	if not is_instance_valid(dim) or dim.is_queued_for_deletion() or _busy:
		return
	_ensure_demo()
	Sfx.track(Levels.kit(world).music())
	# The new arena's first frames are slow (meshes and shaders reaching the
	# GPU): let them pass under the dim before lifting it.
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_instance_valid(dim) or dim.is_queued_for_deletion():
		return
	var lift := dim.create_tween()
	lift.tween_property(dim, "color:a", 0.0, 0.35)
	lift.tween_callback(dim.queue_free)


## The card over a locked world's trail: what opens it (beating the boss
## before it, and enough stars in all) and, once that boss is beaten but
## stars are short, a rewarded ad that opens it without them.
func _lock_card() -> Control:
	var card := Ui.card(Color(Ui.CREAM, 0.96), 40)
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.size = Vector2(460, 0)
	card.position = Vector2(-230, -230)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 2)
	var icon := Control.new()
	icon.custom_minimum_size = Vector2(0, 80)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(func() -> void: Ui.draw_icon(icon, &"lock", Vector2(icon.size.x * 0.5, 46), 88, Ui.INK))
	box.add_child(icon)
	box.add_child(Ui.label("Locked", 50, Ui.INK, 900))
	var boss: String = Levels.kit(world - 1).boss_name().capitalize()
	var need: int = Save.stars_to_open(world)
	var beaten: bool = Save.world_cleared(world - 1)
	var stars_ok: bool = Save.stars_open(world)
	var how: String = "Beat %s\nto open" % boss
	if not stars_ok:
		how = "Collect %d ★ to open" % need if beaten else "Beat %s and\ncollect %d ★ to open" % [boss, need]
	box.add_child(Ui.label(how, 32, Ui.INK_SOFT, 800))
	if not stars_ok:
		box.add_child(Ui.label("You have %d ★" % Save.total_stars(), 30, Ui.INK, 900))
	if beaten and not stars_ok:
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0, 12)
		box.add_child(gap)
		var b := Btn.make("Unlock now (ad)", &"play", Vector2(400, 100), Ui.YELLOW)
		b.font_size = 32
		b.pressed.connect(_unlock_with_ad.bind(b))
		var holder := CenterContainer.new()
		holder.add_child(b)
		box.add_child(holder)
		box.add_child(Ui.label("or replay levels for more stars", 24, Ui.INK_SOFT, 800))
	card.add_child(box)
	card.resized.connect(func() -> void: card.pivot_offset = card.size * 0.5)
	return card


## The lock card's ad button: a rewarded ad opens this world for good,
## stars or not. Says so when no ad has loaded yet.
func _unlock_with_ad(b: Btn) -> void:
	if _busy:
		return
	if not Services.has_rewarded():
		Sfx.play(&"error")
		b.text = "No ad ready yet"
		b.queue_redraw()
		return
	var w: int = world
	Services.show_rewarded("unlock_world", func(earned: bool) -> void:
		if not earned:
			return
		Save.open_with_ad(w)
		Sfx.play(&"win", 0.0)
		if screen == &"map" and world == w and not _busy:
			_show_map())


func _wiggle(c: Control) -> void:
	var tw := create_tween()
	for k in 4:
		tw.tween_property(c, "rotation", 0.06 * (1.0 if k % 2 == 0 else -1.0), 0.05)
	tw.tween_property(c, "rotation", 0.0, 0.05)


## Arrows, "World 2 / 5" and a dot per world along the bottom of the map.
func _build_world_nav(root: Control) -> void:
	var nav := Control.new()
	nav.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	nav.position = Vector2(0, -150)
	nav.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(nav)

	var pill := Ui.card(Color(Ui.CREAM, 0.94), 52)
	pill.position = Vector2(-150, 0)
	var pill_h: float = 112.0 if Levels.WORLD_COUNT <= 15 else 132.0
	pill.custom_minimum_size = Vector2(300, pill_h)
	pill.size = Vector2(300, pill_h)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override(&"separation", 0)
	box.add_child(Ui.label("World %d / %d" % [world, Levels.WORLD_COUNT], 32, Ui.INK, 900))
	# One dot per world, wrapped onto a second row when there are many.
	var rows: int = 1 if Levels.WORLD_COUNT <= 15 else 2
	var per_row: int = ceili(float(Levels.WORLD_COUNT) / rows)
	var dots := Control.new()
	dots.custom_minimum_size = Vector2(0, 24 * rows)
	dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dots.draw.connect(func() -> void:
		var gap: float = minf(34.0, 260.0 / maxf(per_row - 1, 1))
		var r: float = minf(7.0, gap * 0.32)
		for k in Levels.WORLD_COUNT:
			var row: int = floori(float(k) / per_row)
			var in_row: int = mini(per_row, Levels.WORLD_COUNT - row * per_row)
			var x0: float = dots.size.x * 0.5 - gap * (in_row - 1) * 0.5
			var c := Vector2(x0 + gap * (k % per_row), 12 + 24 * row)
			if k + 1 == world:
				dots.draw_circle(c, r + 4, Ui.INK)
				dots.draw_circle(c, r, Ui.YELLOW)
			elif Save.world_unlocked(k + 1):
				dots.draw_circle(c, r, Color(Ui.INK, 0.6))
			else:
				dots.draw_circle(c, r, Color(Ui.INK, 0.2)))
	box.add_child(dots)
	pill.add_child(box)
	nav.add_child(pill)

	for dir: int in [-1, 1]:
		var w: int = world + dir
		if w < 1 or w > Levels.WORLD_COUNT:
			continue
		var b := Btn.make("", &"left" if dir < 0 else &"right", Vector2(112, 112), Ui.YELLOW if Save.world_unlocked(w) else Ui.CREAM)
		b.position = Vector2(-150 - 18 - 112 if dir < 0 else 150 + 18, 0)
		b.pressed.connect(_browse.bind(dir))
		nav.add_child(b)


## Shows the map of the world [param dir] steps away (-1 left, 1 right),
## straight away: no fade, and the arena behind it catches up a moment
## later (see _show_map's quick switch).
func _browse(dir: int) -> void:
	var w: int = world + dir
	if w < 1 or w > Levels.WORLD_COUNT or _busy:
		return
	world = w
	_show_map(dir, true)


func _input(event: InputEvent) -> void:
	if screen != &"map" or _busy:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_LEFT, KEY_A:
				_browse(-1)
			KEY_RIGHT, KEY_D:
				_browse(1)
		return
	# A sideways swipe flips between worlds.
	if event is InputEventScreenTouch:
		if event.pressed:
			_swipe_from = event.position
		elif _swipe_from.x < INF:
			var d: Vector2 = event.position - _swipe_from
			_swipe_from = Vector2.INF
			if absf(d.x) > 140.0 and absf(d.x) > absf(d.y) * 1.4:
				_browse(-1 if d.x > 0.0 else 1)


# --- Levels -----------------------------------------------------------------

func _start_level(n: int) -> void:
	screen = &"game"
	level = clampi(n, 1, Levels.count(world))
	if not _dev and Save.last_world != world:
		Save.last_world = world
		Save.write()
	_clear_ui()
	if arena != null:
		arena.queue_free()
	arena = Arena.new()
	var tries_key: String = "%d-%d" % [world, level]
	arena.assist = int(_losses.get(tries_key, 0)) >= 2
	add_child(arena)
	arena.setup(world, level, false)
	hud = Hud.new()
	hud.arena = arena
	hud.has_next = level < Levels.count(world) or world < Levels.WORLD_COUNT
	hud.restart_requested.connect(func() -> void: _leave_level(_start_level.bind(level)))
	hud.next_requested.connect(func() -> void: _leave_level(_next_level))
	hud.map_requested.connect(func() -> void: _leave_level(_show_map))
	hud.home_requested.connect(func() -> void: _leave_level(_show_menu))
	var w: int = world
	var l: int = level
	var a: Arena = arena
	Services.level_started(w, l)
	arena.won.connect(func(stars: int, seconds: float) -> void:
		_losses.erase(tries_key)
		# A world's boss beaten for the first time (this runs before the HUD
		# records the stars): once they have landed on the card, Google Play
		# may show its review sheet.
		if l == Levels.count(w) and Save.stars_for(w, l) == 0 and not _dev:
			get_tree().create_timer(2.4).timeout.connect(func() -> void:
				if screen == &"game" and arena == a and not _busy:
					Services.maybe_ask_review())
		Services.level_won(w, l, stars, seconds, a.deaths))
	arena.lost.connect(func(reason: String) -> void:
		_losses[tries_key] = int(_losses.get(tries_key, 0)) + 1
		Services.level_lost(w, l, reason, a.elapsed))
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui.add_child(hud)


## Leaves the level for [param next]. After a finished level this is a
## natural break, where an occasional interstitial ad may play first.
func _leave_level(next: Callable) -> void:
	if _busy:
		return
	if arena != null and (arena.state == &"won" or arena.state == &"lost"):
		Services.level_break(func() -> void: _go(next))
	else:
		_go(next)


## The level after this one: the next on this world's trail, or after the
## boss the first level of the next world.
func _next_level() -> void:
	if level < Levels.count(world):
		_start_level(level + 1)
	elif world < Levels.WORLD_COUNT:
		world += 1
		# Short of stars for the next world: its map, where the lock card
		# says how many and offers the ad.
		if Save.world_unlocked(world):
			_start_level(1)
		else:
			_show_map()
	else:
		_show_map()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_GO_BACK_REQUEST:
			_back()
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT:
			if screen == &"game" and hud != null and OS.has_feature("mobile"):
				hud.open_pause()


func _back() -> void:
	match screen:
		&"game":
			if hud != null:
				if get_tree().paused:
					hud._resume()
				else:
					hud.open_pause()
		&"map":
			_go(_show_menu)
		&"menu":
			# Back closes the card on top; with none open it asks first.
			if not _close_top():
				if is_instance_valid(_menu_root) and not _menu_root.is_queued_for_deletion():
					_ask_leave(_menu_root)
				else:
					_leave()


## Back on the menu. On Android the game goes to the background, like the
## home button, and is not shut down: shutting the engine down from a running
## game crashed for some players (Crashlytics: "pthread_mutex_lock called on
## a destroyed mutex" in the engine's script clean-up).
func _leave() -> void:
	if OS.get_name() != "Android":
		get_tree().quit()
		return
	Save.write()
	var activity: Variant = null
	if Engine.has_singleton("AndroidRuntime"):
		activity = Engine.get_singleton("AndroidRuntime").getActivity()
	if activity != null:
		activity.moveTaskToBack(true)
