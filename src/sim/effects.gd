class_name Effects
extends RefCounted
## Timed player buffs and debuffs, counted in ticks.
##
## Everything here is short-lived (a torch burns for 120 ticks, a heartseed's
## immunity for 3) and therefore deliberately **not persisted**: a save that
## restored a half-burnt torch would have to version the effect table forever,
## and losing one on a reload costs the player almost nothing.
##
## Expiry runs at a fixed point early in the tick pipeline so a "1 tick" effect
## is always worth exactly one full tick of gameplay, never zero.

signal effect_started(key: String, ticks: int)
signal effect_ended(key: String)

## key -> { "value": Variant, "until": int_tick }
var _active: Dictionary = {}


## Starts (or refreshes) an effect for `ticks` ticks from `now`.
## Refreshing takes the LATER expiry and the newer value, so drinking a second
## torch never shortens the first.
func apply(key: String, value: Variant, ticks: int, now: int) -> void:
	if ticks <= 0:
		return
	var until := now + ticks
	if _active.has(key):
		until = maxi(until, int(_active[key]["until"]))
	_active[key] = {"value": value, "until": until}
	effect_started.emit(key, until - now)


func has(key: String) -> bool:
	return _active.has(key)


func value(key: String, default_value: Variant = 0) -> Variant:
	if not _active.has(key):
		return default_value
	return _active[key]["value"]


func int_value(key: String, default_value: int = 0) -> int:
	return int(value(key, default_value))


func float_value(key: String, default_value: float = 0.0) -> float:
	return float(value(key, default_value))


## Ticks remaining, or 0 when inactive (drives HUD countdown pips).
func remaining(key: String, now: int) -> int:
	if not _active.has(key):
		return 0
	return maxi(0, int(_active[key]["until"]) - now)


func cancel(key: String) -> void:
	if _active.erase(key):
		effect_ended.emit(key)


func clear() -> void:
	for key in _active.keys():
		effect_ended.emit(str(key))
	_active.clear()


## Drops every effect whose expiry tick has passed. Called once per tick.
func tick(now: int) -> void:
	if _active.is_empty():
		return
	var expired: PackedStringArray = []
	for key: String in _active:
		if int(_active[key]["until"]) <= now:
			expired.append(key)
	for key in expired:
		_active.erase(key)
		effect_ended.emit(key)


func active_keys() -> Array:
	return _active.keys()
