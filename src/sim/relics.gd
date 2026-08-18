class_name Relics
## The catalogue of unique, non-craftable trinkets, and the ledger that keeps
## them unique.
##
## Every unique is tied to a SOURCE KEY — a deterministic string naming the exact
## place it came from ("boss:d_3_-2", "secret:d_3_-2:1", "chain:v_1_2_0:3"). The
## ledger of granted source keys is persisted, so a source can never pay out
## twice, no matter how the player reloads, and a source the player has not found
## yet is untouched.
##
## When a roll would hand over a trinket the player already owns, the grant falls
## through to the next unowned trinket in the pool (deterministically, by walking
## the pool from a hashed offset), and only if the whole pool is owned does it pay
## the table's fallback instead.

static func definitions() -> Dictionary:
	return Balance.uniques()


static func is_unique(item_id: String) -> bool:
	return definitions().has(item_id)


static func definition(item_id: String) -> Dictionary:
	return definitions().get(item_id, {})


static func display_name(item_id: String) -> String:
	var def := definition(item_id)
	if def.has("name"):
		return str(def["name"])
	return Balance.item_name(item_id)


static func flavor(item_id: String) -> String:
	return str(definition(item_id).get("flavor", ""))


## Raw modifier dictionary of one trinket.
static func mods_for(item_id: String) -> Dictionary:
	return definition(item_id).get("mods", {})


## Ids of every unique whose declared source matches `source` (e.g. "boss_t3").
static func pool_for_source(source: String) -> PackedStringArray:
	var out: PackedStringArray = []
	var ids: Array = definitions().keys()
	ids.sort()  # stable order regardless of JSON key ordering
	for id in ids:
		if str(definitions()[id].get("source", "")) == source:
			out.append(str(id))
	return out


## Picks a unique from `pool` that the player does not already own.
## Walks the pool from a hashed offset so different sources favour different
## trinkets; returns "" when every candidate is already owned.
static func pick_unowned(world_seed: int, source_key: String, pool: PackedStringArray,
		inventory: Inventory) -> String:
	if pool.is_empty():
		return ""
	var start := Det.range_int(world_seed, [source_key.hash()], Salt.UNIQUE_PICK, 0, pool.size() - 1)
	for i in pool.size():
		var id := pool[(start + i) % pool.size()]
		if inventory.count(id) <= 0:
			return id
	return ""


## Builds the canonical source key for a grant site.
static func source_key(kind: String, owner_id: String, index: int = -1) -> String:
	if index < 0:
		return "%s:%s" % [kind, owner_id]
	return "%s:%s:%d" % [kind, owner_id, index]


## The persisted ledger of source keys that have already paid out.
class Ledger:
	extends RefCounted

	var granted: Dictionary = {}

	func has(key: String) -> bool:
		return granted.has(key)

	## Marks a source as spent. Returns false when it already was.
	func claim(key: String) -> bool:
		if granted.has(key):
			return false
		granted[key] = true
		return true

	func export_state() -> Dictionary:
		return {"granted": granted.keys()}

	func import_state(state: Dictionary) -> void:
		granted = {}
		for key in state.get("granted", []):
			granted[str(key)] = true
