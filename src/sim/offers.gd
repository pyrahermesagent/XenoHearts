class_name Offers
## Deterministic villager offer resolution.
##
## What a villager provides — a side quest, a trade, or nothing — is a pure
## function of the world seed and the villager's stable id, so it never
## changes between visits, saves, or sessions.
##
## Elders (ids prefixed "e_") are the one archetype that always has work, and
## their purity is split in two so it survives contact with the world:
## [method resolve] answers "this one has a quest" without touching anything —
## it is called from the badge resolver for villagers whose chunk may not even
## be loaded — while [method elder_offer] derives the actual questline stage and
## is allowed to look outward for a dungeon, because it only ever runs on a bump.

const OFFER_NONE := "none"
const OFFER_QUEST := "quest"
const OFFER_TRADE := "trade"

## Elder ids are "e_<cell_q>_<cell_r>"; ordinary villagers are "v_<q>_<r>_<slot>".
## The prefix is load-bearing: it is the only thing that lets [method resolve]
## recognise an Elder without asking the world who lives where.
const ELDER_PREFIX := "e_"

const KIND_FETCH := "fetch"
const KIND_KILL := "kill"
const KIND_DELVE := "delve"
const KIND_RETRIEVE := "retrieve"
const KIND_SLAY_BOSS := "slay_boss"

## Values of quest["target_kind"] — what the waypoint in "target_pos" is.
const TARGET_NONE := ""
const TARGET_DUNGEON := "dungeon_entrance"
const TARGET_DARK := "dark_area"


# --- Ordinary villagers ------------------------------------------------------

## Returns { "type": OFFER_*, ... } with a "quest" or "trade" payload.
##
## [param player_tier] gates the quest pool: every entry shipped before the
## expansion is tier 0, so the default reproduces the original offer for every
## seed. Only the *content* of a quest can move with the player's tier — which
## villager offers work never does, because that roll ignores the tier.
static func resolve(world_seed: int, villager_id: String, player_tier: int = 0) -> Dictionary:
	if is_elder(villager_id):
		# Deliberately world-free and quest-free: the Elder's stage needs the
		# dungeon lattice, which the badge resolver must never pay for.
		return {"type": OFFER_QUEST, "elder": true, "quest": {}}
	var vid_hash := villager_id.hash()
	var quests := Balance.quests()
	var quest_chance := float(quests.get("villager_quest_chance", 0.35))
	var trade_chance := float(quests.get("villager_trade_chance", 0.4))
	var roll := Det.value(world_seed, [vid_hash], Salt.OFFER_TYPE)

	if roll < quest_chance:
		return {"type": OFFER_QUEST,
			"quest": _pick_quest(world_seed, vid_hash, villager_id, player_tier)}
	if roll < quest_chance + trade_chance:
		return {"type": OFFER_TRADE, "trade": _pick_trade(world_seed, vid_hash)}
	return {"type": OFFER_NONE}


## Gear/progress tier used to gate the quest pool, from the player's level.
static func player_tier(level: int) -> int:
	var quests := Balance.quests()
	var divisor := maxi(1, int(quests.get("tier_level_divisor", 8)))
	return clampi(level / divisor, 0, int(quests.get("tier_max", 5)))


static func _pick_quest(world_seed: int, vid_hash: int, villager_id: String,
		player_tier_: int) -> Dictionary:
	var quests := Balance.quests()
	var fetch_pool := _tier_pool(quests.get("fetch", []), player_tier_)
	var kill_pool := _tier_pool(quests.get("kill", []), player_tier_)
	var use_kill := Det.chance(world_seed, [vid_hash], Salt.QUEST_KIND, 0.5) \
		and not kill_pool.is_empty()
	var pool: Array = kill_pool if use_kill else fetch_pool
	if pool.is_empty():
		pool = kill_pool if not use_kill else fetch_pool
	if pool.is_empty():
		return {}
	var template: Dictionary = pool[
		Det.range_int(world_seed, [vid_hash], Salt.QUEST_INDEX, 0, pool.size() - 1)]
	var quest := {
		"villager_id": villager_id,
		"kind": KIND_KILL if use_kill else KIND_FETCH,
		"count": int(template.get("count", 1)),
		"progress": 0,
		"reward": template.get("reward", {}),
		"xp": int(template.get("xp", 0)),
		"tier": int(template.get("tier", 0)),
	}
	if use_kill:
		quest["enemy"] = str(template.get("enemy", "zombie"))
	else:
		quest["item"] = str(template.get("item", "wood"))
	return quest


## Entries the player has grown into, in the authored order. Order matters more
## than it looks: the index roll runs over the *filtered* pool, so keeping the
## order stable is what makes a tier-0 player's offers identical to v1's.
static func _tier_pool(pool: Array, player_tier_: int) -> Array:
	var out: Array = []
	for entry in pool:
		var template: Dictionary = entry
		if int(template.get("tier", 0)) <= player_tier_:
			out.append(template)
	return out


static func _pick_trade(world_seed: int, vid_hash: int) -> Dictionary:
	var pool := Balance.trades()
	if pool.is_empty():
		return {}
	return pool[Det.range_int(world_seed, [vid_hash], Salt.TRADE_INDEX, 0, pool.size() - 1)]


# --- Elders ------------------------------------------------------------------

static func is_elder(villager_id: String) -> bool:
	return villager_id.begins_with(ELDER_PREFIX)


static func elder_id_for_cell(cell: Vector2i) -> String:
	return "%s%d_%d" % [ELDER_PREFIX, cell.x, cell.y]


## Whether the village in [param cell] holds an Elder. Pure, so the world
## generator and the sim can both ask without agreeing on anything first.
static func village_has_elder(world_seed: int, cell: Vector2i) -> bool:
	var quests := Balance.quests()
	# The cells around spawn are forced: a session that never meets an Elder
	# never learns that dungeons exist, and a Playables run may last minutes.
	if absi(cell.x) + absi(cell.y) <= int(quests.get("elder_guaranteed_cell_ring", 1)):
		return true
	return Det.chance(world_seed, [cell.x, cell.y], Salt.VILLAGE_ELDER,
		float(quests.get("elder_chance", 0.28)))


## Village cell an Elder id encodes. Vector2i.ZERO for a non-Elder id.
static func elder_cell(villager_id: String) -> Vector2i:
	if not is_elder(villager_id):
		return Vector2i.ZERO
	# "-3" survives the split because the separator is "_", not "-".
	var parts := villager_id.substr(ELDER_PREFIX.length()).split("_", false)
	if parts.size() < 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


## Tile the Elder's search for work radiates from.
##
## The cell CENTRE, not the village centre: the real centre needs a water probe
## and would drag the world into what must stay a pure function. It is off by at
## most half a cell, which is noise when the candidates are hundreds of tiles
## apart.
static func elder_anchor(villager_id: String) -> Vector2i:
	var cell := elder_cell(villager_id)
	var world_cfg := Balance.world()
	var span := maxi(1, int(world_cfg.get("village_cell_chunks", 4))
		* int(world_cfg.get("chunk_size", 16)))
	return Vector2i(cell.x * span + span / 2, cell.y * span + span / 2)


## Honorific shown with the Elder, escalating with the chains he has finished.
## Derived, not rolled, so it costs no salt and reads as earned standing.
static func elder_title(chain_index: int) -> String:
	var titles: Array = Balance.quests().get("elder_titles", [])
	if titles.is_empty():
		return "Elder"
	return str(titles[clampi(chain_index, 0, titles.size() - 1)])


## The Elder's current business.
##
## [param ctx] is the caller's chain bookkeeping (see QuestLog.chain_context)
## plus an optional "gen" (a WorldGen) and "granted" (unique ids already paid
## out): {"gen":, "chain_index":, "stage":, "stage_count":, "rank":, "granted":}.
## "stage_count" may be 0 or absent, in which case the chain length is derived —
## the derivation is pure, so a caller that froze the length at chain start and
## one that did not agree exactly.
##
## Returns {"type", "elder", "title", "chain_index", "stage", "stage_count",
## "rank", "quest", "capstone", "complete"}. When "complete" is true the chain's
## last stage is already turned in and "capstone" is what the Elder owes.
static func elder_offer(world_seed: int, villager_id: String, ctx: Dictionary) -> Dictionary:
	var chain_index := maxi(0, int(ctx.get("chain_index", 0)))
	var stage := maxi(0, int(ctx.get("stage", 0)))
	var length := int(ctx.get("stage_count", 0))
	if length <= 0:
		length = chain_length(world_seed, villager_id, chain_index)
	var rank := maxi(0, int(ctx.get("rank", 0)))
	var offer := {
		"type": OFFER_QUEST,
		"elder": true,
		"title": elder_title(chain_index),
		"chain_index": chain_index,
		"stage": mini(stage, length),
		"stage_count": length,
		"rank": rank,
		"quest": {},
		"capstone": {},
		"complete": stage >= length,
	}
	if stage >= length:
		offer["capstone"] = chain_capstone(villager_id, chain_index, length, rank,
			ctx.get("granted", []))
		return offer
	offer["quest"] = elder_quest(world_seed, villager_id, chain_index, stage, length,
		rank, ctx.get("gen", null))
	return offer


## Number of stages in one chain instance. Pure in (seed, elder, chain index),
## so the same questline is rebuilt identically after any reload.
static func chain_length(world_seed: int, elder_id: String, chain_index: int) -> int:
	var quests := Balance.quests()
	var lo := maxi(1, int(quests.get("chain_min_stages", 3)))
	var hi := maxi(lo, int(quests.get("chain_max_stages", 5)))
	return lo + Det.range_int(world_seed, [elder_id.hash(), chain_index],
		Salt.ELDER_CHAIN_INDEX, 0, hi - lo)


## The kind of every stage of one chain, in order.
##
## The whole arc is decided in one pass because a stage has to know whether
## `retrieve` was already spent earlier in the chain — no per-stage roll can see
## that. [param stage_tiers] is the dungeon tier each stage will be sent to (0
## when unknown); a `retrieve` aimed past `retrieve_max_dungeon_tier` demotes to
## a kill, so a chain never demands two boss-grade errands.
static func chain_stage_kinds(world_seed: int, elder_id: String, chain_index: int,
		length: int, stage_tiers: Array) -> Array:
	var quests := Balance.quests()
	var middle: Array = quests.get("chain_middle_kinds", [KIND_KILL, KIND_FETCH])
	var max_retrieve_tier := int(quests.get("retrieve_max_dungeon_tier", 3))
	var kinds: Array = []
	var retrieve_spent := false
	for stage in maxi(1, length):
		# Stage 0 always names the place before it names the task, and the last
		# stage is always the thing at the bottom of it.
		if stage == 0:
			kinds.append(KIND_DELVE)
			continue
		if stage >= length - 1:
			kinds.append(KIND_SLAY_BOSS)
			continue
		var kind := KIND_KILL
		if not middle.is_empty():
			kind = str(middle[Det.range_int(world_seed,
				[elder_id.hash(), chain_index, stage], Salt.ELDER_CHAIN_KIND,
				0, middle.size() - 1)])
		var tier := 0
		if stage < stage_tiers.size():
			tier = int(stage_tiers[stage])
		if kind == KIND_RETRIEVE and (retrieve_spent or tier <= 0 or tier > max_retrieve_tier):
			kind = KIND_KILL
		if kind == KIND_RETRIEVE:
			retrieve_spent = true
		kinds.append(kind)
	return kinds


## One stage of an Elder's questline, as a quest dict ready for QuestLog.start.
##
## [param gen] is a WorldGen or null. It is consulted through
## [method dungeon_candidates] only; a world with no dungeon subsystem, or a
## seed with no dungeon in reach, degrades to a dark-area errand and then to a
## plain fetch, so an Elder is never left with nothing to say.
static func elder_quest(world_seed: int, elder_id: String, chain_index: int,
		stage: int, length: int, rank: int, gen: Variant = null) -> Dictionary:
	var anchor := elder_anchor(elder_id)
	var candidates := dungeon_candidates(gen, anchor)
	if not candidates.is_empty():
		var tiers: Array = []
		for s in maxi(1, length):
			tiers.append(int(_field(candidates[_stage_dungeon_index(s, candidates.size())],
				["tier"], 1)))
		var kinds := chain_stage_kinds(world_seed, elder_id, chain_index, length, tiers)
		var kind := str(kinds[clampi(stage, 0, kinds.size() - 1)])
		return _dungeon_quest(world_seed, elder_id, chain_index, stage, length, rank, kind,
			candidates[_stage_dungeon_index(stage, candidates.size())])
	return _fallback_quest(world_seed, elder_id, chain_index, stage, length, rank,
		_nearest_dark_area(gen, anchor))


## Which candidate a stage is sent to. The table walks outward (nearest,
## nearest, 2nd, 2nd, 3rd) and dungeon tier grows with distance from the origin,
## so the chain drags the player into harder ground without ever saying so.
static func _stage_dungeon_index(stage: int, candidate_count: int) -> int:
	var table: Array = Balance.quests().get("elder_stage_dungeon_index", [0])
	if table.is_empty() or candidate_count <= 0:
		return 0
	return clampi(int(table[clampi(stage, 0, table.size() - 1)]), 0, candidate_count - 1)


## Dungeons around [param anchor], nearest first, capped at
## `elder_dungeon_candidates`. Empty when the dungeon subsystem is absent.
##
## The order is a total one — (distance, id) — because ids are unique, so the
## result does not depend on how Array.sort_custom breaks ties internally.
static func dungeon_candidates(gen: Variant, anchor: Vector2i) -> Array:
	if not (gen is Object) or not (gen as Object).has_method("dungeons_near_rect"):
		return []
	var quests := Balance.quests()
	var cell_tiles := maxi(1, int(Balance.dungeons().get("cell_chunks", 10))
		* int(Balance.world().get("chunk_size", 16)))
	var reach := maxi(1, int(quests.get("elder_dungeon_search_rings", 3))) * cell_tiles
	var found: Array = gen.dungeons_near_rect(anchor.x - reach, anchor.y - reach,
		reach * 2 + 1, reach * 2 + 1)
	var sites: Array = []
	for site in found:
		if site != null and str(_field(site, ["id"], "")) != "":
			sites.append(site)
	sites.sort_custom(func(a: Variant, b: Variant) -> bool:
		var da := Hex.distance(_entrance_of(a), anchor)
		var db := Hex.distance(_entrance_of(b), anchor)
		if da != db:
			return da < db
		return str(_field(a, ["id"], "")) < str(_field(b, ["id"], "")))
	return sites.slice(0, maxi(1, int(quests.get("elder_dungeon_candidates", 3))))


static func _nearest_dark_area(gen: Variant, anchor: Vector2i) -> Variant:
	if not (gen is Object) or not (gen as Object).has_method("dark_areas_near"):
		return null
	var world_cfg := Balance.world()
	var reach := maxi(1, int(world_cfg.get("dark_cell_chunks", 10))
		* int(world_cfg.get("chunk_size", 16)))
	var found: Array = gen.dark_areas_near(anchor, reach)
	var best: Variant = null
	var best_dist := 1 << 30
	var best_id := ""
	for area in found:
		if area == null:
			continue
		var id := str(_field(area, ["id"], ""))
		var dist := Hex.distance(_pos_field(area, ["center", "centre"]), anchor)
		# Ties break on the id so the same seed always names the same place.
		if dist < best_dist or (dist == best_dist and id < best_id):
			best = area
			best_dist = dist
			best_id = id
	return best


static func _dungeon_quest(world_seed: int, elder_id: String, chain_index: int,
		stage: int, length: int, rank: int, kind: String, site: Variant) -> Dictionary:
	var quests := Balance.quests()
	var kinds_cfg: Dictionary = quests.get("dungeon_kinds", {})
	var kind_cfg: Dictionary = kinds_cfg.get(kind, {})
	var tier := maxi(1, int(_field(site, ["tier"], 1)))
	var quest := _base_quest(elder_id, kind, chain_index, stage, length, rank)
	quest["count"] = _stage_count(kind_cfg, stage, rank)
	quest["reward"] = scaled_reward(kind_cfg.get("reward", {}), reward_scale(stage, rank))
	quest["xp"] = int(round(float(kind_cfg.get("xp", 0)) * xp_scale(stage, rank)))
	quest["dungeon_id"] = str(_field(site, ["id"], ""))
	quest["dungeon_tier"] = tier
	quest["target_kind"] = TARGET_DUNGEON
	quest["target_name"] = str(_field(site, ["display_name", "name"], ""))
	quest["target_pos"] = _pos_array(_pos_field(site, ["entrance", "gateway"]))
	# The second waypoint is what the compass switches to once the player is
	# inside: the arena, or the site centre when the layout has not named one.
	quest["target2_pos"] = _pos_array(_pos_field(site,
		["boss_center", "boss_centre", "heart", "center", "centre"]))
	var parts: Array = [elder_id.hash(), chain_index, stage]
	match kind:
		KIND_KILL:
			quest["enemy"] = _chain_enemy(world_seed, parts)
		KIND_FETCH:
			quest["item"] = _chain_item(world_seed, parts, "chain_fetch_items")
		KIND_RETRIEVE:
			quest["item"] = retrieve_item_for_tier(tier)
			quest["consume"] = bool(_kind_rule(KIND_RETRIEVE).get("consume", false))
		KIND_SLAY_BOSS:
			quest["boss"] = str(_kind_rule(KIND_SLAY_BOSS).get("boss", "dread_heart"))
	return quest


## A stage with no dungeon in reach: the nearest darkness if there is one, and
## otherwise a plain unscoped fetch, which is completable in any world at all.
static func _fallback_quest(world_seed: int, elder_id: String, chain_index: int,
		stage: int, length: int, rank: int, area: Variant) -> Dictionary:
	var quests := Balance.quests()
	var parts: Array = [elder_id.hash(), chain_index, stage]
	var kind := KIND_FETCH
	var pool_kinds: Array = quests.get("fallback_kinds", [])
	if area != null and not pool_kinds.is_empty():
		kind = str(pool_kinds[Det.range_int(world_seed, parts, Salt.ELDER_CHAIN_KIND,
			0, pool_kinds.size() - 1)])
	var kinds_cfg: Dictionary = quests.get("dungeon_kinds", {})
	var kind_cfg: Dictionary = kinds_cfg.get(kind, {})
	# A dark area has no maze, no key and no gate, so the same stage pays less.
	var penalty := float(quests.get("fallback_reward_scale", 0.7))
	var quest := _base_quest(elder_id, kind, chain_index, stage, length, rank)
	quest["count"] = _stage_count(kind_cfg, stage, rank)
	quest["reward"] = scaled_reward(kind_cfg.get("reward", {}), reward_scale(stage, rank) * penalty)
	quest["xp"] = int(round(float(kind_cfg.get("xp", 0)) * xp_scale(stage, rank) * penalty))
	if kind == KIND_KILL:
		quest["enemy"] = _list_pick(world_seed, parts, quests.get("fallback_kill_enemies", []))
	else:
		quest["item"] = _list_pick(world_seed, parts, quests.get("fallback_fetch_items", []))
		if str(quest["item"]) == "":
			quest["item"] = "wood"
	if area != null:
		quest["target_kind"] = TARGET_DARK
		quest["target_pos"] = _pos_array(_pos_field(area, ["center", "centre"]))
	return quest


static func _base_quest(elder_id: String, kind: String, chain_index: int,
		stage: int, length: int, rank: int) -> Dictionary:
	return {
		"villager_id": elder_id,
		"kind": kind,
		"count": 1,
		"progress": 0,
		"reward": {},
		"xp": 0,
		"elder": true,
		"chain": true,
		"chain_index": chain_index,
		"stage": stage,
		"stage_count": length,
		"rank": rank,
		"dungeon_id": "",
		"target_kind": TARGET_NONE,
		"target_name": "",
		# Always present, possibly empty: a consumer that has to check for the
		# key AND for emptiness gets one of the two wrong eventually.
		"target_pos": [],
		"target2_pos": [],
	}


static func _kind_rule(kind: String) -> Dictionary:
	var rules: Dictionary = Balance.quests().get("kinds", {})
	return rules.get(kind, {})


## Target count for a stage: fixed for the one-shot kinds, and growing with the
## stage and the global chain rank for the two countable ones.
static func _stage_count(kind_cfg: Dictionary, stage: int, rank: int) -> int:
	if kind_cfg.has("count"):
		return maxi(1, int(kind_cfg["count"]))
	return clampi(int(kind_cfg.get("count_base", 1))
		+ int(kind_cfg.get("count_per_stage", 0)) * stage
		+ int(kind_cfg.get("count_per_rank", 0)) * rank,
		1, maxi(1, int(kind_cfg.get("count_max", 99))))


## Uncapped escalation factor: stage growth compounded with rank growth.
static func xp_scale(stage: int, rank: int) -> float:
	var quests := Balance.quests()
	return pow(float(quests.get("chain_stage_growth", 1.35)), float(maxi(0, stage))) \
		* pow(float(quests.get("chain_rank_growth", 1.1)), float(maxi(0, rank)))


## The same factor, capped. Items are capped and XP is not because ore stops
## being a reward long before XP stops being one.
static func reward_scale(stage: int, rank: int) -> float:
	return clampf(xp_scale(stage, rank), 1.0,
		float(Balance.quests().get("chain_reward_scale_cap", 8.0)))


## Scales only the bulk resources. The gate items (crystals, voidsteel, every
## consumable and trinket) are deliberately fixed: inflating a crystal reward
## would erase the entire clear-a-dark-area loop that crystals exist to drive.
static func scaled_reward(base: Dictionary, scale: float) -> Dictionary:
	var scalable: Array = Balance.quests().get("scalable_reward_items", [])
	var out: Dictionary = {}
	for id in base:
		var count := int(base[id])
		if scalable.has(str(id)):
			out[str(id)] = maxi(1, int(round(float(count) * scale)))
		else:
			out[str(id)] = count
	return out


## The unique a `retrieve` stage asks for: the secret trinket of that dungeon's
## own tier, so the errand is always satisfiable where it sends you.
static func retrieve_item_for_tier(tier: int) -> String:
	var pool: Array = Balance.quests().get("retrieve_by_dungeon_tier", [])
	if pool.is_empty():
		return ""
	return str(pool[clampi(tier - 1, 0, pool.size() - 1)])


## What the Elder owes once the last stage is turned in: the first unclaimed
## item of the capstone pool, or — for a short chain, or once the pool is spent —
## the fallback payout, which keeps scaling forever and is the infinite tail
## that makes chain 5, 9, 20 still worth finishing.
static func chain_capstone(elder_id: String, chain_index: int, length: int, rank: int,
		granted: Array = []) -> Dictionary:
	var quests := Balance.quests()
	var cfg: Dictionary = quests.get("chain_capstone", {})
	var out := {
		"elder_id": elder_id,
		"chain_index": chain_index,
		"unique": "",
		"source_key": "chain:%s:%d" % [elder_id, chain_index],
		"reward": {},
		"xp": 0,
	}
	var last_stage := maxi(0, length - 1)
	if length >= int(cfg.get("min_stages", 4)):
		for item in cfg.get("pool", []):
			if not granted.has(str(item)):
				out["unique"] = str(item)
				break
	if str(out["unique"]) == "":
		out["reward"] = scaled_reward(cfg.get("fallback_reward", {}),
			reward_scale(last_stage, rank))
		out["xp"] = int(round(float(cfg.get("fallback_xp", 0)) * xp_scale(last_stage, rank)))
	return out


## Half the time a chain kill stage names no species at all: "any dweller" is
## always completable, while a named one is the flavour. Two rolls, two salts —
## deriving the second as `salt + 1` would alias onto the next registry entry.
static func _chain_enemy(world_seed: int, parts: Array) -> String:
	var quests := Balance.quests()
	var pool: Array = quests.get("chain_kill_enemies", [])
	if pool.is_empty() or Det.chance(world_seed, parts, Salt.ELDER_CHAIN_TARGET,
			float(quests.get("chain_kill_any_chance", 0.5))):
		return ""
	return _list_pick(world_seed, parts, pool)


static func _chain_item(world_seed: int, parts: Array, key: String) -> String:
	return _list_pick(world_seed, parts, Balance.quests().get(key, []))


## Draws the stage's concrete objective. Shares one salt with every other
## objective draw at this site because exactly one of them runs per stage: the
## stage kind is decided first, and it picks the pool.
static func _list_pick(world_seed: int, parts: Array, pool: Array) -> String:
	if pool.is_empty():
		return ""
	return str(pool[Det.range_int(world_seed, parts, Salt.ELDER_CHAIN_REWARD,
		0, pool.size() - 1)])


# --- Quest geometry ----------------------------------------------------------

## The waypoint a quest points at right now: the inside target once the player
## is in the right dungeon, the approach target otherwise, and Vector2i.MAX when
## the quest names no place at all.
static func target_of(quest: Dictionary, current_dungeon_id: String = "") -> Vector2i:
	if current_dungeon_id != "" and current_dungeon_id == str(quest.get("dungeon_id", "")):
		var inside := to_pos(quest.get("target2_pos", []))
		if inside != Vector2i.MAX:
			return inside
	return to_pos(quest.get("target_pos", []))


## [q, r] -> Vector2i, or Vector2i.MAX. Quests store waypoints as plain arrays
## because the whole log is serialised with a straight duplicate(true) into JSON,
## which would silently mangle a Vector2i.
static func to_pos(value: Variant) -> Vector2i:
	if typeof(value) != TYPE_ARRAY:
		return Vector2i.MAX
	var pair: Array = value
	if pair.size() < 2:
		return Vector2i.MAX
	return Vector2i(int(pair[0]), int(pair[1]))


static func _pos_array(pos: Vector2i) -> Array:
	if pos == Vector2i.MAX:
		return []
	return [pos.x, pos.y]


# --- Reading a world feature we do not own -----------------------------------

## The dungeon and dark-area records are owned by the world subsystem and are
## reached here through a name list rather than a hard field reference, so a
## rename over there costs this subsystem a missing waypoint instead of a crash.
static func _field(obj: Variant, field_names: Array, fallback: Variant) -> Variant:
	if not (obj is Object):
		return fallback
	var target := obj as Object
	for field_name in field_names:
		if _has_property(target, str(field_name)):
			var value: Variant = target.get(str(field_name))
			if value != null:
				return value
	return fallback


static func _pos_field(obj: Variant, field_names: Array) -> Vector2i:
	var value: Variant = _field(obj, field_names, Vector2i.MAX)
	if typeof(value) == TYPE_VECTOR2I:
		return value
	if typeof(value) == TYPE_VECTOR2:
		var point: Vector2 = value
		return Vector2i(int(point.x), int(point.y))
	return to_pos(value)


static func _entrance_of(site: Variant) -> Vector2i:
	var pos := _pos_field(site, ["entrance", "gateway"])
	if pos == Vector2i.MAX:
		pos = _pos_field(site, ["center", "centre"])
	return pos if pos != Vector2i.MAX else Vector2i.ZERO


static func _has_property(target: Object, field_name: String) -> bool:
	for prop in target.get_property_list():
		if str(prop.get("name", "")) == field_name:
			return true
	return false


# --- Text --------------------------------------------------------------------

## Human-readable one-line description of a quest.
static func quest_text(quest: Dictionary) -> String:
	var count := int(quest.get("count", 1))
	var place := str(quest.get("target_name", ""))
	match str(quest.get("kind", KIND_FETCH)):
		KIND_KILL:
			var enemy := str(quest.get("enemy", ""))
			var who := _plural(enemy, count) if enemy != "" \
				else _plural("dweller", count)
			var text := "Defeat %d %s" % [count, who]
			if place != "":
				text += " in %s" % place
			return text
		KIND_DELVE:
			return "Reach %s" % _place_or(place, "the dungeon")
		KIND_RETRIEVE:
			return "Recover %s from %s" % [Balance.item_name(str(quest.get("item", ""))),
				_place_or(place, "the deep")]
		KIND_SLAY_BOSS:
			return "Slay what lives beneath %s" % _place_or(place, "the dungeon")
	var line := "Bring %d %s" % [count, Balance.item_name(str(quest.get("item", "wood")))]
	if place != "":
		line += " from %s" % place
	return line


## What the player still has to do, in the villager's voice. Used by the toast
## a quest-giver throws when you bump them mid-errand, and by the journal.
static func progress_text(quest: Dictionary, sim: Variant = null) -> String:
	var needed := int(quest.get("count", 1))
	var done := int(quest.get("progress", 0))
	match str(quest.get("kind", KIND_FETCH)):
		KIND_KILL:
			return "Not done yet? %d of %d slain." % [mini(done, needed), needed]
		KIND_DELVE:
			return "You have not reached %s yet." % _place_or(
				str(quest.get("target_name", "")), "the place")
		KIND_SLAY_BOSS:
			return "It still breathes down there."
		KIND_RETRIEVE:
			var want := str(quest.get("item", ""))
			var carried := 0
			if sim != null and sim.player != null:
				carried = sim.player.inventory.count(want)
			return "Bring me %s. (%d/%d)" % [Balance.item_name(want),
				mini(carried, needed), needed]
	var item := str(quest.get("item", "wood"))
	var have := 0
	if sim != null and sim.player != null:
		have = sim.player.inventory.count(item)
	return "Bring me %d %s. (%d/%d)" % [needed, Balance.item_name(item),
		mini(have, needed), needed]


static func reward_text(reward: Dictionary) -> String:
	var parts: PackedStringArray = []
	for id in reward:
		parts.append("%d %s" % [int(reward[id]), Balance.item_name(str(id))])
	return ", ".join(parts)


static func trade_text(trade: Dictionary) -> String:
	return "%s  →  %s" % [reward_text(trade.get("give", {})), reward_text(trade.get("get", {}))]


static func _place_or(place: String, fallback: String) -> String:
	return place if place != "" else fallback


static func _plural(word: String, count: int) -> String:
	if count == 1:
		return word
	if word.ends_with("f"):
		return word.trim_suffix("f") + "ves"
	return word + "s"
