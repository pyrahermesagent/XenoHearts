class_name Locomotion
## Movement components for the [EnemyAbility] pipeline.
##
## Every one of these is O(6) or better and allocates at most a six-element
## array — the whole point of the pipeline is that twenty enemies can all think
## inside one 0.7 s tick on single-threaded wasm without noticing.


## Walk straight at the player, side-stepping around obstacles.
## PASS when already at the desired distance, so the melee component after it
## gets the turn.
class Approach:
	extends EnemyAbility

	func plan(enemy, sim) -> int:
		var desired := cfg_int("desired_distance", 1)
		var dist := Hex.distance(enemy.pos, sim.player.pos)
		if dist <= desired:
			return PASS
		if not enemy.can_move():
			return ACTED  # committed to walking; it just cannot this tick
		var best := Hex.step_dir_toward(enemy.pos, sim.player.pos)
		if best < 0:
			return PASS
		for dir in [best, Hex.rotated(best, 1), Hex.rotated(best, -1)]:
			var target := Hex.neighbor(enemy.pos, dir)
			if Hex.distance(target, sim.player.pos) <= dist and sim.is_free_for_enemy(target):
				enemy.move_to(target, dir)
				return ACTED
		return PASS  # fully boxed in — let something else try


## Circle the player at the current distance. Turns a straight-line chase into a
## fight the player has to keep re-aiming at.
class Strafe:
	extends EnemyAbility

	func plan(enemy, sim) -> int:
		var dist := Hex.distance(enemy.pos, sim.player.pos)
		if dist < 2:
			return PASS
		if roll(enemy, sim, Salt.AI_STRAFE) >= cfg_float("chance", 0.6):
			return PASS
		if not enemy.can_move():
			return ACTED
		var options: Array[int] = []
		for dir in 6:
			var target := Hex.neighbor(enemy.pos, dir)
			if Hex.distance(target, sim.player.pos) == dist and sim.is_free_for_enemy(target):
				options.append(dir)
		if options.is_empty():
			return PASS
		var pick := Det.range_int(sim.world_seed,
			[enemy.pos.x, enemy.pos.y, sim.tick_count, enemy.id],
			Salt.AI_STRAFE_PICK, 0, options.size() - 1)
		var dir: int = options[pick]
		enemy.move_to(Hex.neighbor(enemy.pos, dir), dir)
		return ACTED


## Back away from the player. Cornering a kiter is how you kill it — so the
## retreat is capped, or a same-speed kiter in a looping maze is unkillable.
class Kite:
	extends EnemyAbility

	var _consecutive := 0
	var _resting := 0

	func plan(enemy, sim) -> int:
		if _resting > 0:
			_resting -= 1
			return PASS
		var dist := Hex.distance(enemy.pos, sim.player.pos)
		if dist > cfg_int("trigger_distance", 1):
			_consecutive = 0
			return PASS
		if roll(enemy, sim, Salt.AI_KITE) >= cfg_float("chance", 1.0):
			return PASS
		if not enemy.can_move():
			return ACTED
		var best_dir := -1
		var best_dist := dist
		for dir in 6:
			var target := Hex.neighbor(enemy.pos, dir)
			if not sim.is_free_for_enemy(target):
				continue
			var d := Hex.distance(target, sim.player.pos)
			if d > best_dist:
				best_dist = d
				best_dir = dir
		if best_dir < 0:
			_consecutive = 0
			return PASS  # cornered: the melee/support components take over
		enemy.move_to(Hex.neighbor(enemy.pos, best_dir), best_dir)
		_consecutive += 1
		var cap := cfg_int("max_consecutive_ticks", 0)
		if cap > 0 and _consecutive >= cap:
			_consecutive = 0
			_resting = cfg_int("rest_ticks", 4)
		return ACTED


## Jitter one step off the direct line. Reads as a skittering swarm and makes a
## single-target weapon miss far more often than a sweeping one.
class Erratic:
	extends EnemyAbility

	func plan(enemy, sim) -> int:
		if not enemy.can_move():
			return PASS
		if roll(enemy, sim, Salt.AI_ERRATIC) >= cfg_float("chance", 0.45):
			return PASS
		var toward := Hex.step_dir_toward(enemy.pos, sim.player.pos)
		if toward < 0:
			return PASS
		var side := 1 if roll(enemy, sim, Salt.AI_ERRATIC_SIDE) < 0.5 else -1
		var dir := Hex.rotated(toward, side)
		var target := Hex.neighbor(enemy.pos, dir)
		if not sim.is_free_for_enemy(target):
			return PASS
		enemy.move_to(target, dir)
		return ACTED


## Phase through the world toward the hex behind the player. While phased the
## creature occupies no hex, cannot be hit, and reads no tiles at all — it is the
## cheapest AI in the game and the only one that ignores walls.
class PhaseMove:
	extends EnemyAbility

	func on_spawn(enemy, _sim) -> void:
		enemy.intangible = true

	func plan(enemy, sim) -> int:
		enemy.intangible = true
		if not enemy.can_move():
			return ACTED
		var goal := Hex.neighbor(sim.player.pos, Hex.rotated(sim.player.facing, 3))
		if cfg_string("target", "player_rear") == "player":
			goal = sim.player.pos
		var dir := Hex.step_dir_toward(enemy.pos, goal)
		if dir < 0:
			return ACTED
		var target := Hex.neighbor(enemy.pos, dir)
		if target == sim.player.pos:
			return ACTED  # never share the player's hex
		enemy.move_to(target, dir)
		return ACTED


## Turning costs ticks and walking around the creature never re-aims it, so its
## facing is a promise the player can plan against.
class SlowTurn:
	extends EnemyAbility

	func on_spawn(enemy, _sim) -> void:
		enemy.facing_locked = true

	func plan(enemy, sim) -> int:
		var to_player := Hex.step_dir_toward(enemy.pos, sim.player.pos)
		if to_player < 0 or enemy.facing == to_player:
			return PASS
		if not enemy.can_turn():
			return PASS
		# facing_locked blocks face_toward(), so turn the field directly.
		enemy.facing = Hex.rotated(enemy.facing, Hex.turn_step(enemy.facing, to_player))
		enemy.start_turn_cooldown(cfg_int("turn_period_ticks", 2))
		return ACTED
