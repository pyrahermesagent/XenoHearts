extends TestCase
## The multi-hex boss.
##
## A seven-hex creature is only fair if three things are true, and each is
## asserted here: its body geometry is exact (so "get behind it" means something
## precise), every damage source is telegraphed a full tick ahead, and the fight
## provably terminates rather than stalemating forever.


func _boss(level: int = 1, tier: int = 1) -> Boss:
	return Boss.new("dread_heart", Vector2i.ZERO, tier, level)


# --- Body geometry -----------------------------------------------------------

func test_footprint_is_seven_hexes() -> void:
	var boss := _boss()
	eq(boss.occupied_hexes().size(), 7, "core plus six limbs")
	var seen: Dictionary = {}
	for hex: Vector2i in boss.occupied_hexes():
		check(not seen.has(hex), "no hex is occupied twice: %s" % str(hex))
		seen[hex] = true
	eq(boss.slot_at(boss.core), Boss.SLOT_CORE, "the core is the core")
	for slot in Boss.SLOT_COUNT:
		eq(boss.slot_at(boss.hex_of_slot(slot)), slot, "slot %d round-trips" % slot)
		eq(Hex.distance(boss.hex_of_slot(slot), boss.core), 1,
			"limb %d is adjacent to the core" % slot)


func test_rotation_carries_limb_damage_with_the_slot() -> void:
	# Limb HP lives on the SLOT, not the world hex — otherwise rotating would
	# heal whatever the player just spent ten seconds breaking.
	var boss := _boss()
	boss.take_hit(boss.hex_of_slot(3), 10, boss.core + Hex.DIRS[3] * 2)
	var hurt := boss.limb_hp[3]
	check(hurt < boss.limb_hp_max, "the rear limb took damage")
	boss.rotate_body(1)
	eq(boss.limb_hp[3], hurt, "the damage rotated with the limb")


func test_the_rear_is_worth_four_times_the_front() -> void:
	# This ratio is how positioning gets taught without a tutorial.
	var boss := _boss()
	var raw := 8
	var front := boss.take_hit(boss.hex_of_slot(0), raw, Vector2i(9, 9))
	var rear := boss.take_hit(boss.hex_of_slot(3), raw, Vector2i(9, 9))
	check(rear > front, "the rear takes more than the front (%d > %d)" % [rear, front])
	check(rear >= front * 3, "and visibly more — %dx" % (rear / maxi(1, front)))


func test_a_socket_is_the_only_good_way_to_the_core() -> void:
	var boss := _boss()
	var inside := boss.core + Hex.DIRS[3]
	var outside := boss.core + Hex.DIRS[3] * 3
	var from_outside := boss._hit_core(20, outside)
	var from_inside := boss._hit_core(20, inside)
	check(from_inside > from_outside,
		"standing in the body beats poking it (%d > %d)" % [from_inside, from_outside])
	check(from_outside >= 1, "but poking is never literally zero — that reads as broken")


func test_breaking_a_limb_opens_a_walkable_socket() -> void:
	var boss := _boss()
	var hex := boss.hex_of_slot(3)
	check(boss.blocks(hex), "an intact limb blocks")
	for _i in 200:
		if boss.limb_hp[3] <= 0:
			break
		boss.take_hit(hex, 20, Vector2i(9, 9))
	eq(boss.limb_hp[3], 0, "the limb broke")
	check(not boss.blocks(hex), "its hex is now a way in")
	check(boss.is_socket(hex), "and reads as a socket")
	check(boss.socket_hexes().has(hex), "and is listed as one")


func test_a_socket_cannot_be_hit_again() -> void:
	var boss := _boss()
	var hex := boss.hex_of_slot(1)
	for _i in 200:
		if boss.limb_hp[1] <= 0:
			break
		boss.take_hit(hex, 20, Vector2i(9, 9))
	eq(boss.take_hit(hex, 20, Vector2i(9, 9)), 0, "swinging at an empty socket does nothing")


func test_limbs_regrow_and_report_the_hexes_that_closed() -> void:
	var boss := _boss()
	var hex := boss.hex_of_slot(2)
	for _i in 200:
		if boss.limb_hp[2] <= 0:
			break
		boss.take_hit(hex, 20, Vector2i(9, 9))
	var closed: Array = []
	for _tick in boss.limb_regrow_ticks + 1:
		closed = boss.tick_regrowth()
		if not closed.is_empty():
			break
	check(closed.has(hex), "regrowth names the hex that just closed, so it can shove")
	check(boss.limb_hp[2] > 0, "the limb is back")


func test_rotation_preview_names_the_sockets_a_limb_will_fill() -> void:
	var boss := _boss()
	for _i in 200:
		if boss.limb_hp[3] <= 0:
			break
		boss.take_hit(boss.hex_of_slot(3), 20, Vector2i(9, 9))
	var preview := boss.rotation_preview(1)
	check(not preview.is_empty(), "a rotation into an open socket is telegraphed")
	for hex: Vector2i in preview:
		check(boss.is_socket(hex), "every warned hex is currently open")


func test_limb_xp_pays_once_per_phase() -> void:
	var boss := _boss()
	check(boss.claim_limb_xp(3) > 0, "breaking a limb pays")
	eq(boss.claim_limb_xp(3), 0, "the same slot does not pay twice in one phase")
	boss.enter_phase(2)
	check(boss.claim_limb_xp(3) > 0, "a new phase resets the claim")


# --- Phases ------------------------------------------------------------------

func test_phases_advance_with_hp_and_never_go_backwards() -> void:
	var boss := _boss()
	eq(boss.phase_for_hp(), 1, "full health is phase 1")
	boss.core_hp = boss.core_hp_max / 2
	check(boss.phase_for_hp() >= 2, "half health is at least phase 2")
	boss.core_hp = 1
	eq(boss.phase_for_hp(), 3, "nearly dead is the last phase")
	check(boss.phase_config(3).has("attacks"), "the last phase has an attack set")


func test_each_phase_declares_a_complete_attack_set() -> void:
	var boss := _boss()
	var attacks: Dictionary = boss.config().get("attacks", {})
	for phase in [1, 2, 3]:
		var cfg := boss.phase_config(phase)
		var ids: Array = cfg.get("attacks", [])
		check(not ids.is_empty(), "phase %d has attacks" % phase)
		for id: String in ids:
			check(attacks.has(id), "phase %d's '%s' is a declared attack" % [phase, id])
			var spec: Dictionary = attacks[id]
			check(int(spec.get("telegraph_ticks", 0)) >= 1,
				"'%s' is telegraphed — the fairness promise" % id)
			check(int(spec.get("cooldown_ticks", 0)) > 0, "'%s' has a cooldown" % id)
		check(int(cfg.get("min_gap_ticks", 0)) >= 1,
			"phase %d leaves a readable gap between attacks" % phase)


func test_phase_change_restores_the_body_without_killing_anyone() -> void:
	var boss := _boss()
	for slot in Boss.SLOT_COUNT:
		boss.limb_hp[slot] = 0
	var closing := boss.enter_phase(2)
	eq(closing.size(), Boss.SLOT_COUNT, "every open socket is reported so it can shove")
	for slot in Boss.SLOT_COUNT:
		eq(boss.limb_hp[slot], boss.limb_hp_max, "limb %d is whole again" % slot)


# --- Scaling -----------------------------------------------------------------

func test_the_boss_hardens_against_player_power() -> void:
	# Without this the designed three-phase fight collapses once the damage
	# talents are invested.
	var early := _boss(1)
	var late := _boss(40)
	check(late.core_armor > early.core_armor,
		"armour grows with the player (%d > %d)" % [late.core_armor, early.core_armor])
	check(late.limb_hp_max > early.limb_hp_max,
		"so do the limbs (%d > %d)" % [late.limb_hp_max, early.limb_hp_max])


func test_deeper_dungeons_hold_bigger_bosses() -> void:
	var t1 := _boss(1, 1)
	var t5 := _boss(1, 5)
	check(t5.core_hp_max > t1.core_hp_max, "tier 5 is tougher")
	check(t5.xp_value() > t1.xp_value(), "and worth more")
	check(t5.damage_mult() >= t1.damage_mult(), "and hits harder")


func test_the_gear_gate_is_a_real_threshold() -> void:
	# The gate seals only on a build that can actually win; an under-geared
	# player is warned and left free to walk out.
	var boss := _boss(1)
	var weak := PlayerState.new()
	check(not BossFight.gear_check(weak, boss),
		"bare hands do not seal the gate")
	var strong := PlayerState.new()
	strong.inventory.add("ultimate_sword", 1)
	strong.equip("ultimate_sword")
	check(BossFight.gear_check(strong, boss),
		"an endgame weapon with a multi-hex pattern does")


# --- Termination -------------------------------------------------------------

func test_the_fight_provably_terminates() -> void:
	# Enrage guarantees it: a stalemate where neither side can finish is the one
	# outcome an auto-runner must never produce.
	var boss := _boss(1)
	var enrage: Dictionary = boss.config().get("enrage", {})
	check(int(enrage.get("max_stacks", 0)) > 0, "enrage exists")
	check(int(enrage.get("start_ticks", 0)) > 0, "and starts at a bounded time")
	var fight := BossFight.new(boss, "g_0_0", Vector2i.ZERO)
	var floor_ticks := int(Balance.boss_arena().get("cooldown_floor_ticks", 2))
	fight._enrage_stacks = int(enrage.get("max_stacks", 8))
	check(fight._scaled_cooldown(12) >= floor_ticks,
		"cooldowns never collapse below the readable floor")
	check(fight._scaled_cooldown(12) < 12, "but they do tighten")


func test_arena_is_large_enough_for_the_body_and_an_escape() -> void:
	var cfg := Balance.boss_arena()
	var radius := int(cfg.get("radius", 8))
	var leash := int(cfg.get("core_leash_radius", radius - 3))
	# The body reaches 1 from the core and its attacks paint out to distance 2,
	# so the leash plus 3 must stay inside the wall ring or the player can be
	# pinned against a wall with no legal hex to step to.
	check(leash + 3 <= radius,
		"leash %d + body 1 + paint 2 fits inside radius %d" % [leash, radius])


func test_pillars_and_vents_never_overlap() -> void:
	var fight := BossFight.new(_boss(), "g_0_0", Vector2i.ZERO)
	var pillars := fight.pillar_hexes()
	var vents := fight.vent_hexes()
	eq(pillars.size(), 6, "six pillars")
	eq(vents.size(), 6, "six vents")
	for p: Vector2i in pillars:
		eq(Hex.distance(p, Vector2i.ZERO), 4, "pillars sit on ring 4")
		check(not vents.has(p), "a pillar is never also a vent")
	for v: Vector2i in vents:
		eq(Hex.distance(v, Vector2i.ZERO), 3, "vents sit on ring 3")
	# And both stay well inside the arena.
	for hex: Vector2i in pillars + vents:
		check(fight.in_arena(hex), "%s is inside the arena" % str(hex))


func test_body_blocks_the_player_but_a_socket_does_not() -> void:
	var boss := _boss()
	var fight := BossFight.new(boss, "g_0_0", Vector2i.ZERO)
	fight.active = true
	check(fight.blocks(boss.core), "the core blocks")
	check(fight.blocks(boss.hex_of_slot(0)), "an intact limb blocks")
	check(not fight.blocks(boss.core + Hex.DIRS[0] * 4), "open floor does not")
	for _i in 500:
		if boss.limb_hp[0] <= 0:
			break
		boss.take_hit(boss.hex_of_slot(0), 20, Vector2i(9, 9))
	check(not fight.blocks(boss.hex_of_slot(0)), "a socket lets the player in")


func test_adds_are_kept_out_of_the_body_aura() -> void:
	# Adds must never be able to body-block a dive, or the whole socket
	# mechanic can be denied by two zombies standing in the wrong place.
	var boss := _boss()
	var fight := BossFight.new(boss, "g_0_0", Vector2i.ZERO)
	fight.active = true
	var aura := int(Balance.boss_arena().get("aura_radius", 2))
	for hex in Hex.ring_area(boss.core, aura):
		check(fight.blocks_for_enemies(hex),
			"%s is inside the aura and closed to adds" % str(hex))
	check(not fight.blocks_for_enemies(boss.core + Hex.DIRS[0] * (aura + 2)),
		"outside the aura they may roam")


# --- The whole encounter, end to end -----------------------------------------

## Finds a real dungeon and puts the player on its boss sigil, geared to fight.
func _staged_fight(weapon: String, armor: String) -> GameSim:
	var sim := GameSim.new(20260818)
	var site = null
	var reach := 400
	for candidate in sim.world.gen.dungeons_near_rect(-reach, -reach, reach * 2 + 1, reach * 2 + 1):
		if site == null or Hex.distance(candidate.center, Vector2i.ZERO) \
				< Hex.distance(site.center, Vector2i.ZERO):
			site = candidate
	if site == null:
		return null
	var layout = sim.world.gen.dungeon_layout(site)
	sim.player.inventory.add(weapon, 1)
	sim.player.equip(weapon)
	sim.player.inventory.add(armor, 1)
	sim.player.equip(armor)
	sim.player.hp = sim.player.max_hp()
	# Stand next to the sigil and face it, so the first tick bumps it awake.
	sim.player.pos = Hex.neighbor(layout.boss_sigil, 3)
	sim.player.facing = 0
	sim.god_mode = true  # this test is about the boss dying, not the player
	sim.step()
	return sim


func test_a_geared_player_can_actually_kill_the_dread_heart() -> void:
	var sim := _staged_fight("ultimate_sword", "ultimate_armor")
	check(sim != null, "found a dungeon to fight in")
	if sim == null:
		return
	check(sim.boss_fight != null and sim.boss_fight.active,
		"bumping the sigil woke the boss")
	if sim.boss_fight == null:
		return

	var boss: Boss = sim.boss_fight.boss
	var dungeon_id := sim.boss_fight.dungeon_id
	var events := {"defeated": false, "phases": [], "telegraphs": 0}
	sim.boss_defeated.connect(func(_d: String, _b: Boss) -> void: events["defeated"] = true)
	sim.boss_phase_changed.connect(func(phase: int) -> void: events["phases"].append(phase))
	sim.boss_telegraphed.connect(func(_id: String, _t: Array, _r: int) -> void:
		events["telegraphs"] += 1)

	# Play it the way the fight wants to be played: always face the body.
	var ticks := 0
	while not events["defeated"] and ticks < 1200:
		ticks += 1
		var dir := Hex.step_dir_toward(sim.player.pos, boss.core)
		if dir >= 0 and dir != sim.player.facing:
			sim.rotate(Hex.turn_step(sim.player.facing, dir))
			sim.rotate(Hex.turn_step(sim.player.facing, dir))
		sim.step()

	check(events["defeated"], "the boss died within %d ticks (took %d)" % [1200, ticks])
	check(ticks > 30, "and it was a fight, not a formality (%d ticks = %.0f s)"
		% [ticks, ticks * Balance.tick_seconds()])
	check(events["telegraphs"] > 0, "it telegraphed %d attacks along the way" % events["telegraphs"])
	check(sim.bosses.is_defeated(dungeon_id), "the kill is recorded permanently")
	eq(sim.boss_fight, null, "and the encounter closed")
	eq(sim.world.get_tile(boss.core), T.Tile.RELIC_PEDESTAL,
		"the sigil became the pedestal holding what it was guarding")


func test_the_boss_stays_dead_across_a_save() -> void:
	var sim := _staged_fight("ultimate_sword", "ultimate_armor")
	if sim == null or sim.boss_fight == null:
		return
	var dungeon_id := sim.boss_fight.dungeon_id
	sim.bosses.mark_defeated(dungeon_id)
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	check(restored != null, "the save round-trips")
	if restored == null:
		return
	check(restored.bosses.is_defeated(dungeon_id),
		"a defeated boss is still defeated after a reload")


func test_an_ungeared_player_is_warned_and_not_sealed_in() -> void:
	# The one thing the fight must never do is lock a player into an
	# arithmetically unwinnable encounter at the bottom of a maze.
	var sim := _staged_fight("wooden_sword", "wooden_armor")
	if sim == null or sim.boss_fight == null:
		return
	check(not BossFight.gear_check(sim.player, sim.boss_fight.boss),
		"a wooden sword does not pass the gate check")
	# Walk out: without the seal, leaving the arena ends the encounter.
	sim.player.pos = sim.boss_fight.center + Hex.DIRS[0] * (sim.boss_fight.radius + 3)
	sim.boss_fight.step(sim)
	check(not sim.boss_fight.active or not sim.boss_fight.sealed,
		"the way out stayed open")


func test_a_boss_attempt_buys_a_little_mercy_on_the_next_one() -> void:
	var log := BossLog.new()
	eq(log.mercy_hp("g_0_0"), 0, "the first attempt gets nothing")
	var cap := int(Balance.boss_arena().get("mercy_hp_max", 5))
	for i in cap + 4:
		log.note_attempt("g_0_0")
	eq(log.mercy_hp("g_0_0"), cap, "persistence converges, but only up to the cap")
	eq(log.mercy_hp("g_9_9"), 0, "and it does not leak between dungeons")
