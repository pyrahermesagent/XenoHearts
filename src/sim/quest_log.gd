class_name QuestLog
extends RefCounted
## Tracks active, retired and archived side quests, plus the Elders' questlines.
##
## Two shapes of quest live here and they retire differently. An ordinary
## villager gives one quest, ever: turning it in retires him to small talk. An
## Elder runs a chain — several stages that are started and turned in one after
## another — and finishing a chain does not retire him, it promotes him: the
## next chain is longer-paying than the last, forever, which is what makes an
## infinite world still have somewhere to send you at hour three.

signal quest_started(quest: Dictionary)
signal quest_progress(quest: Dictionary)
signal quest_completed(quest: Dictionary)

## villager_id -> quest dict (see Offers for the shape).
var active: Dictionary = {}
## Recently completed quest dicts, oldest first. Bounded: it is display history,
## not bookkeeping, and an unbounded array would grow a save forever.
var completed: Array = []
## villager_id -> true for everyone who is done offering work. This is the
## bookkeeping the history used to stand in for; a set lookup answers
## [method is_completed] in O(1) instead of scanning an unbounded array on every
## villager bump and every badge redraw.
var retired: Dictionary = {}
## elder_id -> {"index", "stage", "len", "rank"} for chains IN PROGRESS only.
var chains: Dictionary = {}
## elder_id -> number of chains that Elder has finished. One int per Elder
## instead of one record per stage keeps the save O(1) per Elder.
var chains_done: Dictionary = {}
## Chains completed anywhere in the world. Never resets: it is the global
## escalation dial, frozen into each chain at its start so a questline's rewards
## can never shift under the player halfway through it.
var chain_rank: int = 0
## villager_id of the quest the compass points at; "" means "pick the nearest".
var tracked_id: String = ""


func is_active(villager_id: String) -> bool:
	return active.has(villager_id)


func is_completed(villager_id: String) -> bool:
	return retired.has(villager_id)


func start(quest: Dictionary) -> void:
	var vid: String = quest.get("villager_id", "")
	if vid == "" or is_active(vid) or is_completed(vid):
		return
	active[vid] = quest
	quest_started.emit(quest)


# --- Progress hooks ----------------------------------------------------------

## Called whenever any enemy dies. [param dungeon_id] is "" for the overworld.
##
## A quest with no "enemy" accepts any species and one with no "dungeon_id"
## accepts any place, which is exactly the v1 behaviour for the shipped quest
## table (every entry names a species and none names a place) while letting a
## chain stage demand kills *inside* one specific maze — without that scope the
## trek is pointless, because the nearest darkness would farm it just as well.
func record_kill(enemy_type: String, dungeon_id: String = "") -> void:
	for vid in active:
		var quest: Dictionary = active[vid]
		if str(quest.get("kind", "")) != Offers.KIND_KILL:
			continue
		if int(quest["progress"]) >= int(quest["count"]):
			continue
		var want_enemy := str(quest.get("enemy", ""))
		if want_enemy != "" and want_enemy != enemy_type:
			continue
		var want_dungeon := str(quest.get("dungeon_id", ""))
		if want_dungeon != "" and want_dungeon != dungeon_id:
			continue
		quest["progress"] = int(quest["progress"]) + 1
		quest_progress.emit(quest)


## Called when the player crosses into a dungeon. Completes matching `delve`
## stages: a delve is a "you found it" flag, not a vigil, so progress is set
## once and is never lost by walking back out.
func record_dungeon_entered(dungeon_id: String) -> void:
	if dungeon_id == "":
		return
	for vid in active:
		var quest: Dictionary = active[vid]
		if str(quest.get("kind", "")) != Offers.KIND_DELVE:
			continue
		if str(quest.get("dungeon_id", "")) != dungeon_id:
			continue
		if int(quest["progress"]) >= int(quest["count"]):
			continue
		quest["progress"] = int(quest["count"])
		quest["entered"] = true
		quest_progress.emit(quest)


## The deeper of the two delve triggers, for a sim that would rather credit the
## quest at the heart of the maze than at its door. Same flag, same idempotence,
## so wiring up either hook — or both — behaves identically.
func record_reach_heart(dungeon_id: String) -> void:
	record_dungeon_entered(dungeon_id)


## Called when a dungeon's boss dies. [param boss_type] is optional; a quest
## that names no boss accepts whatever guards the place it named.
func record_boss_killed(dungeon_id: String, boss_type: String = "") -> void:
	for vid in active:
		var quest: Dictionary = active[vid]
		if str(quest.get("kind", "")) != Offers.KIND_SLAY_BOSS:
			continue
		if int(quest["progress"]) >= int(quest["count"]):
			continue
		var want_dungeon := str(quest.get("dungeon_id", ""))
		if want_dungeon != "" and want_dungeon != dungeon_id:
			continue
		var want_boss := str(quest.get("boss", ""))
		if want_boss != "" and boss_type != "" and want_boss != boss_type:
			continue
		quest["progress"] = int(quest["progress"]) + 1
		quest_progress.emit(quest)


## Called when items enter the inventory, to drive the progress readout on
## carry quests.
##
## This is a high-water mark for display only — readiness is always re-derived
## from the inventory in [method is_ready], because items can be spent again and
## a counter would happily claim a quest was done with an empty pack.
func record_item_gained(item_id: String, count: int = 1) -> void:
	if item_id == "" or count <= 0:
		return
	for vid in active:
		var quest: Dictionary = active[vid]
		var kind := str(quest.get("kind", ""))
		if kind != Offers.KIND_FETCH and kind != Offers.KIND_RETRIEVE:
			continue
		if str(quest.get("item", "")) != item_id:
			continue
		var target := int(quest["count"])
		if int(quest["progress"]) >= target:
			continue
		quest["progress"] = mini(target, int(quest["progress"]) + count)
		quest_progress.emit(quest)


# --- Turn-in -----------------------------------------------------------------

## True when the quest's turn-in condition is currently met.
func is_ready(villager_id: String, inventory: Inventory) -> bool:
	if not is_active(villager_id):
		return false
	var quest: Dictionary = active[villager_id]
	match str(quest.get("kind", Offers.KIND_FETCH)):
		Offers.KIND_KILL, Offers.KIND_DELVE, Offers.KIND_SLAY_BOSS:
			return int(quest["progress"]) >= int(quest["count"])
	return inventory.count(str(quest.get("item", ""))) >= int(quest["count"])


## Turns the quest in: consumes fetch items, pays the reward into the
## inventory, and archives the quest. Returns the reward, or {} if not ready.
##
## A `retrieve` hands nothing over unless it says so: the Elder wants to *see*
## the relic, and confiscating a one-of-a-kind trinket as a turn-in fee would be
## the worst feel in the whole design.
func turn_in(villager_id: String, inventory: Inventory) -> Dictionary:
	if not is_ready(villager_id, inventory):
		return {}
	var quest: Dictionary = active[villager_id]
	var kind := str(quest.get("kind", Offers.KIND_FETCH))
	if kind == Offers.KIND_FETCH \
			or (kind == Offers.KIND_RETRIEVE and bool(quest.get("consume", false))):
		if not inventory.remove(str(quest.get("item", "")), int(quest["count"])):
			return {}
	var reward: Dictionary = quest.get("reward", {})
	inventory.add_all(reward)
	active.erase(villager_id)
	_archive(quest)
	# A chain stage is followed by the next stage from the same giver, so only a
	# standalone quest retires its villager here. A chain retires — or rather,
	# promotes — its Elder in finish_chain().
	if not bool(quest.get("chain", false)):
		_retire(villager_id)
	if tracked_id == villager_id:
		tracked_id = ""
	quest_completed.emit(quest)
	return reward


func _archive(quest: Dictionary) -> void:
	completed.append(quest)
	var cap := maxi(1, int(Balance.quests().get("completed_history_max", 60)))
	while completed.size() > cap:
		completed.pop_front()


func _retire(villager_id: String) -> void:
	if villager_id == "" or retired.has(villager_id):
		return
	retired[villager_id] = true
	var cap := maxi(1, int(Balance.quests().get("retired_max", 2000)))
	while retired.size() > cap:
		# Dictionaries keep insertion order, so key 0 is the oldest retirement.
		# Forgetting it re-opens that villager thousands of quests later — the
		# deliberate price of a bounded save in a world that never ends.
		retired.erase(retired.keys()[0])


# --- Chains ------------------------------------------------------------------

## The chain an Elder is in the middle of, or {} when he is between chains.
func chain_state(elder_id: String) -> Dictionary:
	return chains.get(elder_id, {})


## Everything [method Offers.elder_offer] needs, whether or not a chain has
## started yet. A chain that has not started reports the length it does not know
## as 0, which tells Offers to derive it.
func chain_context(elder_id: String) -> Dictionary:
	var chain: Dictionary = chains.get(elder_id, {})
	if chain.is_empty():
		return {
			"chain_index": int(chains_done.get(elder_id, 0)),
			"stage": 0,
			"stage_count": 0,
			"rank": chain_rank,
			"started": false,
		}
	return {
		"chain_index": int(chain.get("index", 0)),
		"stage": int(chain.get("stage", 0)),
		"stage_count": int(chain.get("len", 1)),
		"rank": int(chain.get("rank", 0)),
		"started": true,
	}


## Opens a chain. [param rank] below zero freezes the current global rank, which
## is the normal case; a caller passes an explicit rank only when replaying.
func begin_chain(elder_id: String, length: int, rank: int = -1) -> Dictionary:
	if chains.has(elder_id):
		return chains[elder_id]
	var chain := {
		"index": int(chains_done.get(elder_id, 0)),
		"stage": 0,
		"len": maxi(1, length),
		"rank": rank if rank >= 0 else chain_rank,
	}
	chains[elder_id] = chain
	return chain


func advance_chain(elder_id: String) -> void:
	if not chains.has(elder_id):
		return
	var chain: Dictionary = chains[elder_id]
	chain["stage"] = int(chain.get("stage", 0)) + 1


## True once every stage has been turned in and only the capstone is left.
func chain_complete(elder_id: String) -> bool:
	var chain: Dictionary = chains.get(elder_id, {})
	if chain.is_empty():
		return false
	return int(chain.get("stage", 0)) >= int(chain.get("len", 1))


## Closes a chain and raises the world's escalation dial by one. The Elder is
## not retired: his next chain starts at a higher index and a higher rank.
func finish_chain(elder_id: String) -> void:
	chains.erase(elder_id)
	chains_done[elder_id] = int(chains_done.get(elder_id, 0)) + 1
	chain_rank += 1


## Which chain this Elder is on: the one in progress, else the one he would
## start next.
func chain_index(elder_id: String) -> int:
	var chain: Dictionary = chains.get(elder_id, {})
	if chain.is_empty():
		return int(chains_done.get(elder_id, 0))
	return int(chain.get("index", 0))


## Stage this Elder is on, 0-based. Equals [method chain_stage_count] when the
## last stage is turned in and the capstone is owed.
func chain_stage(elder_id: String) -> int:
	return int(chain_context(elder_id).get("stage", 0))


## Stages in this Elder's current chain, or 0 when he has not started one (the
## length is only fixed at begin_chain).
func chain_stage_count(elder_id: String) -> int:
	return int(chain_context(elder_id).get("stage_count", 0))


func chains_completed(elder_id: String) -> int:
	return int(chains_done.get(elder_id, 0))


## The quest of the stage this Elder is on, or {} between stages.
func chain_quest(elder_id: String) -> Dictionary:
	return active.get(elder_id, {})


# --- Wayfinding --------------------------------------------------------------

## The active quest a compass should point at, or {}.
##
## The player's pick wins while it still names a place; otherwise the nearest
## target is auto-selected, ties broken by villager id so the needle cannot
## flicker between two equidistant errands.
func tracked_quest(player_pos: Vector2i) -> Dictionary:
	if active.has(tracked_id) and Offers.target_of(active[tracked_id]) != Vector2i.MAX:
		return active[tracked_id]
	var best: Dictionary = {}
	var best_dist := 1 << 30
	var best_vid := ""
	for vid in active:
		var quest: Dictionary = active[vid]
		var target := Offers.target_of(quest)
		if target == Vector2i.MAX:
			continue
		var dist := Hex.distance(player_pos, target)
		if dist < best_dist or (dist == best_dist and str(vid) < best_vid):
			best = quest
			best_dist = dist
			best_vid = str(vid)
	tracked_id = best_vid
	return best


# --- Persistence -------------------------------------------------------------

func export_state() -> Dictionary:
	return {
		"active": active.duplicate(true),
		"completed": completed.duplicate(true),
		"retired": retired.duplicate(),
		"chains": chains.duplicate(true),
		"chains_done": chains_done.duplicate(),
		"chain_rank": chain_rank,
		"tracked": tracked_id,
	}


## Loads any version of the state. Everything added by the expansion defaults to
## empty, so a save written before it still restores exactly what it held.
func import_state(state: Dictionary) -> void:
	active = {}
	for vid in state.get("active", {}):
		var quest: Dictionary = state["active"][vid]
		quest["count"] = int(quest.get("count", 1))
		quest["progress"] = int(quest.get("progress", 0))
		active[str(vid)] = quest
	completed = []
	for quest in state.get("completed", []):
		completed.append(quest)
	retired = {}
	for vid in state.get("retired", {}):
		retired[str(vid)] = true
	# Saves written before `retired` existed carry the same fact in the history:
	# without this every villager the player ever helped would offer work again.
	for quest in completed:
		var archived: Dictionary = quest
		var vid := str(archived.get("villager_id", ""))
		if vid != "" and not bool(archived.get("chain", false)):
			retired[vid] = true
	chains = {}
	for eid in state.get("chains", {}):
		var chain: Dictionary = state["chains"][eid]
		chains[str(eid)] = {
			"index": int(chain.get("index", 0)),
			"stage": int(chain.get("stage", 0)),
			"len": maxi(1, int(chain.get("len", 1))),
			"rank": int(chain.get("rank", 0)),
		}
	chains_done = {}
	var done: Dictionary = state.get("chains_done", {})
	for eid in done:
		chains_done[str(eid)] = int(done[eid])
	chain_rank = int(state.get("chain_rank", 0))
	tracked_id = str(state.get("tracked", ""))
