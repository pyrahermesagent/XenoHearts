class_name Progression
extends RefCounted
## Level, experience, talent points and the memories that stop XP farming.
##
## The curve is a pure integer cubic evaluated with truncating division, so the
## same save produces the same level on every platform and the level table can
## be asserted in a unit test. Levels stop at `max_level`; past it, surplus XP
## accumulates into "Echoes", each worth one more talent point, so a very long
## run always has somewhere to go without inflating the level number forever.
##
## Two memories live here because they are progression, not world state:
## `seen_kills` (first kill of a monster type is worth a bonus, once) and
## `discoveries` (first time you find a village / darkness / dungeon / secret).

signal leveled_up(level: int, points_gained: int)
signal xp_gained(amount: int, source: String)
signal echo_gained(echoes: int)
signal talents_changed()

var level: int = 1
## XP accumulated toward the NEXT level (or toward the next Echo at max level).
var xp: int = 0
var points: int = 0
## track_id -> ranks owned
var spent: Dictionary = {}
var echoes: int = 0
## enemy type -> true, for the one-time first-kill bonus
var seen_kills: Dictionary = {}
## discovery key -> true (bounded; see `discovery_memory_max`)
var discoveries: Dictionary = {}

var _mods_dirty := true
var _mods: Dictionary = {}
var _curve_cache: PackedInt64Array = []
var _curve_revision := -1


# --- The curve ---------------------------------------------------------------

func _cfg() -> Dictionary:
	return Balance.leveling()


func max_level() -> int:
	return int(_cfg().get("max_level", 40))


func _build_curve() -> void:
	if _curve_revision == Balance.revision():
		return
	_curve_revision = Balance.revision()
	var cfg := _cfg()
	var top := max_level()
	_curve_cache = PackedInt64Array()
	_curve_cache.resize(maxi(top, 1))
	var table: Array = cfg.get("table", [])
	var c3 := int(cfg.get("curve_c3", 9))
	var c2 := int(cfg.get("curve_c2", 295))
	var c1 := int(cfg.get("curve_c1", 1300))
	var div := maxi(1, int(cfg.get("curve_div", 10)))
	for i in _curve_cache.size():
		var l := i + 1
		if i < table.size():
			_curve_cache[i] = int(table[i])
		else:
			_curve_cache[i] = (c3 * l * l * l + c2 * l * l + c1 * l) / div


## XP required to advance from `from_level` to the next one.
func xp_to_next(from_level: int = -1) -> int:
	_build_curve()
	var l := from_level if from_level > 0 else level
	if l >= max_level():
		return int(_cfg().get("echo_xp", 120000))
	if _curve_cache.is_empty():
		return 1
	return int(_curve_cache[clampi(l - 1, 0, _curve_cache.size() - 1)])


## Fraction 0..1 of the way to the next level (or Echo) — the HUD's XP arc.
func level_fraction() -> float:
	var need := xp_to_next()
	if need <= 0:
		return 0.0
	return clampf(float(xp) / float(need), 0.0, 1.0)


func at_max_level() -> bool:
	return level >= max_level()


# --- Awards ------------------------------------------------------------------

## Adds XP and resolves as many level-ups (or Echoes) as it pays for.
func add_xp(amount: int, source: String = "") -> void:
	if amount <= 0:
		return
	xp += amount
	xp_gained.emit(amount, source)
	var guard := 0
	while xp >= xp_to_next() and guard < 100:
		guard += 1
		var need := xp_to_next()
		xp -= need
		if at_max_level():
			if echoes >= int(_cfg().get("max_echoes", 5)):
				xp = need  # park the bar full; nothing left to earn
				break
			echoes += 1
			points += 1
			_mods_dirty = true
			echo_gained.emit(echoes)
			talents_changed.emit()
		else:
			level += 1
			var gained := int(_cfg().get("points_per_level", 1))
			var every := int(_cfg().get("bonus_point_every", 5))
			if every > 0 and level % every == 0:
				gained += 1
			points += gained
			_mods_dirty = true
			leveled_up.emit(level, gained)
			talents_changed.emit()


## Applies the death penalty: a slice of the CURRENT level's bar, never a level.
func apply_death_penalty() -> int:
	var cfg := Balance.death()
	if level < int(cfg.get("grace_below_level", 5)):
		return 0
	var loss := xp_to_next() * int(cfg.get("xp_loss_permille", 200)) / 1000
	loss = mini(loss, xp)
	xp -= loss
	return loss


## True the first time `enemy_type` is killed; records it thereafter.
func note_first_kill(enemy_type: String) -> bool:
	if seen_kills.has(enemy_type):
		return false
	seen_kills[enemy_type] = true
	return true


## True the first time `key` is discovered; records it (bounded).
func note_discovery(key: String) -> bool:
	if discoveries.has(key):
		return false
	var cap := int(Balance.xp().get("discovery_memory_max", 512))
	if discoveries.size() >= cap:
		# An infinite world would otherwise grow this set without bound. Drop the
		# oldest entry; re-discovering a very distant village later is harmless.
		discoveries.erase(discoveries.keys()[0])
	discoveries[key] = true
	return true


# --- Talents -----------------------------------------------------------------

func ranks_in(track_id: String) -> int:
	return int(spent.get(track_id, 0))


func can_buy(track_id: String) -> bool:
	return Talents.can_buy(track_id, spent, level, points)


## Buys one rank of a track. Returns false when it is not affordable/allowed.
func buy_rank(track_id: String) -> bool:
	if not can_buy(track_id):
		return false
	var next := ranks_in(track_id) + 1
	points -= Talents.rank_cost(next)
	spent[track_id] = next
	_mods_dirty = true
	talents_changed.emit()
	return true


## Refunds every point. Callers gate this on being out of combat.
func respec() -> void:
	for track_id in spent:
		for rank in range(1, int(spent[track_id]) + 1):
			points += Talents.rank_cost(rank)
	spent = {}
	_mods_dirty = true
	talents_changed.emit()


## Flat modifier dictionary from every owned talent rank (cached).
func mods() -> Dictionary:
	if _mods_dirty:
		_mods = Talents.aggregate(spent)
		_mods_dirty = false
	return _mods


## Max-HP granted by levelling itself (talents are separate).
func level_bonus_hp() -> int:
	var per := maxi(1, int(_cfg().get("hp_per_levels", 4)))
	return (level - 1) / per


# --- Persistence -------------------------------------------------------------

func export_state() -> Dictionary:
	return {
		"level": level,
		"xp": xp,
		"points": points,
		"spent": spent.duplicate(),
		"echoes": echoes,
		"seen_kills": seen_kills.keys(),
		"discoveries": discoveries.keys(),
	}


func import_state(state: Dictionary) -> void:
	level = clampi(int(state.get("level", 1)), 1, max_level())
	xp = maxi(0, int(state.get("xp", 0)))
	points = maxi(0, int(state.get("points", 0)))
	echoes = maxi(0, int(state.get("echoes", 0)))
	spent = {}
	var raw: Dictionary = state.get("spent", {})
	for track_id in raw:
		var id := str(track_id)
		spent[id] = clampi(int(raw[track_id]), 0, Talents.max_rank(id))
	seen_kills = {}
	for id in state.get("seen_kills", []):
		seen_kills[str(id)] = true
	discoveries = {}
	for key in state.get("discoveries", []):
		discoveries[str(key)] = true
	_mods_dirty = true
	talents_changed.emit()
