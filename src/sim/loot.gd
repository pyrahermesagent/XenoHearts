class_name Loot
## Deterministic weighted rolls over `balance.json -> loot_tables`.
##
## The roll is a pure function of (world seed, position/identity, salt), never of
## engine RNG or of what the player is carrying. That is what makes save-scumming
## a chest impossible: reloading and re-opening the same chest always yields the
## same thing.
##
## De-duplicating unique trinkets is deliberately NOT done here — it happens at
## the grant funnel ([Relics]), so the roll itself stays a pure function of the
## world and only the *award* is filtered.

const EMPTY := {"item": "", "count": 0}


## Rolls one entry from a named table.
## Returns {"item": String, "count": int}; the table's `fallback` (or EMPTY) when
## the table is missing or has no positive weight.
static func roll(table_id: String, world_seed: int, parts: Array, salt: int) -> Dictionary:
	var table := Balance.loot_table(table_id)
	if table.is_empty():
		return EMPTY.duplicate()
	var picked := roll_entries(table.get("entries", []), world_seed, parts, salt)
	if picked["item"] == "":
		return _fallback(table)
	return picked


static func roll_entries(entries: Array, world_seed: int, parts: Array, salt: int) -> Dictionary:
	if entries.is_empty():
		return EMPTY.duplicate()
	var weights: Array = []
	for entry in entries:
		weights.append(maxi(0, int(entry.get("weight", 1))))
	var index := Det.weighted_index(world_seed, parts, salt, weights)
	if index < 0 or index >= entries.size():
		return EMPTY.duplicate()
	var chosen: Dictionary = entries[index]
	return {
		"item": str(chosen.get("item", "")),
		"count": maxi(1, int(chosen.get("count", 1))),
	}


## What a table hands out when its roll cannot be honoured.
static func fallback_of(table_id: String) -> Dictionary:
	return _fallback(Balance.loot_table(table_id))


static func _fallback(table: Dictionary) -> Dictionary:
	var fb: Dictionary = table.get("fallback", {})
	if fb.is_empty():
		return EMPTY.duplicate()
	return {"item": str(fb.get("item", "")), "count": maxi(1, int(fb.get("count", 1)))}


## Every item a table can ever produce — used by the crafting-reachability and
## unique-coverage tests, and by the codex UI.
static func possible_items(table_id: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var table := Balance.loot_table(table_id)
	for entry in table.get("entries", []):
		var id := str(entry.get("item", ""))
		if id != "" and not out.has(id):
			out.append(id)
	var fb := _fallback(table)
	if fb["item"] != "" and not out.has(fb["item"]):
		out.append(fb["item"])
	return out


## Rolls the drop list of a dead creature.
## `parts` must be derived from persisted values only (position + tick), never
## from the transient enemy id, which restarts at 1 after a reload.
static func roll_drops(drops: Array, world_seed: int, parts: Array) -> Dictionary:
	var out: Dictionary = {}
	for i in drops.size():
		var entry: Dictionary = drops[i]
		var chance := float(entry.get("chance", 1.0))
		var roll_parts: Array = parts.duplicate()
		roll_parts.append(i)
		if not Det.chance(world_seed, roll_parts, Salt.ENEMY_DROP, chance):
			continue
		var id := str(entry.get("item", ""))
		if id == "":
			continue
		var count := maxi(1, int(entry.get("count", 1)))
		var spread := int(entry.get("count_spread", 0))
		if spread > 0:
			count += Det.range_int(world_seed, roll_parts, Salt.ENEMY_DROP_COUNT, 0, spread)
		out[id] = int(out.get(id, 0)) + count
	return out
