extends RefCounted
## A stand-in for the Android plugin "BoomletsGames" (android/games_plugin):
## the same calls and signals, no Google. It answers nothing by itself; a
## test records the calls and fires the answers it wants, in the order it
## wants (tests/test_cases.gd).

signal signed_in(ok: bool, name: String)
signal loaded(ok: bool, code: String)
signal saved(ok: bool, changed: bool, code: String)
signal show_failed(what: String)
signal deleted(ok: bool)

## Every call, oldest first: ["load"], ["save", code, about, expect],
## ["unlock", "id1,id2"], ...
var calls: Array = []
var signed: bool = false
var player: String = ""


func isReady() -> bool:
	return true


func isSignedIn() -> bool:
	return signed


func playerName() -> String:
	return player


func start() -> void:
	calls.append(["start"])


func signIn() -> void:
	calls.append(["signIn"])


func showAchievements() -> void:
	calls.append(["show"])


func unlock(csv: String) -> void:
	calls.append(["unlock", csv])


func reveal(csv: String) -> void:
	calls.append(["reveal", csv])


func cloudLoad() -> void:
	calls.append(["load"])


func cloudSave(code: String, about: String, expect: String) -> void:
	calls.append(["save", code, about, expect])


func cloudDelete() -> void:
	calls.append(["delete"])


## Signs in as [param name] the way Play Games answers start() or signIn().
func sign_in_as(name: String) -> void:
	signed = true
	player = name
	signed_in.emit(true, name)


## The calls named [param what] so far.
func of(what: String) -> Array:
	return calls.filter(func(c: Array) -> bool: return c[0] == what)
