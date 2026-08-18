class_name SaveCodec
## Serializes the full game state to a JSON-friendly Dictionary and back.
##
## The codec owns the *wiring* — which live object writes and reads which top
## level section — and nothing else. Version handling belongs entirely to
## [SaveMigrations], which is pure and therefore testable against literal old
## saves; by the time [method from_dict] touches a live object, the dictionary
## is already v2-shaped and type-safe.
##
## Two rules hold the format together:
## * World data is deltas-only. Chunks, dungeon layouts, enemies, projectiles
##   and the boss body all regenerate from the seed, so a save stays a few KB
##   no matter how far the player has walked.
## * An unreadable save starts a fresh world; it never crashes. There is no
##   try/except in GDScript, so this is bought by sanitizing in the migrator and
##   by every importer reading field-by-field with defaults.

## The format this build writes. Owned by [SaveMigrations] so exactly one file
## decides what "current" means.
const SAVE_VERSION := SaveMigrations.CURRENT_VERSION

## GameSim member holding the persisted boss ledger. Reached through
## [method Object.get] rather than named directly, so this codec still compiles
## and still saves everything else against a GameSim built without it.
const BOSS_LEDGER_MEMBER := "bosses"


static func to_dict(sim: GameSim) -> Dictionary:
	return {
		"version": SAVE_VERSION,
		# String, not number: JSON numbers are float64, which silently
		# corrupts 64-bit seeds above 2^53 on the way back in.
		"seed": str(sim.world_seed),
		"tick": sim.tick_count,
		"player": _player_dict(sim),
		"world": _world_dict(sim),
		"quests": _quests_dict(sim),
		"bosses": _bosses_dict(sim),
	}


static func to_json(sim: GameSim) -> String:
	return JSON.stringify(to_dict(sim))


## Rebuilds a full simulation from a save dictionary of any version.
## Returns null when the data is unusable (caller starts a fresh game).
static func from_dict(data: Dictionary) -> GameSim:
	var save := SaveMigrations.migrate(data)
	if save.is_empty():
		return null
	# The seed is the one field with no sane default: without the world it names
	# every delta, position and quest in the save points at nothing.
	var seed_text := str(save.get("seed", ""))
	if seed_text.is_empty():
		return null

	var sim := GameSim.new(seed_text.to_int())
	sim.tick_count = int(save.get("tick", 0))
	# World before player: the player's import clamps HP against a max that
	# depends on gear, and gear ids are validated against the loaded config,
	# neither of which may read a half-built world.
	sim.world.import_state(save.get("world", {}))
	sim.player.import_state(save.get("player", {}))
	sim.quests.import_state(save.get("quests", {}))
	_import_bosses(sim, save.get("bosses", {}))
	return sim


static func from_json(text: String) -> GameSim:
	if text.is_empty():
		return null
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return null
	return from_dict(parsed)


# --- Section writers ---------------------------------------------------------
#
# Each writer defaults any v2 key its owner has not (yet) started exporting. A
# codec that quietly omits a key writes a save the next build cannot tell apart
# from a genuinely old one, and would send it through a migration it does not
# need.

static func _player_dict(sim: GameSim) -> Dictionary:
	var state: Dictionary = sim.player.export_state()
	if not state.has("trinket"):
		state["trinket"] = ""
	if not state.has("auto_use"):
		state["auto_use"] = {}
	if not state.has("progression"):
		state["progression"] = {}
	if not state.has("relics"):
		state["relics"] = {"granted": []}
	return state


static func _world_dict(sim: GameSim) -> Dictionary:
	var state: Dictionary = sim.world.export_state()
	if not state.has("dungeons"):
		state["dungeons"] = {}
	return state


static func _quests_dict(sim: GameSim) -> Dictionary:
	var state: Dictionary = sim.quests.export_state()
	if not state.has("chains"):
		state["chains"] = {}
	return state


static func _bosses_dict(sim: GameSim) -> Dictionary:
	var ledger: Variant = sim.get(BOSS_LEDGER_MEMBER)
	if not (ledger is Object):
		return {}
	var obj := ledger as Object
	if not obj.has_method("export_state"):
		return {}
	var state: Variant = obj.call("export_state")
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = state
	return out


static func _import_bosses(sim: GameSim, state: Variant) -> void:
	var ledger: Variant = sim.get(BOSS_LEDGER_MEMBER)
	if not (ledger is Object):
		return
	var obj := ledger as Object
	if obj.has_method("import_state"):
		obj.call("import_state", state)
