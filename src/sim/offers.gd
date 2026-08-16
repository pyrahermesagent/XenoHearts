class_name Offers
## Deterministic villager offer resolution.
##
## What a villager provides — a side quest, a trade, or nothing — is a pure
## function of the world seed and the villager's stable id, so it never
## changes between visits, saves, or sessions.

const SALT_OFFER_TYPE := 401
const SALT_QUEST_KIND := 402
const SALT_QUEST_INDEX := 403
const SALT_TRADE_INDEX := 404

const OFFER_NONE := "none"
const OFFER_QUEST := "quest"
const OFFER_TRADE := "trade"


## Returns { "type": OFFER_*, ... } with a "quest" or "trade" payload.
static func resolve(world_seed: int, villager_id: String) -> Dictionary:
	var vid_hash := villager_id.hash()
	var quests := Balance.quests()
	var quest_chance := float(quests.get("villager_quest_chance", 0.35))
	var trade_chance := float(quests.get("villager_trade_chance", 0.4))
	var roll := Det.value(world_seed, [vid_hash], SALT_OFFER_TYPE)

	if roll < quest_chance:
		return {"type": OFFER_QUEST, "quest": _pick_quest(world_seed, vid_hash, villager_id)}
	if roll < quest_chance + trade_chance:
		return {"type": OFFER_TRADE, "trade": _pick_trade(world_seed, vid_hash)}
	return {"type": OFFER_NONE}


static func _pick_quest(world_seed: int, vid_hash: int, villager_id: String) -> Dictionary:
	var quests := Balance.quests()
	var fetch_pool: Array = quests.get("fetch", [])
	var kill_pool: Array = quests.get("kill", [])
	var use_kill := Det.chance(world_seed, [vid_hash], SALT_QUEST_KIND, 0.5) \
		and not kill_pool.is_empty()
	var pool: Array = kill_pool if use_kill else fetch_pool
	if pool.is_empty():
		pool = kill_pool if not use_kill else fetch_pool
	if pool.is_empty():
		return {}
	var template: Dictionary = pool[
		Det.range_int(world_seed, [vid_hash], SALT_QUEST_INDEX, 0, pool.size() - 1)]
	var quest := {
		"villager_id": villager_id,
		"kind": "kill" if use_kill else "fetch",
		"count": int(template.get("count", 1)),
		"progress": 0,
		"reward": template.get("reward", {}),
	}
	if use_kill:
		quest["enemy"] = str(template.get("enemy", "zombie"))
	else:
		quest["item"] = str(template.get("item", "wood"))
	return quest


static func _pick_trade(world_seed: int, vid_hash: int) -> Dictionary:
	var pool := Balance.trades()
	if pool.is_empty():
		return {}
	return pool[Det.range_int(world_seed, [vid_hash], SALT_TRADE_INDEX, 0, pool.size() - 1)]


## Human-readable one-line description of a quest.
static func quest_text(quest: Dictionary) -> String:
	if quest.get("kind", "") == "kill":
		return "Defeat %d %s" % [int(quest["count"]),
			_plural(str(quest["enemy"]), int(quest["count"]))]
	return "Bring %d %s" % [int(quest["count"]), Balance.item_name(str(quest["item"]))]


static func reward_text(reward: Dictionary) -> String:
	var parts: PackedStringArray = []
	for id in reward:
		parts.append("%d %s" % [int(reward[id]), Balance.item_name(str(id))])
	return ", ".join(parts)


static func trade_text(trade: Dictionary) -> String:
	return "%s  →  %s" % [reward_text(trade.get("give", {})), reward_text(trade.get("get", {}))]


static func _plural(word: String, count: int) -> String:
	if count == 1:
		return word
	if word.ends_with("f"):
		return word.trim_suffix("f") + "ves"
	return word + "s"
