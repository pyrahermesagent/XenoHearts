class_name SaveCodec
## Serializes the full game state to a JSON-friendly Dictionary and back.
##
## The format is versioned so future releases can migrate old saves (a
## YouTube Playables certification requirement). Everything world-related
## is deltas-only: chunks regenerate from the seed on load.

const SAVE_VERSION := 1


static func to_dict(sim: GameSim) -> Dictionary:
	return {
		"version": SAVE_VERSION,
		# String, not number: JSON numbers are float64, which silently
		# corrupts 64-bit seeds above 2^53 on the way back in.
		"seed": str(sim.world_seed),
		"tick": sim.tick_count,
		"player": sim.player.export_state(),
		"world": sim.world.export_state(),
		"quests": sim.quests.export_state(),
	}


static func to_json(sim: GameSim) -> String:
	return JSON.stringify(to_dict(sim))


## Rebuilds a full simulation from a save dictionary.
## Returns null when the data is unusable (caller starts a fresh game).
static func from_dict(data: Dictionary) -> GameSim:
	if int(data.get("version", 0)) > SAVE_VERSION:
		push_warning("SaveCodec: save from a newer version (%s)" % data.get("version"))
	if not data.has("seed"):
		return null
	var raw_seed: Variant = data["seed"]
	var seed_value := str(raw_seed).to_int() if typeof(raw_seed) == TYPE_STRING else int(raw_seed)
	var sim := GameSim.new(seed_value)
	sim.tick_count = int(data.get("tick", 0))
	sim.world.import_state(data.get("world", {}))
	sim.player.import_state(data.get("player", {}))
	sim.quests.import_state(data.get("quests", {}))
	return sim


static func from_json(text: String) -> GameSim:
	if text.is_empty():
		return null
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return null
	return from_dict(parsed)
