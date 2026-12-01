@tool
extends EditorPlugin
## Puts Google Play Games into Android exports: the plugin built from
## android/games_plugin by tools/build_games_plugin.ps1, Google's Play Games
## library, and the game's Play Games project id. The game reaches it as the
## "BoomletsGames" singleton (core/PlayGames.gd).
##
## Each Android preset has a "Play Games/App Id" option (export_presets.cfg,
## play_games/app_id). Empty: none of this goes in, and the game runs exactly
## as it did before Play Games. Anything but digits stops the export: the
## manifest then names a string the build doesn't have, so Gradle fails, and
## the reason is printed first.

var _export: AndroidExport


func _enter_tree() -> void:
	_export = AndroidExport.new()
	add_export_plugin(_export)


func _exit_tree() -> void:
	remove_export_plugin(_export)
	_export = null


class AndroidExport extends EditorExportPlugin:
	const AAR: String = "boomlets_games/bin/boomlets_games.aar"
	## Google Play Games Services v2 (same version as in
	## android/games_plugin/build.gradle).
	const PLAY_GAMES: String = "com.google.android.gms:play-services-games-v2:20.1.2"
	const OPTION: String = "play_games/app_id"
	## The id goes into the build as this string resource; Play Games reads it
	## from the manifest, where a bare number would be read as a number.
	const STRING_NAME: String = "boomlets_games_app_id"
	const STRING_FILE: String = "res://android/build/res/values/boomlets_games.xml"

	func _get_name() -> String:
		return "BoomletsGames"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_export_options(_platform: EditorExportPlatform) -> Array[Dictionary]:
		return [{
			"option": {"name": OPTION, "type": TYPE_STRING},
			"default_value": "",
		}]

	func _get_export_option_warning(_platform: EditorExportPlatform, option: String) -> String:
		if option == OPTION:
			return problem(str(get_option(OPTION)))
		return ""

	## Why [param id] can't go into a build, "" when it can (or is empty).
	static func problem(id: String) -> String:
		if id.is_empty():
			return ""
		if id != id.strip_edges():
			return "The Play Games id has spaces around it."
		if not id.is_valid_int() or id.begins_with("-") or id.begins_with("+") or id.length() < 6 or id.length() > 20:
			return "The Play Games id must be the project's number, digits only (Play Console > Play Games Services > Configuration), not \"%s\"." % id
		return ""

	func _id() -> String:
		return str(get_option(OPTION))

	func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		if not features.has("android"):
			return
		# Every export starts clean, so an id from an earlier export never
		# carries over into this one.
		if FileAccess.file_exists(STRING_FILE):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(STRING_FILE))
		var id: String = _id()
		if id.is_empty():
			print("[Play Games] No Play Games id in this preset: left out.")
			return
		var why: String = problem(id)
		if why != "":
			push_error("[Play Games] %s The build will stop (missing @string/%s)." % [why, STRING_NAME])
			return
		if not bool(get_option("gradle_build/use_gradle_build")):
			push_error("[Play Games] Needs Gradle build (Use Gradle Build) in this preset.")
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(STRING_FILE.get_base_dir()))
		var f := FileAccess.open(STRING_FILE, FileAccess.WRITE)
		if f == null:
			push_error("[Play Games] Could not write %s." % STRING_FILE)
			return
		f.store_string('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
			+ '    <string name="%s" translatable="false">%s</string>\n</resources>\n' % [STRING_NAME, id])
		f.close()
		print("[Play Games] Play Games id %s added." % id)

	func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		if _id().is_empty():
			return PackedStringArray()
		if not FileAccess.file_exists("res://addons/" + AAR):
			push_error("[Play Games] Missing res://addons/%s - run tools/build_games_plugin.ps1" % AAR)
			return PackedStringArray()
		return PackedStringArray([AAR])

	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		if _id().is_empty():
			return PackedStringArray()
		return PackedStringArray([PLAY_GAMES])

	func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		if _id().is_empty():
			return ""
		return '<meta-data android:name="com.google.android.gms.games.APP_ID" android:value="@string/%s" />' % STRING_NAME
