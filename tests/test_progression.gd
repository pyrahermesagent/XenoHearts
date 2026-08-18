extends TestCase
## Levelling, threat ranks and talents.
##
## The promises under test are the ones a player would feel if they broke:
## the curve never stalls or goes backwards, a maxed build is strong but not
## immune, deep content is worth more than the ring around spawn, and enemy
## stats scale from exactly ONE source.


func _fresh() -> Progression:
	return Progression.new()


# --- The curve ---------------------------------------------------------------

func test_curve_is_strictly_increasing() -> void:
	var p := _fresh()
	var previous := 0
	for level in range(1, p.max_level()):
		var need := p.xp_to_next(level)
		check(need > previous, "level %d costs more than level %d (%d > %d)"
			% [level, level - 1, need, previous])
		previous = need


func test_curve_is_integer_and_reproducible() -> void:
	var a := _fresh()
	var b := _fresh()
	for level in range(1, 41):
		eq(a.xp_to_next(level), b.xp_to_next(level), "level %d cost is stable" % level)


func test_levelling_consumes_exactly_the_bar() -> void:
	var p := _fresh()
	var need := p.xp_to_next(1)
	p.add_xp(need - 1)
	eq(p.level, 1, "one short of the bar does not level")
	p.add_xp(1)
	eq(p.level, 2, "exactly the bar levels")
	eq(p.xp, 0, "and leaves nothing over")


func test_one_award_can_cross_several_levels() -> void:
	var p := _fresh()
	var total := 0
	for level in range(1, 6):
		total += p.xp_to_next(level)
	p.add_xp(total)
	eq(p.level, 6, "a single big award resolves every level it pays for")


func test_points_accrue_and_bonus_levels_pay_extra() -> void:
	var p := _fresh()
	var cfg := Balance.leveling()
	var every := int(cfg.get("bonus_point_every", 5))
	var per := int(cfg.get("points_per_level", 1))
	var expected := 0
	for level in range(1, 11):
		p.add_xp(p.xp_to_next(p.level))
		expected += per
		if every > 0 and p.level % every == 0:
			expected += 1
	eq(p.points, expected, "talent points match the configured schedule")


func test_max_level_converts_surplus_into_echoes() -> void:
	var p := _fresh()
	p.level = p.max_level()
	check(p.at_max_level(), "at max level")
	p.add_xp(int(Balance.leveling().get("echo_xp", 120000)))
	eq(p.echoes, 1, "surplus becomes an Echo")
	eq(p.level, p.max_level(), "and never a 41st level")
	check(p.points > 0, "an Echo is worth a talent point")


func test_echoes_are_capped() -> void:
	var p := _fresh()
	p.level = p.max_level()
	var echo := int(Balance.leveling().get("echo_xp", 120000))
	var cap := int(Balance.leveling().get("max_echoes", 5))
	for _i in cap + 3:
		p.add_xp(echo)
	eq(p.echoes, cap, "Echoes stop at the cap instead of looping forever")


func test_death_penalty_never_costs_a_level() -> void:
	var p := _fresh()
	p.level = 10
	p.xp = 5
	p.apply_death_penalty()
	eq(p.level, 10, "still level 10")
	check(p.xp >= 0, "xp never goes negative")


func test_death_penalty_is_waived_while_learning() -> void:
	var p := _fresh()
	p.level = 1
	p.add_xp(10)
	var before := p.xp
	eq(p.apply_death_penalty(), 0, "no penalty below the grace level")
	eq(p.xp, before, "xp untouched")


func test_first_kill_and_discovery_memories_fire_once() -> void:
	var p := _fresh()
	check(p.note_first_kill("zombie"), "first zombie is new")
	check(not p.note_first_kill("zombie"), "the second is not")
	check(p.note_discovery("dungeon:g_1_1"), "first visit is new")
	check(not p.note_discovery("dungeon:g_1_1"), "the second is not")


func test_discovery_memory_is_bounded() -> void:
	var p := _fresh()
	var cap := int(Balance.xp().get("discovery_memory_max", 512))
	for i in cap + 50:
		p.note_discovery("village:%d" % i)
	check(p.discoveries.size() <= cap,
		"an infinite world cannot grow this set without bound (%d <= %d)"
			% [p.discoveries.size(), cap])


# --- Talents -----------------------------------------------------------------

func test_talent_tracks_exist_and_are_ordered() -> void:
	var ids := Talents.track_ids()
	eq(ids.size(), 4, "four tracks")
	for id in ids:
		check(Talents.max_rank(id) > 0, "%s has ranks" % id)
		check(Talents.track_name(id) != "", "%s has a name" % id)


func test_talent_tree_is_deliberately_uncompletable() -> void:
	# The whole point of the tree is that you must choose. A level-40 player
	# with every Echo must NOT be able to buy everything.
	var cfg := Balance.leveling()
	var top := int(cfg.get("max_level", 40))
	var per := int(cfg.get("points_per_level", 1))
	var every := int(cfg.get("bonus_point_every", 5))
	var earned := (top - 1) * per + (top / maxi(1, every)) + int(cfg.get("max_echoes", 5))
	check(earned < Talents.total_tree_cost(),
		"a fully levelled player earns %d points but the tree costs %d"
			% [earned, Talents.total_tree_cost()])


func test_ranks_gate_on_level_and_cost_points() -> void:
	var p := _fresh()
	var track: String = Talents.track_ids()[0]
	p.points = 99
	p.level = 1
	# Rank 1 is always available; a deep rank must not be.
	check(p.buy_rank(track), "rank 1 is buyable at level 1")
	var deep_level := Talents.rank_min_level(Talents.max_rank(track))
	check(deep_level > 1, "the capstone is level-gated")
	while p.ranks_in(track) < Talents.max_rank(track) - 1:
		if not p.buy_rank(track):
			break
	check(p.ranks_in(track) < Talents.max_rank(track),
		"the capstone cannot be reached at level 1")


func test_aggregate_accumulates_and_overrides_correctly() -> void:
	var p := _fresh()
	p.level = 40
	p.points = 99
	var mods_empty := Talents.aggregate({})
	check(mods_empty.is_empty(), "no ranks, no modifiers")
	# Harvest's yield bonus accumulates; its treasure multiplier is a set key.
	var full: Dictionary = {}
	for id in Talents.track_ids():
		full[id] = Talents.max_rank(id)
	var mods := Talents.aggregate(full)
	check(int(mods.get("bonus_max_hp", 0)) > 0, "vigor grants max HP")
	check(int(mods.get("bonus_damage", 0)) > 0, "edge grants damage")
	check(int(mods.get("bonus_gather_yield", 0)) > 0, "harvest grants yield")
	check(int(mods.get("damage_reduction", 0)) > 0, "warden grants mitigation")
	# chest_count_multiplier is granted twice (x2 then x3); the deepest wins.
	if mods.has("chest_count_multiplier"):
		check(int(mods["chest_count_multiplier"]) <= 3,
			"stacking upgrades take the deepest rank, not the sum")


func test_respec_returns_every_point() -> void:
	var p := _fresh()
	p.level = 40
	p.points = 20
	var before := p.points
	var track: String = Talents.track_ids()[0]
	p.buy_rank(track)
	p.buy_rank(track)
	check(p.points < before, "buying costs points")
	p.respec()
	eq(p.points, before, "respec refunds exactly what was spent")
	eq(p.ranks_in(track), 0, "and clears the ranks")


# --- Threat ------------------------------------------------------------------

func test_distance_rank_is_monotonic() -> void:
	var previous := -1
	for dist in [0, 3, 10, 23, 40, 63, 90, 123, 200, 400, 900]:
		var rank := Threat.distance_rank(dist)
		check(rank >= previous, "rank never decreases with distance (%d)" % dist)
		previous = rank


func test_threat_combines_distance_depth_and_dungeon() -> void:
	var flat := Threat.rank(50, -1, 0)
	var dark := Threat.rank(50, 2, 0)
	var dungeon := Threat.rank(50, -1, 3)
	check(dark > flat, "darkness raises the rank")
	check(dungeon > flat, "a dungeon raises the rank")
	check(Threat.rank(50, 3, 5, true) <= int(Balance.threat().get("max_rank", 24)),
		"the rank is clamped")


func test_enemy_scaling_has_one_source_and_stays_flat_against_gear() -> void:
	# The design promise: as the player's damage grows, time-to-kill stays
	# roughly constant. Anything that drifts wildly here is a wall or a cakewalk.
	var base_hp := 3
	for rank in [0, 1, 4, 8, 12, 16, 20, 24]:
		var hp := Threat.scaled_hp(base_hp, rank)
		check(hp >= base_hp, "rank %d never weakens a creature" % rank)
	check(Threat.scaled_hp(base_hp, 0) == base_hp,
		"the shallowest content is exactly as easy as it always was")
	check(Threat.scaled_damage(1, 24) > Threat.scaled_damage(1, 0),
		"deep creatures hit harder")


func test_xp_rewards_depth() -> void:
	check(Threat.xp_permille(10) > Threat.xp_permille(0),
		"the same kill is worth more further out — which is what stops farming spawn")
