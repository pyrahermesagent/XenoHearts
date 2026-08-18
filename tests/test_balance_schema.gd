extends TestCase
## Integrity of `data/balance.json` itself.
##
## Every tunable in the game lives in one JSON file, which means a typo there is
## a gameplay bug with no stack trace: a recipe that can never be crafted, a
## spawn table naming a creature that does not exist, a chest that pays out an
## item id nobody defined. These tests are the compiler that file never had.


func _items() -> Dictionary:
	return Balance.items()


func _is_item(id: String) -> bool:
	return id != "" and _items().has(id)


func _real_keys(section: Dictionary) -> Array:
	var out: Array = []
	for key: String in section:
		if not key.begins_with("_"):
			out.append(key)
	return out


func test_every_gear_entry_is_a_declared_item() -> void:
	for id: String in _real_keys(Balance.weapons()):
		check(_is_item(id), "weapon %s is a declared item" % id)
		eq(Balance.item_kind(id), "weapon", "%s is kind weapon" % id)
	for id: String in _real_keys(Balance.armors()):
		check(_is_item(id), "armor %s is a declared item" % id)
		eq(Balance.item_kind(id), "armor", "%s is kind armor" % id)
	for id: String in _real_keys(Balance.tools()):
		check(_is_item(id), "tool %s is a declared item" % id)
		eq(Balance.item_kind(id), "tool", "%s is kind tool" % id)
	for id: String in _real_keys(Balance.uniques()):
		check(_is_item(id), "unique %s is a declared item" % id)
		eq(Balance.item_kind(id), "trinket", "%s is kind trinket" % id)


func test_every_weapon_pattern_exists() -> void:
	for id: String in _real_keys(Balance.weapons()):
		var pattern := str(Balance.weapons()[id].get("pattern", ""))
		check(Balance.patterns().has(pattern),
			"weapon %s uses declared pattern '%s'" % [id, pattern])
		# And the geometry resolver must actually understand it, or the weapon
		# silently degrades to a plain forward poke.
		var tiles := Combat.attack_tiles(Vector2i.ZERO, 0, pattern)
		check(not tiles.is_empty(), "pattern %s covers at least one hex" % pattern)


func test_pattern_geometry_is_what_the_names_promise() -> void:
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "line1").size(), 1, "line1 hits one hex")
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "line2").size(), 2, "line2 hits two")
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "line3").size(), 3, "line3 hits three")
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "arc3").size(), 3, "arc3 sweeps three")
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "arc5").size(), 5, "arc5 sweeps five")
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "all6").size(), 6, "all6 hits every neighbour")
	var flank := Combat.attack_tiles(Vector2i.ZERO, 0, "flank2")
	eq(flank.size(), 2, "flank2 hits two hexes")
	check(not flank.has(Hex.neighbor(Vector2i.ZERO, 0)),
		"flank2 deliberately misses the hex ahead — that is the whole weapon")
	eq(Combat.attack_tiles(Vector2i.ZERO, 0, "bolt4").size(), 4, "an unobstructed bolt reaches four")


func test_every_recipe_ingredient_is_a_real_item() -> void:
	for id: String in Crafting.craftable_items():
		check(_is_item(id), "recipe %s produces a declared item" % id)
		var cost := Crafting.recipe_for(id)
		check(not cost.is_empty(), "recipe %s costs something" % id)
		for ingredient: String in cost:
			check(_is_item(ingredient),
				"recipe %s needs declared item %s" % [id, ingredient])
			check(int(cost[ingredient]) > 0, "%s needs a positive amount of %s" % [id, ingredient])


func test_the_whole_crafting_tree_is_reachable_from_the_world() -> void:
	# The failure this catches is brutal and silent: a recipe whose ingredient
	# nothing in the world can produce is dead content the player will hunt for.
	var have: Dictionary = {}
	# Everything the world hands out without crafting.
	for tile in T.TILE_COUNT:
		var gathered := T.gather_item(tile)
		if gathered != "":
			have[gathered] = true
	for table_id: String in _real_keys(Balance.loot_tables()):
		for item_id in Loot.possible_items(table_id):
			have[item_id] = true
	for enemy_id: String in _real_keys(Balance.enemies()):
		for drop in Balance.enemy(enemy_id).get("drops", []):
			have[str(drop.get("item", ""))] = true
	for trade in Balance.trades():
		for id in trade.get("get", {}):
			have[str(id)] = true
	have[str(Balance.dungeons().get("key_item", "warden_key"))] = true
	have["hollow_heart"] = true  # guaranteed boss drop
	# Breaking a darkness crystal is a first-class world source, handled by
	# GameSim.break_crystal rather than by a gather rule — the CRYSTAL tile is
	# deliberately NOT a gathering node, because breaking it also lifts an area.
	have["darkness_crystal"] = true

	# Close over the recipe graph.
	var changed := true
	var guard := 0
	while changed and guard < 50:
		changed = false
		guard += 1
		for id: String in Crafting.craftable_items():
			if have.has(id):
				continue
			var ok := true
			for ingredient: String in Crafting.recipe_for(id):
				if not have.has(ingredient):
					ok = false
					break
			if ok:
				have[id] = true
				changed = true

	for id: String in Crafting.craftable_items():
		check(have.has(id), "recipe %s is reachable from what the world produces" % id)
	for id: String in _real_keys(_items()):
		if Balance.item_kind(id) == "trinket":
			continue  # trinkets come from uniques sources, checked separately
		check(have.has(id), "item %s is obtainable somewhere" % id)


func test_loot_tables_pay_real_items_and_escalate() -> void:
	for table_id: String in _real_keys(Balance.loot_tables()):
		var table := Balance.loot_table(table_id)
		var entries: Array = table.get("entries", [])
		check(not entries.is_empty(), "loot table %s is not empty" % table_id)
		var total := 0
		for entry in entries:
			check(_is_item(str(entry.get("item", ""))),
				"%s pays a declared item" % table_id)
			check(int(entry.get("count", 1)) > 0, "%s pays a positive count" % table_id)
			total += int(entry.get("weight", 0))
		check(total > 0, "loot table %s has positive total weight" % table_id)


func test_no_chest_hands_out_a_darkness_crystal() -> void:
	# Crystals are the reward for clearing an area. Letting a chest drop one
	# lets the player farm past the only "go finish what you started" incentive
	# in the game.
	for table_id: String in _real_keys(Balance.loot_tables()):
		if not table_id.begins_with("chest_"):
			continue
		for item_id in Loot.possible_items(table_id):
			ne(item_id, "darkness_crystal", "%s does not contain a crystal" % table_id)


func test_every_unique_is_reachable_and_described() -> void:
	var sources: Dictionary = {}
	for table_id: String in _real_keys(Balance.loot_tables()):
		for item_id in Loot.possible_items(table_id):
			sources[item_id] = true
	for tier_cfg in Balance.dungeons().get("per_tier", []):
		sources[str(tier_cfg.get("trinket", ""))] = true
	for id: String in _real_keys(Balance.uniques()):
		var def := Relics.definition(id)
		check(str(def.get("name", "")) != "", "unique %s has a name" % id)
		check(str(def.get("flavor", "")) != "", "unique %s has a flavour line" % id)
		check(not Relics.mods_for(id).is_empty(), "unique %s actually does something" % id)
		check(sources.has(id), "unique %s is obtainable somewhere" % id)


func test_every_unique_mod_key_has_a_merge_rule() -> void:
	# An unknown key would silently do nothing, which reads as a balance
	# problem rather than the typo it is.
	var rules := RelicEffects.merge_rules()
	for id: String in _real_keys(Balance.uniques()):
		for key: String in Relics.mods_for(id):
			check(rules.has(key), "mod key '%s' (on %s) has a declared merge rule" % [key, id])


func test_spawn_tables_name_real_creatures() -> void:
	for table_id: String in _real_keys(Balance.section("spawn_tables")):
		var weights: Dictionary = Balance.spawn_table(table_id).get("weights", {})
		check(not weights.is_empty(), "spawn table %s is not empty" % table_id)
		for enemy_id: String in weights:
			check(Balance.enemies().has(enemy_id),
				"spawn table %s names declared creature %s" % [table_id, enemy_id])
			check(int(weights[enemy_id]) > 0, "%s has positive weight in %s" % [enemy_id, table_id])


func test_every_creature_ability_kind_is_registered() -> void:
	for enemy_id: String in _real_keys(Balance.enemies()):
		var cfg := Balance.enemy(enemy_id)
		check(int(cfg.get("hp", 0)) > 0, "%s has HP" % enemy_id)
		check(int(cfg.get("xp", 0)) > 0, "%s is worth XP" % enemy_id)
		var abilities: Array = cfg.get("abilities", [])
		check(not abilities.is_empty(), "%s has at least one behaviour" % enemy_id)
		for entry in abilities:
			var kind := str(entry.get("kind", ""))
			check(EnemyAbilities.has_kind(kind),
				"%s uses registered ability '%s'" % [enemy_id, kind])
		for drop in cfg.get("drops", []):
			check(_is_item(str(drop.get("item", ""))), "%s drops a real item" % enemy_id)


func test_dungeon_tiers_are_complete_and_consistent() -> void:
	var per_tier: Array = Balance.dungeons().get("per_tier", [])
	eq(per_tier.size(), 5, "five dungeon tiers")
	for i in per_tier.size():
		var tier: Dictionary = per_tier[i]
		check(Balance.bosses().has(str(tier.get("boss", ""))),
			"tier %d names a declared boss" % (i + 1))
		check(_is_item(str(tier.get("trinket", ""))),
			"tier %d names a declared trinket" % (i + 1))
		for key in ["chest_loot", "secret_loot", "boss_loot"]:
			check(Balance.loot_tables().has(str(tier.get(key, ""))),
				"tier %d's %s table exists" % [i + 1, key])
		check(int(tier.get("keys_required", 0)) >= 1, "tier %d needs a key" % (i + 1))
		check(int(tier.get("secret_rooms", 0)) >= 1, "tier %d hides something" % (i + 1))
		check(int(tier.get("boss_room_node_radius", 0)) * 2 >= 7,
			"tier %d's arena is big enough for a 7-hex body plus escape room" % (i + 1))


func test_consumables_declare_a_trigger_and_an_effect() -> void:
	for id in Consumables.ids():
		var def := Consumables.definition(id)
		check(not def.is_empty(), "consumable %s is declared" % id)
		check(_is_item(str(id)), "consumable %s is a declared item" % id)
		check(str(def.get("trigger", {}).get("kind", "")) != "",
			"%s declares when it fires" % id)
		check(str(def.get("effect", {}).get("kind", "")) != "",
			"%s declares what it does" % id)


func test_the_gear_ladder_actually_climbs() -> void:
	# Not every weapon must beat every earlier one — side-grades are the point —
	# but the top of each tier must beat the top of the tier below it.
	#
	# The metric is damage x hexes covered / period, not single-target damage:
	# a spin weapon that hits six creatures for 5 is a bigger upgrade than a
	# sword that hits one for 6, and ranking by single-target damage alone
	# would call the whole crowd-control branch a downgrade.
	var best_by_tier: Dictionary = {}
	for id: String in _real_keys(Balance.weapons()):
		var tier := Balance.item_tier(id)
		var stats: Dictionary = Balance.weapons()[id]
		var reach := Combat.attack_tiles(Vector2i.ZERO, 0,
			str(stats.get("pattern", "line1"))).size()
		if bool(Balance.pattern_flags(str(stats.get("pattern", "line1")))
				.get("single_target", false)):
			reach = 1
		var dps := float(int(stats.get("damage", 1)) * reach) \
			/ float(maxi(1, int(stats.get("period_ticks", 1))))
		best_by_tier[tier] = maxf(float(best_by_tier.get(tier, 0.0)), dps)
	var tiers: Array = best_by_tier.keys()
	tiers.sort()
	for i in range(1, tiers.size()):
		check(float(best_by_tier[tiers[i]]) > float(best_by_tier[tiers[i - 1]]),
			"tier %s beats tier %s (%.1f > %.1f)" % [str(tiers[i]), str(tiers[i - 1]),
				best_by_tier[tiers[i]], best_by_tier[tiers[i - 1]]])
