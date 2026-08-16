extends TestCase
## Combat: attack patterns, weapon cadence, armor HP, regen, kill credit.


func test_attack_patterns() -> void:
	var pos := Vector2i(0, 0)
	eq(GameSim.attack_tiles(pos, 0, "line1"), [Vector2i(1, 0)], "line1 hits ahead")
	eq(GameSim.attack_tiles(pos, 0, "line2"), [Vector2i(1, 0), Vector2i(2, 0)],
		"line2 reaches two hexes")
	var arc := GameSim.attack_tiles(pos, 0, "arc3")
	eq(arc.size(), 3, "arc3 covers three hexes")
	check(Vector2i(1, 0) in arc and Vector2i(1, -1) in arc and Vector2i(0, 1) in arc,
		"arc3 covers front and both diagonals")
	var all := GameSim.attack_tiles(pos, 2, "all6")
	eq(all.size(), 6, "all6 covers every neighbor")
	for dir in 6:
		check(Hex.neighbor(pos, dir) in all, "all6 includes direction %d" % dir)


func test_player_attack_kills_adjacent_enemy() -> void:
	var sim := GameSim.new(11)
	sim.player.facing = 0
	var enemy_pos := Hex.neighbor(sim.player.pos, 0)
	var enemy := sim.debug_spawn("zombie", enemy_pos)
	# GDScript lambdas capture locals by value, so use a mutable container.
	var events := {"died": false}
	sim.enemy_died.connect(func(_enemy: Enemy) -> void: events["died"] = true)
	# Zombie has 3 HP, bare hands do 1: three ticks facing it should kill it
	# (it may take swings at us meanwhile; that's fine).
	for i in 5:
		if events["died"]:
			break
		sim.step()
	check(events["died"], "facing auto-attack eventually kills the zombie")
	check(not sim.enemies.has(enemy.id), "dead enemy removed from the sim")


func test_kill_credits_quest() -> void:
	var sim := GameSim.new(12)
	sim.quests.start({"villager_id": "v_9_9_0", "kind": "kill", "enemy": "zombie",
		"count": 1, "progress": 0, "reward": {"wood": 1}})
	sim.player.facing = 0
	sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, 0))
	for i in 6:
		sim.step()
	eq(int(sim.quests.active["v_9_9_0"]["progress"]), 1, "kill recorded on quest")


func test_armor_extends_hp() -> void:
	var player := PlayerState.new()
	eq(player.max_hp(), int(Balance.player().get("base_hp", 2)), "base HP without armor")
	player.inventory.add("iron_armor", 1)
	check(player.equip("iron_armor"), "equipping owned armor works")
	eq(player.max_hp(), player.base_hp() + int(Balance.armors()["iron_armor"]["bonus_hp"]),
		"armor bonus applied")
	eq(player.hp, player.base_hp(), "equipping never grants HP directly")
	player.tick_regen()
	eq(player.hp, player.max_hp(), "out-of-combat regen fills the new max next tick")
	check(not player.equip("ultimate_armor"), "cannot equip unowned gear")


func test_damage_death_respawn_keeps_items() -> void:
	var player := PlayerState.new()
	player.pos = Vector2i(40, 40)
	player.inventory.add("wood", 77)
	var events := {"died": false}
	player.died.connect(func() -> void: events["died"] = true)
	player.take_damage(999)
	check(events["died"], "lethal damage emits died")
	player.respawn()
	eq(player.pos, Vector2i.ZERO, "respawn at the origin spawn point")
	eq(player.hp, player.max_hp(), "respawn restores HP")
	eq(player.inventory.count("wood"), 77, "items survive death")


func test_regen_after_grace_period() -> void:
	var player := PlayerState.new()
	player.take_damage(1)
	check(player.hp < player.max_hp(), "damaged")
	var grace_ticks := int(ceilf(
		float(Balance.player().get("regen_after_seconds", 20.0)) / Balance.tick_seconds()))
	# The damage tick itself already counts one increment, so a full
	# grace_ticks of calls still keeps the player damaged (strict >).
	for i in grace_ticks:
		player.tick_regen()
	check(player.hp < player.max_hp(), "no regen inside the grace period")
	player.tick_regen()
	eq(player.hp, player.max_hp(), "full replenish after the grace period")


func test_armor_swap_cannot_heal() -> void:
	var player := PlayerState.new()
	player.inventory.add("iron_armor", 1)
	player.inventory.add("wooden_armor", 1)
	player.equip("iron_armor")
	player.tick_regen()  # fill up to the armored max before the fight
	player.take_damage(2)
	var hp_before := player.hp
	player.equip("wooden_armor")
	player.equip("iron_armor")
	eq(player.hp, hp_before, "armor-swap round trip is not a free heal")
	player.unequip_armor()
	player.equip("iron_armor")
	check(player.hp <= hp_before, "unequip/re-equip cannot heal either")


func test_weapon_cadence() -> void:
	var player := PlayerState.new()
	player.inventory.add("hammer", 1)
	player.equip("hammer")  # period_ticks = 2
	check(player.try_attack(), "first tick attacks")
	check(not player.try_attack(), "second tick on cooldown")
	check(player.try_attack(), "third tick attacks again")


func test_wolf_only_bites_head_on() -> void:
	var sim := GameSim.new(13)
	# Pin a wolf adjacent to the player, facing away.
	var wolf := sim.debug_spawn("wolf", Hex.neighbor(sim.player.pos, 0))
	wolf.facing = 0  # facing east, player is to its west
	var hp_before := sim.player.hp
	wolf.step(sim)  # should only turn, not bite
	eq(sim.player.hp, hp_before, "wolf cannot bite while not facing the player")
	wolf.facing = 3  # now staring right at the player
	wolf.step(sim)
	check(sim.player.hp < hp_before, "head-on wolf bites")
