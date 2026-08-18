class_name Combat
## Attack geometry and the player's swing resolution.
##
## "Your facing is your sword": every tick the player automatically strikes the
## hexes their weapon's pattern covers. Keeping the geometry here (rather than
## inside [GameSim]) means the enemy telegraphs, the boss and the tests all
## describe attacks with exactly the same function.


## The hexes covered by an attack pattern from `pos` facing `facing`.
##
## `world` is only needed by patterns that stop at terrain (`bolt4`); passing
## null makes those behave as an unobstructed ray, which is what the pure
## geometry tests want.
static func attack_tiles(pos: Vector2i, facing: int, pattern: String,
		world: HexWorld = null) -> Array:
	match pattern:
		"line2":
			var ahead := Hex.neighbor(pos, facing)
			return [ahead, Hex.neighbor(ahead, facing)]
		"line3":
			var a := Hex.neighbor(pos, facing)
			var b := Hex.neighbor(a, facing)
			return [a, b, Hex.neighbor(b, facing)]
		"arc3":
			return [
				Hex.neighbor(pos, Hex.rotated(facing, -1)),
				Hex.neighbor(pos, facing),
				Hex.neighbor(pos, Hex.rotated(facing, 1)),
			]
		"arc5":
			return [
				Hex.neighbor(pos, Hex.rotated(facing, -2)),
				Hex.neighbor(pos, Hex.rotated(facing, -1)),
				Hex.neighbor(pos, facing),
				Hex.neighbor(pos, Hex.rotated(facing, 1)),
				Hex.neighbor(pos, Hex.rotated(facing, 2)),
			]
		"flank2":
			# Deliberately NOT the hex ahead: this weapon says "walk past the
			# thing", which is the one pattern rotating in place cannot help.
			return [
				Hex.neighbor(pos, Hex.rotated(facing, -1)),
				Hex.neighbor(pos, Hex.rotated(facing, 1)),
			]
		"bolt4":
			var out: Array = []
			var p := pos
			for _i in 4:
				p = Hex.neighbor(p, facing)
				out.append(p)
				# The bolt stops INSIDE the blocker's hex, so it still hits a
				# creature standing in front of a wall but never shoots through.
				if world != null and not T.is_walkable_tile(world.get_tile(p)):
					break
			return out
		"all6", "spin6":
			var all: Array = []
			for dir in 6:
				all.append(Hex.neighbor(pos, dir))
			return all
		_:
			return [Hex.neighbor(pos, facing)]


## Hexes a straight projectile leaving `from` along `dir` passes through.
## Stops BEFORE a non-walkable tile and ON the first hex holding a creature or
## the player (that hex is included).
static func ray(world: HexWorld, from: Vector2i, dir: int, length: int,
		occupied: Callable = Callable()) -> Array:
	var out: Array = []
	var p := from
	for _i in length:
		p = Hex.neighbor(p, dir)
		if not T.is_walkable_tile(world.get_tile(p)):
			return out
		out.append(p)
		if occupied.is_valid() and bool(occupied.call(p)):
			return out
	return out


## Resolves the player's automatic swing for this tick.
static func player_attack(sim) -> void:
	var player: PlayerState = sim.player
	var stats := player.weapon_stats()
	var pattern := str(stats.get("pattern", "line1"))
	var flags := Balance.pattern_flags(pattern)

	# A spin weapon pays you for pressing your only buttons: it holds the swing
	# (cooldown untouched) until you rotate, so one rotation always buys one hit.
	if bool(flags.get("requires_rotation", false)) and not player.rotated_since_attack:
		return
	if not player.try_attack():
		return

	var tiles := attack_tiles(player.pos, player.facing, pattern, sim.world)
	var mods := player.combat_mods()
	var base_damage := player.attack_damage()
	var single_target := bool(flags.get("single_target", false))

	var landed := _strike(sim, tiles, base_damage, single_target, mods)

	# Backswing: the hex behind you, for a fraction of the damage.
	var backswing := int(mods.get("backswing_permille", 0))
	if backswing > 0:
		var behind := [Hex.neighbor(player.pos, Hex.rotated(player.facing, 3))]
		var back_damage := maxi(1, base_damage * backswing / 1000)
		if _strike(sim, behind, back_damage, false, mods):
			landed = true
			tiles = tiles + behind

	if landed:
		player.rotated_since_attack = false
		player.note_landed_swing()
		sim.player_attacked.emit(tiles, player.weapon_id)


## Applies `damage` to everything hittable in `tiles`. Returns true if anything
## was struck. A creature is hit at most once per swing even when a pattern
## covers several of the hexes its body occupies.
static func _strike(sim, tiles: Array, damage: int, single_target: bool,
		mods: Dictionary) -> bool:
	var seen: Dictionary = {}
	var landed := false
	for tile: Vector2i in tiles:
		if sim.boss_fight != null and sim.boss_fight.blocks(tile):
			if sim.boss_fight.apply_player_attack(tile, damage, sim.player.pos):
				landed = true
				if single_target:
					return true
			continue
		var enemy = sim.enemy_at(tile)
		if enemy == null or enemy.intangible or seen.has(enemy.id):
			continue
		seen[enemy.id] = true
		var final := damage
		# Executioner: finish what is already dying.
		var threshold := int(mods.get("execute_threshold_permille", 0))
		if threshold > 0 and enemy.hp_fraction() * 1000.0 <= float(threshold):
			final = final * maxi(1000, int(mods.get("execute_permille", 1000))) / 1000
		# Rhythm: every Nth connecting swing hits harder.
		if sim.player.rhythm_ready(mods):
			final = final * maxi(1000, int(mods.get("rhythm_permille", 1000))) / 1000
		sim.hurt_enemy(enemy, final, sim.player.pos, "player")
		landed = true
		if single_target:
			return true
	return landed
