class_name WorldGen
extends RefCounted
## Deterministic, infinite, chunked world generation.
##
## Everything is derived from a single integer seed. Terrain comes from
## fractal noise; discrete features (villages, dark areas) are placed on
## sparse "feature cells" using pure integer hashes (see [Det]), so any
## chunk can be generated in isolation, in any order, with identical results.
##
## Layer order per tile:
##   1. base terrain from elevation noise  (water / grass / hill)
##   2. village carving + building/path tiles
##   3. dark-area crystal carving + crystal tile
##   4. spawn-safety clearing around the origin
##   5. decorations (chests / ores / trees) on remaining grass

const SALT_VILLAGE_EXIST := 101
const SALT_VILLAGE_POS_Q := 102
const SALT_VILLAGE_POS_R := 103
const SALT_VILLAGE_BUILDING := 104
const SALT_VILLAGE_BUILDING_EXT := 105
const SALT_VILLAGE_SPOKE := 106
const SALT_VILLAGE_SPOKE_LEN := 107
const SALT_VILLAGER_COUNT := 108
const SALT_VILLAGER_SLOT := 109
const SALT_DARK_EXIST := 201
const SALT_DARK_POS_Q := 202
const SALT_DARK_POS_R := 203
const SALT_DARK_RADIUS := 204
const SALT_DECOR_CHEST := 301
const SALT_DECOR_ORE := 302
const SALT_DECOR_TREE := 303

const ORIGIN := Vector2i.ZERO


class Village:
	var cell: Vector2i
	var center: Vector2i
	var radius: int
	## Vector2i -> T.Tile overrides (BUILDING / PATH).
	var tiles: Dictionary = {}
	## Array of { "id": String, "pos": Vector2i }
	var villagers: Array = []


class DarkArea:
	var id: String
	var cell: Vector2i
	var center: Vector2i
	var radius: int
	var crystal_pos: Vector2i

	func contains(pos: Vector2i) -> bool:
		return Hex.distance(pos, center) <= radius


var world_seed: int
var _noise: FastNoiseLite
var _village_cache: Dictionary = {}
var _dark_cache: Dictionary = {}

# Cached config values (world gen is the hottest generation path).
var _cfg: Dictionary
var _chunk_size: int
var _village_cell_tiles: int
var _dark_cell_tiles: int


func _init(seed_value: int) -> void:
	world_seed = seed_value
	_cfg = Balance.world()
	_chunk_size = int(_cfg.get("chunk_size", 16))
	_village_cell_tiles = int(_cfg.get("village_cell_chunks", 4)) * _chunk_size
	_dark_cell_tiles = int(_cfg.get("dark_cell_chunks", 3)) * _chunk_size

	_noise = FastNoiseLite.new()
	_noise.seed = int(seed_value & 0x7FFFFFFF)
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise.fractal_octaves = int(_cfg.get("elevation_octaves", 3))
	_noise.frequency = float(_cfg.get("elevation_frequency", 0.045))


func chunk_size() -> int:
	return _chunk_size


# --- Base terrain ------------------------------------------------------------

func elevation(pos: Vector2i) -> float:
	# Sample in hex-plane space so the noise is not sheared by axial coords.
	var p := Hex.to_pixel(pos, 1.0)
	return _noise.get_noise_2d(p.x, p.y)


func base_tile(pos: Vector2i) -> int:
	var e := elevation(pos)
	if e < float(_cfg.get("water_threshold", -0.34)):
		return T.Tile.WATER
	if e > float(_cfg.get("hill_threshold", 0.42)):
		return T.Tile.HILL
	return T.Tile.GRASS


# --- Villages ----------------------------------------------------------------

func village_at_cell(cell: Vector2i) -> Village:
	if _village_cache.has(cell):
		return _village_cache[cell]
	var village := _build_village(cell)
	_village_cache[cell] = village
	return village


func _build_village(cell: Vector2i) -> Village:
	if not Det.chance(world_seed, [cell.x, cell.y], SALT_VILLAGE_EXIST,
			float(_cfg.get("village_chance", 0.55))):
		return null
	var margin := int(_cfg.get("village_margin_tiles", 10))
	var span := _village_cell_tiles - margin * 2
	if span <= 0:
		return null
	var center := Vector2i(
		cell.x * _village_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], SALT_VILLAGE_POS_Q, 0, span - 1),
		cell.y * _village_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], SALT_VILLAGE_POS_R, 0, span - 1),
	)
	var radius := int(_cfg.get("village_radius", 5))
	# Villages need dry land at the center and must not collide with the
	# protected spawn clearing around the origin.
	if base_tile(center) == T.Tile.WATER:
		return null
	var safe := int(_cfg.get("spawn_safe_radius", 3))
	if Hex.distance(center, ORIGIN) <= radius + safe + 1:
		return null

	var village := Village.new()
	village.cell = cell
	village.center = center
	village.radius = radius

	# Central plaza: the center and its ring become path tiles.
	village.tiles[center] = T.Tile.PATH
	for dir in 6:
		village.tiles[Hex.neighbor(center, dir)] = T.Tile.PATH

	# Buildings sit on the distance-2 ring "corners", one per direction.
	for dir in 6:
		if not Det.chance(world_seed, [cell.x, cell.y, dir], SALT_VILLAGE_BUILDING,
				float(_cfg.get("village_building_chance", 0.72))):
			continue
		var b := center + Hex.DIRS[dir] * 2
		village.tiles[b] = T.Tile.BUILDING
		if Det.chance(world_seed, [cell.x, cell.y, dir], SALT_VILLAGE_BUILDING_EXT,
				float(_cfg.get("village_building_ext_chance", 0.5))):
			var ext := Hex.neighbor(b, Hex.rotated(dir, 1))
			if not village.tiles.has(ext):
				village.tiles[ext] = T.Tile.BUILDING

	# A few path spokes leading out of the plaza, so the village reads as
	# connected to the world.
	for dir in 6:
		if not Det.chance(world_seed, [cell.x, cell.y, dir], SALT_VILLAGE_SPOKE,
				float(_cfg.get("village_spoke_chance", 0.45))):
			continue
		var spoke_len := Det.range_int(
			world_seed, [cell.x, cell.y, dir], SALT_VILLAGE_SPOKE_LEN, 3, radius)
		for step in range(2, spoke_len + 1):
			var p := center + Hex.DIRS[dir] * step
			if not village.tiles.has(p):
				village.tiles[p] = T.Tile.PATH

	# Villagers stand on the plaza ring. Pick distinct slots deterministically.
	var count := Det.range_int(world_seed, [cell.x, cell.y], SALT_VILLAGER_COUNT,
		int(_cfg.get("village_min_villagers", 2)), int(_cfg.get("village_max_villagers", 4)))
	var start_slot := Det.range_int(world_seed, [cell.x, cell.y], SALT_VILLAGER_SLOT, 0, 5)
	for i in count:
		var slot := (start_slot + i * 2 + (i / 3)) % 6
		var pos := Hex.neighbor(center, slot)
		if village.tiles.get(pos, T.Tile.GRASS) != T.Tile.PATH:
			continue
		var duplicate_slot := false
		for existing in village.villagers:
			if existing["pos"] == pos:
				duplicate_slot = true
				break
		if duplicate_slot:
			continue
		village.villagers.append({
			"id": "v_%d_%d_%d" % [cell.x, cell.y, i],
			"pos": pos,
		})
	return village


## All villages whose footprint could overlap the tile rect
## [q0, q0+w) x [r0, r0+h) (axial-aligned rect).
func villages_near_rect(q0: int, r0: int, w: int, h: int) -> Array:
	return _features_near_rect(q0, r0, w, h, _village_cell_tiles,
		int(_cfg.get("village_radius", 5)) + 1, village_at_cell)


# --- Dark areas --------------------------------------------------------------

func dark_area_at_cell(cell: Vector2i) -> DarkArea:
	if _dark_cache.has(cell):
		return _dark_cache[cell]
	var area := _build_dark_area(cell)
	_dark_cache[cell] = area
	return area


func _build_dark_area(cell: Vector2i) -> DarkArea:
	if not Det.chance(world_seed, [cell.x, cell.y], SALT_DARK_EXIST,
			float(_cfg.get("dark_chance", 0.6))):
		return null
	var margin := int(_cfg.get("dark_margin_tiles", 6))
	var span := _dark_cell_tiles - margin * 2
	if span <= 0:
		return null
	var center := Vector2i(
		cell.x * _dark_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], SALT_DARK_POS_Q, 0, span - 1),
		cell.y * _dark_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], SALT_DARK_POS_R, 0, span - 1),
	)
	var radius := Det.range_int(world_seed, [cell.x, cell.y], SALT_DARK_RADIUS,
		int(_cfg.get("dark_min_radius", 7)), int(_cfg.get("dark_max_radius", 11)))

	# Darkness never reaches the spawn point.
	if Hex.distance(center, ORIGIN) < int(_cfg.get("dark_min_distance_from_origin", 14)) + radius:
		return null

	# Villages always win: a dark area too close to any possible village yields.
	var clearance := int(_cfg.get("dark_village_clearance", 4))
	var v_radius := int(_cfg.get("village_radius", 5))
	var reach := radius + v_radius + clearance
	for v in villages_near_rect(center.x - reach, center.y - reach, reach * 2 + 1, reach * 2 + 1):
		if Hex.distance(center, v.center) < radius + v.radius + clearance:
			return null

	var area := DarkArea.new()
	area.id = "d_%d_%d" % [cell.x, cell.y]
	area.cell = cell
	area.center = center
	area.radius = radius
	area.crystal_pos = center
	return area


func dark_areas_near_rect(q0: int, r0: int, w: int, h: int) -> Array:
	return _features_near_rect(q0, r0, w, h, _dark_cell_tiles,
		int(_cfg.get("dark_max_radius", 11)) + 1, dark_area_at_cell)


func dark_areas_near(pos: Vector2i, extra: int = 0) -> Array:
	var reach := int(_cfg.get("dark_max_radius", 11)) + 1 + extra
	return dark_areas_near_rect(pos.x - reach, pos.y - reach, reach * 2 + 1, reach * 2 + 1)


func dark_area_by_id(id: String) -> DarkArea:
	var parts := id.split("_")
	if parts.size() != 3 or parts[0] != "d":
		return null
	return dark_area_at_cell(Vector2i(int(parts[1]), int(parts[2])))


## Generic sparse-feature scan: visit every feature cell whose axial rect,
## expanded by `reach`, overlaps the query rect. `getter` maps cell -> feature
## or null. Because hex distance >= max(|dq|, |dr|), an axial-rect expansion
## by `reach` is guaranteed to cover every feature within `reach` hex steps.
func _features_near_rect(q0: int, r0: int, w: int, h: int,
		cell_tiles: int, reach: int, getter: Callable) -> Array:
	var out: Array = []
	var min_cx := _floor_div(q0 - reach, cell_tiles)
	var max_cx := _floor_div(q0 + w - 1 + reach, cell_tiles)
	var min_cy := _floor_div(r0 - reach, cell_tiles)
	var max_cy := _floor_div(r0 + h - 1 + reach, cell_tiles)
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var feature: Variant = getter.call(Vector2i(cx, cy))
			if feature != null:
				out.append(feature)
	return out


# --- Chunk generation --------------------------------------------------------

## Generates the immutable content of one chunk.
## Returns { "tiles": PackedByteArray, "villagers": Array[{id, pos}] }.
func generate_chunk(chunk: Vector2i) -> Dictionary:
	var size := _chunk_size
	var q0 := chunk.x * size
	var r0 := chunk.y * size
	var tiles := PackedByteArray()
	tiles.resize(size * size)

	var villages := villages_near_rect(q0, r0, size, size)
	var darks := dark_areas_near_rect(q0, r0, size, size)
	var safe := int(_cfg.get("spawn_safe_radius", 3))
	var chest_chance := float(_cfg.get("chest_chance_dark", 0.012))
	var ore_chance := float(_cfg.get("ore_chance", 0.012))
	var ore_chance_dark := float(_cfg.get("ore_chance_dark", 0.05))
	var tree_chance := float(_cfg.get("tree_chance", 0.09))

	for lr in size:
		for lq in size:
			var pos := Vector2i(q0 + lq, r0 + lr)
			var tile := base_tile(pos)
			var in_village_footprint := false

			for v in villages:
				if Hex.distance(pos, v.center) <= v.radius + 1:
					in_village_footprint = Hex.distance(pos, v.center) <= v.radius
					if tile == T.Tile.WATER or tile == T.Tile.HILL:
						tile = T.Tile.GRASS
				if v.tiles.has(pos):
					tile = v.tiles[pos]

			var in_dark := false
			var near_crystal := false
			for d in darks:
				if d.contains(pos):
					in_dark = true
				if Hex.distance(pos, d.crystal_pos) <= 1:
					near_crystal = true
					if tile == T.Tile.WATER or tile == T.Tile.HILL:
						tile = T.Tile.GRASS
				if pos == d.crystal_pos:
					tile = T.Tile.CRYSTAL

			if Hex.distance(pos, ORIGIN) <= safe:
				tile = T.Tile.GRASS
			elif tile == T.Tile.GRASS and not in_village_footprint and not near_crystal:
				if in_dark and Det.chance(world_seed, [pos.x, pos.y], SALT_DECOR_CHEST, chest_chance):
					tile = T.Tile.CHEST
				elif Det.chance(world_seed, [pos.x, pos.y], SALT_DECOR_ORE,
						ore_chance_dark if in_dark else ore_chance):
					tile = T.Tile.ORE
				elif Det.chance(world_seed, [pos.x, pos.y], SALT_DECOR_TREE, tree_chance):
					tile = T.Tile.TREE

			tiles[lr * size + lq] = tile

	var villagers: Array = []
	for v in villages:
		for villager in v.villagers:
			var p: Vector2i = villager["pos"]
			if p.x >= q0 and p.x < q0 + size and p.y >= r0 and p.y < r0 + size:
				villagers.append(villager)

	return {"tiles": tiles, "villagers": villagers}


static func _floor_div(a: int, b: int) -> int:
	return (a - posmod(a, b)) / b
