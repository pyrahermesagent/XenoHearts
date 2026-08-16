extends TestCase
## Crafting against the real balance table: costs, consumption, gating.


func test_every_recipe_produces_a_known_item() -> void:
	for item_id: String in Crafting.craftable_items():
		check(Balance.items().has(item_id), "recipe output %s exists in items" % item_id)
		var kind := Balance.item_kind(item_id)
		check(kind == "weapon" or kind == "armor", "%s is equipment" % item_id)
		if kind == "weapon":
			check(Balance.weapons().has(item_id), "%s has weapon stats" % item_id)
		else:
			check(Balance.armors().has(item_id), "%s has armor stats" % item_id)


func test_craft_consumes_exact_cost() -> void:
	var inventory := Inventory.new()
	var recipe := Crafting.recipe_for("iron_sword")
	check(not recipe.is_empty(), "iron_sword recipe exists")
	# Grant exactly the recipe cost plus a margin.
	for res_id in recipe:
		inventory.add(res_id, int(recipe[res_id]) + 2)
	check(Crafting.can_craft("iron_sword", inventory), "affordable")
	check(Crafting.craft("iron_sword", inventory), "craft succeeds")
	eq(inventory.count("iron_sword"), 1, "item produced")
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
