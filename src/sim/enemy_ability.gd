class_name EnemyAbility
extends RefCounted
## One composable behaviour component of an enemy.
##
## An enemy is no longer "a type with a hardcoded step()"; it is an ORDERED list
## of abilities declared in `balance.json -> enemies.<id>.abilities`. Each tick
## the enemy walks that list and calls [method plan] until one returns
## [constant ACTED]; passive abilities (armour, auras, death effects) always
## return [constant PASS] so the movement components after them still get a turn.
##
## This is the extension seam: a new monster mechanic is a new subclass plus one
## line in [EnemyAbilities.REGISTRY] and one line of JSON — no edits to
## [Enemy], [GameSim] or any renderer.
##
## Instances are per-enemy (they hold private wind-up state) and are built once
## at spawn time.

## Return value of [method plan].
enum { PASS = 0, ACTED = 1 }

var cfg: Dictionary = {}


func _init(cfg_: Dictionary = {}) -> void:
	cfg = cfg_


## Called once, right after the enemy is constructed and placed.
func on_spawn(_enemy, _sim) -> void:
	pass


## The enemy's turn. Return [constant ACTED] to consume the turn (no later
## ability runs this tick) or [constant PASS] to fall through. Side effects on a
## PASS are legal and expected.
func plan(_enemy, _sim) -> int:
	return PASS


## Damage filter, applied in ability-array order to every incoming hit.
## `from_pos` is the attacker's hex, or the enemy's own hex for unattributed
## damage (a death burst, a hazard), which filters must treat as unblockable.
func modify_damage(_enemy, amount: int, _from_pos: Vector2i) -> int:
	return amount


## Runs on the killing tick, before the enemy leaves `sim.enemies`.
func on_death(_enemy, _sim) -> void:
	pass


# --- Typed config readers ----------------------------------------------------

func cfg_int(key: String, default_value: int) -> int:
	return int(cfg.get(key, default_value))


func cfg_float(key: String, default_value: float) -> float:
	return float(cfg.get(key, default_value))


func cfg_bool(key: String, default_value: bool) -> bool:
	return bool(cfg.get(key, default_value))


func cfg_string(key: String, default_value: String) -> String:
	return str(cfg.get(key, default_value))


## Deterministic 0..1 roll unique to (world, this enemy's hex, this tick, salt).
## Never uses engine RNG: an ability's decision must not depend on how many other
## enemies happened to roll first this tick.
func roll(enemy, sim, salt: int) -> float:
	return Det.value(sim.world_seed, [enemy.pos.x, enemy.pos.y, sim.tick_count, enemy.id], salt)
