extends TestCase
## World generation: seed determinism, feature constraints, spawn safety.

const PROBE_CHUNKS: Array[Vector2i] = [
	Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, -1), Vector2i(4, -3),
	Vector2i(-7, 9), Vector2i(20, 20), Vector2i(-15, 3),
]


func test_same_seed_same_world() -> void:
	var gen_a := WorldGen.new(1337)
	var gen_b := WorldGen.new(1337)
	for chunk in PROBE_CHUNKS:
		var a := gen_a.generate_chunk(chunk)
		var b := gen_b.generate_chunk(chunk)
		eq(a["tiles"], b["tiles"], "tiles identical for chunk %s" % str(chunk))
		eq(a["villagers"], b["villagers"], "villagers identical for chunk %s" % str(chunk))


func test_generation_is_order_independent() -> void:
	var gen_a := WorldGen.new(555)
	var gen_b := WorldGen.new(555)
	var forward: Array = []
	for chunk in PROBE_CHUNKS:
		forward.append(gen_a.generate_chunk(chunk)["tiles"])
	var backward: Array = []
	var reversed := PROBE_CHUNKS.duplicate()
	reversed.reverse()
	for chunk in reversed:
		backward.append(gen_b.generate_chunk(chunk)["tiles"])
	backward.reverse()
	eq(forward, backward, "chunk contents independent of generation order")


func test_different_seeds_differ() -> void:
	var gen_a := WorldGen.new(1)
	var gen_b := WorldGen.new(2)
	var any_different := false
	for chunk in PROBE_CHUNKS:
		if gen_a.generate_chunk(chunk)["tiles"] != gen_b.generate_chunk(chunk)["tiles"]:
			any_different = true
			break
	check(any_different, "different seeds produce different worlds")


func test_spawn_area_is_safe_grass() -> void:
	for seed_value in [1, 99, 987654]:
		var gen := WorldGen.new(seed_value)
		var safe := int(Balance.world().get("spawn_safe_radius", 3))
		for pos in Hex.ring_area(Vector2i.ZERO, safe):
			var chunk_pos := Vector2i(
				WorldGen._floor_div(pos.x, gen.chunk_size()),
				WorldGen._floor_div(pos.y, gen.chunk_size()))
			var tiles: PackedByteArray = gen.generate_chunk(chunk_pos)["tiles"]
			var idx := posmod(pos.y, gen.chunk_size()) * gen.chunk_size() + posmod(pos.x, gen.chunk_size())
			eq(tiles[idx], T.Tile.GRASS, "seed %d: %s is grass" % [seed_value, str(pos)])


func test_dark_areas_keep_distance_from_origin() -> void:
	var gen := WorldGen.new(2024)
	var min_distance := int(Balance.world().get("dark_min_distance_from_origin", 14))
	for cy in range(-3, 4):
		for cx in range(-3, 4):
			var area: WorldGen.DarkArea = gen.dark_area_at_cell(Vector2i(cx, cy))
			if area != null:
				check(Hex.distance(area.center, Vector2i.ZERO) >= min_distance + area.radius,
					"dark area %s clears the spawn" % area.id)


func test_dark_areas_avoid_villages() -> void:
	var gen := WorldGen.new(31415)
	var clearance := int(Balance.world().get("dark_village_clearance", 4))
	var found_area := false
	for cy in range(-4, 5):
		for cx in range(-4, 5):
			var area: WorldGen.DarkArea = gen.dark_area_at_cell(Vector2i(cx, cy))
			if area == null:
				continue
			found_area = true
			var reach: int = area.radius + int(Balance.world().get("village_radius", 5)) + clearance
			for village in gen.villages_near_rect(
					area.center.x - reach, area.center.y - reach, reach * 2 + 1, reach * 2 + 1):
				check(Hex.distance(area.center, village.center) >= area.radius + village.radius + clearance,
					"village never inside dark area %s" % area.id)
	check(found_area, "probe found at least one dark area")


func test_dark_area_has_reachable_crystal() -> void:
	var gen := WorldGen.new(777)
	var found := false
	for cy in range(-4, 5):
		for cx in range(-4, 5):
			var area: WorldGen.DarkArea = gen.dark_area_at_cell(Vector2i(cx, cy))
			if area == null:
				continue
			found = true
			var chunk_pos := Vector2i(
				WorldGen._floor_div(area.crystal_pos.x, gen.chunk_size()),
				WorldGen._floor_div(area.crystal_pos.y, gen.chunk_size()))
			var tiles: PackedByteArray = gen.generate_chunk(chunk_pos)["tiles"]
			var idx := posmod(area.crystal_pos.y, gen.chunk_size()) * gen.chunk_size() \
				+ posmod(area.crystal_pos.x, gen.chunk_size())
			eq(tiles[idx], T.Tile.CRYSTAL, "crystal tile present at %s" % str(area.crystal_pos))
			# Its neighbors were carved walkable-or-decorated (never water/hill).
			var world := HexWorld.new(777)
			for dir in 6:
				var neighbor_tile := world.generated_tile(Hex.neighbor(area.crystal_pos, dir))
				check(neighbor_tile != T.Tile.WATER and neighbor_tile != T.Tile.HILL,
					"crystal approach carved at %s" % area.id)
	check(found, "probe found at least one dark area")


func test_villages_have_villagers_on_path() -> void:
	var gen := WorldGen.new(4242)
	var found := false
	for cy in range(-4, 5):
		for cx in range(-4, 5):
			var village: WorldGen.Village = gen.village_at_cell(Vector2i(cx, cy))
			if village == null:
				continue
			found = true
			check(village.villagers.size() >= int(Balance.world().get("village_min_villagers", 2)) - 1,
				"village at %s has villagers" % str(village.center))
			for villager in village.villagers:
				eq(village.tiles.get(villager["pos"], -1), T.Tile.PATH,
					"villager %s stands on a path tile" % villager["id"])
	check(found, "probe found at least one village")
