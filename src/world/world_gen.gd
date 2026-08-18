class_name WorldGen
extends RefCounted
## Deterministic, infinite, chunked world generation.
##
## Everything is derived from a single integer seed. Terrain comes from fractal
## noise; discrete features (villages, dark areas, dungeons) are placed on sparse
## "feature cells" using pure integer hashes (see [Det]), so any chunk can be
## generated in isolation, in any order, with identical results.
##
## Layer order per tile:
##   1. base terrain from elevation noise  (water / grass / hill)
##   2. dungeon layout      (a dungeon's own tiles win over everything below)
##   3. village carving + building/path tiles
##   4. dark-area shaping: crystal chamber, barrier rings, the crystal itself
##   5. spawn-safety clearing around the origin
##   6. decorations, from the data-driven `world.decor` table
##   7. hoards — off-axis treasure clusters that make the deep worth exploring
##
## Feature priority is **village > dungeon > dark area**. Villages are the
## rarest, most load-bearing feature, so they win; dark areas are now so large
## (~5 500 tiles) that letting them lose to villages cancelled three quarters of
## them, which is why the original priority is inverted here.

const ORIGIN := Vector2i.ZERO


class Village:
	var cell: Vector2i
	var center: Vector2i
	var radius: int
	## Vector2i -> T.Tile overrides (BUILDING / PATH).
	var tiles: Dictionary = {}
	## Array of { "id": String, "pos": Vector2i, "role": String }
	var villagers: Array = []


class DarkArea:
	var id: String
	var cell: Vector2i
	var center: Vector2i
	var radius: int
	var crystal_pos: Vector2i
	## Bearing of the first barrier gap; the other two are +2 and +4.
	var gap_dir: int = 0
	## True for the guaranteed starter pocket near the spawn.
	var tutorial: bool = false

	func contains(pos: Vector2i) -> bool:
		return Hex.distance(pos, center) <= radius

	## Depth band of a tile, or -1 when the tile is outside the area.
	func tier_of(pos: Vector2i) -> int:
		return DarkTier.tier_for(Hex.distance(pos, center), radius)


var world_seed: int
var _noise: FastNoiseLite
var _village_cache: Dictionary = {}
var _dark_cache: Dictionary = {}
var _tutorial_area: DarkArea = null

# Cached config values (world gen is the hottest generation path).
var _cfg: Dictionary
var _chunk_size: int
var _village_cell_tiles: int
var _dark_cell_tiles: int
var _decor: Array = []
var _dark_id_prefix: String


func _init(seed_value: int) -> void:
	world_seed = seed_value
	_cfg = Balance.world()
	_chunk_size = int(_cfg.get("chunk_size", 16))
	_village_cell_tiles = int(_cfg.get("village_cell_chunks", 4)) * _chunk_size
	_dark_cell_tiles = int(_cfg.get("dark_cell_chunks", 10)) * _chunk_size
	_decor = _cfg.get("decor", [])
	_dark_id_prefix = str(_cfg.get("dark_id_prefix", "d2"))

	_noise = FastNoiseLite.new()
	_noise.seed = int(seed_value & 0x7FFFFFFF)
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise.fractal_octaves = int(_cfg.get("elevation_octaves", 3))
	_noise.frequency = float(_cfg.get("elevation_frequency", 0.045))

	_assert_geometry()


## The dark-area grid only guarantees non-overlap if the margin covers the
## largest possible radius plus the required gap. Getting this wrong produces
## merged areas with two crystals, which is unfixable at runtime — so it is
## checked once, loudly, at construction.
func _assert_geometry() -> void:
	var r_max := int(_cfg.get("dark_max_radius", 52))
	var gap := int(_cfg.get("dark_area_gap_tiles", 8))
	var margin := int(_cfg.get("dark_margin_tiles", 56))
	if margin < r_max + int(ceilf(float(gap) / 2.0)):
		push_error("WorldGen: dark_margin_tiles %d < dark_max_radius %d + gap/2" % [margin, r_max])
	if margin * 2 >= _dark_cell_tiles:
		push_error("WorldGen: dark margin %d leaves no placement span in a %d-tile cell"
			% [margin, _dark_cell_tiles])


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
	if not Det.chance(world_seed, [cell.x, cell.y], Salt.VILLAGE_EXIST,
			float(_cfg.get("village_chance", 0.55))):
		return null
	var margin := int(_cfg.get("village_margin_tiles", 10))
	var span := _village_cell_tiles - margin * 2
	if span <= 0:
		return null
	var center := Vector2i(
		cell.x * _village_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], Salt.VILLAGE_POS_Q, 0, span - 1),
		cell.y * _village_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], Salt.VILLAGE_POS_R, 0, span - 1),
	)
	var radius := int(_cfg.get("village_radius", 5))
	# Villages need dry land at the center and must not collide with the
	# protected spawn clearing around the origin.
	if base_tile(center) == T.Tile.WATER:
		return null
	var safe := int(_cfg.get("spawn_safe_radius", 3))
	if Hex.distance(center, ORIGIN) <= radius + safe + 1:
		return null

	# The priority flip: a village candidate standing in (or too near) darkness
	# simply is not built. Doing it on this side rather than the dark side keeps
	# the spec's promise — "a village is never inside a dark area" — while
	# letting the 20x-larger dark areas actually exist.
	if bool(_cfg.get("village_yields_to_dark", true)):
		var clearance := int(_cfg.get("dark_village_clearance", 6))
		var reach := int(_cfg.get("dark_max_radius", 52)) + radius + clearance
		for area in dark_areas_near_rect(center.x - reach, center.y - reach,
				reach * 2 + 1, reach * 2 + 1):
			if Hex.distance(center, area.center) < area.radius + radius + clearance:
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
		if not Det.chance(world_seed, [cell.x, cell.y, dir], Salt.VILLAGE_BUILDING,
				float(_cfg.get("village_building_chance", 0.72))):
			continue
		var b := center + Hex.DIRS[dir] * 2
		village.tiles[b] = T.Tile.BUILDING
		if Det.chance(world_seed, [cell.x, cell.y, dir], Salt.VILLAGE_BUILDING_EXT,
				float(_cfg.get("village_building_ext_chance", 0.5))):
			var ext := Hex.neighbor(b, Hex.rotated(dir, 1))
			if not village.tiles.has(ext):
				village.tiles[ext] = T.Tile.BUILDING

	# A few path spokes leading out of the plaza, so the village reads as
	# connected to the world.
	for dir in 6:
		if not Det.chance(world_seed, [cell.x, cell.y, dir], Salt.VILLAGE_SPOKE,
				float(_cfg.get("village_spoke_chance", 0.45))):
			continue
		var spoke_len := Det.range_int(
			world_seed, [cell.x, cell.y, dir], Salt.VILLAGE_SPOKE_LEN, 3, radius)
		for step in range(2, spoke_len + 1):
			var p := center + Hex.DIRS[dir] * step
			if not village.tiles.has(p):
				village.tiles[p] = T.Tile.PATH

	# An Elder stands on the plaza centre in some villages: the only villager
	# who hands out dungeon work, and the reason a village stays interesting
	# after its ordinary quests are spent.
	var elder_chance := float(Balance.quests().get("elder_chance", 0.34))
	if Det.chance(world_seed, [cell.x, cell.y], Salt.VILLAGE_ELDER, elder_chance):
		village.villagers.append({
			"id": "e_%d_%d" % [cell.x, cell.y],
			"pos": center,
			"role": "elder",
		})

	# Villagers stand on the plaza ring. Pick distinct slots deterministically.
	var count := Det.range_int(world_seed, [cell.x, cell.y], Salt.VILLAGER_COUNT,
		int(_cfg.get("village_min_villagers", 2)), int(_cfg.get("village_max_villagers", 4)))
	var start_slot := Det.range_int(world_seed, [cell.x, cell.y], Salt.VILLAGER_SLOT, 0, 5)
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
			"role": "villager",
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
	if not Det.chance(world_seed, [cell.x, cell.y], Salt.DARK_EXIST,
			float(_cfg.get("dark_chance", 0.7))):
		return null
	var margin := int(_cfg.get("dark_margin_tiles", 56))
	var span := _dark_cell_tiles - margin * 2
	if span <= 0:
		return null
	var center := Vector2i(
		cell.x * _dark_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], Salt.DARK_POS_Q, 0, span - 1),
		cell.y * _dark_cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], Salt.DARK_POS_R, 0, span - 1),
	)
	var radius := Det.range_int(world_seed, [cell.x, cell.y], Salt.DARK_RADIUS,
		int(_cfg.get("dark_min_radius", 32)), int(_cfg.get("dark_max_radius", 52)))

	# Darkness never reaches the spawn point.
	if Hex.distance(center, ORIGIN) < int(_cfg.get("dark_min_distance_from_origin", 14)) + radius:
		return null

	var area := DarkArea.new()
	area.id = "%s_%d_%d" % [_dark_id_prefix, cell.x, cell.y]
	area.cell = cell
	area.center = center
	area.radius = radius
	area.crystal_pos = center
	area.gap_dir = Det.range_int(world_seed, [cell.x, cell.y], Salt.DARK_BARRIER_GAP, 0, 5)
	return area


## The guaranteed starter pocket. A brand new player used to walk for half a
## minute through empty grass before anything happened; this puts a legible
## danger, a chest and their first crystal inside the opening seconds — while
## staying small enough to be survivable with fists.
func tutorial_area() -> DarkArea:
	if _tutorial_area != null:
		return _tutorial_area
	var cfg: Dictionary = _cfg.get("dark_tutorial_area", {})
	if cfg.is_empty():
		return null
	var dir := Det.range_int(world_seed, [0], Salt.DARK_HOARD_DIR, 0, 5)
	var area := DarkArea.new()
	area.id = "%s_tutorial" % _dark_id_prefix
	area.cell = Vector2i(1 << 20, 1 << 20)
	area.radius = int(cfg.get("radius", 6))
	area.center = ORIGIN + Hex.DIRS[dir] * int(cfg.get("distance", 14))
	area.crystal_pos = area.center
	area.gap_dir = dir
	area.tutorial = true
	_tutorial_area = area
	return area


func dark_areas_near_rect(q0: int, r0: int, w: int, h: int) -> Array:
	var out := _features_near_rect(q0, r0, w, h, _dark_cell_tiles,
		int(_cfg.get("dark_max_radius", 52)) + 1, dark_area_at_cell)
	var tutorial := tutorial_area()
	if tutorial != null:
		var reach := tutorial.radius + 1
		if tutorial.center.x + reach >= q0 and tutorial.center.x - reach < q0 + w \
				and tutorial.center.y + reach >= r0 and tutorial.center.y - reach < r0 + h:
			out.append(tutorial)
	return out


func dark_areas_near(pos: Vector2i, extra: int = 0) -> Array:
	var reach := int(_cfg.get("dark_max_radius", 52)) + 1 + extra
	return dark_areas_near_rect(pos.x - reach, pos.y - reach, reach * 2 + 1, reach * 2 + 1)


func dark_area_by_id(id: String) -> DarkArea:
	if id.ends_with("_tutorial"):
		return tutorial_area()
	var parts := id.split("_")
	if parts.size() != 3:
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
## Returns { "tiles": PackedByteArray, "villagers": Array[{id, pos, role}] }.
func generate_chunk(chunk: Vector2i) -> Dictionary:
	var size := _chunk_size
	var q0 := chunk.x * size
	var r0 := chunk.y * size
	var tiles := PackedByteArray()
	tiles.resize(size * size)

	var villages := villages_near_rect(q0, r0, size, size)
	var darks := dark_areas_near_rect(q0, r0, size, size)
	var dungeons := dungeons_near_rect(q0, r0, size, size)
	var safe := int(_cfg.get("spawn_safe_radius", 3))
	var chamber := int(_cfg.get("dark_chamber_radius", 6))
	var barrier_tile := T.tile_by_name(str(_cfg.get("dark_barrier_tile", "HILL")))

	# Dungeon layouts are heavy; build them at most once per chunk, and only for
	# the dungeons that actually reach into it.
	var layouts: Array = []
	for site in dungeons:
		layouts.append(dungeon_layout(site))

	for lr in size:
		for lq in size:
			var pos := Vector2i(q0 + lq, r0 + lr)
			var tile := base_tile(pos)

			# 1. Dungeons win over terrain, villages and darkness alike.
			var dungeon_tile := -1
			for layout in layouts:
				if layout == null:
					continue
				var t: int = layout.tile_at(pos)
				if t >= 0:
					dungeon_tile = t
					break
			if dungeon_tile >= 0:
				tiles[lr * size + lq] = dungeon_tile
				continue

			# 2. The approach road. A dungeon is a near-black hexagon 35 tiles
			# across; the causeway is what makes its single doorway findable
			# from a screen away instead of by walking the whole shell.
			var causeway := _causeway_tile(dungeons, pos)
			if causeway >= 0:
				tiles[lr * size + lq] = causeway
				continue

			# 3. Villages.
			var in_village_footprint := false
			for v in villages:
				if Hex.distance(pos, v.center) <= v.radius + 1:
					in_village_footprint = Hex.distance(pos, v.center) <= v.radius
					if tile == T.Tile.WATER or tile == T.Tile.HILL:
						tile = T.Tile.GRASS
				if v.tiles.has(pos):
					tile = v.tiles[pos]

			# 4. Darkness shaping.
			var dark_tier := -1
			var in_chamber := false
			var is_crystal := false
			var barrier := false
			for d in darks:
				var dist := Hex.distance(pos, d.center)
				if dist > d.radius:
					continue
				dark_tier = maxi(dark_tier, DarkTier.tier_for(dist, d.radius))
				if dist <= chamber:
					# The crystal deserves an arena, not a hole in a hillside.
					in_chamber = true
					if tile == T.Tile.WATER or tile == T.Tile.HILL:
						tile = T.Tile.GRASS
				if pos == d.crystal_pos:
					is_crystal = true
				elif not in_chamber and _on_barrier_ring(d, pos, dist):
					barrier = true

			if is_crystal:
				tiles[lr * size + lq] = T.Tile.CRYSTAL
				continue
			if barrier and barrier_tile >= 0:
				tiles[lr * size + lq] = barrier_tile
				continue

			# 5. Spawn safety, then decoration.
			if Hex.distance(pos, ORIGIN) <= safe:
				tile = T.Tile.GRASS
			elif tile == T.Tile.GRASS and not in_village_footprint and not in_chamber:
				var hoard := _hoard_tile(darks, pos)
				if hoard >= 0:
					tile = hoard
				else:
					tile = _decorate(pos, dark_tier)

			tiles[lr * size + lq] = tile

	var villagers: Array = []
	for v in villages:
		for villager in v.villagers:
			var p: Vector2i = villager["pos"]
			if p.x >= q0 and p.x < q0 + size and p.y >= r0 and p.y < r0 + size:
				villagers.append(villager)

	return {"tiles": tiles, "villagers": villagers}


## PATH tile when `pos` lies on a dungeon's approach road or its forecourt,
## else -1. Shoulders carve water and hills to grass so the road is always
## walkable, but leave decoration alone — it should read as reclaimed, not new.
func _causeway_tile(dungeons: Array, pos: Vector2i) -> int:
	if dungeons.is_empty():
		return -1
	var cfg := Balance.dungeons()
	var length := int(cfg.get("causeway_tiles", 12))
	if length <= 0:
		return -1
	var road := T.tile_by_name(str(cfg.get("causeway_tile", "PATH")))
	var plaza_radius := int(cfg.get("plaza_radius", 2))
	var plaza_offset := int(cfg.get("causeway_plaza_offset", 3))
	for site in dungeons:
		var step: Vector2i = Hex.DIRS[site.gate_dir]
		var delta: Vector2i = pos - site.entrance
		# On the ray: delta must be a positive multiple of the gate direction.
		var k := _ray_step(delta, step)
		if k >= 1 and k <= length:
			return road
		if plaza_radius > 0 \
				and Hex.distance(pos, site.entrance + step * plaza_offset) <= plaza_radius:
			return road
	return -1


## How many steps of `step` reach `delta`, or -1 when they are not collinear.
static func _ray_step(delta: Vector2i, step: Vector2i) -> int:
	if step.x == 0:
		if delta.x != 0 or step.y == 0:
			return -1
		if delta.y % step.y != 0:
			return -1
		return delta.y / step.y
	if delta.x % step.x != 0:
		return -1
	var k := delta.x / step.x
	if step.y * k != delta.y:
		return -1
	return k


## Barrier rings sit on the three depth-band boundaries with three evenly
## spaced gaps, so walking to the crystal is three navigation problems instead
## of forty consecutive ticks of holding one direction.
func _on_barrier_ring(area: DarkArea, pos: Vector2i, dist: int) -> bool:
	if area.tutorial:
		return false
	var depths: Array = _cfg.get("dark_barrier_depths", [])
	if depths.is_empty():
		return false
	var gap_reach := maxi(0, (int(_cfg.get("dark_barrier_gap_width", 3)) - 1) / 2)
	for depth in depths:
		var ring := int(round(float(depth) * float(area.radius)))
		if ring <= 0 or dist != ring:
			continue
		# Gaps are aligned across all three rings: finding the first one teaches
		# the route through the other two.
		for k in int(_cfg.get("dark_barrier_gaps", 3)):
			var dir := posmod(area.gap_dir + k * 2, 6)
			if Hex.distance(pos, area.center + Hex.DIRS[dir] * ring) <= gap_reach:
				return false
		return true
	return false


## Treasure clusters placed deliberately OFF the line to the crystal, so
## following the compass exactly is the poorest route through a dark area.
func _hoard_tile(darks: Array, pos: Vector2i) -> int:
	var fractions: Array = _cfg.get("dark_hoard_fractions", [])
	if fractions.is_empty():
		return -1
	var hoard_radius := int(_cfg.get("dark_hoard_radius", 2))
	var chests := float(_cfg.get("dark_hoard_chests", 3))
	var ore := float(_cfg.get("dark_hoard_ore", 6))
	var cells := float(3 * hoard_radius * hoard_radius + 3 * hoard_radius + 1)
	for d in darks:
		if d.tutorial:
			continue
		for i in mini(fractions.size(), int(_cfg.get("dark_hoards_per_area", 4))):
			var dir := Det.range_int(world_seed, [d.cell.x, d.cell.y, i],
				Salt.DARK_HOARD_DIR, 0, 5)
			var at: Vector2i = d.center + Hex.DIRS[dir] * int(float(d.radius) * float(fractions[i]))
			if Hex.distance(pos, at) > hoard_radius:
				continue
			var roll := Det.value(world_seed, [pos.x, pos.y], Salt.DARK_HOARD_SPREAD)
			if roll < chests / cells:
				return T.Tile.CHEST
			if roll < (chests + ore) / cells:
				return T.Tile.ORE
			return -1
	return -1


## The data-driven decoration pass: the first rule whose conditions hold wins.
## Ordering matters and is fixed by `world.decor`, so adding a resource node is
## a JSON entry rather than another branch in an if-chain.
func _decorate(pos: Vector2i, dark_tier: int) -> int:
	for rule: Dictionary in _decor:
		var tier_min := int(rule.get("dark_tier_min", -1))
		var tier_max := int(rule.get("dark_tier_max", 3))
		if dark_tier < tier_min or dark_tier > tier_max:
			continue
		var tile := T.tile_by_name(str(rule.get("tile", "")))
		if tile < 0:
			continue
		var chance := float(rule.get("chance", 0.0))
		if dark_tier >= 0:
			chance *= DarkTier.decor_multiplier(dark_tier, str(rule.get("tile", "")))
		if chance <= 0.0:
			continue
		var salt := _salt_of(str(rule.get("salt", "")))
		# Roll BEFORE the neighbourhood test: the roll is one hash, the test is
		# up to nineteen noise samples, and 95 % of tiles fail the roll.
		if not Det.chance(world_seed, [pos.x, pos.y], salt, chance):
			continue
		var near_name := str(rule.get("near_tile", ""))
		if near_name != "" and not _has_near(pos, T.tile_by_name(near_name),
				int(rule.get("near_radius", 2))):
			continue
		return tile
	return T.Tile.GRASS


## True when a tile of `want` sits within `radius` of `pos` in the BASE terrain.
## Base terrain only: decorations are not placed yet when this runs, and using
## them would make the result depend on chunk generation order.
func _has_near(pos: Vector2i, want: int, radius: int) -> bool:
	if want < 0:
		return false
	for r in range(1, radius + 1):
		for probe in Hex.ring(pos, r):
			if base_tile(probe) == want:
				return true
	return false


## Maps the salt NAME used in balance.json to its constant, so the decoration
## table can name its own hash lane without a numeric literal escaping into data.
static func _salt_of(name: String) -> int:
	match name:
		"DECOR_CHEST": return Salt.DECOR_CHEST
		"DECOR_ORE": return Salt.DECOR_ORE
		"DECOR_TREE": return Salt.DECOR_TREE
		"DECOR_BOULDER": return Salt.DECOR_BOULDER
		"DECOR_REED": return Salt.DECOR_REED
		"DECOR_GLOWCAP": return Salt.DECOR_GLOWCAP
		"DECOR_IRONWOOD": return Salt.DECOR_IRONWOOD
		"DECOR_VOID_VEIN": return Salt.DECOR_VOID_VEIN
		"DECOR_BONE_PILE": return Salt.DECOR_BONE_PILE
		_: return Salt.DECOR_TREE


static func _floor_div(a: int, b: int) -> int:
	return (a - posmod(a, b)) / b


# --- Dungeons ----------------------------------------------------------------

var _dungeon_cache: Dictionary = {}
var _layout_cache: Dictionary = {}
var _layout_order: Array = []


func dungeon_at_cell(cell: Vector2i) -> DungeonSite:
	if _dungeon_cache.has(cell):
		return _dungeon_cache[cell]
	var site := _build_dungeon(cell)
	_dungeon_cache[cell] = site
	return site


func _build_dungeon(cell: Vector2i) -> DungeonSite:
	var cfg := Balance.dungeons()
	var cell_tiles := int(cfg.get("cell_chunks", 10)) * _chunk_size
	if not Det.chance(world_seed, [cell.x, cell.y], Salt.DUNGEON_EXIST,
			float(cfg.get("chance", 0.45))):
		return null
	var margin := int(cfg.get("margin_tiles", 46))
	var span := cell_tiles - margin * 2
	if span <= 0:
		return null
	var center := Vector2i(
		cell.x * cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], Salt.DUNGEON_POS_Q, 0, span - 1),
		cell.y * cell_tiles + margin
			+ Det.range_int(world_seed, [cell.x, cell.y], Salt.DUNGEON_POS_R, 0, span - 1),
	)
	var dist := Hex.distance(center, ORIGIN)
	if dist < int(cfg.get("min_distance_from_origin", 96)):
		return null
	# A ruin rising out of a lake has no causeway and no approach, and its
	# gateway would open onto water on every bearing.
	if base_tile(center) == T.Tile.WATER:
		return null

	var site := DungeonSite.new()
	site.id = "g_%d_%d" % [cell.x, cell.y]
	site.cell = cell
	site.center = center
	site.tier = clampi(dist / maxi(1, int(cfg.get("tier_span_tiles", 400))), 0, 4) + 1
	site.node_radius = int(cfg.get("node_radius_base", 8)) \
		+ int(cfg.get("node_radius_per_tier", 1)) * (site.tier - 1)
	site.tile_radius = site.node_radius * 2 + 1
	site.gate_dir = _pick_gate_dir(center, site.tile_radius, cell)
	site.entrance = center + Hex.DIRS[site.gate_dir] * site.tile_radius
	site.display_name = _dungeon_name(cell)

	# A dungeon's tiles win over darkness, so a maze built on top of a crystal
	# would seal that whole dark area away forever. Yield instead.
	var crystal_reach := site.tile_radius + 2
	for area in dark_areas_near_rect(center.x - crystal_reach, center.y - crystal_reach,
			crystal_reach * 2 + 1, crystal_reach * 2 + 1):
		if Hex.distance(center, area.crystal_pos) <= crystal_reach:
			return null

	# Villages outrank dungeons: a maze must never eat a plaza.
	var clearance := int(cfg.get("village_clearance", 20)) + site.tile_radius
	for v in villages_near_rect(center.x - clearance, center.y - clearance,
			clearance * 2 + 1, clearance * 2 + 1):
		if Hex.distance(center, v.center) < site.tile_radius + v.radius + int(cfg.get("village_clearance", 20)):
			return null
	return site


## Which way the entrance faces. The old road runs back toward the world's
## heart, so the gate prefers the direction of the origin and only rotates away
## when the approach would come out of a lake — a gateway you cannot walk to is
## the same as no gateway at all.
func _pick_gate_dir(center: Vector2i, tile_radius: int, cell: Vector2i) -> int:
	var cfg := Balance.dungeons()
	var probes: Array = cfg.get("causeway_probe_tiles", [6, 12])
	var toward_origin := Hex.step_dir_toward(center, ORIGIN)
	if toward_origin < 0:
		toward_origin = Det.range_int(world_seed, [cell.x, cell.y],
			Salt.DUNGEON_GATE_DIR, 0, 5)
	for offset in [0, 1, -1, 2, -2, 3]:
		var dir := Hex.rotated(toward_origin, offset)
		var gate := center + Hex.DIRS[dir] * tile_radius
		var dry := true
		for probe in probes:
			if base_tile(gate + Hex.DIRS[dir] * int(probe)) == T.Tile.WATER:
				dry = false
				break
		if dry:
			return dir
	return toward_origin


func _dungeon_name(cell: Vector2i) -> String:
	var cfg := Balance.dungeons()
	var prefixes: Array = cfg.get("name_prefix", ["Hollow"])
	var cores: Array = cfg.get("name_core", ["Warrens"])
	var p: String = str(prefixes[Det.range_int(world_seed, [cell.x, cell.y],
		Salt.DUNGEON_NAME_PREFIX, 0, prefixes.size() - 1)])
	var c: String = str(cores[Det.range_int(world_seed, [cell.x, cell.y],
		Salt.DUNGEON_NAME_CORE, 0, cores.size() - 1)])
	return "the %s %s" % [p, c]


func dungeons_near_rect(q0: int, r0: int, w: int, h: int) -> Array:
	var cfg := Balance.dungeons()
	var cell_tiles := int(cfg.get("cell_chunks", 10)) * _chunk_size
	var reach := int(cfg.get("node_radius_base", 8)) * 2 + 1 \
		+ int(cfg.get("node_radius_per_tier", 1)) * 2 * 5 + 2
	return _features_near_rect(q0, r0, w, h, cell_tiles, reach, dungeon_at_cell)


func dungeon_by_id(id: String) -> DungeonSite:
	var parts := id.split("_")
	if parts.size() != 3 or parts[0] != "g":
		return null
	return dungeon_at_cell(Vector2i(int(parts[1]), int(parts[2])))


## The full maze for a site, built once and kept in a small LRU — a tier-5
## layout is ~2 000 tiles, and the player is only ever near one or two.
func dungeon_layout(site: DungeonSite) -> DungeonLayout:
	if site == null:
		return null
	if _layout_cache.has(site.id):
		_layout_order.erase(site.id)
		_layout_order.append(site.id)
		return _layout_cache[site.id]
	var layout := DungeonBuilder.build(world_seed, site)
	_layout_cache[site.id] = layout
	_layout_order.append(site.id)
	var cap := maxi(1, int(Balance.dungeons().get("layout_cache_max", 6)))
	while _layout_order.size() > cap:
		var oldest: String = _layout_order.pop_front()
		_layout_cache.erase(oldest)
	return layout


## True when generation would place a treasure chest on this hex of `area`.
##
## Pure: it re-runs the same decoration arithmetic generation uses instead of
## materialising ~35 chunks, so counting an entire radius-52 area's hoard costs
## a few milliseconds instead of a visible hitch. It ignores the rare case of a
## dungeon footprint overlapping the area, which can only ever over-count.
func would_place_chest(pos: Vector2i, area: DarkArea) -> bool:
	if base_tile(pos) != T.Tile.GRASS:
		return false
	var dist := Hex.distance(pos, area.center)
	if dist > area.radius or dist <= int(_cfg.get("dark_chamber_radius", 6)):
		return false
	if _on_barrier_ring(area, pos, dist):
		return false
	if _hoard_tile([area], pos) == T.Tile.CHEST:
		return true
	# Only the chest rules matter here, and they sit first in the decoration
	# order — so a census of a 8 269-tile area costs one hash per tile instead
	# of walking the whole table (whose tail does neighbourhood probes).
	var tier := DarkTier.tier_for(dist, area.radius)
	for rule: Dictionary in _decor:
		if str(rule.get("tile", "")) != "CHEST":
			continue
		if tier < int(rule.get("dark_tier_min", -1)) or tier > int(rule.get("dark_tier_max", 3)):
			continue
		var chance := float(rule.get("chance", 0.0)) * DarkTier.decor_multiplier(tier, "CHEST")
		if chance > 0.0 and Det.chance(world_seed, [pos.x, pos.y],
				_salt_of(str(rule.get("salt", ""))), chance):
			return true
	return false
