class_name HexWorld
extends RefCounted
## Runtime world state: lazily generated chunks + player-made modifications.
##
## The immutable procedural layer lives in [WorldGen]; this class overlays
## per-chunk deltas (mined trees/ores, opened chests, broken crystals) and
## resolves the current tile at any coordinate. Deltas are the only world
## state that needs saving — chunks regenerate from the seed.

## Emitted whenever a tile changes, so renderers can redraw one chunk.
signal tile_changed(pos: Vector2i, chunk: Vector2i)
## Emitted when a darkness crystal is broken and its dark area lifts.
signal dark_area_removed(area_id: String)

var gen: WorldGen
var world_seed: int

## "cx,cy" -> { "t": { "idx": tile_int }, "y": { "idx": remaining_yield } }
## String keys throughout so the structure is directly JSON-serializable.
var deltas: Dictionary = {}
## area_id -> true; crystals the player has broken.
var broken_crystals: Dictionary = {}

var _chunks: Dictionary = {}
var _chunk_villagers: Dictionary = {}
var _villager_by_pos: Dictionary = {}
var _chunk_size: int


func _init(seed_value: int) -> void:
	world_seed = seed_value
	gen = WorldGen.new(seed_value)
	_chunk_size = gen.chunk_size()


# --- Coordinates -------------------------------------------------------------

func chunk_of(pos: Vector2i) -> Vector2i:
	return Vector2i(
		WorldGen._floor_div(pos.x, _chunk_size),
		WorldGen._floor_div(pos.y, _chunk_size))


func local_index(pos: Vector2i) -> int:
	return posmod(pos.y, _chunk_size) * _chunk_size + posmod(pos.x, _chunk_size)


static func chunk_key(chunk: Vector2i) -> String:
	return "%d,%d" % [chunk.x, chunk.y]


# --- Chunk access ------------------------------------------------------------

func ensure_chunk(chunk: Vector2i) -> void:
	if _chunks.has(chunk):
		return
	var data := gen.generate_chunk(chunk)
	_chunks[chunk] = data["tiles"]
	_chunk_villagers[chunk] = data["villagers"]
	for villager in data["villagers"]:
		_villager_by_pos[villager["pos"]] = villager["id"]


## Raw generated tile without deltas (used by renderers for the base pass).
func generated_tile(pos: Vector2i) -> int:
	var chunk := chunk_of(pos)
	ensure_chunk(chunk)
	return _chunks[chunk][local_index(pos)]


## Current tile including player modifications.
func get_tile(pos: Vector2i) -> int:
	var chunk := chunk_of(pos)
	ensure_chunk(chunk)
	var key := chunk_key(chunk)
	if deltas.has(key):
		var t: Dictionary = deltas[key].get("t", {})
		var idx_key := str(local_index(pos))
		if t.has(idx_key):
			return int(t[idx_key])
	return _chunks[chunk][local_index(pos)]


func set_tile(pos: Vector2i, tile: int) -> void:
	var chunk := chunk_of(pos)
	ensure_chunk(chunk)
	var key := chunk_key(chunk)
	if not deltas.has(key):
		deltas[key] = {}
	if not deltas[key].has("t"):
		deltas[key]["t"] = {}
	deltas[key]["t"][str(local_index(pos))] = tile
	tile_changed.emit(pos, chunk)


func is_walkable(pos: Vector2i) -> bool:
	return T.is_walkable_tile(get_tile(pos)) and not _villager_by_pos.has(pos)


# --- Resource yields (trees / ores are mined over several bumps) -------------

func remaining_yield(pos: Vector2i, default_yield: int) -> int:
	var key := chunk_key(chunk_of(pos))
	if deltas.has(key):
		var y: Dictionary = deltas[key].get("y", {})
		var idx_key := str(local_index(pos))
		if y.has(idx_key):
			return int(y[idx_key])
	return default_yield


func set_remaining_yield(pos: Vector2i, remaining: int) -> void:
	var key := chunk_key(chunk_of(pos))
	if not deltas.has(key):
		deltas[key] = {}
	if not deltas[key].has("y"):
		deltas[key]["y"] = {}
	deltas[key]["y"][str(local_index(pos))] = remaining


func clear_remaining_yield(pos: Vector2i) -> void:
	var key := chunk_key(chunk_of(pos))
	if deltas.has(key) and deltas[key].has("y"):
		deltas[key]["y"].erase(str(local_index(pos)))
		if deltas[key]["y"].is_empty():
			deltas[key].erase("y")


# --- Villagers ---------------------------------------------------------------

## Villager id standing on `pos`, or "" if none. Chunks are generated on
## demand, so this is safe to call for any coordinate.
func villager_at(pos: Vector2i) -> String:
	ensure_chunk(chunk_of(pos))
	return _villager_by_pos.get(pos, "")


func villagers_in_chunk(chunk: Vector2i) -> Array:
	ensure_chunk(chunk)
	return _chunk_villagers.get(chunk, [])


# --- Dark areas --------------------------------------------------------------

func is_area_active(area_id: String) -> bool:
	return not broken_crystals.has(area_id)


func active_dark_areas_near(pos: Vector2i, extra: int = 0) -> Array:
	var out: Array = []
	for area in gen.dark_areas_near(pos, extra):
		if is_area_active(area.id):
			out.append(area)
	return out


func is_dark(pos: Vector2i) -> bool:
	for area in gen.dark_areas_near(pos):
		if area.contains(pos) and is_area_active(area.id):
			return true
	return false


## Breaks the crystal at `pos`. Returns the removed area's id, or "" if no
## active crystal is there.
func break_crystal(pos: Vector2i) -> String:
	for area in gen.dark_areas_near(pos):
		if area.crystal_pos == pos and is_area_active(area.id):
			broken_crystals[area.id] = true
			set_tile(pos, T.Tile.GRASS)
			dark_area_removed.emit(area.id)
			return area.id
	return ""


# --- Persistence -------------------------------------------------------------

func export_state() -> Dictionary:
	return {
		"seed": str(world_seed),
		"deltas": deltas.duplicate(true),
		"broken": broken_crystals.keys(),
	}


func import_state(state: Dictionary) -> void:
	deltas = {}
	var raw_deltas: Dictionary = state.get("deltas", {})
	for key: String in raw_deltas:
		var entry: Dictionary = raw_deltas[key]
		var clean := {}
		if entry.has("t"):
			var t := {}
			for idx: String in entry["t"]:
				t[idx] = int(entry["t"][idx])
			clean["t"] = t
		if entry.has("y"):
			var y := {}
			for idx: String in entry["y"]:
				y[idx] = int(entry["y"][idx])
			clean["y"] = y
		deltas[key] = clean
	broken_crystals = {}
	for id in state.get("broken", []):
		broken_crystals[str(id)] = true
