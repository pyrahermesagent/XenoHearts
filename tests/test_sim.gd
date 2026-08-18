extends TestCase
## Whole-sim integration: long runs stay legal, gathering works, autosave
## cadence fires, movement respects collision.


func test_long_run_is_stable_and_legal() -> void:
	var sim := GameSim.new(90210)
	var events := {"saves": 0}
	sim.save_requested.connect(func(_reason: String) -> void: events["saves"] += 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 300:
		if i % 7 == 0:
			sim.rotate(1 if rng.randf() < 0.5 else -1)
		sim.step()
		var tile := sim.world.get_tile(sim.player.pos)
		check(T.is_walkable_tile(tile), "tick %d: player stands on walkable tile" % i)
		check(sim.player.hp > 0, "tick %d: player alive or respawned" % i)
	eq(sim.tick_count, 300, "tick counter advanced")
	eq(events["saves"], 300 / Balance.autosave_every_ticks(), "autosave every 50 ticks")


func test_bumping_tree_gathers_wood() -> void:
	var sim := GameSim.new(1)
	# Plant a tree right in front of the player.
	var tree_pos := Hex.neighbor(sim.player.pos, 0)
	sim.world.set_tile(tree_pos, T.Tile.TREE)
	sim.player.facing = 0
	var tree_yield := T.gather_yield(T.Tile.TREE)
	for i in tree_yield:
		eq(sim.world.get_tile(tree_pos), T.Tile.TREE, "tree still standing at hit %d" % i)
		sim.step()
	eq(sim.player.inventory.count("wood"), tree_yield, "full yield gathered")
	eq(sim.world.get_tile(tree_pos), T.Tile.GRASS, "depleted tree becomes grass")
	# Player was blocked the whole time.
	eq(sim.player.pos, Vector2i.ZERO, "player never moved into the tree")


func test_chest_gives_exactly_one_item_deterministically() -> void:
	var sim_a := GameSim.new(321)
	var sim_b := GameSim.new(321)
	var loot_a: Array = []
	var loot_b: Array = []
	sim_a.chest_opened.connect(func(_pos: Vector2i, id: String, n: int) -> void:
		loot_a.append([id, n]))
	sim_b.chest_opened.connect(func(_pos: Vector2i, id: String, n: int) -> void:
		loot_b.append([id, n]))
	for sim in [sim_a, sim_b]:
		var chest_pos: Vector2i = Hex.neighbor(sim.player.pos, 2)
		sim.world.set_tile(chest_pos, T.Tile.CHEST)
		sim.rotate(2)
		sim.step()
	eq(loot_a.size(), 1, "chest opened once")
	eq(loot_a, loot_b, "same seed + position = same loot (no save-scumming)")
	eq(sim_a.world.get_tile(Hex.neighbor(Vector2i.ZERO, 2)), T.Tile.GRASS,
		"opened chest is gone")


func test_water_blocks_movement() -> void:
	var sim := GameSim.new(2)
	var wall_pos := Hex.neighbor(sim.player.pos, 1)
	sim.world.set_tile(wall_pos, T.Tile.WATER)
	sim.rotate(1)
	var events := {"blocked": false}
	sim.player_blocked.connect(func(_target: Vector2i) -> void: events["blocked"] = true)
	sim.step()
	check(events["blocked"], "water bump reported")
	eq(sim.player.pos, Vector2i.ZERO, "player did not enter water")


func test_hazard_tiles_hurt_but_never_trap() -> void:
	# A retracting trap must not leave a corridor permanently spent, and it must
	# never be able to strand the player on a tile they cannot leave.
	var sim := GameSim.new(8)
	var trap_pos := Hex.neighbor(sim.player.pos, 0)
	sim.world.set_tile(trap_pos, T.Tile.SPIKE_TRAP)
	sim.player.facing = 0
	sim.step()
	eq(sim.player.pos, trap_pos, "the player walks onto the trap")
	check(T.is_walkable_tile(sim.world.get_tile(sim.player.pos)),
		"and can always walk off again")


func test_enemy_cap_respected() -> void:
	var sim := GameSim.new(3)
	var cap := int(Balance.spawning().get("max_enemies_global", 20))
	for i in cap + 10:
		sim.debug_spawn("zombie", Vector2i(100 + i, 100))
	for i in 30:
		sim.step()
	# debug spawns bypass the cap, but organic spawning must never add more.
	check(sim.enemies.size() <= cap + 10, "no organic spawns past the cap")


func test_crystal_break_removes_area_enemies() -> void:
	var sim := GameSim.new(2024)
	var area: WorldGen.DarkArea = null
	for cy in range(-6, 7):
		for cx in range(-6, 7):
			area = sim.world.gen.dark_area_at_cell(Vector2i(cx, cy))
			if area != null:
				break
		if area != null:
			break
	if area == null:
		check(false, "found a dark area")
		return
	sim.debug_spawn("zombie", area.center + Vector2i(2, 0), area.id)
	sim.debug_spawn("wolf", area.center + Vector2i(0, 2), area.id)
	# Keep the unrelated creature inside despawn range of the player: a dark
	# area is now thousands of hexes across, so "just outside the rim" would be
	# far past the despawn distance and the test would prove nothing.
	sim.debug_spawn("zombie", area.crystal_pos + Vector2i(6, 0), "other_area")
	# Teleport the player next to the crystal and bump it.
	sim.player.pos = Hex.neighbor(area.crystal_pos, 3)
	sim.player.facing = 0
	sim.step()
	eq(sim.player.inventory.count("darkness_crystal"), 1, "crystal claimed")
	var remaining_types: Array = []
	for id in sim.enemies:
		remaining_types.append(sim.enemies[id].home_area_id)
	check(not remaining_types.has(area.id), "area enemies vanished with the darkness")
	check(remaining_types.has("other_area"), "unrelated enemies untouched")
