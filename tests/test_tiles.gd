extends TestCase
## The tile property table: the guard that makes 30 tile ids safe to extend.
##
## Tile ints are written raw into chunk byte arrays and persisted inside save
## deltas, so a renumbering would silently turn a saved treasure chest into a
## wall. These tests freeze the numbering and prove the data-driven property
## table is complete — a missing entry would make a tile silently unwalkable
## everywhere in the world.


func test_frozen_ids() -> void:
	# Spot-check the boundaries of every block. If one of these ever fails,
	# somebody renumbered the enum and every existing save is now wrong.
	eq(T.Tile.GRASS, 0, "GRASS is 0")
	eq(T.Tile.PATH, 8, "PATH is 8 (end of the v1 block)")
	eq(T.Tile.BOULDER, 9, "BOULDER opens the gathering block")
	eq(T.Tile.VOID_VEIN, 13, "VOID_VEIN is 13")
	eq(T.Tile.BONE_PILE, 14, "BONE_PILE closes the gathering block")
	eq(T.Tile.DUNGEON_WALL, 16, "DUNGEON_WALL is 16")
	eq(T.Tile.SPIKE_TRAP, 29, "SPIKE_TRAP closes the dungeon block")
	eq(T.TILE_COUNT, 30, "thirty tiles, 30..63 reserved")
	eq(T.NAMES.size(), T.TILE_COUNT, "one name per tile")


func test_every_tile_has_a_config_entry() -> void:
	var table := Balance.tiles()
	for tile in T.TILE_COUNT:
		var name := T.NAMES[tile]
		check(table.has(name), "balance.json tiles has an entry for %s" % name)
		eq(T.tile_by_name(name), tile, "%s resolves back to %d" % [name, tile])


func test_walkability_is_sane() -> void:
	# The originals must not have changed: an existing save's player could be
	# standing on any of them.
	check(T.is_walkable_tile(T.Tile.GRASS), "grass is walkable")
	check(T.is_walkable_tile(T.Tile.PATH), "path is walkable")
	check(not T.is_walkable_tile(T.Tile.WATER), "water is not walkable")
	check(not T.is_walkable_tile(T.Tile.HILL), "hills are not walkable")
	check(not T.is_walkable_tile(T.Tile.TREE), "trees are not walkable")
	check(not T.is_walkable_tile(T.Tile.BUILDING), "buildings are not walkable")
	# Dungeon floors must be walkable or no dungeon is enterable.
	check(T.is_walkable_tile(T.Tile.DUNGEON_FLOOR), "dungeon floor is walkable")
	check(T.is_walkable_tile(T.Tile.ROOM_FLOOR), "room floor is walkable")
	check(T.is_walkable_tile(T.Tile.GATE_OPEN), "an opened gate is walkable")
	check(T.is_walkable_tile(T.Tile.DUNGEON_GATEWAY), "the entrance is walkable")
	check(T.is_walkable_tile(T.Tile.SPIKE_TRAP), "a trap is walkable — that is the trap")
	# Walls must not be.
	for tile in [T.Tile.DUNGEON_WALL, T.Tile.RUIN_WALL, T.Tile.SECRET_WALL,
			T.Tile.BOSS_GATE]:
		check(not T.is_walkable_tile(tile), "%s blocks movement" % T.tile_name(tile))


func test_secret_walls_are_indistinguishable_from_walls() -> void:
	# The entire secret-room mechanic rests on this: if a secret wall rendered
	# or behaved differently from an ordinary wall, there would be no secret.
	var wall := T.props(T.Tile.DUNGEON_WALL)
	var secret := T.props(T.Tile.SECRET_WALL)
	eq(secret.get("fill", ""), wall.get("fill", ""), "same fill colour")
	eq(secret.get("dark_fill", ""), wall.get("dark_fill", ""), "same dark fill")
	eq(T.is_walkable_tile(T.Tile.SECRET_WALL), T.is_walkable_tile(T.Tile.DUNGEON_WALL),
		"same walkability")


func test_gathering_nodes_declare_a_yield() -> void:
	var expected := {
		T.Tile.TREE: "wood",
		T.Tile.ORE: "rare_ore",
		T.Tile.BOULDER: "stone",
		T.Tile.REED: "plant_fiber",
		T.Tile.GLOWCAP: "glow_cap",
		T.Tile.IRONWOOD: "ironwood",
		T.Tile.VOID_VEIN: "void_shard",
		T.Tile.BONE_PILE: "grave_dust",
		T.Tile.DUNGEON_ORE: "void_shard",
	}
	for tile in expected:
		eq(T.gather_item(tile), str(expected[tile]),
			"%s yields %s" % [T.tile_name(tile), expected[tile]])
		check(T.gather_yield(tile) > 0, "%s has a positive yield" % T.tile_name(tile))
		check(T.is_interactable_tile(tile), "%s is interactable" % T.tile_name(tile))
		check(Balance.items().has(T.gather_item(tile)),
			"%s yields a real item" % T.tile_name(tile))


func test_interactables_are_not_walkable() -> void:
	# Bumping is the only verb: a tile you can stand on can never be bumped.
	for tile in T.TILE_COUNT:
		if T.is_interactable_tile(tile):
			check(not T.is_walkable_tile(tile),
				"%s cannot be both walkable and interactable" % T.tile_name(tile))


func test_hazards_declare_damage_and_retract() -> void:
	check(T.is_hazard(T.Tile.SPIKE_TRAP), "spike trap is a hazard")
	check(T.hazard_damage(T.Tile.SPIKE_TRAP) > 0, "it hurts")
	check(T.hazard_retract_ticks(T.Tile.SPIKE_TRAP) > 0,
		"it retracts, so a corridor is never permanently spent")
	eq(T.hazard_damage(T.Tile.GRASS), 0, "grass is not a hazard")


func test_masks_match_the_predicates() -> void:
	# The bitmasks are the hot path; they must agree with the per-tile answers.
	for tile in T.TILE_COUNT:
		eq((T.walkable_mask() >> tile) & 1, 1 if T.is_walkable_tile(tile) else 0,
			"walkable mask bit %d" % tile)
		eq((T.interactable_mask() >> tile) & 1, 1 if T.is_interactable_tile(tile) else 0,
			"interactable mask bit %d" % tile)


func test_out_of_range_is_safe() -> void:
	check(not T.is_walkable_tile(-1), "negative tile is not walkable")
	check(not T.is_walkable_tile(T.TILE_COUNT), "past the end is not walkable")
	eq(T.gather_item(999), "", "unknown tile yields nothing")
	eq(T.tile_by_name("NOT_A_TILE"), -1, "unknown name resolves to -1")
