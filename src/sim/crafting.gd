class_name Crafting
## Stateless crafting rules over the recipe table in balance.json.
##
## Recipes come in two shapes and both are accepted: the original flat
## `{"wood": 15}` and the richer `{"tier": 2, "category": "weapon",
## "yield": 1, "cost": {...}}`. Keeping the flat form working means the shipped
## save-compatible tests and any hand-edited config keep behaving exactly as
## they did before the tree grew to thirty-odd entries.

const META_KEYS: PackedStringArray = ["tier", "category", "yield", "cost", "name", "text"]


static func entry_for(item_id: String) -> Dictionary:
	return Balance.recipes().get(item_id, {})


## Cost map for an item, in either recipe shape.
static func recipe_for(item_id: String) -> Dictionary:
	var entry := entry_for(item_id)
	if entry.is_empty():
		return {}
	if entry.has("cost"):
		return entry["cost"]
	# Flat shape: everything that is not metadata is an ingredient.
	var out: Dictionary = {}
	for key: String in entry:
		if key in META_KEYS or key.begins_with("_"):
			continue
		out[key] = entry[key]
	return out


## How many units one craft produces (charcoal and rope come in batches).
static func yield_of(item_id: String) -> int:
	return maxi(1, int(entry_for(item_id).get("yield", 1)))


static func tier_of(item_id: String) -> int:
	return int(entry_for(item_id).get("tier", 1))


static func category_of(item_id: String) -> String:
	return str(entry_for(item_id).get("category", "material"))


static func craftable_items() -> Array:
	var ids: Array = Balance.recipes().keys()
	ids.sort()
	return ids


## Recipe ids in one category, in tier order then alphabetical — the order the
## crafting screen lists them in, so a tab always reads as a ladder.
static func items_in_category(category: String) -> Array:
	var out: Array = []
	for id: String in craftable_items():
		if category_of(id) == category:
			out.append(id)
	out.sort_custom(func(a: String, b: String) -> bool:
		var ta := tier_of(a)
		var tb := tier_of(b)
		if ta != tb:
			return ta < tb
		return a < b)
	return out


static func categories() -> Array:
	var seen: Dictionary = {}
	for id: String in craftable_items():
		seen[category_of(id)] = true
	var out: Array = seen.keys()
	out.sort()
	return out


static func can_craft(item_id: String, inventory: Inventory) -> bool:
	var recipe := recipe_for(item_id)
	return not recipe.is_empty() and inventory.has_all(recipe)


## Consumes the recipe cost and adds the crafted item(s). Returns true on success.
static func craft(item_id: String, inventory: Inventory) -> bool:
	var recipe := recipe_for(item_id)
	if recipe.is_empty():
		return false
	if not inventory.consume_all(recipe):
		return false
	inventory.add(item_id, yield_of(item_id))
	return true
