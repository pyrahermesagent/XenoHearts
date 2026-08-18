class_name Balance
## Central access point for the data-driven balance configuration.
##
## Every tunable gameplay value lives in `res://data/balance.json`; nothing is
## hardcoded in game logic. This class is intentionally a plain static loader
## (not an autoload) so headless unit tests can use it without a scene tree.
##
## [method revision] increments whenever the active config changes, so caches
## built on top of it (the compiled tile table in [T], the renderer's colour
## table in [Art]) can invalidate themselves with a single integer compare
## instead of re-reading JSON.

const BALANCE_PATH := "res://data/balance.json"

static var _cache: Dictionary = {}
static var _revision := 0

static func data() -> Dictionary:
	if _cache.is_empty():
		_cache = _load(BALANCE_PATH)
		_revision += 1
	return _cache


## Monotonic counter: changes exactly when the active config changes.
static func revision() -> int:
	# Touch data() so a first-use caller gets revision 1, not 0, and every
	# derived cache is guaranteed to compile against a loaded config.
	if _cache.is_empty():
		data()
	return _revision


## Replace the active config (used by tests to probe edge cases).
static func override_for_tests(cfg: Dictionary) -> void:
	_cache = cfg
	_revision += 1


static func reset() -> void:
	_cache = {}
	_revision += 1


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


static func array_section(key: String) -> Array:
	return data().get(key, [])


static func tick_seconds() -> float:
	return float(section("tick").get("seconds_per_tick", 0.7))


static func autosave_every_ticks() -> int:
	return int(section("tick").get("autosave_every_ticks", 50))


static func player() -> Dictionary:
	return section("player")


static func world() -> Dictionary:
	return section("world")


## Ordered decoration rules applied to bare grass during chunk generation.
static func decor() -> Array:
	return world().get("decor", [])


static func tiles() -> Dictionary:
	return section("tiles")


## Depth bands inside a dark area, index 0 = rim .. 3 = heart.
static func dark_tiers() -> Array:
	return array_section("dark_tiers")


static func dungeons() -> Dictionary:
	return section("dungeons")


## Per-tier dungeon configuration; `tier` is 1-based, clamped into range.
static func dungeon_tier(tier: int) -> Dictionary:
	var per_tier: Array = dungeons().get("per_tier", [])
	if per_tier.is_empty():
		return {}
	return per_tier[clampi(tier - 1, 0, per_tier.size() - 1)]


static func enemy(type: String) -> Dictionary:
	return section("enemies").get(type, {})


static func enemies() -> Dictionary:
	return section("enemies")


static func spawning() -> Dictionary:
	return section("spawning")


## Weight table for one spawn context (dark_rim .. dungeon_deep).
static func spawn_table(id: String) -> Dictionary:
	return section("spawn_tables").get(id, {})


static func bosses() -> Dictionary:
	return section("bosses")


static func boss(type: String) -> Dictionary:
	return bosses().get(type, {})


static func boss_arena() -> Dictionary:
	return section("boss_arena")


static func items() -> Dictionary:
	return section("items")


static func item(id: String) -> Dictionary:
	return items().get(id, {})


static func item_name(id: String) -> String:
	return str(items().get(id, {}).get("name", id.capitalize()))


static func item_kind(id: String) -> String:
	return str(items().get(id, {}).get("kind", "resource"))


static func item_tier(id: String) -> int:
	return int(items().get(id, {}).get("tier", 0))


static func weapons() -> Dictionary:
	return section("weapons")


static func armors() -> Dictionary:
	return section("armors")


static func tools() -> Dictionary:
	return section("tools")


static func consumables() -> Dictionary:
	return section("consumables")


## Fixed evaluation order for auto-triggered consumables.
static func consumable_order() -> Array:
	return consumables().get("consumable_order", [])


static func patterns() -> Dictionary:
	return section("patterns")


static func pattern_flags(name: String) -> Dictionary:
	return patterns().get(name, {})


static func recipes() -> Dictionary:
	return section("recipes")


static func loot_tables() -> Dictionary:
	return section("loot_tables")


static func loot_table(id: String) -> Dictionary:
	return loot_tables().get(id, {})


## Legacy accessor: the shallow-darkness chest table, kept so the original
## call site (and its tests) keep working after loot tables were generalised.
static func chest_loot() -> Array:
	return loot_table("chest_rim").get("entries", [])


static func trades() -> Array:
	return array_section("trades")


static func quests() -> Dictionary:
	return section("quests")


static func leveling() -> Dictionary:
	return section("leveling")


static func xp() -> Dictionary:
	return section("xp")


static func threat() -> Dictionary:
	return section("threat")


static func death() -> Dictionary:
	return section("death")


static func talents() -> Dictionary:
	return section("talents")


## Unique (non-craftable) trinket definitions, keyed by item id.
static func uniques() -> Dictionary:
	return section("uniques")


static func relic_rules() -> Dictionary:
	return section("relic_rules")


static func ui() -> Dictionary:
	return section("ui")
