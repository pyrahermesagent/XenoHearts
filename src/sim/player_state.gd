class_name PlayerState
extends RefCounted
## The hero: position, facing, health, gear, progression and every derived stat.
##
## This is the single place that answers "how strong am I". Armour, talents,
## trinkets and temporary effects all fold in here, so no other module has to
## know which of the four a bonus came from — and the aggregate damage reduction
## is clamped in exactly one place, which is what keeps a fully-invested Warden
## build tanky instead of immune.
##
## HP is intentionally hidden from the player (the UI shows a red vignette
## instead) and fully replenishes after a damage-free grace period.

signal hp_changed(hp: int, max_hp: int)
signal died()
signal equipment_changed()

var pos: Vector2i = Vector2i.ZERO
var facing: int = 0
var inventory: Inventory = Inventory.new()
var weapon_id: String = ""
var armor_id: String = ""
var trinket_id: String = ""

var progression: Progression = Progression.new()
var effects: Effects = Effects.new()
var relic_ledger: Relics.Ledger = Relics.Ledger.new()

## item id -> whether its auto-trigger is armed (defaults come from config).
var auto_use: Dictionary = {}

var hp: int
var ticks_since_damage: int = 1 << 30
## True once the player has rotated since their last landed swing (spin weapons).
var rotated_since_attack: bool = true
## Where the player respawns; the spawn point unless a dungeon moved it.
var respawn_pos: Vector2i = Vector2i.ZERO

## Temporary max-HP granted by a shrine or the boss-arena mercy ramp.
var transient_max_hp: int = 0
## Consecutive landed swings, for the Rhythm talent.
var swing_count: int = 0
var _second_wind_ready_at: int = -1
var _quiet_ticks: int = 0

var _attack_cooldown: int = 0
var _relic_mods: Dictionary = {}
var _relic_dirty := true


func _init() -> void:
	hp = max_hp()


# --- Derived stats -----------------------------------------------------------

func base_hp() -> int:
	return int(Balance.player().get("base_hp", 2))


func talent_mods() -> Dictionary:
	return progression.mods()


func relic_mods() -> Dictionary:
	if _relic_dirty:
		_relic_mods = RelicEffects.aggregate([trinket_id] if trinket_id != "" else [])
		_relic_dirty = false
	return _relic_mods


## Talent + trinket modifiers merged for the combat resolver.
func combat_mods() -> Dictionary:
	var merged := talent_mods().duplicate()
	for key in relic_mods():
		var value: Variant = relic_mods()[key]
		if typeof(value) == TYPE_BOOL:
			merged[key] = bool(value) or bool(merged.get(key, false))
		elif typeof(value) == TYPE_FLOAT:
			merged[key] = float(merged.get(key, 0.0)) + float(value)
		elif typeof(value) == TYPE_INT:
			merged[key] = int(merged.get(key, 0)) + int(value)
		else:
			merged[key] = value
	return merged


func max_hp() -> int:
	var total := base_hp()
	if armor_id != "":
		total += int(Balance.armors().get(armor_id, {}).get("bonus_hp", 0))
	total += progression.level_bonus_hp()
	total += int(talent_mods().get("bonus_max_hp", 0))
	total += int(relic_mods().get("bonus_hp", 0))
	total += transient_max_hp
	return maxi(1, total)


## Damage one swing deals before per-target multipliers.
func attack_damage() -> int:
	var stats := weapon_stats()
	var total := int(stats.get("damage", 1))
	total += int(talent_mods().get("bonus_damage", 0))
	total += int(relic_mods().get("damage_add", 0))
	return maxi(1, total)


## Added to every enemy's aggro range (negative = harder to notice).
func aggro_delta() -> int:
	var total := 0
	if armor_id != "":
		total += int(Balance.armors().get(armor_id, {}).get("aggro_delta", 0))
	total += int(relic_mods().get("aggro_delta", 0))
	total += effects.int_value("aggro_delta", 0)
	return total


## Seconds of quiet needed before HP fully replenishes.
func regen_seconds() -> float:
	var seconds := float(Balance.player().get("regen_after_seconds", 14.0))
	if armor_id != "":
		seconds += float(Balance.armors().get(armor_id, {}).get("regen_seconds_delta", 0.0))
	seconds -= float(talent_mods().get("regen_grace_reduction_seconds", 0.0))
	seconds += float(relic_mods().get("regen_seconds_delta", 0.0))
	var mods := talent_mods()
	# Bulwark halves the wait while you are badly hurt.
	if int(mods.get("bulwark_threshold_permille", 0)) > 0 \
			and hp * 1000 <= max_hp() * int(mods.get("bulwark_threshold_permille", 0)):
		seconds = seconds * float(mods.get("bulwark_grace_permille", 1000)) / 1000.0
	return maxf(2.0, seconds)


## Extra units harvested from every gathering node.
func gather_bonus(item_id: String) -> int:
	var total := int(talent_mods().get("bonus_gather_yield", 0))
	total += int(relic_mods().get("gather_bonus", 0))
	total += best_tool_bonus(item_id)
	return total


## Tools are never equipped: the best one you own simply applies.
func best_tool_bonus(item_id: String) -> int:
	var best := 0
	for tool_id: String in Balance.tools():
		if inventory.count(tool_id) <= 0:
			continue
		var bonus: Dictionary = Balance.tools()[tool_id].get("gather_bonus", {})
		best = maxi(best, int(bonus.get(item_id, 0)))
	return best


## True when the player owns a tool granting `flag`.
func tool_flag(flag: String) -> int:
	var best := 0
	for tool_id: String in Balance.tools():
		if inventory.count(tool_id) <= 0:
			continue
		best = maxi(best, int(Balance.tools()[tool_id].get(flag, 0)))
	return best


func xp_bonus_permille() -> int:
	return 1000 + int(talent_mods().get("xp_bonus_permille", 0)) \
		+ int(relic_mods().get("xp_bonus_permille", 0))


## Tiles the player can walk on that are normally impassable (tidewalker boots).
func extra_walkable() -> Array:
	if bool(relic_mods().get("walk_water", false)):
		return ["WATER"]
	return []


## HP restored per kill (bloodstone).
func heal_on_kill() -> int:
	return int(relic_mods().get("heal_on_kill", 0))


## Radius within which secret walls reveal themselves.
func secret_sense_radius() -> int:
	return maxi(int(relic_mods().get("reveal_secret_walls_radius", 0)),
		tool_flag("secret_reveal_radius"))


## Whether the player can feel where the nearest unclaimed dungeon key is.
func has_key_compass() -> bool:
	return bool(relic_mods().get("key_compass", false))


# --- Gear --------------------------------------------------------------------

func can_equip(id: String) -> bool:
	if inventory.count(id) <= 0:
		return false
	var kind := Balance.item_kind(id)
	return kind == "weapon" or kind == "armor" or kind == "trinket"


## Equips a weapon, armor or trinket from the inventory (the item is referenced,
## not consumed).
func equip(id: String) -> bool:
	if id == "" or not can_equip(id):
		return false
	match Balance.item_kind(id):
		"weapon":
			weapon_id = id
		"armor":
			# Armor changes never grant HP — current HP is just clamped into the
			# new maximum, so juggling armor mid-fight can never heal.
			armor_id = id
			hp = clampi(hp, 1, max_hp())
			hp_changed.emit(hp, max_hp())
		"trinket":
			trinket_id = id
			_relic_dirty = true
			hp = clampi(hp, 1, max_hp())
			hp_changed.emit(hp, max_hp())
	equipment_changed.emit()
	return true


func unequip_weapon() -> void:
	weapon_id = ""
	equipment_changed.emit()


func unequip_armor() -> void:
	armor_id = ""
	hp = clampi(hp, 1, max_hp())
	hp_changed.emit(hp, max_hp())
	equipment_changed.emit()


func unequip_trinket() -> void:
	trinket_id = ""
	_relic_dirty = true
	hp = clampi(hp, 1, max_hp())
	hp_changed.emit(hp, max_hp())
	equipment_changed.emit()


## Weapon stats for the currently equipped weapon (fists when none).
func weapon_stats() -> Dictionary:
	if weapon_id != "" and Balance.weapons().has(weapon_id):
		return Balance.weapons()[weapon_id]
	return {
		"damage": int(Balance.player().get("unarmed_damage", 1)),
		"pattern": "line1",
		"period_ticks": int(Balance.player().get("unarmed_attack_period_ticks", 1)),
	}


# --- Combat ------------------------------------------------------------------

## Ticks down the attack cooldown; returns true when an attack fires this tick.
func try_attack() -> bool:
	if _attack_cooldown > 0:
		_attack_cooldown -= 1
		return false
	_attack_cooldown = int(weapon_stats().get("period_ticks", 1)) - 1
	return true


## True when this swing is the one the Rhythm talent empowers.
func rhythm_ready(mods: Dictionary) -> bool:
	var period := int(mods.get("rhythm_period", 0))
	if period <= 0:
		return false
	return (swing_count + 1) % period == 0


func note_landed_swing() -> void:
	swing_count += 1


## Total flat damage reduction, clamped so no build becomes immune.
func damage_reduction(in_dark: bool) -> int:
	var total := int(talent_mods().get("damage_reduction", 0))
	total += int(relic_mods().get("damage_reduction", 0))
	if armor_id != "" and in_dark:
		total += int(Balance.armors().get(armor_id, {}).get("dark_resist", 0))
	var mods := talent_mods()
	if int(mods.get("bulwark_threshold_permille", 0)) > 0 \
			and hp * 1000 <= max_hp() * int(mods.get("bulwark_threshold_permille", 0)):
		total += int(mods.get("bulwark_damage_reduction", 0))
	total += effects.int_value("damage_reduction", 0)
	return clampi(total, 0, int(Balance.player().get("max_damage_reduction", 4)))


## Applies mitigation. Any hit always lands for at least 1, so no amount of
## stacking makes the world harmless.
func mitigate(amount: int, in_dark: bool) -> int:
	if amount <= 0:
		return 0
	return maxi(1, amount - damage_reduction(in_dark))


func take_damage(amount: int) -> void:
	if amount <= 0:
		return
	hp = maxi(hp - amount, 0)
	ticks_since_damage = 0
	_quiet_ticks = 0
	hp_changed.emit(hp, max_hp())
	if hp <= 0:
		died.emit()


func heal(amount: int) -> void:
	if amount <= 0:
		return
	hp = mini(hp + amount, max_hp())
	hp_changed.emit(hp, max_hp())


## True when the Braced talent should turn this blow aside entirely.
func consume_braced() -> bool:
	var ticks := int(talent_mods().get("braced_ticks", 0))
	if ticks <= 0 or _quiet_ticks < ticks:
		return false
	_quiet_ticks = 0
	return true


## True when Second Wind (or a heartseed) can save the player from a lethal hit.
func consume_death_save(now: int) -> Dictionary:
	var mods := talent_mods()
	if bool(mods.get("second_wind", false)) and now >= _second_wind_ready_at:
		_second_wind_ready_at = now + int(mods.get("second_wind_cooldown_ticks", 300))
		return {"saved": true, "immune_ticks": int(mods.get("second_wind_immune_ticks", 3)),
			"source": "second_wind"}
	return {"saved": false}


func respawn(at: Vector2i = Vector2i(1 << 30, 1 << 30)) -> void:
	if at.x != (1 << 30):
		pos = at
	else:
		pos = respawn_pos
	facing = 0
	transient_max_hp = 0
	hp = max_hp()
	ticks_since_damage = 1 << 30
	effects.clear()
	hp_changed.emit(hp, max_hp())


## Called once per tick: advances the regen grace timer and refills HP after
## `regen_seconds()` without damage.
func tick_regen() -> void:
	if ticks_since_damage < (1 << 30):
		ticks_since_damage += 1
	_quiet_ticks += 1
	if hp < max_hp():
		var grace_ticks := int(ceilf(regen_seconds() / Balance.tick_seconds()))
		# Strict '>' because the counter already incremented once during the tick
		# the damage landed on — '>=' would regen one tick early.
		if ticks_since_damage > grace_ticks:
			hp = max_hp()
			hp_changed.emit(hp, max_hp())


## Recomputes caches after config or gear changed under us.
func invalidate_caches() -> void:
	_relic_dirty = true


# --- Persistence -------------------------------------------------------------

func export_state() -> Dictionary:
	return {
		"pos": [pos.x, pos.y],
		"facing": facing,
		"hp": hp,
		# Persisting the grace timer stops save-and-reload from skipping the wait.
		"grace": mini(ticks_since_damage, 1 << 30),
		"inventory": inventory.export_state(),
		"weapon": weapon_id,
		"armor": armor_id,
		"trinket": trinket_id,
		"auto_use": auto_use.duplicate(),
		"respawn": [respawn_pos.x, respawn_pos.y],
		"progression": progression.export_state(),
		"relics": relic_ledger.export_state(),
	}


func import_state(state: Dictionary) -> void:
	var p: Array = state.get("pos", [0, 0])
	pos = Vector2i(int(p[0]), int(p[1]))
	facing = posmod(int(state.get("facing", 0)), 6)
	inventory.import_state(state.get("inventory", {}))
	weapon_id = str(state.get("weapon", ""))
	armor_id = str(state.get("armor", ""))
	trinket_id = str(state.get("trinket", ""))
	if weapon_id != "" and not Balance.weapons().has(weapon_id):
		weapon_id = ""
	if armor_id != "" and not Balance.armors().has(armor_id):
		armor_id = ""
	if trinket_id != "" and not Relics.is_unique(trinket_id):
		trinket_id = ""
	_relic_dirty = true
	auto_use = {}
	var raw_auto: Dictionary = state.get("auto_use", {})
	for id in raw_auto:
		auto_use[str(id)] = bool(raw_auto[id])
	var r: Array = state.get("respawn", [0, 0])
	respawn_pos = Vector2i(int(r[0]), int(r[1]))
	progression.import_state(state.get("progression", {}))
	relic_ledger.import_state(state.get("relics", {}))
	hp = clampi(int(state.get("hp", max_hp())), 1, max_hp())
	ticks_since_damage = int(state.get("grace", 1 << 30))
	if hp < max_hp() and not state.has("grace"):
		# Old save without the timer: be conservative, restart the full wait.
		ticks_since_damage = 0
	hp_changed.emit(hp, max_hp())
	equipment_changed.emit()
