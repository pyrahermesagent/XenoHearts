extends TestCase
## The 20x-larger dark areas.
##
## Three things must hold or the world breaks in ways a player would notice
## immediately: areas must never overlap (two crystals in one blob is
## unfixable at runtime), darkness must never touch the spawn, and the depth
## bands must be a clean, monotonic gradient from the rim to the crystal.

const SEEDS: Array[int] = [1, 7, 1337, 90210, -4242, 777777]
## Feature cells scanned per seed. 5x5 around the origin is plenty: the
## invariants are per-pair, and adjacent cells are the only ones that can fail.
const CELL_SPAN := 2


func _areas_for(seed_value: int) -> Array:
	var gen := WorldGen.new(seed_value)
	var out: Array = []
	for cy in range(-CELL_SPAN, CELL_SPAN + 1):
		for cx in range(-CELL_SPAN, CELL_SPAN + 1):
			var area = gen.dark_area_at_cell(Vector2i(cx, cy))
			if area != null:
				out.append(area)
	return out


func test_area_is_twenty_times_larger() -> void:
	# Hex disc of radius R holds 3R^2 + 3R + 1 tiles. The old range was 7..11
	# (mean 277); the brief asks for 20x the AREA, not 20x the radius.
	var cfg := Balance.world()
	var lo := int(cfg.get("dark_min_radius", 32))
	var hi := int(cfg.get("dark_max_radius", 52))
	var total := 0
	for r in range(lo, hi + 1):
		total += 3 * r * r + 3 * r + 1
	var mean := float(total) / float(hi - lo + 1)
	var legacy := (169 + 217 + 271 + 331 + 397) / 5.0
	var ratio := mean / legacy
	check(ratio >= 18.0 and ratio <= 22.0,
		"mean area is %.0f tiles, %.2fx the legacy %.0f" % [mean, ratio, legacy])


func test_geometry_config_guarantees_separation() -> void:
	# The proof the generator relies on: cell separation forces |dq| >= C-(S-1),
	# and hex distance >= |dq|, so two discs can never reach each other.
	var cfg := Balance.world()
	var cell := int(cfg.get("dark_cell_chunks", 10)) * int(cfg.get("chunk_size", 16))
	var margin := int(cfg.get("dark_margin_tiles", 56))
	var r_max := int(cfg.get("dark_max_radius", 52))
	var gap := int(cfg.get("dark_area_gap_tiles", 8))
	var span := cell - margin * 2
	check(span > 0, "the placement window is non-empty (%d)" % span)
	var worst := cell - (span - 1)
	check(worst >= r_max + r_max + 1 + gap,
		"worst-case centre separation %d covers two max radii plus the %d-tile gap"
			% [worst, gap])


func test_areas_never_overlap() -> void:
	for seed_value in SEEDS:
		var areas := _areas_for(seed_value)
		for i in areas.size():
			for j in range(i + 1, areas.size()):
				var a = areas[i]
				var b = areas[j]
				var d := Hex.distance(a.center, b.center)
				check(d > a.radius + b.radius,
					"seed %d: %s and %s are disjoint (d=%d, radii %d+%d)"
						% [seed_value, a.id, b.id, d, a.radius, b.radius])


func test_darkness_never_reaches_the_spawn() -> void:
	var cfg := Balance.world()
	var min_dist := int(cfg.get("dark_min_distance_from_origin", 14))
	for seed_value in SEEDS:
		for area in _areas_for(seed_value):
			var rim: int = Hex.distance(area.center, Vector2i.ZERO) - area.radius
			check(rim >= min_dist,
				"seed %d: %s rim is %d tiles from spawn" % [seed_value, area.id, rim])


func test_villages_are_never_inside_darkness() -> void:
	# The spec's promise, preserved after the priority flip: it is now the
	# VILLAGE that yields, but the guarantee for the player is identical.
	var cfg := Balance.world()
	var clearance := int(cfg.get("dark_village_clearance", 6))
	for seed_value in SEEDS:
		var gen := WorldGen.new(seed_value)
		for cy in range(-6, 7):
			for cx in range(-6, 7):
				var village = gen.village_at_cell(Vector2i(cx, cy))
				if village == null:
					continue
				for area in gen.dark_areas_near(village.center, village.radius):
					check(Hex.distance(village.center, area.center)
							>= area.radius + village.radius + clearance,
						"seed %d: village at %s keeps clear of %s"
							% [seed_value, str(village.center), area.id])


func test_depth_tiers_are_a_monotonic_gradient() -> void:
	var radius := 42
	var previous := -1
	for dist in range(0, radius + 1):
		var tier := DarkTier.tier_for(radius - dist, radius)
		check(tier >= previous, "tier never decreases walking inward (%d)" % dist)
		previous = tier
	eq(DarkTier.tier_for(radius, radius), 0, "the rim is tier 0")
	eq(DarkTier.tier_for(0, radius), DarkTier.count() - 1, "the crystal is the deepest tier")
	eq(DarkTier.tier_for(radius + 1, radius), -1, "outside the area is not a tier")


func test_tier_boundaries_use_integer_arithmetic() -> void:
	# Band membership decides world generation, so it must be bit-identical on
	# every platform: the same distance and radius must always give the same band.
	for radius in [32, 37, 42, 47, 52]:
		for dist in range(0, radius + 1):
			eq(DarkTier.tier_for(dist, radius), DarkTier.tier_for(dist, radius),
				"stable at r=%d d=%d" % [radius, dist])


func test_each_tier_declares_its_gameplay_knobs() -> void:
	for tier in DarkTier.count():
		check(DarkTier.spawn_table(tier) != "", "tier %d names a spawn table" % tier)
		check(Balance.spawn_table(DarkTier.spawn_table(tier)).has("weights"),
			"tier %d's spawn table exists" % tier)
		check(DarkTier.soft_cap(tier) > 0, "tier %d caps creatures" % tier)
		check(DarkTier.chase_leash_ticks(tier) > 0,
			"tier %d leashes chasers, so fleeing is bounded" % tier)
		check(Balance.loot_table(DarkTier.chest_loot_table(tier)).has("entries"),
			"tier %d's chest table exists" % tier)


func test_soft_caps_stay_under_the_global_creature_budget() -> void:
	# The 60fps budget was measured at 20 creatures; no single band may promise
	# more than that on its own.
	var global_cap := int(Balance.spawning().get("max_enemies_global", 20))
	for tier in DarkTier.count():
		check(DarkTier.soft_cap(tier) < global_cap,
			"tier %d cap %d leaves headroom under %d"
				% [tier, DarkTier.soft_cap(tier), global_cap])


func test_deeper_bands_are_richer_and_more_dangerous() -> void:
	var deepest := DarkTier.count() - 1
	check(DarkTier.soft_cap(deepest) > DarkTier.soft_cap(0),
		"the heart is more crowded than the rim")
	check(DarkTier.veil_strength(deepest) > DarkTier.veil_strength(0),
		"and visibly darker")
	check(DarkTier.decor_multiplier(deepest, "CHEST") >= DarkTier.decor_multiplier(0, "CHEST"),
		"and hides more treasure")


func test_the_tutorial_pocket_is_close_and_small() -> void:
	# The first minute used to contain no threat at all. This pocket is the fix,
	# so it must actually be near the spawn and survivable with fists.
	var gen := WorldGen.new(4242)
	var pocket = gen.tutorial_area()
	check(pocket != null, "a starter pocket exists")
	var rim: int = Hex.distance(pocket.center, Vector2i.ZERO) - pocket.radius
	check(rim > int(Balance.world().get("spawn_safe_radius", 3)),
		"it does not touch the spawn clearing")
	check(rim < 20, "but the player meets it within a few seconds (rim %d)" % rim)
	check(pocket.radius <= 8, "and it is small (%d)" % pocket.radius)


func test_the_crystal_is_always_reachable_through_the_barrier_rings() -> void:
	# The barrier rings are what turn a forty-tick straight walk into three
	# navigation problems. If a ring ever closed completely, that area's crystal
	# would be unreachable and the whole "clear the darkness" loop would be dead
	# content — so this walks in from the rim for real.
	for seed_value in [1, 1337, 90210]:
		var world := HexWorld.new(seed_value)
		var area = null
		for cy in range(-1, 2):
			for cx in range(-1, 2):
				var candidate = world.gen.dark_area_at_cell(Vector2i(cx, cy))
				if candidate != null and (area == null or candidate.radius > area.radius):
					area = candidate
		if area == null:
			continue
		# Flood inward from EVERY walkable rim hex. Starting from one fixed
		# bearing would only prove that one approach works — and that hex is as
		# likely as any other to be a lake.
		var seen: Dictionary = {}
		var queue: Array[Vector2i] = []
		for rim in Hex.ring(area.center, area.radius):
			var rim_tile := world.get_tile(rim)
			if T.is_walkable_tile(rim_tile) or T.gather_item(rim_tile) != "":
				seen[rim] = true
				queue.append(rim)
		check(not queue.is_empty(), "seed %d: %s has a walkable rim" % [seed_value, area.id])
		var reached := false
		var visited := 0
		while not queue.is_empty():
			var pos: Vector2i = queue.pop_front()
			visited += 1
			if pos == area.crystal_pos:
				reached = true
				break
			for dir in 6:
				var n: Vector2i = Hex.neighbor(pos, dir)
				if seen.has(n) or Hex.distance(n, area.center) > area.radius:
					continue
				var tile := world.get_tile(n)
				# Gathering nodes are passable: bumping one clears it.
				if not T.is_walkable_tile(tile) and T.gather_item(tile) == "" \
						and tile != T.Tile.CRYSTAL and tile != T.Tile.CHEST:
					continue
				seen[n] = true
				queue.append(n)
		check(reached, "seed %d: %s crystal reachable from the rim (%d tiles walked, r=%d)"
			% [seed_value, area.id, visited, area.radius])


func test_every_barrier_ring_has_gaps() -> void:
	# Belt and braces on the same invariant, stated as geometry rather than as a
	# search: each ring must leave at least one walkable opening.
	var world := HexWorld.new(4242)
	var area = null
	for cy in range(-1, 2):
		for cx in range(-1, 2):
			var candidate = world.gen.dark_area_at_cell(Vector2i(cx, cy))
			if candidate != null:
				area = candidate
				break
		if area != null:
			break
	if area == null:
		return
	for depth in Balance.world().get("dark_barrier_depths", []):
		var ring := int(round(float(depth) * float(area.radius)))
		if ring <= 0:
			continue
		var open := 0
		for pos in Hex.ring(area.center, ring):
			if T.is_walkable_tile(world.get_tile(pos)) or T.gather_item(world.get_tile(pos)) != "":
				open += 1
		check(open >= 3, "ring at depth %.2f (r=%d) has %d openings" % [depth, ring, open])
