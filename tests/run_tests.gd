extends SceneTree
## Headless tests for the save, the cloud copy and the achievements.
## Run (from the project folder):
##   <Godot console exe> --headless --audio-driver Dummy --path . --script res://tests/run_tests.gd
## Exits 1 when any test fails. Touches only user://tests/, never the real save.


func _initialize() -> void:
	# The cases are loaded only now, once the autoloads they rely on exist.
	var cases: RefCounted = (load("res://tests/test_cases.gd") as GDScript).new()
	for t: String in cases.TESTS:
		if cases.call(t) != true:
			cases.failed += 1
			push_error("FAIL %s: did not finish (runtime error?)" % t)
	cases.clear_dir("user://tests")
	print("Results: %d passed, %d failed" % [cases.passed, cases.failed])
	quit(1 if cases.failed > 0 else 0)
