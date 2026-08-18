extends TestCase
## Maze dungeons: determinism, connectivity and the two structural promises the
## design rests on — every warden key can be reached before any gate is opened,
## and neither the arena nor a secret chamber can be reached without opening one.

const SEEDS: Array[int] = [1337, 90210, 5]
const TIERS: Array[int] = [1, 2, 3, 4, 5]


## Builds the same DungeonSite WorldGen would, for a chosen tier — so every tier
## can be exercised without walking 1 600 tiles out to find one.
func _site(cell: Vector2i, tier: int, gate_dir: int) -> DungeonSite:
	var cfg := Balance.dungeons()
	var site := DungeonSite.new()
	site.id = "g_%d_%d" % [cell.x, cell.y]
	site.cell = cell
	site.center = Vector2i(cell.x * 160 + 46, cell.y * 160 + 46)
	site.tier = tier
	site.node_radius = int(cfg.get("node_radius_base", 8)) \
		+ int(cfg.get("node_radius_per_tier", 1)) * (tier - 1)
	site.tile_radius = site.node_radius * 2 + 1
	site.gate_dir = gate_dir
	site.entrance = site.center + Hex.DIRS[gate_dir] * site.tile_radius
	site.display_name = "the Test Warrens"
	return site


## Tiles the player can get through from the gateway without a key and without
## breaking a secret wall. Gather nodes count as passable: a bone pile or an ore
## vein is a two-bump toll, exactly like a tree in the overworld.
func _reachable(layout: DungeonLayout) -> Dictionary:
	var seen: Dictionary = {}
	var queue: Array[Vector2i] = [layout.site.entrance]
	seen[layout.site.entrance] = true
	var head := 0
	while head < queue.size():
		var pos: Vector2i = queue[head]
		head += 1
		for d in 6:
			var next: Vector2i = pos + Hex.DIRS[d]
			if seen.has(next):
				continue
			var tile := layout.tile_at(next)
			if tile < 0:
				continue
			if not (T.is_walkable_tile(tile) or T.gather_item(tile) != ""):
				continue
			seen[next] = true
			queue.append(next)
	return seen


func _is_solid(tile: int) -> bool:
	return tile == T.Tile.DUNGEON_WALL or tile == T.Tile.RUIN_WALL


# --- determinism -------------------------------------------------------------

func test_same_seed_builds_byte_identical_layouts() -> void:
	for tier in TIERS:
		var a := DungeonBuilder.build(4242, _site(Vector2i(2, -1), tier, 3))
		var b := DungeonBuilder.build(4242, _site(Vector2i(2, -1), tier, 3))
		eq(a.tiles, b.tiles, "tier %d raster is reproducible" % tier)
		eq(a.key_positions, b.key_positions, "tier %d keys are reproducible" % tier)
		eq(a.secret_walls, b.secret_walls, "tier %d secrets are reproducible" % tier)


func test_different_seeds_build_different_mazes() -> void:
	var a := DungeonBuilder.build(1, _site(Vector2i(0, 0), 3, 0))
	var b := DungeonBuilder.build(2, _site(Vector2i(0, 0), 3, 0))
	ne(a.tiles, b.tiles, "the maze depends on the world seed")


func test_layouts_are_order_independent() -> void:
	var gen_a := WorldGen.new(31337)
	var gen_b := WorldGen.new(31337)
	var cells: Array[Vector2i] = []
	for cy in range(-2, 3):
		for cx in range(-2, 3):
			if cells.size() >= 4:
				break
			if gen_a.dungeon_at_cell(Vector2i(cx, cy)) != null:
				cells.append(Vector2i(cx, cy))
	check(not cells.is_empty(), "probe found at least one dungeon")
	var forward: Array = []
	for cell in cells:
		forward.append(gen_a.dungeon_layout(gen_a.dungeon_at_cell(cell)).tiles)
	var reversed_cells := cells.duplicate()
	reversed_cells.reverse()
	var backward: Array = []
	for cell in reversed_cells:
		backward.append(gen_b.dungeon_layout(gen_b.dungeon_at_cell(cell)).tiles)
	backward.reverse()
	eq(forward, backward, "layout bytes do not depend on build order")


# --- structure ---------------------------------------------------------------

func test_every_floor_tile_is_reachable_from_the_gateway() -> void:
	for tier in TIERS:
		for seed_value in SEEDS:
			var layout := DungeonBuilder.build(seed_value, _site(Vector2i(1, tier), tier, tier % 6))
			var seen := _reachable(layout)
			var stranded := 0
			for pos in Hex.ring_area(layout.site.center, layout.site.tile_radius):
				var tile := layout.tile_at(pos)
				if tile < 0 or not T.is_walkable_tile(tile):
					continue
				if seen.has(pos):
					continue
				# The boss wing and the secret chambers are *supposed* to be
				# unreachable until a key is spent or a wall is broken.
				if layout.is_past_first_gate(pos) or layout.is_in_secret_room(pos) >= 0:
					continue
				stranded += 1
			eq(stranded, 0, "tier %d seed %d strands no floor" % [tier, seed_value])


func test_keys_are_reachable_without_crossing_a_gate() -> void:
	for tier in TIERS:
		for seed_value in SEEDS:
			var layout := DungeonBuilder.build(seed_value, _site(Vector2i(3, tier), tier, (tier + 2) % 6))
			var seen := _reachable(layout)
			eq(layout.key_positions.size(), layout.site.keys_required(),
				"tier %d hides one pedestal per gate" % tier)
			for pos in layout.key_positions:
				eq(layout.tile_at(pos), T.Tile.KEY_PEDESTAL, "pedestal tile at %s" % str(pos))
				var touched := false
				for d in 6:
					if seen.has(pos + Hex.DIRS[d]):
						touched = true
						break
				check(touched, "tier %d seed %d: key at %s is reachable unlocked"
					% [tier, seed_value, str(pos)])


func test_boss_room_is_sealed_behind_its_gates() -> void:
	for tier in TIERS:
		for seed_value in SEEDS:
			var layout := DungeonBuilder.build(seed_value, _site(Vector2i(4, tier), tier, (tier + 4) % 6))
			var seen := _reachable(layout)
			eq(layout.gate_positions.size(), layout.site.keys_required(),
				"tier %d has one BOSS_GATE per key" % tier)
			for pos in layout.gate_positions:
				eq(layout.tile_at(pos), T.Tile.BOSS_GATE, "gate tile at %s" % str(pos))
			eq(layout.tile_at(layout.boss_sigil), T.Tile.BOSS_SIGIL, "the sigil anchors the arena")
			check(not seen.has(layout.boss_center),
				"tier %d seed %d: the arena needs a key" % [tier, seed_value])
			var open_arena := 0
			for pos in Hex.ring_area(layout.boss_center, layout.boss_room_radius):
				if seen.has(pos):
					open_arena += 1
			eq(open_arena, 0, "tier %d seed %d: no arena tile is reachable unlocked"
				% [tier, seed_value])


func test_each_secret_chamber_has_exactly_one_secret_wall() -> void:
	for tier in TIERS:
		for seed_value in SEEDS:
			var layout := DungeonBuilder.build(seed_value, _site(Vector2i(5, tier), tier, (tier + 1) % 6))
			var cfg := Balance.dungeon_tier(tier)
			eq(layout.secret_rooms.size(), int(cfg.get("secret_rooms", 0)),
				"tier %d hides the configured number of chambers" % tier)
			eq(layout.secret_walls.size(), layout.secret_rooms.size(),
				"tier %d: one wall per chamber" % tier)
			var seen := _reachable(layout)
			for i in layout.secret_rooms.size():
				var room: Dictionary = layout.secret_rooms[i]
				var center: Vector2i = room["center"]
				var radius: int = int(room["radius"])
				var openings := 0
				for pos in Hex.ring(center, radius + 1):
					var tile := layout.tile_at(pos)
					if tile >= 0 and not _is_solid(tile):
						openings += 1
						eq(tile, T.Tile.SECRET_WALL, "chamber %d opens only on a secret wall" % i)
				eq(openings, 1, "tier %d chamber %d is sealed by exactly one tile" % [tier, i])
				check(not seen.has(center),
					"tier %d chamber %d cannot be walked into" % [tier, i])


func test_outer_ring_is_solid_but_for_the_gateway() -> void:
	for tier in TIERS:
		var layout := DungeonBuilder.build(8080, _site(Vector2i(-2, tier), tier, tier % 6))
		var gateways := 0
		for pos in Hex.ring(layout.site.center, layout.site.tile_radius):
			var tile := layout.tile_at(pos)
			if tile == T.Tile.DUNGEON_GATEWAY:
				gateways += 1
				eq(pos, layout.site.entrance, "the gateway is where the site says it is")
				continue
			eq(tile, T.Tile.RUIN_WALL, "tier %d shell tile %s is weathered wall" % [tier, str(pos)])
		eq(gateways, 1, "tier %d shell has exactly one opening" % tier)


func test_tier_scales_the_footprint() -> void:
	var cfg := Balance.dungeons()
	var previous := 0
	for tier in TIERS:
		var site := _site(Vector2i(0, tier), tier, 0)
		var layout := DungeonBuilder.build(99, site)
		eq(site.node_radius, int(cfg.get("node_radius_base", 8))
			+ int(cfg.get("node_radius_per_tier", 1)) * (tier - 1),
			"tier %d node radius" % tier)
		eq(site.tile_radius, site.node_radius * 2 + 1, "tier %d footprint is 2R+1" % tier)
		var rr := site.tile_radius
		eq(layout.tiles.size(), 3 * rr * rr + 3 * rr + 1, "tier %d raster covers the disc" % tier)
		check(layout.tiles.size() > previous, "tier %d is bigger than tier %d" % [tier, tier - 1])
		previous = layout.tiles.size()


func test_content_matches_the_tier_table() -> void:
	for tier in TIERS:
		var cfg := Balance.dungeon_tier(tier)
		var layout := DungeonBuilder.build(24680, _site(Vector2i(6, tier), tier, (tier + 3) % 6))
		eq(layout.rooms.size(), int(cfg.get("rooms", 0)), "tier %d room count" % tier)
		eq(layout.chest_positions.size(), int(cfg.get("maze_chests", 0)),
			"tier %d maze chest count" % tier)
		var bones := 0
		var traps := 0
		var sanctums := 0
		for i in layout.tiles.size():
			if layout.tiles[i] == T.Tile.BONE_PILE:
				bones += 1
			elif layout.tiles[i] == T.Tile.SPIKE_TRAP:
				traps += 1
		for room in layout.rooms:
			if str(room["kind"]) == "sanctum":
				sanctums += 1
		eq(bones, int(cfg.get("bone_piles", 0)), "tier %d bone piles" % tier)
		eq(traps, int(cfg.get("spike_traps", 0)), "tier %d spike traps" % tier)
		check(sanctums <= int(Balance.dungeons().get("max_sanctums_per_dungeon", 1)),
			"tier %d keeps the shrine a landmark" % tier)


func test_spike_traps_keep_their_distance() -> void:
	var cfg := Balance.dungeons()
	var clear := int(cfg.get("spike_trap_min_distance_from_gateway", 6))
	var apart := int(cfg.get("spike_trap_min_separation_tiles", 6))
	for seed_value in SEEDS:
		var layout := DungeonBuilder.build(seed_value, _site(Vector2i(7, 5), 5, 2))
		var traps: Array[Vector2i] = []
		for pos in Hex.ring_area(layout.site.center, layout.site.tile_radius):
			if layout.tile_at(pos) == T.Tile.SPIKE_TRAP:
				traps.append(pos)
		for i in traps.size():
			check(Hex.distance(traps[i], layout.site.entrance) >= clear,
				"no trap in the doorway at %s" % str(traps[i]))
			for j in range(i + 1, traps.size()):
				check(Hex.distance(traps[i], traps[j]) >= apart,
					"traps %s and %s are not a gauntlet" % [str(traps[i]), str(traps[j])])


# --- placement ---------------------------------------------------------------

func test_sites_respect_the_placement_rules() -> void:
	var gen := WorldGen.new(2468)
	var cfg := Balance.dungeons()
	var min_dist := int(cfg.get("min_distance_from_origin", 96))
	var clearance := int(cfg.get("village_clearance", 20))
	var found := 0
	for cy in range(-3, 4):
		for cx in range(-3, 4):
			var site: DungeonSite = gen.dungeon_at_cell(Vector2i(cx, cy))
			if site == null:
				continue
			found += 1
			check(Hex.distance(site.center, Vector2i.ZERO) >= min_dist,
				"%s keeps clear of the spawn" % site.id)
			ne(gen.base_tile(site.center), T.Tile.WATER, "%s is not built in a lake" % site.id)
			eq(site.tier, clampi(Hex.distance(site.center, Vector2i.ZERO)
				/ maxi(1, int(cfg.get("tier_span_tiles", 400))), 0, 4) + 1,
				"%s tier follows distance" % site.id)
			var reach := clearance + site.tile_radius
			for v in gen.villages_near_rect(site.center.x - reach, site.center.y - reach,
					reach * 2 + 1, reach * 2 + 1):
				check(Hex.distance(site.center, v.center) >= site.tile_radius + v.radius + clearance,
					"%s never eats a village plaza" % site.id)
			eq(gen.dungeon_by_id(site.id), site, "%s round-trips through its id" % site.id)
	check(found > 0, "probe found at least one dungeon site")


func test_layout_lookup_is_o1_and_bounded() -> void:
	var layout := DungeonBuilder.build(13, _site(Vector2i(1, 1), 3, 1))
	var rr := layout.site.tile_radius
	eq(layout.tile_at(layout.site.center + Vector2i(rr + 1, 0)), -1, "outside the disc is -1")
	# Rows -rr..-1 hold `2rr+1-|a|` tiles each, then rr steps down row 0.
	eq(layout.index_of(layout.site.center),
		rr * (2 * rr + 1) - rr * (rr + 1) / 2 + rr, "centre lands on its row-major index")
	var indices: Dictionary = {}
	for pos in Hex.ring_area(layout.site.center, rr):
		var idx := layout.index_of(pos)
		check(idx >= 0 and idx < layout.tiles.size(), "index in range for %s" % str(pos))
		check(not indices.has(idx), "index %d is used once" % idx)
		indices[idx] = true
	eq(indices.size(), layout.tiles.size(), "every raster slot maps to one hex")


func test_build_stays_in_budget() -> void:
	# Generous: the measured tier-5 build is ~8 ms on desktop, and it happens
	# once per dungeon per session while the player is still chunks away.
	for tier in [1, 5]:
		var start := Time.get_ticks_usec()
		var runs := 3
		for i in runs:
			DungeonBuilder.build(555 + i, _site(Vector2i(i, tier), tier, i % 6))
		var ms := float(Time.get_ticks_usec() - start) / (1000.0 * float(runs))
		check(ms < 40.0, "tier %d builds in %.1f ms (budget 40)" % [tier, ms])
