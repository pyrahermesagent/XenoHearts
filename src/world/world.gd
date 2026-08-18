class_name HexWorld
extends RefCounted
## Runtime world state: lazily generated chunks + player-made modifications.
##
## The immutable procedural layer lives in [WorldGen]; this class overlays
## per-chunk deltas (mined nodes, opened chests, broken crystals, revealed
## secrets, unlocked gates) and resolves the current tile at any coordinate.
## Deltas are the only world state that needs saving — chunks regenerate from
## the seed.
##
## It is also where the sim asks spatial questions it should not have to answer
## itself: how deep in the darkness is this hex, which dungeon is it in, is it
## past a gate, how dangerous is it.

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
## area_id -> how many of its chests the player has already opened.
var opened_chests: Dictionary = {}
## dungeon_id -> { "keys": int }  (gates and secrets live in the tile deltas)
var dungeon_state: Dictionary = {}

var _chunks: Dictionary = {}
var _chunk_villagers: Dictionary = {}
var _villager_by_pos: Dictionary = {}
var _villager_roles: Dictionary = {}
var _chunk_size: int
## Memoised threat rank per hex; cleared when a dark area lifts.
var _threat_cache: Dictionary = {}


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
		_villager_roles[villager["id"]] = str(villager.get("role", "villager"))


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


## What a depleted resource node leaves behind: bare ground outdoors, the
## surrounding floor inside a dungeon (a grass tile in a crypt reads as a bug).
func ground_under(pos: Vector2i) -> int:
	if dungeon_at(pos) != null and is_inside_dungeon(pos):
		var layout: Variant = _layout_at(pos)
		if layout != null and layout.is_in_boss_room(pos):
			return T.Tile.ROOM_FLOOR
		return T.Tile.DUNGEON_FLOOR
	return T.Tile.GRASS


# --- Resource yields (nodes are mined over several bumps) --------------------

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


func villager_role(villager_id: String) -> String:
	return str(_villager_roles.get(villager_id, "villager"))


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
	return dark_tier_at(pos) >= 0


## Depth band of a hex: -1 in daylight, 0 (rim) .. 3 (heart) inside darkness.
## When two areas could ever overlap the deeper band wins, so the player is
## never told they are safer than they are.
##
## A dungeon interior is unconditionally dark, at a fixed band, whether or not
## any dark area reaches it. A lit maze would read as an outdoor ruin, the veil
## would never close in, and the creatures that live down there would have no
## reason to be there.
func dark_tier_at(pos: Vector2i) -> int:
	var best := -1
	for area in gen.dark_areas_near(pos):
		if not is_area_active(area.id):
			continue
		var dist := Hex.distance(pos, area.center)
		if dist > area.radius:
			continue
		best = maxi(best, DarkTier.tier_for(dist, area.radius))
	if is_inside_dungeon(pos):
		best = maxi(best, int(Balance.world().get("dungeon_dark_tier", 2)))
	return best


func active_area_containing(pos: Vector2i):
	for area in gen.dark_areas_near(pos):
		if is_area_active(area.id) and area.contains(pos):
			return area
	return null


## Breaks the crystal at `pos`. Returns { "area_id", "unopened" } or {} when
## there is no active crystal there.
func break_crystal(pos: Vector2i) -> Dictionary:
	for area in gen.dark_areas_near(pos):
		if area.crystal_pos != pos or not is_area_active(area.id):
			continue
		var unopened := 0
		if bool(Balance.world().get("dark_break_clears_chests", true)):
			unopened = maxi(0, chest_count_in(area) - int(opened_chests.get(area.id, 0)))
		broken_crystals[area.id] = true
		_threat_cache.clear()
		set_tile(pos, T.Tile.GRASS)
		dark_area_removed.emit(area.id)
		return {"area_id": area.id, "unopened": unopened}
	return {}


## How many treasure chests this area was generated with.
##
## Computed from the pure decoration functions rather than by materialising the
## chunks: a radius-52 area is 8 269 tiles, and generating the ~35 chunks that
## covers would be a visible hitch. This is the same arithmetic generation uses,
## so the count is exact.
func chest_count_in(area) -> int:
	var total := 0
	for pos in Hex.ring_area(area.center, area.radius):
		if gen.would_place_chest(pos, area):
			total += 1
	return total


func note_chest_opened(pos: Vector2i) -> void:
	var area = active_area_containing(pos)
	if area != null:
		opened_chests[area.id] = int(opened_chests.get(area.id, 0)) + 1


# --- Dungeons ----------------------------------------------------------------

## The dungeon whose footprint covers `pos`, or null.
func dungeon_at(pos: Vector2i):
	for site in gen.dungeons_near_rect(pos.x, pos.y, 1, 1):
		if site.contains(pos):
			return site
	return null


func _layout_at(pos: Vector2i):
	var site = dungeon_at(pos)
	if site == null:
		return null
	return gen.dungeon_layout(site)


func is_inside_dungeon(pos: Vector2i) -> bool:
	var layout = _layout_at(pos)
	return layout != null and layout.tile_at(pos) >= 0


func is_in_secret_room(pos: Vector2i) -> bool:
	var layout = _layout_at(pos)
	return layout != null and layout.is_in_secret_room(pos) >= 0


func is_in_boss_arena(pos: Vector2i) -> bool:
	var layout = _layout_at(pos)
	return layout != null and layout.is_in_boss_room(pos)


func is_past_first_gate(pos: Vector2i) -> bool:
	var layout = _layout_at(pos)
	return layout != null and layout.is_past_first_gate(pos)


func dungeon_keys_taken(dungeon_id: String) -> int:
	return int(dungeon_state.get(dungeon_id, {}).get("keys", 0))


func note_key_taken(dungeon_id: String) -> void:
	if not dungeon_state.has(dungeon_id):
		dungeon_state[dungeon_id] = {}
	dungeon_state[dungeon_id]["keys"] = dungeon_keys_taken(dungeon_id) + 1


# --- Threat ------------------------------------------------------------------

## Threat rank of a hex, memoised because the spawn director and every XP award
## ask for it, and the answer only changes when a dark area lifts.
func threat_rank_at(pos: Vector2i) -> int:
	if _threat_cache.has(pos):
		return int(_threat_cache[pos])
	var site = dungeon_at(pos)
	var dungeon_tier := 0
	var in_arena := false
	if site != null and is_inside_dungeon(pos):
		dungeon_tier = site.tier
		in_arena = is_in_boss_arena(pos)
	var rank := Threat.rank(Hex.distance(pos, Vector2i.ZERO), dark_tier_at(pos),
		dungeon_tier, in_arena)
	# Bounded: an infinite world would otherwise grow this map forever.
	if _threat_cache.size() > 4096:
		_threat_cache.clear()
	_threat_cache[pos] = rank
	return rank


# --- Persistence -------------------------------------------------------------

func export_state() -> Dictionary:
	return {
		"seed": str(world_seed),
		"deltas": deltas.duplicate(true),
		"broken": broken_crystals.keys(),
		"opened": opened_chests.duplicate(),
		"dungeons": dungeon_state.duplicate(true),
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
	opened_chests = {}
	var raw_opened: Dictionary = state.get("opened", {})
	for id in raw_opened:
		opened_chests[str(id)] = int(raw_opened[id])
	dungeon_state = {}
	var raw_dungeons: Dictionary = state.get("dungeons", {})
	for id in raw_dungeons:
		dungeon_state[str(id)] = raw_dungeons[id]
	_threat_cache.clear()
