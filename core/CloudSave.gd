class_name CloudSave
extends RefCounted
## The progress that Google Play Games keeps in the cloud, and how two copies
## of it come together. Pure functions with no files and no network
## (tests/test_cloud_save.gd); core/PlayGames.gd does the talking.
##
## Only progress travels: best stars and times per level, and the worlds
## opened with an ad. Settings, consent, reminders, review counters and the
## admin explore mode (and the wins made in it) stay on the phone.
##
## Two copies are merged level by level, never one replacing the other: the
## higher stars and the faster time win, and an ad-opened world stays open.
## So a phone never loses progress to the cloud, and the cloud never loses
## progress to a phone.
##
## The cloud copy is one line of text, "BL1.<base64url JSON>.<check>". The
## check (FNV-1a of the rest) spots a damaged copy, and every write names the
## check of the copy this phone last saw, so a copy another phone wrote in
## between is merged in instead of written over.

## The code's prefix. A later format would be "BL2", which this version
## leaves alone instead of writing over (the player needs the update).
const PREFIX: String = "BL1"
## The progress format inside the code.
const FORMAT: int = 1
const _KEY := "^[1-9][0-9]{0,2}-[1-9][0-9]{0,1}$"

static var _key_re: RegEx = null


## Whether [param k] is a level key like "3-6".
static func is_level_key(k: Variant) -> bool:
	if typeof(k) != TYPE_STRING:
		return false
	if _key_re == null:
		_key_re = RegEx.create_from_string(_KEY)
	return _key_re.search(k) != null


static func _number(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT


## Best stars per level as whole numbers 1 to 3 (JSON reads every number as
## a float); anything else is dropped.
static func clean_stars(v: Variant) -> Dictionary:
	var out: Dictionary = {}
	if not v is Dictionary:
		return out
	for k: Variant in v:
		var n: Variant = v[k]
		if is_level_key(k) and _number(n) and int(n) >= 1:
			out[k] = mini(int(n), 3)
	return out


## Best times per level in seconds. Rounded to hundredths for the cloud
## ([param snap]), so the same time always reads the same in a code.
static func clean_times(v: Variant, snap: bool = true) -> Dictionary:
	var out: Dictionary = {}
	if not v is Dictionary:
		return out
	for k: Variant in v:
		var t: Variant = v[k]
		if is_level_key(k) and _number(t) and float(t) > 0.0 and float(t) < 100000.0:
			out[k] = roundf(float(t) * 100.0) / 100.0 if snap else float(t)
	return out


## Worlds opened with a rewarded ad: "3" -> true.
static func clean_opened(v: Variant) -> Dictionary:
	var out: Dictionary = {}
	if not v is Dictionary:
		return out
	for k: Variant in v:
		if typeof(k) == TYPE_STRING and (k as String).is_valid_int() and int(k) >= 2 and bool(v[k]):
			out[str(int(k))] = true
	return out


## A clean copy of the progress, the shape every function here takes.
static func progress(stars: Variant, best_time: Variant, ad_opened: Variant) -> Dictionary:
	return {"stars": clean_stars(stars), "best_time": clean_times(best_time), "ad_opened": clean_opened(ad_opened)}


static func empty() -> Dictionary:
	return progress({}, {}, {})


static func is_empty(p: Dictionary) -> bool:
	return (p.stars as Dictionary).is_empty() and (p.ad_opened as Dictionary).is_empty()


static func total_stars(p: Dictionary) -> int:
	var total: int = 0
	for v: Variant in (p.stars as Dictionary).values():
		total += int(v)
	return total


static func levels_cleared(p: Dictionary) -> int:
	return (p.stars as Dictionary).size()


static func _json(p: Dictionary) -> String:
	return JSON.stringify({"f": FORMAT, "stars": p.stars, "best_time": p.best_time, "ad_opened": p.ad_opened}, "", true)


## Whether two copies hold the same progress.
static func same(a: Dictionary, b: Dictionary) -> bool:
	return _json(a) == _json(b)


## Both copies level by level: the higher stars, the faster time, and every
## ad-opened world. Never loses anything either copy has.
static func merge(a: Dictionary, b: Dictionary) -> Dictionary:
	var stars: Dictionary = (a.stars as Dictionary).duplicate()
	for k: String in b.stars:
		stars[k] = maxi(int(stars.get(k, 0)), int(b.stars[k]))
	var times: Dictionary = (a.best_time as Dictionary).duplicate()
	for k: String in b.best_time:
		times[k] = minf(float(times.get(k, INF)), float(b.best_time[k]))
	var opened: Dictionary = (a.ad_opened as Dictionary).duplicate()
	opened.merge(b.ad_opened)
	return progress(stars, times, opened)


# --- The code ----------------------------------------------------------------

## 32-bit FNV-1a of the text's UTF-8 bytes, as 8 hex digits.
static func fnv1a(text: String) -> String:
	var h: int = 0x811c9dc5
	for b: int in text.to_utf8_buffer():
		h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
	return "%08x" % h


## The check a code ends with, "" for no code.
static func sum_of(code: String) -> String:
	var text: String = code.strip_edges()
	var dot: int = text.rfind(".")
	return "" if text.is_empty() or dot < 0 else text.substr(dot + 1)


static func encode(p: Dictionary) -> String:
	var body: String = Marshalls.utf8_to_base64(_json(p)).replace("+", "-").replace("/", "_").replace("=", "")
	return "%s.%s.%s" % [PREFIX, body, fnv1a(PREFIX + "." + body)]


## Reads a code: {"ok": true, "progress": ...}, or {"ok": false, "reason": ...}
## with reason "empty", "damaged" (not a code, or the check fails) or
## "newer" (a later game version's format, never written over).
static func decode(code: String) -> Dictionary:
	var text: String = code.strip_edges()
	if text.is_empty():
		return {"ok": false, "reason": "empty"}
	var parts: PackedStringArray = text.split(".")
	if parts.size() != 3:
		return {"ok": false, "reason": "damaged"}
	if parts[0] != PREFIX:
		var later: bool = parts[0].begins_with("BL") and parts[0].substr(2).is_valid_int() and int(parts[0].substr(2)) > 1
		return {"ok": false, "reason": "newer" if later else "damaged"}
	if fnv1a(parts[0] + "." + parts[1]) != parts[2]:
		return {"ok": false, "reason": "damaged"}
	var b64: String = parts[1].replace("-", "+").replace("_", "/")
	b64 += "=".repeat((4 - b64.length() % 4) % 4)
	var parsed: Variant = JSON.parse_string(Marshalls.base64_to_utf8(b64))
	if not parsed is Dictionary or not _number((parsed as Dictionary).get("f")):
		return {"ok": false, "reason": "damaged"}
	var d: Dictionary = parsed
	if int(d.f) > FORMAT:
		return {"ok": false, "reason": "newer"}
	return {"ok": true, "progress": progress(d.get("stars"), d.get("best_time"), d.get("ad_opened"))}


# --- Deciding -----------------------------------------------------------------

## What to do with the copy found in the cloud ([param code], "" for none)
## against this phone's progress. Returns:
##   "action"   "write": send "merged" up (over the copy whose check is "sum");
##              "none":  the cloud already holds all of it;
##              "hold":  write nothing (a later game version's copy).
##   "merged"   the progress this phone should now have;
##   "brought"  true when the cloud added progress this phone didn't have;
##   "reason"   why ("new", "damaged", "newer", "merged").
static func plan(local: Dictionary, code: String) -> Dictionary:
	var sum: String = sum_of(code)
	if code.strip_edges().is_empty():
		return {"action": "write", "merged": local, "brought": false, "sum": "", "reason": "new"}
	var found: Dictionary = decode(code)
	if not found.ok:
		if found.reason == "newer":
			return {"action": "hold", "merged": local, "brought": false, "sum": sum, "reason": "newer"}
		return {"action": "write", "merged": local, "brought": false, "sum": sum, "reason": "damaged"}
	var cloud: Dictionary = found.progress
	var merged: Dictionary = merge(local, cloud)
	return {
		"action": "none" if same(merged, cloud) else "write",
		"merged": merged,
		"brought": not same(merged, local),
		"sum": sum,
		"reason": "merged",
	}
