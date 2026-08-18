class_name Boss
extends RefCounted
## The Dread Heart's body: a rigid seven-hex creature.
##
## A core hex plus six limbs, indexed by BODY SLOT rather than by world hex, so
## when the body rotates each limb carries its damage around with it. Slot 0 is
## whatever the boss faces; slot 3 is its back.
##
## The whole fight is built on one asymmetry: the rear limb takes double damage,
## the front plate takes half, and killing a limb opens a SOCKET — a walkable hex
## at distance 1 where the core itself becomes reachable at full weight. Because
## the body keeps rotating, a socket is a moving door, and mastery is breaking
## the rear limb *and* its upstream neighbour so the door stays open for two
## rotations instead of one.
##
## The boss deliberately does not extend [Enemy]: it occupies seven hexes, and
## `GameSim._enemy_positions` is strictly one hex to one id.

signal segment_hit(slot: int, damage: int, destroyed: bool)
signal limb_destroyed(slot: int, at: Vector2i)
signal body_changed()
signal phase_changed(phase: int)
signal died()

const SLOT_CORE := -1
const SLOT_COUNT := 6

var type: String
var core: Vector2i
var facing: int = 0
var core_hp: int
var core_hp_max: int
var core_armor: int
var limb_hp: PackedInt32Array = PackedInt32Array()
var limb_hp_max: int
var limb_regrow: PackedInt32Array = PackedInt32Array()
var limb_regrow_ticks: int
var phase: int = 1
## Dungeon tier this instance was scaled for.
var tier: int = 1

var _cfg: Dictionary = {}
## Slots whose destruction XP has already been claimed this phase.
var _limb_xp_claimed: PackedByteArray = PackedByteArray()


func _init(type_: String, core_: Vector2i, tier_: int, player_level: int) -> void:
	type = type_
	core = core_
	tier = maxi(1, tier_)
	_cfg = Balance.boss(type_)

	var scale: Dictionary = _tier_scale()
	core_hp_max = maxi(1, int(round(int(_cfg.get("core_hp", 200))
		* float(scale.get("core_hp_mult", 1.0)))))
	core_hp = core_hp_max
	# The Dread Heart hardens against what the player has become: without this
	# the designed three-phase fight collapses to ~20 seconds once the damage
	# talents are invested.
	core_armor = int(_cfg.get("core_armor_base", 2)) \
		+ int(_cfg.get("core_armor_step", 1)) \
			* (player_level / maxi(1, int(_cfg.get("core_armor_per_levels", 8))))
	limb_hp_max = maxi(1, int(round((int(_cfg.get("limb_hp_base", 40))
		+ int(_cfg.get("limb_hp_step", 4))
			* (player_level / maxi(1, int(_cfg.get("limb_hp_per_levels", 5)))))
		* float(scale.get("limb_hp_mult", 1.0)))))
	limb_regrow_ticks = int(_cfg.get("limb_regrow_ticks", 20))

	limb_hp.resize(SLOT_COUNT)
	limb_regrow.resize(SLOT_COUNT)
	_limb_xp_claimed.resize(SLOT_COUNT)
	for slot in SLOT_COUNT:
		limb_hp[slot] = limb_hp_max
		limb_regrow[slot] = 0
		_limb_xp_claimed[slot] = 0


func config() -> Dictionary:
	return _cfg


func display_name() -> String:
	return str(_cfg.get("name", "Dread Heart"))


func _tier_scale() -> Dictionary:
	var per_tier: Array = _cfg.get("tier_scaling", [])
	if per_tier.is_empty():
		return {}
	return per_tier[clampi(tier - 1, 0, per_tier.size() - 1)]


## XP the whole encounter is worth at this tier.
func xp_value() -> int:
	return int(round(int(_cfg.get("xp", 2500)) * float(_tier_scale().get("xp_mult", 1.0))))


## Multiplier applied to every attack's damage at this tier.
func damage_mult() -> float:
	return float(_tier_scale().get("damage_mult", 1.0))


# --- Geometry ----------------------------------------------------------------

## World hex of a body slot.
func hex_of_slot(slot: int) -> Vector2i:
	return core + Hex.DIRS[posmod(facing + slot, 6)]


## Body slot standing on `pos`, or -1. The core is [constant SLOT_CORE].
func slot_at(pos: Vector2i) -> int:
	if pos == core:
		return SLOT_CORE
	for slot in SLOT_COUNT:
		if hex_of_slot(slot) == pos:
			return slot
	return -1


## Every hex the body currently occupies (destroyed limbs excluded).
func occupied_hexes() -> Array:
	var out: Array = [core]
	for slot in SLOT_COUNT:
		if limb_hp[slot] > 0:
			out.append(hex_of_slot(slot))
	return out


## Hexes of every destroyed limb — the ways in.
func socket_hexes() -> Array:
	var out: Array = []
	for slot in SLOT_COUNT:
		if limb_hp[slot] <= 0:
			out.append(hex_of_slot(slot))
	return out


## Solid to movement? A socket is not.
func blocks(pos: Vector2i) -> bool:
	if pos == core:
		return true
	var slot := slot_at(pos)
	return slot >= 0 and limb_hp[slot] > 0


func is_socket(pos: Vector2i) -> bool:
	var slot := slot_at(pos)
	return slot >= 0 and limb_hp[slot] <= 0


# --- Damage ------------------------------------------------------------------

## Applies one weapon hit to whatever segment `pos` names.
## Returns the damage actually dealt (0 when nothing was there).
func take_hit(pos: Vector2i, raw: int, from_pos: Vector2i) -> int:
	var slot := slot_at(pos)
	if slot == SLOT_CORE:
		return _hit_core(raw, from_pos)
	if slot < 0 or limb_hp[slot] <= 0:
		return 0
	return _hit_limb(slot, raw)


func _hit_core(raw: int, from_pos: Vector2i) -> int:
	var table: Dictionary = _cfg.get("core_damage", {})
	# Full weight only from inside a socket; a poke from outside is legal but
	# never competitive, so the correct play stays obvious.
	var key := "inside" if Hex.distance(from_pos, core) <= 1 else "outside"
	var m: Array = table.get(key, [1, 1])
	var dealt := maxi(1, (raw * int(m[0])) / maxi(1, int(m[1])) - core_armor)
	core_hp = maxi(core_hp - dealt, 0)
	segment_hit.emit(SLOT_CORE, dealt, core_hp == 0)
	if core_hp == 0:
		died.emit()
	return dealt


func _hit_limb(slot: int, raw: int) -> int:
	var table: Dictionary = _cfg.get("limb_damage", {})
	var key := "front" if slot == 0 else ("rear" if slot == 3 else "flank")
	var m: Array = table.get(key, [1, 1])
	var dealt := maxi(1, (raw * int(m[0])) / maxi(1, int(m[1])))
	limb_hp[slot] = maxi(limb_hp[slot] - dealt, 0)
	var destroyed := limb_hp[slot] == 0
	if destroyed:
		limb_regrow[slot] = limb_regrow_ticks
		limb_destroyed.emit(slot, hex_of_slot(slot))
		body_changed.emit()
	segment_hit.emit(slot, dealt, destroyed)
	return dealt


## XP for breaking a limb, at most once per slot per phase — otherwise a patient
## player farms the regrowth cycle forever.
func claim_limb_xp(slot: int) -> int:
	if slot < 0 or slot >= SLOT_COUNT or _limb_xp_claimed[slot] == 1:
		return 0
	_limb_xp_claimed[slot] = 1
	return int(_cfg.get("limb_xp", 60))


func hp_fraction() -> float:
	if core_hp_max <= 0:
		return 0.0
	return float(core_hp) / float(core_hp_max)


# --- Phases ------------------------------------------------------------------

## Phase this HP total belongs to (1-based).
func phase_for_hp() -> int:
	var thresholds: Array = _cfg.get("phase_thresholds", [0.66, 0.33])
	var result := 1
	for i in thresholds.size():
		if core_hp <= int(float(core_hp_max) * float(thresholds[i])):
			result = i + 2
	return result


func phase_config(index: int = -1) -> Dictionary:
	var phases: Array = _cfg.get("phases", [])
	if phases.is_empty():
		return {}
	var which := phase if index < 0 else index
	return phases[clampi(which - 1, 0, phases.size() - 1)]


## Moves to `new_phase`: every limb regrows, every cooldown resets, XP claims
## clear. Returns the hexes that just closed (a player standing there is shoved,
## but never hurt — a phase change must not kill anyone).
func enter_phase(new_phase: int) -> Array:
	var closing: Array = socket_hexes()
	phase = new_phase
	for slot in SLOT_COUNT:
		limb_hp[slot] = limb_hp_max
		limb_regrow[slot] = 0
		_limb_xp_claimed[slot] = 0
	body_changed.emit()
	phase_changed.emit(phase)
	return closing


# --- Body actions ------------------------------------------------------------

## Ticks limb regrowth. Returns the hexes that closed this tick (their occupants
## get crushed and shoved).
func tick_regrowth() -> Array:
	var closed: Array = []
	for slot in SLOT_COUNT:
		if limb_hp[slot] > 0:
			continue
		limb_regrow[slot] -= 1
		if limb_regrow[slot] <= 0:
			limb_hp[slot] = limb_hp_max
			closed.append(hex_of_slot(slot))
	if not closed.is_empty():
		body_changed.emit()
	return closed


## Sockets a live limb is about to rotate into — the rotation telegraph.
func rotation_preview(direction: int) -> Array:
	var out: Array = []
	for slot in SLOT_COUNT:
		if limb_hp[slot] > 0:
			continue
		# After rotating by `direction`, this socket's world hex is filled by the
		# limb currently `direction` steps upstream of it.
		var upstream := posmod(slot - direction, 6)
		if limb_hp[upstream] > 0:
			out.append(hex_of_slot(slot))
	return out


func rotate_body(direction: int) -> void:
	facing = Hex.rotated(facing, direction)
	body_changed.emit()


## Translates the whole body. The caller has already verified the destination.
func translate(offset: Vector2i) -> void:
	core += offset
	body_changed.emit()


## The footprint the body would occupy at `new_core`.
func footprint_at(new_core: Vector2i) -> Array:
	var out: Array = [new_core]
	for slot in SLOT_COUNT:
		out.append(new_core + Hex.DIRS[posmod(facing + slot, 6)])
	return out
