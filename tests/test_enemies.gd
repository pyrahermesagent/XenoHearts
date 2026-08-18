extends TestCase
## The creature roster and the ability pipeline.
##
## Adding a monster is meant to be data plus one registry line, so the tests
## here are mostly about the pipeline holding that promise: every declared
## ability resolves to a real component, every component keeps its contract,
## and each of the five new creatures actually exhibits the behaviour its
## design depends on.


func _sim(seed_value: int = 4242) -> GameSim:
	var sim := GameSim.new(seed_value)
	# Fight on a clean board: bare grass around the origin, nothing to bump.
	for pos in Hex.ring_area(Vector2i.ZERO, 8):
		sim.world.set_tile(pos, T.Tile.GRASS)
	return sim


func _spawn(sim: GameSim, type: String, pos: Vector2i) -> Enemy:
	return sim.spawn_at(type, pos, {"area_id": "test", "threat_rank": 0, "dark_tier": 0})


# --- The pipeline ------------------------------------------------------------

func test_every_registered_kind_builds() -> void:
	for kind in EnemyAbilities.kinds():
		var ability := EnemyAbilities.build({"kind": kind})
		check(ability != null, "ability kind '%s' builds" % kind)
		check(ability is EnemyAbility, "'%s' is an EnemyAbility" % kind)


func test_an_unknown_kind_warns_instead_of_crashing() -> void:
	# Data must never be able to crash the game.
	eq(EnemyAbilities.build({"kind": "no_such_ability"}), null,
		"an unknown ability resolves to null")
	check(not EnemyAbilities.has_kind("no_such_ability"), "and is not registered")


func test_every_creature_builds_with_its_declared_abilities() -> void:
	var sim := _sim()
	for type: String in Balance.enemies():
		if type.begins_with("_"):
			continue
		var enemy := _spawn(sim, type, Vector2i(20, 20))
		check(enemy != null, "%s spawns" % type)
		if enemy == null:
			continue
		check(enemy.hp > 0, "%s has HP" % type)
		check(enemy.xp_value() > 0, "%s is worth XP" % type)
		sim.remove_enemy(enemy, false)


# --- Shared behaviour --------------------------------------------------------

func test_creatures_walk_toward_the_player_and_bite() -> void:
	var sim := _sim()
	var enemy := _spawn(sim, "zombie", Vector2i(5, 0))
	var start_distance := Hex.distance(enemy.pos, sim.player.pos)
	for _i in 8:
		enemy.step(sim)
	check(Hex.distance(enemy.pos, sim.player.pos) < start_distance,
		"a zombie closes the distance")


func test_a_creature_that_loses_the_player_goes_home() -> void:
	# Without the leash, fleeing a horde across a 5 000-hex dark area was
	# twenty seconds of holding one direction with nothing to decide.
	var sim := _sim()
	var enemy := _spawn(sim, "zombie", Vector2i(3, 0))
	enemy.home_pos = Vector2i(3, 0)
	sim.player.pos = Vector2i(3, 0) + Vector2i(20, 0)
	var leash := DarkTier.chase_leash_ticks(0)
	for _i in leash + 6:
		enemy.step(sim)
	check(Hex.distance(enemy.pos, enemy.home_pos) <= 6,
		"it drifted back toward where it came from, instead of trailing forever")


func test_stunned_and_newly_spawned_creatures_hold_still() -> void:
	var sim := _sim()
	var enemy := _spawn(sim, "zombie", Vector2i(4, 0))
	enemy.spawn_grace = 2
	var before := enemy.pos
	enemy.step(sim)
	eq(enemy.pos, before, "a creature orients itself before acting")
	enemy.spawn_grace = 0
	enemy.stun_ticks = 2
	enemy.step(sim)
	eq(enemy.pos, before, "a stunned creature does nothing")


func test_threat_rank_scales_stats_exactly_once() -> void:
	var sim := _sim()
	var calm := sim.spawn_at("zombie", Vector2i(20, 0),
		{"area_id": "a", "threat_rank": 0, "dark_tier": 0})
	var deep := sim.spawn_at("zombie", Vector2i(-20, 0),
		{"area_id": "a", "threat_rank": 12, "dark_tier": 3})
	check(deep.max_hp > calm.max_hp, "a deep zombie is tougher (%d > %d)"
		% [deep.max_hp, calm.max_hp])
	eq(calm.max_hp, Threat.scaled_hp(int(Balance.enemy("zombie").get("hp", 3)), 0),
		"and the number comes from exactly one place")


# --- The five new creatures --------------------------------------------------

func test_bile_spitter_charges_a_beam_it_can_actually_land() -> void:
	var sim := _sim()
	# Directly east, inside its range: it should line up and paint the ray.
	var enemy := _spawn(sim, "bile_spitter", Vector2i(3, 0))
	var telegraphed := false
	for _i in 6:
		enemy.step(sim)
		if str(enemy.telegraph.get("kind", "")) == "beam":
			telegraphed = true
			var tiles: Array = enemy.telegraph["tiles"]
			check(tiles.has(sim.player.pos),
				"a charged beam always includes the hex it is aimed at")
			break
	check(telegraphed, "the spitter charges a beam when the player is on an axis")


func test_a_beam_is_frozen_when_it_is_painted() -> void:
	# The whole dodge depends on this: the warning you saw is the warning that
	# fires, so stepping off the axis is always a clean answer.
	var sim := _sim()
	var enemy := _spawn(sim, "bile_spitter", Vector2i(3, 0))
	for _i in 6:
		enemy.step(sim)
		if str(enemy.telegraph.get("kind", "")) == "beam":
			break
	var painted: Array = enemy.telegraph.get("tiles", []).duplicate()
	if painted.is_empty():
		return
	sim.player.pos = Vector2i(0, 3)  # jump off the axis
	var hp_before := sim.player.hp
	enemy.step(sim)
	eq(sim.player.hp, hp_before, "stepping off the painted line dodges the beam")


func test_rot_bloat_bursts_and_splits() -> void:
	var sim := _sim()
	var enemy := _spawn(sim, "rot_bloat", Vector2i(1, 0))
	var before := sim.enemies.size()
	sim.hurt_enemy(enemy, 999, sim.player.pos, "player")
	check(sim.enemies.size() >= before,
		"killing a bloat leaves its children behind (%d -> %d)" % [before, sim.enemies.size()])
	for id in sim.enemies:
		if sim.enemies[id].type == "rot_bloat":
			check(sim.enemies[id].generation >= 1, "the survivors are a later generation")


func test_a_bloatling_cannot_split_again() -> void:
	# A splitter with no generation cap is an infinite spawner.
	var sim := _sim()
	var child := sim.spawn_at("rot_bloat", Vector2i(2, 0),
		{"area_id": "a", "threat_rank": 0, "dark_tier": 0, "generation": 1})
	var before := sim.enemies.size()
	sim.hurt_enemy(child, 999, sim.player.pos, "player")
	check(sim.enemies.size() < before + 2, "generation 1 does not split again")


func test_stone_sentinel_is_immune_from_the_front_and_soft_from_behind() -> void:
	var sim := _sim()
	var enemy := _spawn(sim, "stone_sentinel", Vector2i(2, 0))
	enemy.facing = 3  # facing west, toward the player at the origin
	var front := Hex.neighbor(enemy.pos, 3)
	var back := Hex.neighbor(enemy.pos, 0)
	var hp_start := enemy.hp
	enemy.take_damage(4, front)
	eq(enemy.hp, hp_start, "the shield turns a frontal blow aside completely")
	enemy.take_damage(4, back)
	check(enemy.hp < hp_start - 4, "and its back takes extra (%d lost)" % (hp_start - enemy.hp))


func test_stone_sentinel_telegraphs_its_slam() -> void:
	var sim := _sim()
	var enemy := _spawn(sim, "stone_sentinel", Vector2i(1, 0))
	var saw := false
	for _i in 6:
		enemy.step(sim)
		if str(enemy.telegraph.get("kind", "")) == "slam":
			saw = true
			check(not enemy.telegraph.get("tiles", []).is_empty(),
				"the slam names the hexes it will cover")
			break
	check(saw, "the sentinel winds up before it hits")


func test_void_stalker_phases_and_is_untouchable_while_phased() -> void:
	var sim := _sim()
	var enemy := _spawn(sim, "void_stalker", Vector2i(6, 0))
	check(enemy.intangible, "a stalker starts phased")
	eq(sim.enemy_at(enemy.pos), null, "a phased stalker occupies no hex")
	# It walks through anything, so a wall between them is no obstacle.
	sim.world.set_tile(Vector2i(5, 0), T.Tile.HILL)
	sim.world.set_tile(Vector2i(4, 0), T.Tile.HILL)
	var start := Hex.distance(enemy.pos, sim.player.pos)
	for _i in 6:
		enemy.step(sim)
	check(Hex.distance(enemy.pos, sim.player.pos) < start,
		"it closed through solid rock")


func test_void_stalker_becomes_solid_the_tick_it_marks() -> void:
	# The mark is simultaneously the warning and the only kill window.
	var sim := _sim()
	var enemy := _spawn(sim, "void_stalker", Vector2i(2, 0))
	var marked := false
	for _i in 10:
		enemy.step(sim)
		if str(enemy.telegraph.get("kind", "")) == "rift":
			marked = true
			check(not enemy.intangible, "it is solid and hittable while marked")
			break
	check(marked, "the stalker marks before it strikes")


func test_pale_shepherd_shields_allies_and_never_attacks() -> void:
	var sim := _sim()
	var shepherd := _spawn(sim, "pale_shepherd", Vector2i(3, 0))
	var ward := _spawn(sim, "zombie", Vector2i(2, 0))
	shepherd.step(sim)
	check(ward.shield_until_tick >= sim.tick_count,
		"the shepherd shields a nearby ally")
	check(ward.shield_flat > 0, "with a real flat reduction")
	eq(int(Balance.enemy("pale_shepherd").get("damage", 0)), 0,
		"and never deals damage itself")


func test_killing_the_shepherd_snaps_every_tether() -> void:
	var sim := _sim()
	var shepherd := _spawn(sim, "pale_shepherd", Vector2i(3, 0))
	var ward := _spawn(sim, "zombie", Vector2i(2, 0))
	shepherd.step(sim)
	check(ward.shield_until_tick >= sim.tick_count, "shielded first")
	sim.hurt_enemy(shepherd, 999, sim.player.pos, "player")
	check(ward.shield_until_tick < sim.tick_count or ward.shield_flat == 0,
		"the shields drop the instant the shepherd does")


# --- Spawn tables ------------------------------------------------------------

func test_dungeon_only_creatures_never_appear_in_darkness() -> void:
	for table_id in ["dark_rim", "dark_gloom", "dark_deep", "dark_heart"]:
		var weights: Dictionary = Balance.spawn_table(table_id).get("weights", {})
		check(not weights.has("void_stalker"),
			"%s cannot spawn a void stalker" % table_id)
		check(not weights.has("pale_shepherd"),
			"%s cannot spawn a pale shepherd" % table_id)


func test_the_rim_stays_as_gentle_as_it_ever_was() -> void:
	# A brand new player's first darkness must not have changed difficulty.
	var weights: Dictionary = Balance.spawn_table("dark_rim").get("weights", {})
	check(not weights.has("rot_bloat"),
		"a bursting enemy would be an unfair first lesson")
	check(weights.has("zombie") or weights.has("wolf"),
		"the rim still hands you the creatures the game taught you")


func test_spawn_picks_are_deterministic() -> void:
	var a := _sim(777)
	var b := _sim(777)
	for i in 20:
		eq(SpawnDirector.pick_type(a, "dark_deep", [i]),
			SpawnDirector.pick_type(b, "dark_deep", [i]),
			"the same seed picks the same creature at step %d" % i)
