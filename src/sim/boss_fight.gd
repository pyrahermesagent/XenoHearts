class_name BossFight
extends RefCounted
## The encounter controller for a multi-hex boss: arena, telegraphs, phases,
## adds, sockets and the loot.
##
## Two rules make a seven-hex monster fair against a two-button player:
##
## 1. **Everything is telegraphed one full tick ahead.** Because the tick
##    pipeline advances the player *before* the boss resolves, one rotation is
##    always enough to answer any warning.
## 2. **A painted set is frozen when it is painted.** The body may rotate before
##    the attack lands; the marker the player saw is still the marker that hits.
##
## The arena seal is a runtime flag, never a tile write, so a mid-fight autosave
## can never strand a player behind a wall that only existed in memory.

const REASON_VICTORY := "victory"
const REASON_DEATH := "death"
const REASON_LEFT := "left"

var boss: Boss
var dungeon_id: String
var center: Vector2i
var radius: int
var gate: Vector2i = Vector2i(1 << 30, 1 << 30)
var active := false
var sealed := false
var elapsed := 0

## Heal motes dropped by destroyed limbs: [{pos, ticks}]
var motes: Array = []

var _cfg: Dictionary = {}
var _pending: Dictionary = {}
## Vent hexes armed for next tick. Kept apart from `_pending` because a vent and
## an attack can be in flight at the same time, and sharing one dictionary made
## the attack resolver read a half-built entry.
var _pending_vents: Array = []
var _attack_cd: Dictionary = {}
var _gap := 0
var _stagger := 0
var _rot_cd := 0
var _vent_cd := 0
var _pending_rotate := false
var _pending_regrow: Array = []
var _escape_was_available := true
var _enrage_stacks := 0
var _adds: Dictionary = {}
var _id_hash := 0
## Whether the player arrived able to win. The gate only seals on a build that
## can actually finish the fight.
var _gear_ok := true


func _init(boss_: Boss, dungeon_id_: String, center_: Vector2i) -> void:
	boss = boss_
	dungeon_id = dungeon_id_
	center = center_
	_cfg = Balance.boss_arena()
	radius = int(_cfg.get("radius", 8))
	_id_hash = Det.hash_ints([dungeon_id_.hash()])
	for id: String in boss.phase_config().get("attacks", []):
		_attack_cd[id] = 0
	_rot_cd = int(boss.phase_config().get("rotate_period_ticks", 4))
	_vent_cd = int(_cfg.get("vent_period_ticks", 8))


# --- Arena geometry ----------------------------------------------------------

func in_arena(pos: Vector2i) -> bool:
	return Hex.distance(pos, center) <= radius


## Six pillars on ring 4 — cover, and something for a charging body to pin you on.
func pillar_hexes() -> Array:
	var out: Array = []
	for i in 6:
		out.append(center + Hex.DIRS[i] * 2 + Hex.DIRS[(i + 1) % 6] * 2)
	return out


## Six vents on ring 3, inert until the final phase.
func vent_hexes() -> Array:
	var out: Array = []
	for i in 6:
		out.append(center + Hex.DIRS[i] * 2 + Hex.DIRS[(i + 1) % 6])
	return out


# --- Occupancy predicates ----------------------------------------------------

## Solid to the player: the body, and the gate once it seals.
func blocks(pos: Vector2i) -> bool:
	if not active:
		return false
	if sealed and pos == gate:
		return true
	return boss != null and boss.blocks(pos)


## Solid to adds, which additionally may never enter the body's aura — so they
## can never body-block a dive, and become pure zone denial against retreating.
func blocks_for_enemies(pos: Vector2i) -> bool:
	if not active or boss == null:
		return false
	if boss.blocks(pos):
		return true
	return Hex.distance(pos, boss.core) <= int(_cfg.get("aura_radius", 2))


# --- Lifecycle ---------------------------------------------------------------

## Wakes the boss. `gear_ok` gates the seal: an under-geared player is warned and
## left free to walk back out rather than sealed in with a fight they cannot win.
func begin(sim, gate_pos: Vector2i, gear_ok: bool) -> void:
	active = true
	gate = gate_pos
	sealed = false
	elapsed = 0
	_gap = 999
	_gear_ok = gear_ok
	sim.boss_encounter_started.emit(boss, self, gear_ok)
	if not gear_ok:
		sim.boss_warning.emit(_gear_warnings(sim))


func _gear_warnings(sim) -> PackedStringArray:
	var out: PackedStringArray = []
	if int(sim.player.attack_damage()) - boss.core_armor < 3:
		out.append(str(_cfg.get("warn_weapon", "Your blade barely scratches the shell.")))
	if sim.player.max_hp() < int(_cfg.get("warn_hp_below", 8)):
		out.append(str(_cfg.get("warn_armor", "Its aura crushes the unarmoured.")))
	return out


## The gear condition that decides whether the gate seals behind the player.
static func gear_check(player: PlayerState, boss_: Boss) -> bool:
	if player.attack_damage() - boss_.core_armor < 3:
		return false
	var pattern := str(player.weapon_stats().get("pattern", "line1"))
	return Combat.attack_tiles(Vector2i.ZERO, 0, pattern).size() >= 2


func end(sim, reason: String) -> void:
	active = false
	sealed = false
	_pending = {}
	_pending_vents = []
	for enemy_id in _adds.keys():
		if sim.enemies.has(enemy_id):
			sim.remove_enemy(sim.enemies[enemy_id], false)
	_adds.clear()
	motes.clear()
	sim.boss_encounter_ended.emit(boss, reason)


# --- The tick ----------------------------------------------------------------

func step(sim) -> void:
	if not active or boss == null:
		return
	elapsed += 1

	_tick_motes(sim)

	# An under-geared player is warned twice and left free to walk back out.
	# Sealing them in would be an arithmetically unwinnable fight at the bottom
	# of a maze, which is the one thing this encounter promises never to be.
	var may_seal := _gear_ok or not bool(_cfg.get("seal_requires_gear_check", true))
	if not sealed and may_seal and bool(_cfg.get("seal_gate", true)) \
			and Hex.distance(sim.player.pos, center) <= radius - 1:
		sealed = true
		sim.boss_gate_sealed.emit(gate)

	if not in_arena(sim.player.pos) and not sealed:
		end(sim, REASON_LEFT)
		return

	# 1. Damage first, so a shove can never retro-hit into a painted hex.
	_resolve_attack(sim)
	_resolve_vents(sim)
	# 2. Then the body's own motion.
	_resolve_rotation(sim)
	_resolve_regrowth(sim)
	# 3. Then bookkeeping and scheduling.
	_check_phase(sim)
	_update_enrage()
	_schedule_rotation(sim)
	_schedule_vents(sim)
	_schedule_attack(sim)
	_stagger = maxi(_stagger - 1, 0)


func _tick_motes(sim) -> void:
	for i in range(motes.size() - 1, -1, -1):
		motes[i]["ticks"] -= 1
		if motes[i]["ticks"] <= 0:
			sim.boss_mote_expired.emit(motes[i]["pos"])
			motes.remove_at(i)


## Called when the player successfully steps onto a hex.
func on_player_moved(sim, to: Vector2i) -> void:
	for i in range(motes.size() - 1, -1, -1):
		if motes[i]["pos"] == to:
			sim.player.heal(int(_cfg.get("mote_heal", 2)))
			sim.boss_mote_taken.emit(to)
			motes.remove_at(i)


func _resolve_attack(sim) -> void:
	if not _pending.has("resolve_tick") or int(_pending["resolve_tick"]) != elapsed:
		return
	var id := str(_pending["id"])
	var painted: Array = _pending["tiles"]
	var damage := int(_pending["damage"]) + _enrage_stacks

	if damage > 0 and painted.has(sim.player.pos):
		# The fairness valve: a player who was boxed in when the warning went up
		# is never punished for it. Walking INTO a painted hex afterwards is a
		# choice, and it still hurts.
		if _escape_was_available:
			sim.damage_player(damage, boss.core, null, "boss:" + id)
	match id:
		"charge":
			_resolve_charge(sim, painted)
		"brood":
			_spawn_brood(sim, painted)
	sim.boss_attack_resolved.emit(id, painted)
	_attack_cd[id] = _scaled_cooldown(int(_pending["cooldown"]))
	_pending = {}
	_gap = 0


func _resolve_charge(sim, painted: Array) -> void:
	var steps := int(boss.phase_config().get("charge_steps", 2))
	while steps > 0:
		var offset := Hex.DIRS[boss.facing] * steps
		if _footprint_legal(sim, boss.core + offset):
			boss.translate(offset)
			break
		steps -= 1
	if painted.has(sim.player.pos) or boss.blocks(sim.player.pos):
		_shove_player(sim, 0)


func _footprint_legal(sim, new_core: Vector2i) -> bool:
	if Hex.distance(new_core, center) > int(_cfg.get("core_leash_radius", radius - 3)):
		return false
	for hex in boss.footprint_at(new_core):
		if not T.is_walkable_tile(sim.world.get_tile(hex)):
			return false
	return true


func _spawn_brood(sim, spots: Array) -> void:
	var max_alive := int(_cfg.get("adds_max_alive", 4))
	var headroom := int(_cfg.get("adds_global_headroom", 2))
	var global_cap := int(Balance.spawning().get("max_enemies_global", 20)) - headroom
	var add_type := str(boss.config().get("add_type", "dread_spawn"))
	for pos: Vector2i in spots:
		if _live_adds(sim) >= max_alive or sim.enemies.size() >= global_cap:
			return
		if not sim.is_free_for_enemy(pos):
			continue
		var ctx := {
			"dungeon_id": dungeon_id,
			"threat_rank": Threat.rank(Hex.distance(pos, Vector2i.ZERO), -1, boss.tier, true),
			"table": "boss",
		}
		var add = sim.spawn_at(add_type, pos, ctx)
		if add != null:
			_adds[add.id] = true


func _live_adds(sim) -> int:
	var total := 0
	for enemy_id in _adds.keys():
		if sim.enemies.has(enemy_id):
			total += 1
		else:
			_adds.erase(enemy_id)
	return total


func _resolve_vents(sim) -> void:
	if _pending_vents.is_empty():
		return
	var tiles: Array = _pending_vents
	_pending_vents = []
	if tiles.has(sim.player.pos):
		sim.damage_player(int(_cfg.get("vent_damage", 3)), sim.player.pos, null, "boss:vent")
	sim.boss_attack_resolved.emit("vent", tiles)


func _resolve_rotation(sim) -> void:
	if not _pending_rotate:
		return
	_pending_rotate = false
	var direction := int(boss.phase_config().get("rotate_dir", 1))
	boss.rotate_body(direction)
	for slot in Boss.SLOT_COUNT:
		if boss.limb_hp[slot] > 0 and boss.hex_of_slot(slot) == sim.player.pos:
			sim.damage_player(int(_cfg.get("crush_damage", 3)), boss.core, null, "boss:crush")
			_shove_player(sim, 0)
			break


func _resolve_regrowth(sim) -> void:
	var closed := boss.tick_regrowth()
	for hex: Vector2i in closed:
		if sim.player.pos == hex:
			sim.damage_player(int(_cfg.get("crush_damage", 3)), boss.core, null, "boss:crush")
			_shove_player(sim, 0)
	if not closed.is_empty():
		sim.boss_body_changed.emit()


func _check_phase(sim) -> void:
	var want := boss.phase_for_hp()
	if want <= boss.phase:
		return
	var closing := boss.enter_phase(want)
	if closing.has(sim.player.pos):
		_shove_player(sim, 0)  # a phase change must never kill anyone
	_attack_cd = {}
	for id: String in boss.phase_config().get("attacks", []):
		_attack_cd[id] = 0
	_pending = {}
	_stagger = int(_cfg.get("phase_stagger_ticks", 2))
	_rot_cd = int(boss.phase_config().get("rotate_period_ticks", 4))
	sim.boss_phase_changed.emit(boss.phase)


func _update_enrage() -> void:
	var enrage: Dictionary = boss.config().get("enrage", {})
	var start := int(enrage.get("start_ticks", 400))
	if elapsed <= start:
		return
	var step_ticks := maxi(1, int(enrage.get("step_ticks", 40)))
	_enrage_stacks = mini(int(enrage.get("max_stacks", 8)),
		(elapsed - start) / step_ticks + 1)


## Enrage tightens cooldowns by 10% per stack, in pure integer math so the
## fight is guaranteed to terminate identically everywhere.
func _scaled_cooldown(base: int) -> int:
	var cd := base
	for _i in _enrage_stacks:
		cd = cd * 9 / 10
	return maxi(int(_cfg.get("cooldown_floor_ticks", 2)), cd)


func _schedule_rotation(sim) -> void:
	_rot_cd -= 1
	if _rot_cd > 0:
		return
	_pending_rotate = true
	_rot_cd = int(boss.phase_config().get("rotate_period_ticks", 4))
	# Phase 3 arrives fast enough that stacking a rotation warning on top of a
	# resolving attack overloads the read; suppress it on those ticks.
	if _pending.is_empty():
		var direction := int(boss.phase_config().get("rotate_dir", 1))
		var preview := boss.rotation_preview(direction)
		if not preview.is_empty():
			sim.boss_telegraphed.emit("rotate", preview, elapsed + 1)


func _schedule_vents(sim) -> void:
	if not bool(boss.phase_config().get("vents", false)):
		return
	_vent_cd -= 1
	if _vent_cd > 0:
		return
	_vent_cd = int(_cfg.get("vent_period_ticks", 8))
	_pending_vents = vent_hexes()
	sim.boss_telegraphed.emit("vent", _pending_vents, elapsed + 1)


func _schedule_attack(sim) -> void:
	for id in _attack_cd.keys():
		_attack_cd[id] = int(_attack_cd[id]) - 1
	if _pending.has("id"):
		return
	var phase_cfg := boss.phase_config()
	if _stagger > 0 or _gap < int(phase_cfg.get("min_gap_ticks", 3)):
		_gap += 1
		return
	var id := _select_attack()
	if id == "":
		_gap += 1
		return
	var spec: Dictionary = boss.config().get("attacks", {}).get(id, {})
	var tiles := _shape_hexes(sim, str(spec.get("shape", "front_arc2")))
	if tiles.is_empty():
		_attack_cd[id] = int(spec.get("retry_cooldown_ticks", spec.get("retry_ticks", 2)))
		_gap += 1
		return
	var painted: Dictionary = {}
	for tile in tiles:
		painted[tile] = true
	_escape_was_available = (not painted.has(sim.player.pos)) \
		or _had_escape(sim, sim.player.pos, painted)
	_pending = {
		"id": id,
		"tiles": tiles,
		"damage": int(round(int(spec.get("damage", 0)) * boss.damage_mult())),
		"cooldown": int(spec.get("cooldown_ticks", 6)),
		"resolve_tick": elapsed + 1,
	}
	sim.boss_telegraphed.emit(id, tiles, elapsed + 1)


## Most overdue attack wins; ties break by the phase's declared order, which is
## why phase 3 lists its socket punish first.
func _select_attack() -> String:
	var best := ""
	var best_overdue := -1
	for id: String in boss.phase_config().get("attacks", []):
		var cd := int(_attack_cd.get(id, 0))
		if cd > 0:
			continue
		var overdue := -cd
		if overdue > best_overdue:
			best_overdue = overdue
			best = id
	return best


func _shape_hexes(sim, shape: String) -> Array:
	var f := boss.facing
	var b := posmod(f + 3, 6)
	var c := boss.core
	match shape:
		"arc5":
			# The wide front sweep: every distance-2 hex the body faces.
			var wide: Array = []
			for offset in [-2, -1, 0, 1, 2]:
				wide.append(c + Hex.DIRS[posmod(f + offset, 6)] * 2)
			return wide
		"arc3_at_slot":
			# Punishes socket camping: the slam centres on a destroyed slot when
			# there is one, which is exactly where the player wants to stand.
			var slot := _preferred_slam_slot(sim)
			var d := posmod(f + slot, 6)
			return [c + Hex.DIRS[d] * 2,
				c + Hex.DIRS[d] + Hex.DIRS[posmod(d + 1, 6)],
				c + Hex.DIRS[d] + Hex.DIRS[posmod(d - 1, 6)]]
		"line4":
			var lane: Array = []
			for k in range(1, 5):
				lane.append(c + Hex.DIRS[f] * k)
			return lane
		"front_arc2":
			return [c + Hex.DIRS[f] * 2,
				c + Hex.DIRS[f] + Hex.DIRS[posmod(f + 1, 6)],
				c + Hex.DIRS[f] + Hex.DIRS[posmod(f - 1, 6)]]
		"rear_arc2_lance":
			return [c + Hex.DIRS[b] * 2,
				c + Hex.DIRS[b] + Hex.DIRS[posmod(b + 1, 6)],
				c + Hex.DIRS[b] + Hex.DIRS[posmod(b - 1, 6)],
				c + Hex.DIRS[b] * 3]
		"lance":
			var out: Array = []
			var steps := int(boss.phase_config().get("charge_steps", 2))
			for hex in boss.footprint_at(c + Hex.DIRS[f] * steps):
				out.append(hex)
			out.append(c + Hex.DIRS[f] * (steps + 2))
			return out
		"ring2":
			return Hex.ring(c, 2)
		"sockets":
			return boss.socket_hexes()
		"brood":
			return _brood_spots(sim)
		_:
			return []


## Which slot the slam aims at: an open socket if any, else straight ahead.
func _preferred_slam_slot(sim) -> int:
	var best := 0
	var best_dist := 1 << 20
	for slot in Boss.SLOT_COUNT:
		if boss.limb_hp[slot] > 0:
			continue
		var d := Hex.distance(boss.hex_of_slot(slot), sim.player.pos)
		if d < best_dist:
			best_dist = d
			best = slot
	return best


func _brood_spots(sim) -> Array:
	var ring := Hex.ring(boss.core, 3)
	if ring.is_empty():
		return []
	var start := Det.range_int(sim.world_seed, [_id_hash, elapsed],
		Salt.BOSS_ADD_SPOT, 0, ring.size() - 1)
	var chosen: Array = []
	var per_wave := int(_cfg.get("adds_per_wave", 2))
	for n in ring.size():
		var pos: Vector2i = ring[(start + n) % ring.size()]
		if pos == sim.player.pos or not in_arena(pos):
			continue
		if sim.is_free_for_enemy(pos):
			chosen.append(pos)
		if chosen.size() >= per_wave:
			break
	return chosen


## Was there anywhere to stand that the warning did not cover?
func _had_escape(sim, pos: Vector2i, painted: Dictionary) -> bool:
	if not bool(_cfg.get("fair_escape_check", true)):
		return true
	for dir in 6:
		var n := Hex.neighbor(pos, dir)
		if painted.has(n) or blocks(n):
			continue
		if sim.enemy_at(n) != null or sim.world.villager_at(n) != "":
			continue
		if not T.is_walkable_tile(sim.world.get_tile(n)):
			continue
		return true
	return false


## Pushes the player out of the body, preferring hexes further from the core.
func _shove_player(sim, damage: int) -> Vector2i:
	var from: Vector2i = sim.player.pos
	var best := from
	var best_dist := -1
	for dir in 6:
		var n := Hex.neighbor(from, dir)
		if blocks(n) or sim.enemy_at(n) != null:
			continue
		if not T.is_walkable_tile(sim.world.get_tile(n)):
			continue
		var d := Hex.distance(n, boss.core)
		if d > best_dist:
			best_dist = d
			best = n
	if best != from:
		sim.player.pos = best
		sim.player_moved.emit(from, best)
	if damage > 0:
		sim.damage_player(damage, boss.core, null, "boss:crush")
	return best


## Called by GameSim when a limb is destroyed: drop the heal mote that makes
## diving into a socket worth the risk.
func on_limb_destroyed(sim, at: Vector2i) -> void:
	motes.append({"pos": at, "ticks": int(_cfg.get("mote_lifetime_ticks", 6))})
	sim.boss_mote_dropped.emit(at)


## Routes one player weapon hit into the body. Returns true if it connected.
func apply_player_attack(pos: Vector2i, raw: int, from_pos: Vector2i) -> bool:
	if not active or boss == null:
		return false
	return boss.take_hit(pos, raw, from_pos) > 0
