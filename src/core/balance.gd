class_name Balance
## Central access point for the data-driven balance configuration.
##
## Every tunable gameplay value lives in `res://data/balance.json`; nothing is
## hardcoded in game logic. This class is intentionally a plain static loader
## (not an autoload) so headless unit tests can use it without a scene tree.

const BALANCE_PATH := "res://data/balance.json"

static var _cache: Dictionary = {}

static func data() -> Dictionary:
	if _cache.is_empty():
		_cache = _load(BALANCE_PATH)
	return _cache


## Replace the active config (used by tests to probe edge cases).
static func override_for_tests(cfg: Dictionary) -> void:
	_cache = cfg


static func reset() -> void:
	_cache = {}


static func _load(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Balance: cannot open %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Balance: %s is not a JSON object" % path)
		return {}
	return parsed


# --- Convenience getters (typed, with safe defaults) -------------------------

static func section(key: String) -> Dictionary:
	return data().get(key, {})


static func tick_seconds() -> float:
	return float(section("tick").get("seconds_per_tick", 0.7))


static func autosave_every_ticks() -> int:
	return int(section("tick").get("autosave_every_ticks", 50))


static func player() -> Dictionary:
	return section("player")


static func world() -> Dictionary:
	return section("world")


static func enemy(type: String) -> Dictionary:
	return section("enemies").get(type, {})


static func spawning() -> Dictionary:
	return section("spawning")


static func items() -> Dictionary:
	return section("items")


static func item_name(id: String) -> String:
	return str(items().get(id, {}).get("name", id.capitalize()))


static func item_kind(id: String) -> String:
	return str(items().get(id, {}).get("kind", "resource"))


static func weapons() -> Dictionary:
	return section("weapons")


static func armors() -> Dictionary:
	return section("armors")


static func recipes() -> Dictionary:
	return section("recipes")


static func chest_loot() -> Array:
	return data().get("chest_loot", [])


static func trades() -> Array:
	return data().get("trades", [])


static func quests() -> Dictionary:
	return section("quests")


static func ui() -> Dictionary:
	return section("ui")
