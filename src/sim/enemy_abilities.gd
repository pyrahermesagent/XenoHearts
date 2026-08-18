class_name EnemyAbilities
## Registry mapping the `kind` strings used in `balance.json` to
## [EnemyAbility] subclasses.
##
## This is the single extension seam for monster behaviour: a new mechanic is a
## new subclass in `src/sim/abilities/` plus one line here. Nothing else in the
## simulation, the renderer or the UI needs to know it exists.
##
## The table is built lazily rather than as a `const` so the class references
## resolve after every ability script has finished parsing, which keeps the
## dependency graph acyclic no matter what order Godot loads the scripts in.

static var _registry: Dictionary = {}
static var _extra: Dictionary = {}


static func _build() -> void:
	if not _registry.is_empty():
		return
	_registry = {
		# locomotion
		"approach": Locomotion.Approach,
		"strafe": Locomotion.Strafe,
		"kite": Locomotion.Kite,
		"erratic": Locomotion.Erratic,
		"phase_move": Locomotion.PhaseMove,
		"slow_turn": Locomotion.SlowTurn,
		# melee
		"melee_bump": Melee.MeleeBump,
		"melee_head_on": Melee.MeleeHeadOn,
		"telegraphed_slam": Melee.TelegraphedSlam,
		"ambush_mark": Melee.AmbushMark,
		# ranged
		"ranged_line": Ranged.RangedLine,
		# support / passive
		"armor_arc": Support.ArmorArc,
		"aura_shield": Support.AuraShield,
		"death_burst": Support.DeathBurst,
		"split_on_death": Support.SplitOnDeath,
	}


## Lets a future module (or a test) register a mechanic without touching this
## file. `script` must be an [EnemyAbility] subclass.
static func register(kind: String, script: GDScript) -> void:
	_build()
	_extra[kind] = script


static func kinds() -> Array:
	_build()
	var out: Array = _registry.keys()
	out.append_array(_extra.keys())
	out.sort()
	return out


static func has_kind(kind: String) -> bool:
	_build()
	return _registry.has(kind) or _extra.has(kind)


## Builds one ability from its balance.json entry: {"kind": "...", ...cfg}.
## Returns null (with a warning) for an unknown kind — data must never crash.
static func build(entry: Dictionary) -> EnemyAbility:
	_build()
	var kind := str(entry.get("kind", ""))
	var script: Variant = _extra.get(kind, _registry.get(kind))
	if script == null:
		push_warning("EnemyAbilities: unknown ability kind '%s'" % kind)
		return null
	return script.new(entry)
