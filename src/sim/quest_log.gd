class_name QuestLog
extends RefCounted
## Tracks active and completed side quests. Each villager can give at most
## one quest; once it is turned in, that villager retires to small talk.

signal quest_started(quest: Dictionary)
signal quest_progress(quest: Dictionary)
signal quest_completed(quest: Dictionary)

## villager_id -> quest dict (see Offers._pick_quest for the shape).
var active: Dictionary = {}
## Completed quest dicts, in completion order.
var completed: Array = []


func is_active(villager_id: String) -> bool:
	return active.has(villager_id)


func is_completed(villager_id: String) -> bool:
	for quest in completed:
		if quest.get("villager_id", "") == villager_id:
			return true
	return false


func start(quest: Dictionary) -> void:
	var vid: String = quest.get("villager_id", "")
	if vid == "" or is_active(vid) or is_completed(vid):
		return
	active[vid] = quest
	quest_started.emit(quest)


## Called whenever any enemy dies; advances all matching kill quests.
func record_kill(enemy_type: String) -> void:
	for vid in active:
		var quest: Dictionary = active[vid]
		if quest.get("kind", "") == "kill" and str(quest.get("enemy", "")) == enemy_type \
				and int(quest["progress"]) < int(quest["count"]):
			quest["progress"] = int(quest["progress"]) + 1
			quest_progress.emit(quest)


## True when the quest's turn-in condition is currently met.
func is_ready(villager_id: String, inventory: Inventory) -> bool:
	if not is_active(villager_id):
		return false
	var quest: Dictionary = active[villager_id]
	if quest.get("kind", "") == "kill":
		return int(quest["progress"]) >= int(quest["count"])
	return inventory.count(str(quest["item"])) >= int(quest["count"])


## Turns the quest in: consumes fetch items, pays the reward into the
## inventory, and archives the quest. Returns the reward, or {} if not ready.
func turn_in(villager_id: String, inventory: Inventory) -> Dictionary:
	if not is_ready(villager_id, inventory):
		return {}
	var quest: Dictionary = active[villager_id]
	if quest.get("kind", "") == "fetch":
		if not inventory.remove(str(quest["item"]), int(quest["count"])):
			return {}
	var reward: Dictionary = quest.get("reward", {})
	inventory.add_all(reward)
	active.erase(villager_id)
	completed.append(quest)
	quest_completed.emit(quest)
	return reward


func export_state() -> Dictionary:
	return {
		"active": active.duplicate(true),
		"completed": completed.duplicate(true),
	}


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
