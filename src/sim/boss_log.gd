class_name BossLog
extends RefCounted
## The only persisted boss state: which bosses are permanently dead, and how
## many times each has been attempted.
##
## Attempts drive the mercy ramp — every failed run grants a little transient
## max HP on the next one — so a player who keeps trying converges on a win
## without the fight ever becoming trivial for someone who gets it first time.

signal boss_defeated(dungeon_id: String)

## dungeon_id -> true
var defeated: Dictionary = {}
## dungeon_id -> attempt count
var attempts: Dictionary = {}


func is_defeated(dungeon_id: String) -> bool:
	return defeated.has(dungeon_id)


func mark_defeated(dungeon_id: String) -> void:
	if defeated.has(dungeon_id):
		return
	defeated[dungeon_id] = true
	boss_defeated.emit(dungeon_id)


func note_attempt(dungeon_id: String) -> int:
	attempts[dungeon_id] = int(attempts.get(dungeon_id, 0)) + 1
	return int(attempts[dungeon_id])


func attempt_count(dungeon_id: String) -> int:
	return int(attempts.get(dungeon_id, 0))


## Transient max HP the next attempt starts with.
func mercy_hp(dungeon_id: String) -> int:
	var cfg := Balance.boss_arena()
	var per := int(cfg.get("mercy_hp_per_attempt", 1))
	var cap := int(cfg.get("mercy_hp_max", 5))
	return mini(cap, attempt_count(dungeon_id) * per)


func export_state() -> Dictionary:
	var out: Dictionary = {}
	for id in defeated:
		out[id] = {"dead": true, "attempts": int(attempts.get(id, 0))}
	for id in attempts:
		if not out.has(id):
			out[id] = {"dead": false, "attempts": int(attempts[id])}
	return out


func import_state(state: Dictionary) -> void:
	defeated = {}
	attempts = {}
	for id in state:
		var entry: Dictionary = state[id]
		if bool(entry.get("dead", false)):
			defeated[str(id)] = true
		var count := int(entry.get("attempts", 0))
		if count > 0:
			attempts[str(id)] = count
