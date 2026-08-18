class_name Support
## Passive defence, auras and death effects for the [EnemyAbility] pipeline.
##
## Everything here returns PASS from [method EnemyAbility.plan] (or has no plan
## at all) so the movement and attack components after it still take their turn:
## a shielded creature must still walk and bite.


## Directional armour. Total frontal immunity rather than a percentage, because
## with three inputs the player needs an unambiguous signal — "my hits do
## literally nothing from here" is learned in exactly one tick.
class ArmorArc:
	extends EnemyAbility

	func modify_damage(enemy, amount: int, from_pos: Vector2i) -> int:
		if from_pos == enemy.pos:
			return amount  # unattributed damage (bursts, hazards) is unblockable
		var dir_to_attacker := Hex.step_dir_toward(enemy.pos, from_pos)
		if dir_to_attacker < 0:
			return amount
		var delta := Hex.arc_delta(dir_to_attacker, enemy.facing)
		if delta <= cfg_int("front_arc", 1):
			return int(amount * cfg_float("front_multiplier", 0.0))
		if delta == 3:
			return int(round(amount * cfg_float("back_multiplier", 2.0)))
		return int(amount * cfg_float("side_multiplier", 1.0))


## Flat-reduce incoming damage on nearby allies. The tethers are drawn, so the
## player always knows who is protected and which way the shepherd is — the
## whole read is "follow the threads upstream".
class AuraShield:
	extends EnemyAbility

	func plan(enemy, sim) -> int:
		var radius := cfg_int("radius", 3)
		var max_targets := cfg_int("max_targets", 4)
		var flat := cfg_int("flat", 2)
		var duration := cfg_int("duration_ticks", 2)
		var shields_self := cfg_bool("shields_self", false)

		var candidates: Array = []
		for other_id in sim.enemies:
			var other = sim.enemies[other_id]
			if other.dying:
				continue
			if other.id == enemy.id and not shields_self:
				continue
			var d := Hex.distance(other.pos, enemy.pos)
			if d <= radius:
				candidates.append([d, other.id])
		candidates.sort_custom(func(a, b) -> bool:
			if a[0] != b[0]:
				return a[0] < b[0]
			return a[1] < b[1])

		var tiles: Array = []
		for i in mini(max_targets, candidates.size()):
			var other = sim.enemies[candidates[i][1]]
			other.shield_flat = flat
			other.shield_until_tick = sim.tick_count + duration
			tiles.append(other.pos)
		enemy.set_telegraph("tether", tiles, {"from": enemy.pos})
		return PASS

	func on_death(enemy, sim) -> void:
		# The tethers snap the instant the shepherd dies.
		var radius := cfg_int("radius", 3)
		for other_id in sim.enemies:
			var other = sim.enemies[other_id]
			if Hex.distance(other.pos, enemy.pos) <= radius:
				other.shield_until_tick = -1
				other.shield_flat = 0


## Detonate on death. Chain reactions between bloats are intended: popping one
## inside a pack turns its corpse into a grenade.
class DeathBurst:
	extends EnemyAbility

	func on_death(enemy, sim) -> void:
		var radius := cfg_int("radius", 1)
		var player_damage := cfg_int("player_damage", 2)
		if player_damage > 0 and Hex.distance(sim.player.pos, enemy.pos) <= radius:
			sim.damage_player(player_damage, enemy.pos, null, "burst:" + enemy.type)
		var enemy_damage := cfg_int("enemy_damage", 2)
		if enemy_damage > 0:
			for other_id in sim.enemies.keys():
				if not sim.enemies.has(other_id):
					continue
				var other = sim.enemies[other_id]
				if other.id == enemy.id or other.dying:
					continue
				if Hex.distance(other.pos, enemy.pos) <= radius:
					# from_pos == the victim's own hex: a burst ignores armour arcs.
					sim.hurt_enemy(other, enemy_damage, other.pos, "burst")
		sim.effect_burst.emit(enemy.pos, radius, cfg_string("fx", "rot"))


## Split into smaller, faster copies. Generation-capped so a splitter can never
## become an infinite spawner, and the children arrive with a grace tick so a
## kill never converts instantly into two free hits.
class SplitOnDeath:
	extends EnemyAbility

	func on_death(enemy, sim) -> void:
		if enemy.generation >= cfg_int("max_generation", 1):
			return
		var count := cfg_int("count", 2)
		var spots: Array = sim.free_hexes_around(enemy.pos, 1, count,
			[enemy.pos.x, enemy.pos.y, sim.tick_count])
		var hard_cap := int(Balance.spawning().get("hard_cap_global", 28))
		for spot in spots:
			if sim.enemies.size() >= hard_cap:
				return
			var ctx: Dictionary = enemy.ctx.duplicate()
			ctx["generation"] = enemy.generation + 1
			var child = sim.spawn_at(enemy.type, spot, ctx)
			if child != null:
				child.spawn_grace = cfg_int("spawn_grace_ticks", 1)
