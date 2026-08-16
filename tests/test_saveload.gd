extends TestCase
## Save/load: full JSON round trips preserve every piece of game state.


func _play_a_bit(sim: GameSim) -> void:
	# Gather from a planted tree, take some damage, start a quest, edit gear.
	var tree_pos := Hex.neighbor(sim.player.pos, 0)
	sim.world.set_tile(tree_pos, T.Tile.TREE)
	sim.player.facing = 0
	sim.step()
	sim.step()
	sim.player.inventory.add("iron_armor", 1)
	sim.player.equip("iron_armor")
	sim.player.tick_regen()  # fill up to the armored max, then get hurt
	sim.player.take_damage(2)
	sim.quests.start({"villager_id": "v_5_5_1", "kind": "fetch", "item": "wood",
		"count": 30, "progress": 0, "reward": {"rare_ore": 9}})
	sim.quests.record_kill("zombie")


func test_round_trip_preserves_state() -> void:
	var sim := GameSim.new(777123)
	_play_a_bit(sim)
	var json := SaveCodec.to_json(sim)
	var restored := SaveCodec.from_json(json)
	check(restored != null, "restore succeeds")
	if restored == null:
		return
	eq(restored.world_seed, sim.world_seed, "seed preserved")
	eq(restored.tick_count, sim.tick_count, "tick count preserved")
	eq(restored.player.pos, sim.player.pos, "player position preserved")
	eq(restored.player.facing, sim.player.facing, "facing preserved")
	eq(restored.player.hp, sim.player.hp, "hp preserved")
	eq(restored.player.weapon_id, sim.player.weapon_id, "weapon preserved")
	eq(restored.player.armor_id, sim.player.armor_id, "armor preserved")
	eq(restored.player.inventory.all_items(), sim.player.inventory.all_items(),
		"inventory preserved")
	eq(restored.quests.export_state(), sim.quests.export_state(), "quests preserved")
	eq(restored.world.deltas, sim.world.deltas, "world deltas preserved")


func test_double_round_trip_is_stable() -> void:
	var sim := GameSim.new(31337)
	_play_a_bit(sim)
	var once := SaveCodec.from_json(SaveCodec.to_json(sim))
	var twice := SaveCodec.from_json(SaveCodec.to_json(once))
	eq(SaveCodec.to_dict(twice), SaveCodec.to_dict(once), "save format is a fixpoint")


func test_restored_world_regenerates_identically() -> void:
	var sim := GameSim.new(90001)
	var probe := Vector2i(37, -22)
	var original_tile := sim.world.get_tile(probe)
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	eq(restored.world.get_tile(probe), original_tile,
		"same seed regenerates the same terrain after load")


func test_regen_grace_survives_reload() -> void:
	var sim := GameSim.new(60606)
	sim.player.take_damage(1)
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	restored.player.tick_regen()
	check(restored.player.hp < restored.player.max_hp(),
		"save-scumming does not skip the regen grace period")


func test_large_seed_survives_json() -> void:
	var big_seed := (1 << 53) + 1  # beyond float64 integer precision
	var sim := GameSim.new(big_seed)
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	eq(restored.world_seed, big_seed, "64-bit seed round trips exactly")


func test_corrupt_or_empty_saves_rejected() -> void:
	eq(SaveCodec.from_json(""), null, "empty save rejected")
	eq(SaveCodec.from_json("not json at all"), null, "garbage rejected")
	eq(SaveCodec.from_json("[1,2,3]"), null, "non-object rejected")
	eq(SaveCodec.from_json("{}"), null, "object without seed rejected")


func test_gathered_tree_stays_gone_after_load() -> void:
	var sim := GameSim.new(5150)
	var tree_pos := Hex.neighbor(sim.player.pos, 0)
	sim.world.set_tile(tree_pos, T.Tile.TREE)
	sim.player.facing = 0
	for i in int(Balance.world().get("tree_yield", 3)):
		sim.step()
	eq(sim.world.get_tile(tree_pos), T.Tile.GRASS, "tree depleted")
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	eq(restored.world.get_tile(tree_pos), T.Tile.GRASS, "tree still gone after load")
	eq(restored.player.inventory.count("wood"),
		int(Balance.world().get("tree_yield", 3)), "wood kept after load")
