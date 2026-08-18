extends TestCase
## Tools, supplies, trinkets and the new attack patterns, in a live simulation.
##
## The data integrity of the item set is checked in test_balance_schema; this
## suite checks that the items actually DO anything: that a pickaxe changes what
## a vein yields, that a salve fires on its own when it should, that a trinket's
## modifier reaches the number it is supposed to modify, and that the three new
## weapon patterns behave differently from each other in a real fight.


func _clean_sim(seed_value: int = 4242) -> GameSim:
	var sim := GameSim.new(seed_value)
	for pos in Hex.ring_area(Vector2i.ZERO, 6):
		sim.world.set_tile(pos, T.Tile.GRASS)
	return sim


# --- Tools -------------------------------------------------------------------

func test_a_pickaxe_deepens_every_vein() -> void:
	var sim := _clean_sim()
	var ore_pos := Hex.neighbor(sim.player.pos, 0)
	sim.world.set_tile(ore_pos, T.Tile.ORE)
	sim.player.facing = 0
	sim.step()
	var bare := sim.player.inventory.count("rare_ore")
	eq(bare, 1, "one unit per bump with bare hands")

	var sim2 := _clean_sim()
	sim2.world.set_tile(ore_pos, T.Tile.ORE)
	sim2.player.facing = 0
	sim2.player.inventory.add("iron_pickaxe", 1)
	sim2.step()
	check(sim2.player.inventory.count("rare_ore") > bare,
		"a pickaxe in the pack yields more (%d > %d)"
			% [sim2.player.inventory.count("rare_ore"), bare])


func test_tools_are_passive_and_the_best_one_wins() -> void:
	var player := PlayerState.new()
	eq(player.best_tool_bonus("wood"), 0, "no tools, no bonus")
	player.inventory.add("hand_axe", 1)
	var small := player.best_tool_bonus("wood")
	check(small > 0, "a hand axe helps")
	player.inventory.add("felling_axe", 1)
	check(player.best_tool_bonus("wood") > small,
		"and owning the better one supersedes it rather than stacking")
	eq(player.weapon_id, "", "a tool is never equipped — it just works")


func test_the_chime_makes_secret_walls_give_sooner() -> void:
	var player := PlayerState.new()
	eq(player.tool_flag("secret_bump_override"), 0, "without it, walls take the full count")
	player.inventory.add("resonance_chime", 1)
	eq(player.tool_flag("secret_bump_override"),
		int(Balance.dungeons().get("secret_wall_bumps_with_chime", 1)),
		"with it, one bump is enough")


# --- Supplies ----------------------------------------------------------------

func test_a_salve_fires_on_its_own_when_the_hero_is_hurt() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("iron_armor", 1)
	sim.player.equip("iron_armor")
	sim.player.hp = sim.player.max_hp()
	sim.player.inventory.add("herbal_salve", 3)
	# Not hurt: nothing should be spent.
	Consumables.tick(sim)
	eq(sim.player.inventory.count("herbal_salve"), 3, "a healthy hero saves their supplies")

	sim.player.take_damage(sim.player.max_hp() - 1)
	var hurt := sim.player.hp
	Consumables.tick(sim)
	eq(sim.player.inventory.count("herbal_salve"), 2, "one salve was spent")
	check(sim.player.hp > hurt, "and it healed (%d -> %d)" % [hurt, sim.player.hp])


func test_a_disarmed_supply_is_never_spent() -> void:
	# The Auto-use toggle is the entire UI for supplies; it has to be obeyed.
	var sim := _clean_sim()
	sim.player.inventory.add("herbal_salve", 2)
	Consumables.set_armed(sim.player, "herbal_salve", false)
	sim.player.take_damage(maxi(1, sim.player.max_hp() - 1))
	Consumables.tick(sim)
	eq(sim.player.inventory.count("herbal_salve"), 2, "a disarmed salve stays in the pack")


func test_a_supply_respects_its_cooldown() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("iron_armor", 1)
	sim.player.equip("iron_armor")
	sim.player.hp = sim.player.max_hp()
	sim.player.inventory.add("herbal_salve", 5)
	sim.player.take_damage(sim.player.max_hp() - 1)
	Consumables.tick(sim)
	eq(sim.player.inventory.count("herbal_salve"), 4, "the first one fires")
	sim.player.take_damage(maxi(1, sim.player.hp - 1))
	Consumables.tick(sim)
	eq(sim.player.inventory.count("herbal_salve"), 4,
		"a second cannot fire while the first is on cooldown")


func test_a_heartseed_turns_a_killing_blow_into_a_scratch() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("heartseed", 1)
	sim.player.hp = 1
	sim.damage_player(999, Vector2i(1, 0), null, "test")
	check(sim.player.hp >= 1, "the hero survived a lethal hit")
	eq(sim.player.inventory.count("heartseed"), 0, "the seed was spent doing it")
	sim.step()
	check(sim.player.pos != Vector2i(1 << 30, 1 << 30), "and no death was queued")


func test_an_ash_bomb_only_fires_when_actually_surrounded() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("ash_bomb", 2)
	sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, 0))
	Consumables.tick(sim)
	eq(sim.player.inventory.count("ash_bomb"), 2, "one creature is not a crowd")
	sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, 2))
	sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, 4))
	Consumables.tick(sim)
	eq(sim.player.inventory.count("ash_bomb"), 1, "three of them is")
	for enemy_id in sim.enemies:
		check(sim.enemies[enemy_id].stun_ticks > 0, "and everything adjacent is reeling")


# --- Trinkets ----------------------------------------------------------------

func test_a_trinket_reaches_the_number_it_modifies() -> void:
	var player := PlayerState.new()
	var base_damage := player.attack_damage()
	player.inventory.add("emberheart", 1)
	check(player.equip("emberheart"), "a trinket equips into its own slot")
	eq(player.trinket_id, "emberheart", "and occupies it")
	eq(player.attack_damage(), base_damage + 1, "its +1 damage actually lands")
	eq(player.weapon_id, "", "without displacing the weapon")


func test_only_one_trinket_can_be_worn() -> void:
	var player := PlayerState.new()
	player.inventory.add("emberheart", 1)
	player.inventory.add("giants_marrow", 1)
	player.equip("emberheart")
	player.equip("giants_marrow")
	eq(player.trinket_id, "giants_marrow", "the second replaces the first")
	eq(player.attack_damage(), PlayerState.new().attack_damage(),
		"and the first one's bonus is gone")


func test_giants_marrow_makes_the_hero_tougher_without_healing_them() -> void:
	var player := PlayerState.new()
	var before_max := player.max_hp()
	player.hp = 1
	player.inventory.add("giants_marrow", 1)
	player.equip("giants_marrow")
	check(player.max_hp() > before_max, "maximum health rose")
	eq(player.hp, 1, "but equipping is never a heal")


func test_tidewalker_boots_open_the_water() -> void:
	var sim := _clean_sim()
	var water := Hex.neighbor(sim.player.pos, 0)
	sim.world.set_tile(water, T.Tile.WATER)
	sim.player.facing = 0
	sim.step()
	eq(sim.player.pos, Vector2i.ZERO, "water stops an ordinary hero")
	sim.player.inventory.add("tidewalker_boots", 1)
	sim.player.equip("tidewalker_boots")
	sim.step()
	eq(sim.player.pos, water, "the boots let them walk out onto it")


func test_a_source_can_only_ever_pay_one_unique() -> void:
	var sim := _clean_sim()
	var key := Relics.source_key("boss", "g_0_0")
	var first := sim.grant_unique("emberheart", key)
	eq(first, "emberheart", "the first claim pays")
	eq(sim.grant_unique("emberheart", key), "",
		"and the same source never pays again, however the player reloads")
	eq(sim.player.inventory.count("emberheart"), 1, "exactly one was granted")


func test_the_relic_ledger_survives_a_save() -> void:
	var sim := _clean_sim()
	sim.grant_unique("ward_ring", Relics.source_key("boss", "g_1_1"))
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	check(restored != null, "the save round-trips")
	if restored == null:
		return
	eq(restored.grant_unique("ward_ring", Relics.source_key("boss", "g_1_1")), "",
		"a spent source is still spent after a reload")


func test_mitigation_is_capped_so_no_build_becomes_immune() -> void:
	var player := PlayerState.new()
	player.inventory.add("hollow_crown", 1)
	player.equip("hollow_crown")
	player.inventory.add("warden_regalia", 1)
	player.equip("warden_regalia")
	player.progression.level = 40
	player.progression.points = 99
	for track in Talents.track_ids():
		for _rank in Talents.max_rank(track):
			player.progression.buy_rank(track)
	var cap := int(Balance.player().get("max_damage_reduction", 4))
	check(player.damage_reduction(true) <= cap,
		"the fully-invested build is clamped to %d (%d)" % [cap, player.damage_reduction(true)])
	check(player.mitigate(1, true) >= 1, "and every hit still lands for at least one")


# --- The new attack patterns -------------------------------------------------

func test_the_whip_shaves_past_what_it_walks_by() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("bramble_whip", 1)
	sim.player.equip("bramble_whip")
	sim.player.facing = 0
	var ahead := sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, 0))
	var beside := sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, 1))
	var ahead_hp := ahead.hp
	var beside_hp := beside.hp
	Combat.player_attack(sim)
	eq(ahead.hp, ahead_hp, "the hex ahead is deliberately untouched")
	check(beside.hp < beside_hp, "the hexes beside are what it hits")


func test_the_bolter_stops_at_the_first_thing_it_meets() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("shard_bolter", 1)
	sim.player.equip("shard_bolter")
	sim.player.facing = 0
	var near := sim.debug_spawn("zombie", sim.player.pos + Vector2i(1, 0))
	var far := sim.debug_spawn("zombie", sim.player.pos + Vector2i(3, 0))
	var far_hp := far.hp
	Combat.player_attack(sim)
	check(near.hp < near.max_hp, "the first target takes the bolt")
	eq(far.hp, far_hp, "and it does not carry on through them")


func test_a_wall_is_cover_against_a_bolt() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("shard_bolter", 1)
	sim.player.equip("shard_bolter")
	sim.player.facing = 0
	sim.world.set_tile(sim.player.pos + Vector2i(1, 0), T.Tile.HILL)
	var behind := sim.debug_spawn("zombie", sim.player.pos + Vector2i(2, 0))
	var hp := behind.hp
	Combat.player_attack(sim)
	eq(behind.hp, hp, "terrain finally matters for combat")


func test_the_whirlfang_pays_you_for_turning() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("whirlfang", 1)
	sim.player.equip("whirlfang")
	var victims: Array = []
	for dir in 6:
		victims.append(sim.debug_spawn("zombie", Hex.neighbor(sim.player.pos, dir)))
	# Standing still: the swing is HELD, not wasted.
	sim.player.rotated_since_attack = false
	Combat.player_attack(sim)
	var untouched := true
	for enemy in victims:
		if enemy.hp < enemy.max_hp:
			untouched = false
	check(untouched, "a spin weapon does nothing until you turn")

	sim.rotate(1)
	Combat.player_attack(sim)
	var struck := 0
	for enemy in victims:
		if enemy.hp < enemy.max_hp or enemy.dying or not sim.enemies.has(enemy.id):
			struck += 1
	check(struck >= 5, "one rotation buys a hit on everything around you (%d)" % struck)


func test_a_swing_hits_each_creature_at_most_once() -> void:
	var sim := _clean_sim()
	sim.player.inventory.add("hammer", 1)
	sim.player.equip("hammer")
	var victim := sim.debug_spawn("rot_bloat", Hex.neighbor(sim.player.pos, 0))
	var before := victim.hp
	Combat.player_attack(sim)
	var dealt := before - victim.hp
	check(dealt > 0, "the hammer connected")
	check(dealt <= sim.player.attack_damage(),
		"for one weapon's worth of damage, not one per covered hex")
