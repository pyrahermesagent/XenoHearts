extends TestCase
## Crafting against the real balance table: costs, consumption, gating.


func test_every_recipe_produces_a_known_item() -> void:
	var craftable_kinds := ["weapon", "armor", "material", "resource", "tool",
		"consumable", "key"]
	for item_id: String in Crafting.craftable_items():
		check(Balance.items().has(item_id), "recipe output %s exists in items" % item_id)
		var kind := Balance.item_kind(item_id)
		check(kind in craftable_kinds, "%s has a craftable kind (%s)" % [item_id, kind])
		if kind == "weapon":
			check(Balance.weapons().has(item_id), "%s has weapon stats" % item_id)
		elif kind == "armor":
			check(Balance.armors().has(item_id), "%s has armor stats" % item_id)
		elif kind == "tool":
			check(Balance.tools().has(item_id), "%s has tool stats" % item_id)
		elif kind == "consumable":
			check(Balance.consumables().has(item_id), "%s has consumable rules" % item_id)


func test_batch_recipes_produce_their_full_yield() -> void:
	# Charcoal and rope come in batches; crafting one must hand over all of it.
	for item_id: String in Crafting.craftable_items():
		var batch := Crafting.yield_of(item_id)
		if batch <= 1:
			continue
		var inventory := Inventory.new()
		for res_id: String in Crafting.recipe_for(item_id):
			inventory.add(res_id, int(Crafting.recipe_for(item_id)[res_id]))
		check(Crafting.craft(item_id, inventory), "%s is craftable" % item_id)
		eq(inventory.count(item_id), batch, "%s produced %d units" % [item_id, batch])


func test_categories_partition_the_tree() -> void:
	var counted := 0
	for category: String in Crafting.categories():
		var items := Crafting.items_in_category(category)
		check(not items.is_empty(), "category %s is not empty" % category)
		counted += items.size()
		# Each category lists in tier order so a tab reads as a ladder.
		var previous := -1
		for id: String in items:
			var tier := Crafting.tier_of(id)
			check(tier >= previous, "%s is listed in tier order" % category)
			previous = tier
	eq(counted, Crafting.craftable_items().size(), "every recipe lives in exactly one tab")


func test_craft_consumes_exact_cost() -> void:
	var inventory := Inventory.new()
	var recipe := Crafting.recipe_for("iron_sword")
	check(not recipe.is_empty(), "iron_sword recipe exists")
	# Grant exactly the recipe cost plus a margin.
	for res_id in recipe:
		inventory.add(res_id, int(recipe[res_id]) + 2)
	check(Crafting.can_craft("iron_sword", inventory), "affordable")
	check(Crafting.craft("iron_sword", inventory), "craft succeeds")
	eq(inventory.count("iron_sword"), Crafting.yield_of("iron_sword"), "item produced")
	for res_id in recipe:
		eq(inventory.count(res_id), 2, "exact cost of %s consumed" % res_id)


func test_craft_fails_without_resources() -> void:
	var inventory := Inventory.new()
	inventory.add("wood", 1)
	check(not Crafting.can_craft("wooden_sword", inventory), "cannot afford")
	check(not Crafting.craft("wooden_sword", inventory), "craft rejected")
	eq(inventory.count("wood"), 1, "nothing consumed")
	eq(inventory.count("wooden_sword"), 0, "nothing produced")


func test_unknown_recipe_rejected() -> void:
	var inventory := Inventory.new()
	inventory.add("wood", 999)
	check(not Crafting.craft("excalibur", inventory), "unknown recipe fails")


func test_ultimate_gear_needs_crystals() -> void:
	var sword_recipe := Crafting.recipe_for("ultimate_sword")
	var armor_recipe := Crafting.recipe_for("ultimate_armor")
	eq(int(sword_recipe.get("darkness_crystal", 0)), 2, "ultimate sword needs 2 crystals")
	eq(int(armor_recipe.get("darkness_crystal", 0)), 1, "ultimate armor needs 1 crystal")
	check(sword_recipe.size() > 1, "sword needs other materials too")
	check(armor_recipe.size() > 1, "armor needs other materials too")
