class_name Crafting
## Stateless crafting rules over the recipe table in balance.json.


static func recipe_for(item_id: String) -> Dictionary:
	return Balance.recipes().get(item_id, {})


static func craftable_items() -> Array:
	var ids: Array = Balance.recipes().keys()
	ids.sort()
	return ids


static func can_craft(item_id: String, inventory: Inventory) -> bool:
	var recipe := recipe_for(item_id)
	return not recipe.is_empty() and inventory.has_all(recipe)


## Consumes the recipe cost and adds the crafted item. Returns true on success.
static func craft(item_id: String, inventory: Inventory) -> bool:
	var recipe := recipe_for(item_id)
	if recipe.is_empty():
		return false
	if not inventory.consume_all(recipe):
		return false
	inventory.add(item_id, 1)
	return true
