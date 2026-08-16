class_name Enemy
extends RefCounted
## A single active enemy. Enemies only exist inside (or fleeing from) dark
## areas and are transient: they are not saved, because their home areas
## regenerate them deterministically from the world seed.

signal moved(from: Vector2i, to: Vector2i)
signal hp_changed(hp: int)

var id: int
var type: String
var pos: Vector2i
var facing: int = 0
var hp: int
var home_area_id: String

var _attack_cooldown: int = 0
var _move_cooldown: int = 0
var _cfg: Dictionary


func _init(id_: int, type_: String, pos_: Vector2i, home_area_id_: String) -> void:
	id = id_
	type = type_
	pos = pos_
	home_area_id = home_area_id_
	_cfg = Balance.enemy(type_)
	hp = int(_cfg.get("hp", 1))


func damage() -> int:
	return int(_cfg.get("damage", 1))


func take_damage(amount: int) -> bool:
	hp -= amount
	hp_changed.emit(hp)
	return hp <= 0


## One simulation tick of AI. `sim` is the owning GameSim (untyped to keep
## the reference acyclic); it provides world queries and damage application.
func step(sim) -> void:
	var player_pos: Vector2i = sim.player.pos
	var dist := Hex.distance(pos, player_pos)
	var aggro := int(_cfg.get("aggro_range", 9))

	if _attack_cooldown > 0:
		_attack_cooldown -= 1
	if _move_cooldown > 0:
		_move_cooldown -= 1

	# Sharing the player's hex (transient respawn edge case) has no sane
	# facing or attack; hold still until positions diverge.
	if dist == 0:
		return

	if dist > aggro:
		_wander(sim)
		return

	match type:
		"wolf":
			_step_wolf(sim, player_pos, dist)
		_:
			_step_zombie(sim, player_pos, dist)


## Zombies shamble straight at the player and attack anything adjacent.
func _step_zombie(sim, player_pos: Vector2i, dist: int) -> void:
	if dist <= 1:
		facing = Hex.step_dir_toward(pos, player_pos)
		if _attack_cooldown <= 0:
			sim.damage_player(damage(), self)
			_attack_cooldown = int(_cfg.get("attack_period_ticks", 2))
		return
	_approach(sim, player_pos)


## Wolves circle sideways and may only bite head on: they need to be adjacent
## AND facing the player, and turning costs a tick — giving the player a
## window to rotate and intercept.
func _step_wolf(sim, player_pos: Vector2i, dist: int) -> void:
	if dist <= 1:
		var to_player := Hex.step_dir_toward(pos, player_pos)
		if facing != to_player:
			# Turn one step per tick toward the player; no attack while turning.
			var diff := posmod(to_player - facing, 6)
			facing = Hex.rotated(facing, 1 if diff <= 3 else -1)
			return
		if _attack_cooldown <= 0:
			sim.damage_player(damage(), self)
			_attack_cooldown = int(_cfg.get("attack_period_ticks", 1))
		return

	if sim.rng.randf() < float(_cfg.get("flank_bias", 0.6)):
		if _strafe(sim, player_pos):
			return
	_approach(sim, player_pos)


## Step that keeps the current distance to the player (circling movement).
func _strafe(sim, player_pos: Vector2i) -> bool:
	if _move_cooldown > 0:
		return true
	var current := Hex.distance(pos, player_pos)
	var options: Array[int] = []
	for dir in 6:
		var target := Hex.neighbor(pos, dir)
		if Hex.distance(target, player_pos) == current and sim.is_free_for_enemy(target):
			options.append(dir)
	if options.is_empty():
		return false
	var dir: int = options[sim.rng.randi() % options.size()]
	_move_to(Hex.neighbor(pos, dir), dir)
	return true


## Greedy approach with side-step fallback around obstacles.
func _approach(sim, player_pos: Vector2i) -> void:
	if _move_cooldown > 0:
		return
	var best := Hex.step_dir_toward(pos, player_pos)
	if best < 0:
		return
	var current := Hex.distance(pos, player_pos)
	for dir in [best, Hex.rotated(best, 1), Hex.rotated(best, -1)]:
		var target := Hex.neighbor(pos, dir)
		if Hex.distance(target, player_pos) <= current and sim.is_free_for_enemy(target):
			_move_to(target, dir)
			return


func _wander(sim) -> void:
	if _move_cooldown > 0:
		return
	if sim.rng.randf() > float(_cfg.get("wander_chance", 0.25)):
		return
	var dir: int = sim.rng.randi() % 6
	var target := Hex.neighbor(pos, dir)
	# Idle enemies stay inside their home dark area.
	if sim.is_free_for_enemy(target) and sim.world.is_dark(target):
		_move_to(target, dir)


func _move_to(target: Vector2i, dir: int) -> void:
	var from := pos
	pos = target
	facing = dir
	_move_cooldown = int(_cfg.get("move_period_ticks", 1)) - 1
	moved.emit(from, target)
