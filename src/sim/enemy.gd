class_name Enemy
extends RefCounted
## A single active creature.
##
## Enemies are transient: they are never saved, because their home dark areas and
## dungeons regenerate them deterministically. What an enemy *does* is not coded
## here — it is an ordered list of [EnemyAbility] components declared in
## `balance.json -> enemies.<id>.abilities`, so adding a monster is data plus one
## registry line (see [EnemyAbilities]).
##
## Stats scale exactly once, at construction, from the hex's [Threat] rank. That
## is the single scaling authority in the game: darkness depth and dungeon tier
## feed the rank rather than multiplying on top of it, which is what keeps a
## 3 HP zombie from becoming a 160 HP zombie three systems later.

signal moved(from: Vector2i, to: Vector2i)
signal hp_changed(hp: int, max_hp: int)
signal telegraph_changed(telegraph: Dictionary)

var id: int
var type: String
var pos: Vector2i
var facing: int = 0
var hp: int
var max_hp: int
## Spawn context: area_id, dungeon_id, table, threat_rank, dark_tier, generation.
var ctx: Dictionary = {}
## Hex this creature was born on; it walks back here when it loses the player.
var home_pos: Vector2i

# --- transient state, read by the view layer ---------------------------------
## Phased creatures occupy no hex, cannot be hit, and ignore terrain.
var intangible := false
## Set by SlowTurn: walking around this creature never re-aims it.
var facing_locked := false
## Ticks of "just arrived, orient yourself" before it may act.
var spawn_grace := 0
var stun_ticks := 0
## Flat damage reduction granted by an ally aura, valid until `shield_until_tick`.
var shield_flat := 0
var shield_until_tick := -1
## { "kind": String, "tiles": Array[Vector2i], ... } — what the view paints as a
## one-tick warning. Cleared and re-published every tick.
var telegraph: Dictionary = {}
## True between the killing blow and removal, so death effects cannot chain onto
## something that is already gone.
var dying := false
## Consecutive ticks spent out of contact with the player (leash counter).
var out_of_contact := 0

var _attack_cooldown := 0
var _move_cooldown := 0
var _turn_cooldown := 0
var _cfg: Dictionary = {}
var _abilities: Array = []
var _damage: int = 1
## Which spawn generation this creature is (0 = original, 1 = a bloatling).
var generation: int = 0


func _init(id_: int, type_: String, pos_: Vector2i, ctx_: Dictionary = {}) -> void:
	id = id_
	type = type_
	pos = pos_
	home_pos = pos_
	ctx = ctx_.duplicate()
	generation = int(ctx.get("generation", 0))
	_cfg = _resolve_config(type_, generation)

	var threat_rank := int(ctx.get("threat_rank", 0))
	var base_hp := int(_cfg.get("hp", 1))
	var base_damage := int(_cfg.get("damage", 1))
	if bool(_cfg.get("scales_with_threat", true)):
		max_hp = Threat.scaled_hp(base_hp, threat_rank)
		_damage = Threat.scaled_damage(base_damage, threat_rank)
	else:
		max_hp = base_hp
		_damage = base_damage
	hp = max_hp

	for entry in _cfg.get("abilities", []):
		var ability := EnemyAbilities.build(entry)
		if ability != null:
			_abilities.append(ability)


## Bloatlings and other spawned generations override a subset of the base stats.
static func _resolve_config(type_: String, generation_: int) -> Dictionary:
	var base := Balance.enemy(type_)
	if generation_ <= 0:
		return base
	var overrides: Array = base.get("generations", [])
	if overrides.is_empty():
		return base
	var override: Dictionary = overrides[clampi(generation_ - 1, 0, overrides.size() - 1)]
	var merged := base.duplicate()
	for key in override:
		merged[key] = override[key]
	return merged


# --- Identity ----------------------------------------------------------------

var home_area_id: String:
	get:
		return str(ctx.get("area_id", ""))

var home_dungeon_id: String:
	get:
		return str(ctx.get("dungeon_id", ""))

var threat_rank: int:
	get:
		return int(ctx.get("threat_rank", 0))

var dark_tier: int:
	get:
		return int(ctx.get("dark_tier", -1))


func display_name() -> String:
	return str(_cfg.get("name", type.capitalize()))


func config() -> Dictionary:
	return _cfg


func damage() -> int:
	return _damage


func xp_value() -> int:
	return int(_cfg.get("xp", 0))


func drops() -> Array:
	return _cfg.get("drops", [])


func hp_fraction() -> float:
	if max_hp <= 0:
		return 0.0
	return float(hp) / float(max_hp)


func aggro_range(sim) -> int:
	var base := int(_cfg.get("aggro_range", 9))
	base += DarkTier.aggro_bonus(dark_tier) if dark_tier >= 0 else 0
	base += sim.player.aggro_delta()
	return maxi(2, base)


# --- Damage ------------------------------------------------------------------

## Applies every ability's damage filter, then the ally shield.
## `from_pos` is the attacker's hex; passing this enemy's own hex means
## "unattributed", which filters must let through.
func take_damage(amount: int, from_pos: Vector2i = Vector2i(1 << 30, 1 << 30),
		now: int = -1) -> bool:
	if dying:
		return false
	var source := from_pos if from_pos.x != (1 << 30) else pos
	var final := amount
	for ability in _abilities:
		final = ability.modify_damage(self, final, source)
	if now >= 0 and now <= shield_until_tick:
		final = maxi(0, final - shield_flat)
	if final <= 0:
		return false
	hp -= final
	hp_changed.emit(hp, max_hp)
	if hp <= 0:
		dying = true
		return true
	return false


## Runs every ability's death hook. Called by GameSim on the killing tick.
func run_death_effects(sim) -> void:
	for ability in _abilities:
		ability.on_death(self, sim)


func on_spawned(sim) -> void:
	for ability in _abilities:
		ability.on_spawn(self, sim)


# --- The tick ----------------------------------------------------------------

## One simulation tick of AI. `sim` is the owning [GameSim] (untyped to keep the
## reference acyclic); it provides world queries and damage application.
func step(sim) -> void:
	if _attack_cooldown > 0:
		_attack_cooldown -= 1
	if _move_cooldown > 0:
		_move_cooldown -= 1
	if _turn_cooldown > 0:
		_turn_cooldown -= 1

	if spawn_grace > 0:
		spawn_grace -= 1
		return
	if stun_ticks > 0:
		stun_ticks -= 1
		clear_telegraph()
		return

	# Last tick's warning has been shown; abilities republish it if it still
	# applies. Doing this here (not at the end) means a telegraph always lives
	# for exactly one full tick of player reaction time.
	clear_telegraph()

	var player_pos: Vector2i = sim.player.pos
	var dist := Hex.distance(pos, player_pos)
	# Sharing the player's hex (a transient respawn edge case) has no sane facing
	# or attack; hold still until the positions diverge.
	if dist == 0:
		return

	if dist <= 1:
		out_of_contact = 0
	else:
		out_of_contact += 1

	var leash := DarkTier.chase_leash_ticks(dark_tier) if dark_tier >= 0 else 1 << 20
	if dist > aggro_range(sim) or out_of_contact > leash:
		_return_home(sim)
		return

	for ability in _abilities:
		if ability.plan(self, sim) == EnemyAbility.ACTED:
			return


## Lost the player: drift back toward the spawn hex instead of trailing forever.
## Without this, fleeing a horde in a 5 000-hex dark area was ~20 seconds of
## holding one direction with nothing to decide.
func _return_home(sim) -> void:
	if _move_cooldown > 0:
		return
	var home_dist := Hex.distance(pos, home_pos)
	if home_dist <= 1:
		out_of_contact = 0
		_wander(sim)
		return
	var dir := Hex.step_dir_toward(pos, home_pos)
	if dir < 0:
		return
	for candidate in [dir, Hex.rotated(dir, 1), Hex.rotated(dir, -1)]:
		var target := Hex.neighbor(pos, candidate)
		if Hex.distance(target, home_pos) < home_dist and sim.is_free_for_enemy(target):
			move_to(target, candidate)
			return


func _wander(sim) -> void:
	if _move_cooldown > 0:
		return
	if Det.value(sim.world_seed, [pos.x, pos.y, sim.tick_count, id], Salt.AI_WANDER) \
			> float(_cfg.get("wander_chance", 0.25)):
		return
	var dir := Det.range_int(sim.world_seed, [pos.x, pos.y, sim.tick_count, id],
		Salt.AI_WANDER_DIR, 0, 5)
	var target := Hex.neighbor(pos, dir)
	# Idle creatures stay inside the place that spawned them.
	if sim.is_free_for_enemy(target) and sim.is_enemy_home(target, self):
		move_to(target, dir)


# --- Helpers used by abilities -----------------------------------------------

func can_move() -> bool:
	return _move_cooldown <= 0


func can_attack() -> bool:
	return _attack_cooldown <= 0


func can_turn() -> bool:
	return _turn_cooldown <= 0


func start_attack_cooldown() -> void:
	_attack_cooldown = maxi(1, int(_cfg.get("attack_period_ticks", 1)))


func start_turn_cooldown(ticks: int) -> void:
	_turn_cooldown = maxi(0, ticks)


func face_toward(target: Vector2i) -> void:
	if facing_locked:
		return
	var dir := Hex.step_dir_toward(pos, target)
	if dir >= 0:
		facing = dir


func move_to(target: Vector2i, dir: int) -> void:
	var from := pos
	pos = target
	if not facing_locked:
		facing = dir
	_move_cooldown = maxi(0, int(_cfg.get("move_period_ticks", 1)) - 1)
	moved.emit(from, target)


func set_telegraph(kind: String, tiles: Array, extra: Dictionary = {}) -> void:
	telegraph = {"kind": kind, "tiles": tiles}
	for key in extra:
		telegraph[key] = extra[key]
	telegraph_changed.emit(telegraph)


func clear_telegraph() -> void:
	if not telegraph.is_empty():
		telegraph = {}
		telegraph_changed.emit(telegraph)
