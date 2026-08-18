class_name Ranged
## Ranged attacks for the [EnemyAbility] pipeline.
##
## Range is what finally makes terrain matter for combat: a beam stops on the
## first thing it meets, so a tree, a boulder or a dungeon wall is cover, and the
## player's rotation choice now has a spatial answer as well as a facing one.


## Charge for one tick painting the exact ray, then fire it.
##
## The ray is frozen at charge time, so any rotation that takes the player's next
## auto-step off that axis is a clean dodge — and walking straight at the shooter
## is not, which is the trap that teaches the rule.
class RangedLine:
	extends EnemyAbility

	var _charging := false
	var _tiles: Array = []
	var _dir := 0

	func plan(enemy, sim) -> int:
		if _charging:
			_charging = false
			var damage := cfg_int("damage", 1)
			for tile in _tiles:
				if tile == sim.player.pos:
					sim.damage_player(damage, enemy.pos, enemy, "beam:" + enemy.type)
					break
			var enemy_damage := cfg_int("enemy_damage", 0)
			if enemy_damage > 0:
				for tile in _tiles:
					var other = sim.enemy_at(tile)
					if other != null and other.id != enemy.id:
						sim.hurt_enemy(other, enemy_damage, enemy.pos, "beam")
			sim.enemy_attacked.emit(enemy, _tiles, "beam")
			enemy.start_attack_cooldown()
			_tiles = []
			return ACTED

		var dist := Hex.distance(enemy.pos, sim.player.pos)
		var min_range := cfg_int("min_range", 2)
		var max_range := cfg_int("max_range", 4)
		if enemy.can_attack() and dist >= min_range and dist <= max_range:
			var dir := Hex.line_dir(enemy.pos, sim.player.pos)
			if dir >= 0:
				_dir = dir
				_tiles = sim.ray(enemy.pos, dir, max_range)
				# Only commit if the shot can still reach: a beam that dies on a
				# wall two hexes short is a wasted telegraph.
				if _tiles.has(sim.player.pos):
					_charging = true
					enemy.facing = dir
					enemy.set_telegraph("beam", _tiles, {"from": enemy.pos, "dir": dir})
					return ACTED
				_tiles = []

		# Not lined up: shuffle sideways to find an axis instead of closing.
		if not cfg_bool("reposition", true) or not enemy.can_move():
			return PASS
		if dist < min_range or dist > max_range:
			return PASS
		var best_dir := -1
		var best_score := -1
		for move_dir in 6:
			var target := Hex.neighbor(enemy.pos, move_dir)
			if not sim.is_free_for_enemy(target):
				continue
			var d := Hex.distance(target, sim.player.pos)
			if d < min_range or d > max_range:
				continue
			var axis := Hex.line_dir(target, sim.player.pos)
			if axis < 0:
				continue
			var shot: Array = sim.ray(target, axis, max_range)
			if not shot.has(sim.player.pos):
				continue
			# Prefer the reposition that leaves it furthest from the player,
			# since the reload window is when it is vulnerable.
			if d > best_score:
				best_score = d
				best_dir = move_dir
		if best_dir < 0:
			return PASS
		enemy.move_to(Hex.neighbor(enemy.pos, best_dir), best_dir)
		return ACTED
