class_name SpawnDirector
## Decides what appears where, and how much of it.
##
## Monsters exist only inside active darkness or a dungeon, and *which* monsters
## depends on how deep you are: the rim of a dark area still hands you the same
## two creatures it always did, while the heart and the lower dungeon halls draw
## from tables the player has to earn their way into.
##
## Every roll goes through [Det] rather than engine RNG. Spawns drive kills,
## which drive quest progress and XP — all persisted — so a replayed session must
## produce the same pressure, not merely a similar one.


## Only the despawn sweep. Ambient spawning is suspended during a boss fight so
## the arena's own adds never have to compete for the global creature budget.
static func update_despawn_only(sim) -> void:
	_despawn_far(sim, int(Balance.spawning().get("despawn_distance", 24)))


## One spawn opportunity per tick, plus the despawn sweep.
static func update(sim) -> void:
	var cfg := Balance.spawning()
	_despawn_far(sim, int(cfg.get("despawn_distance", 24)))

	if sim.enemies.size() >= int(cfg.get("max_enemies_global", 20)):
		return

	var context := context_at(sim, sim.player.pos)
	var base_chance := float(cfg.get("spawn_chance_per_tick", 0.35))
	var chance := base_chance
	if context.has("dark_tier") and int(context["dark_tier"]) >= 0:
		chance *= DarkTier.spawn_chance_mult(int(context["dark_tier"]))
	if not Det.chance(sim.world_seed, [sim.tick_count], Salt.SPAWN_ROLL, chance):
		return

	var min_dist := int(cfg.get("spawn_min_distance_from_player", 3))
	var max_dist := int(cfg.get("spawn_max_distance_from_player", 8))

	for attempt in 6:
		var dq := Det.range_int(sim.world_seed, [sim.tick_count, attempt],
			Salt.SPAWN_POS_Q, -max_dist, max_dist)
		var dr := Det.range_int(sim.world_seed, [sim.tick_count, attempt],
			Salt.SPAWN_POS_R, -max_dist, max_dist)
		var pos: Vector2i = sim.player.pos + Vector2i(dq, dr)
		var dist := Hex.distance(pos, sim.player.pos)
		if dist < min_dist or dist > max_dist:
			continue
		if not sim.is_free_for_enemy(pos):
			continue
		var spot := context_at(sim, pos)
		if spot.is_empty():
			continue
		if _at_capacity(sim, spot):
			continue
		var type := pick_type(sim, str(spot.get("table", "")), [sim.tick_count, attempt])
		if type == "":
			continue
		sim.spawn_at(type, pos, spot)
		return


## The spawn context of a hex: {} when nothing may spawn there, otherwise
## {table, area_id, dungeon_id, dungeon_tier, dark_tier, threat_rank}.
static func context_at(sim, pos: Vector2i) -> Dictionary:
	var dungeon = sim.world.dungeon_at(pos)
	var dark_tier: int = sim.world.dark_tier_at(pos)
	var dist_from_origin := Hex.distance(pos, Vector2i.ZERO)

	if dungeon != null and sim.world.is_inside_dungeon(pos):
		var deep: bool = sim.world.is_past_first_gate(pos)
		return {
			"table": "dungeon_deep" if deep else "dungeon_hall",
			"area_id": "",
			"dungeon_id": dungeon.id,
			"dungeon_tier": dungeon.tier,
			"dark_tier": dark_tier,
			"threat_rank": Threat.rank(dist_from_origin, dark_tier, dungeon.tier,
				sim.world.is_in_boss_arena(pos)),
		}

	if dark_tier < 0:
		return {}
	var area = sim.world.active_area_containing(pos)
	if area == null:
		return {}
	return {
		"table": DarkTier.spawn_table(dark_tier),
		"area_id": area.id,
		"dungeon_id": "",
		"dungeon_tier": 0,
		"dark_tier": dark_tier,
		"tutorial": area.tutorial,
		"threat_rank": Threat.rank(dist_from_origin, dark_tier, 0),
	}


## Deterministic weighted pick from a spawn table.
static func pick_type(sim, table_id: String, parts: Array) -> String:
	var weights: Dictionary = Balance.spawn_table(table_id).get("weights", {})
	if weights.is_empty():
		return ""
	var types: Array = weights.keys()
	types.sort()  # stable regardless of JSON key order
	var values: Array = []
	for type in types:
		values.append(int(weights[type]))
	var index := Det.weighted_index(sim.world_seed, parts, Salt.SPAWN_TYPE, values)
	return str(types[clampi(index, 0, types.size() - 1)])


static func _at_capacity(sim, spot: Dictionary) -> bool:
	var dungeon_id := str(spot.get("dungeon_id", ""))
	if dungeon_id != "":
		var per_dungeon := int(Balance.spawning().get("max_enemies_per_dungeon", 10))
		return _count(sim, "dungeon_id", dungeon_id) >= per_dungeon
	var tier := int(spot.get("dark_tier", 0))
	var area_id := str(spot.get("area_id", ""))
	if bool(spot.get("tutorial", false)):
		# The starter pocket is a lesson, not an ambush: it holds a couple of
		# creatures no matter how long the player lingers.
		var cap := int(Balance.world().get("dark_tutorial_area", {}).get("enemies", 2))
		return _count(sim, "area_id", area_id) >= cap
	# The old flat per-area cap made no sense once one area became 5 000 hexes;
	# the budget is now local to the band the player is standing in.
	return _count_in_band(sim, area_id, tier) >= DarkTier.soft_cap(tier)


static func _count(sim, key: String, value: String) -> int:
	var total := 0
	for enemy_id in sim.enemies:
		if str(sim.enemies[enemy_id].ctx.get(key, "")) == value:
			total += 1
	return total


static func _count_in_band(sim, area_id: String, tier: int) -> int:
	var total := 0
	for enemy_id in sim.enemies:
		var enemy = sim.enemies[enemy_id]
		if enemy.home_area_id == area_id and enemy.dark_tier == tier:
			total += 1
	return total


static func _despawn_far(sim, despawn_distance: int) -> void:
	for enemy_id in sim.enemies.keys():
		var enemy = sim.enemies[enemy_id]
		if Hex.distance(enemy.pos, sim.player.pos) > despawn_distance:
			sim.remove_enemy(enemy, false)
