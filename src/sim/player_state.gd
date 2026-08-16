class_name PlayerState
extends RefCounted
## Pure player simulation state: position, facing, health, gear.
##
## HP is intentionally hidden from the player (the UI shows a red vignette
## instead), and fully replenishes after a damage-free grace period.

signal hp_changed(hp: int, max_hp: int)
signal died()
signal equipment_changed()

var pos: Vector2i = Vector2i.ZERO
var facing: int = 0
var inventory: Inventory = Inventory.new()
var weapon_id: String = ""
var armor_id: String = ""

var hp: int
var ticks_since_damage: int = 1 << 30
var _attack_cooldown: int = 0


func _init() -> void:
	hp = max_hp()


func base_hp() -> int:
	return int(Balance.player().get("base_hp", 2))


func max_hp() -> int:
	var bonus := 0
	if armor_id != "":
		bonus = int(Balance.armors().get(armor_id, {}).get("bonus_hp", 0))
	return base_hp() + bonus


# --- Gear --------------------------------------------------------------------

func can_equip(id: String) -> bool:
	if inventory.count(id) <= 0:
		return false
	var kind := Balance.item_kind(id)
	return kind == "weapon" or kind == "armor"


## Equips a weapon or armor from the inventory (item is referenced, not
## consumed). Passing "" for the matching slot unequips.
func equip(id: String) -> bool:
	if id == "":
		return false
	if not can_equip(id):
		return false
	match Balance.item_kind(id):
		"weapon":
			weapon_id = id
		"armor":
			# Armor changes never grant HP — current HP just gets clamped to
			# the new max. Out of combat, regen tops the player up within a
			# tick anyway; mid-combat, juggling armors can never heal.
			armor_id = id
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


func take_damage(amount: int) -> void:
	if amount <= 0:
		return
	hp = maxi(hp - amount, 0)
	ticks_since_damage = 0
	hp_changed.emit(hp, max_hp())
	if hp <= 0:
		died.emit()


func respawn() -> void:
	pos = Vector2i(
		int(Balance.player().get("spawn_q", 0)),
		int(Balance.player().get("spawn_r", 0)))
	facing = 0
	hp = max_hp()
	ticks_since_damage = 1 << 30
	hp_changed.emit(hp, max_hp())


## Called once per tick: advances the regen grace timer and refills HP after
## `regen_after_seconds` without damage.
func tick_regen() -> void:
	if ticks_since_damage < (1 << 30):
		ticks_since_damage += 1
	if hp < max_hp():
		var grace_ticks := int(ceilf(
			float(Balance.player().get("regen_after_seconds", 20.0)) / Balance.tick_seconds()))
		# Strict '>' because the counter already incremented once during the
		# tick the damage landed on — '>=' would regen one tick (0.7 s) early.
		if ticks_since_damage > grace_ticks:
			hp = max_hp()
			hp_changed.emit(hp, max_hp())


# --- Persistence -------------------------------------------------------------

func export_state() -> Dictionary:
	return {
		"pos": [pos.x, pos.y],
		"facing": facing,
		"hp": hp,
		# Persisting the grace timer stops save-and-reload from skipping the
		# 20-second regen wait.
		"grace": mini(ticks_since_damage, 1 << 30),
		"inventory": inventory.export_state(),
		"weapon": weapon_id,
		"armor": armor_id,
	}


func import_state(state: Dictionary) -> void:
	var p: Array = state.get("pos", [0, 0])
	pos = Vector2i(int(p[0]), int(p[1]))
	facing = posmod(int(state.get("facing", 0)), 6)
	inventory.import_state(state.get("inventory", {}))
	weapon_id = str(state.get("weapon", ""))
	armor_id = str(state.get("armor", ""))
	if weapon_id != "" and not Balance.weapons().has(weapon_id):
		weapon_id = ""
	if armor_id != "" and not Balance.armors().has(armor_id):
		armor_id = ""
	hp = clampi(int(state.get("hp", max_hp())), 1, max_hp())
	ticks_since_damage = int(state.get("grace", 1 << 30))
	if hp < max_hp() and not state.has("grace"):
		# Old save without the timer: be conservative, restart the full wait.
		ticks_since_damage = 0
	hp_changed.emit(hp, max_hp())
	equipment_changed.emit()
