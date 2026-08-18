class_name Melee
## Contact attacks for the [EnemyAbility] pipeline, including the two
## telegraphed ones.
##
## A telegraph is the whole reason a rotate-only game can have big attacks: the
## exact hexes are published one full tick early, so the player's single input —
## which way am I facing when the tick lands — is always enough to answer it.


## Bite whatever is adjacent. The original zombie, unchanged.
class MeleeBump:
	extends EnemyAbility

	func plan(enemy, sim) -> int:
		var reach := cfg_int("reach", 1)
		if Hex.distance(enemy.pos, sim.player.pos) > reach:
			return PASS
		enemy.face_toward(sim.player.pos)
		if enemy.can_attack():
			var dmg := cfg_int("damage", enemy.damage())
			sim.damage_player(dmg, enemy.pos, enemy, "enemy:" + enemy.type)
			enemy.start_attack_cooldown()
		return ACTED


## Bite only head-on: it must be adjacent AND facing you, and turning costs a
## tick — which is exactly the window the player rotates into.
class MeleeHeadOn:
	extends EnemyAbility

	func plan(enemy, sim) -> int:
		if Hex.distance(enemy.pos, sim.player.pos) > 1:
			return PASS
		var to_player := Hex.step_dir_toward(enemy.pos, sim.player.pos)
		if enemy.facing != to_player:
			if enemy.can_turn():
				enemy.facing = Hex.rotated(enemy.facing, Hex.turn_step(enemy.facing, to_player))
				enemy.start_turn_cooldown(cfg_int("turn_period_ticks", 1))
			return ACTED
		if enemy.can_attack():
			sim.damage_player(cfg_int("damage", enemy.damage()), enemy.pos, enemy,
				"enemy:" + enemy.type)
			enemy.start_attack_cooldown()
		return ACTED


## Wind up for one tick painting the hexes it will hit, then hit them.
## While winding it cannot turn, so the telegraph is never a lie.
class TelegraphedSlam:
	extends EnemyAbility

	var _winding := false
	var _tiles: Array = []

	func plan(enemy, sim) -> int:
		if _winding:
			_winding = false
			var hit := false
			for tile in _tiles:
				if tile == sim.player.pos:
					hit = true
					break
			if hit:
				sim.damage_player(cfg_int("damage", 2), enemy.pos, enemy,
					"slam:" + enemy.type)
			sim.enemy_attacked.emit(enemy, _tiles, cfg_string("pattern", "arc3"))
			enemy.start_attack_cooldown()
			_tiles = []
			return ACTED

		if Hex.distance(enemy.pos, sim.player.pos) > cfg_int("reach", 1):
			return PASS
		if not enemy.can_attack():
			return PASS
		_tiles = Combat.attack_tiles(enemy.pos, enemy.facing, cfg_string("pattern", "arc3"))
		# Only commit if the wind-up could actually land: a slam aimed at empty
		# air teaches the player nothing.
		var relevant := false
		for tile in _tiles:
			if Hex.distance(tile, sim.player.pos) <= 1:
				relevant = true
				break
		if not relevant:
			_tiles = []
			return PASS
		_winding = true
		enemy.set_telegraph("slam", _tiles, {"from": enemy.pos})
		return ACTED


## Phase, mark the hex it will erupt on, become solid and hittable for that one
## tick, then strike. The mark is simultaneously the warning and the opening.
class AmbushMark:
	extends EnemyAbility

	enum { HUNTING, MARKED, RECOVERING }

	var _state := HUNTING
	var _mark: Vector2i = Vector2i.ZERO
	var _cooldown := 0

	func plan(enemy, sim) -> int:
		match _state:
			MARKED:
				_state = RECOVERING
				_cooldown = cfg_int("phase_cooldown_ticks", 3)
				enemy.intangible = false
				if sim.player.pos == _mark or Hex.distance(sim.player.pos, enemy.pos) <= 1:
					sim.damage_player(cfg_int("damage", 2), enemy.pos, enemy,
						"ambush:" + enemy.type)
				sim.enemy_attacked.emit(enemy, [_mark], "strike")
				return ACTED
			RECOVERING:
				enemy.intangible = false
				_cooldown -= 1
				if _cooldown <= 0:
					_state = HUNTING
				return PASS  # solid and vulnerable: this is the kill window
			_:
				if Hex.distance(enemy.pos, sim.player.pos) > cfg_int("mark_range", 2):
					return PASS
				# Erupt behind the player: fighting with your back to a wall is
				# the architectural counter.
				var behind := Hex.neighbor(sim.player.pos, Hex.rotated(sim.player.facing, 3))
				_mark = behind if sim.is_free_for_enemy(behind) else sim.player.pos
				_state = MARKED
				enemy.intangible = false
				if sim.is_free_for_enemy(_mark):
					var dir := Hex.step_dir_toward(enemy.pos, _mark)
					enemy.move_to(_mark, dir if dir >= 0 else enemy.facing)
				enemy.face_toward(sim.player.pos)
				enemy.set_telegraph("rift", [_mark], {"from": enemy.pos})
				return ACTED
