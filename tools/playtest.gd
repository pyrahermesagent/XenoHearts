extends SceneTree
## Headless balance probe: plays the game with a simple bot and reports what a
## real session actually produces.
##
##   godot --headless --path . -s res://tools/playtest.gd -- [seed] [ticks] [debug]
##
## A third argument (any value) dumps the bot's raw decision state for a few
## ticks, which is how you tell "the balance is wrong" apart from "the bot is
## stuck against a lake".
##
## Unit tests prove the rules are correct; this proves the *pacing* is. It
## answers the questions a spreadsheet cannot: how long until the first weapon,
## how often does the player die, does XP keep flowing, does anybody ever reach
## a dungeon. Every number it prints is a number a player would feel.
##
## The bot is deliberately unclever — it steers toward whatever is interesting
## nearby and turns to face what is attacking it — so its results are a floor,
## not a ceiling. If the bot has fun, a person will have more.

const DEFAULT_TICKS := 4000
const REPORT_EVERY := 500

## Set by the third CLI argument; prints a few ticks of raw decision state.
var _debug := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := int(args[0]) if args.size() > 0 else 20260818
	var ticks := int(args[1]) if args.size() > 1 else DEFAULT_TICKS
	_debug = args.size() > 2

	var sim := GameSim.new(seed_value)
	var stats := {
		"deaths": 0, "kills": 0, "chests": 0, "crystals": 0, "levels": 0,
		"secrets": 0, "gates": 0, "bosses": 0, "quests": 0, "dungeons": 0,
		"first_weapon_tick": -1, "first_dark_tick": -1, "first_dungeon_tick": -1,
		"first_kill_tick": -1, "damage_taken": 0,
	}
	sim.player_died.connect(func() -> void: stats["deaths"] += 1)
	sim.player_damaged.connect(func(amount: int, _from: Vector2i) -> void:
		stats["damage_taken"] += amount)
	sim.enemy_died.connect(func(_e: Enemy) -> void:
		stats["kills"] += 1
		if stats["first_kill_tick"] < 0:
			stats["first_kill_tick"] = sim.tick_count)
	sim.chest_opened.connect(func(_p: Vector2i, _i: String, _c: int) -> void:
		stats["chests"] += 1)
	sim.crystal_broken.connect(func(_a: String, _p: Vector2i) -> void: stats["crystals"] += 1)
	sim.leveled_up.connect(func(_l: int, _p: int) -> void: stats["levels"] += 1)
	sim.secret_revealed.connect(func(_p: Vector2i) -> void: stats["secrets"] += 1)
	sim.gate_opened.connect(func(_p: Vector2i) -> void: stats["gates"] += 1)
	sim.boss_defeated.connect(func(_d: String, _b: Boss) -> void: stats["bosses"] += 1)
	sim.dungeon_entered.connect(func(_d: String, _n: String) -> void:
		stats["dungeons"] += 1
		if stats["first_dungeon_tick"] < 0:
			stats["first_dungeon_tick"] = sim.tick_count)
	sim.quests.quest_completed.connect(func(_q: Dictionary) -> void: stats["quests"] += 1)

	print("=== XenoHeart playtest · seed %d · %d ticks (%.1f minutes of play) ==="
		% [seed_value, ticks, ticks * Balance.tick_seconds() / 60.0])

	for tick in ticks:
		var was := sim.player.pos
		_decide(sim)
		sim.step()
		if sim.player.pos != was:
			# The hex we came FROM, which the greedy walk refuses to step back
			# into. Recording the pre-decision position instead (the obvious
			# mistake) records the hex we are standing on, which can never be a
			# candidate, so the exclusion silently does nothing and the bot
			# ping-pongs against the first lake it meets.
			_previous = was
		_auto_equip(sim)
		_auto_craft(sim)
		if stats["first_weapon_tick"] < 0 and sim.player.weapon_id != "":
			stats["first_weapon_tick"] = sim.tick_count
		if stats["first_dark_tick"] < 0 and sim.world.is_dark(sim.player.pos):
			stats["first_dark_tick"] = sim.tick_count
		if sim.tick_count % REPORT_EVERY == 0:
			_progress_line(sim, stats)
		if _debug and sim.tick_count > 2000 and sim.tick_count < 2015:
			var ring: PackedStringArray = []
			for dir in 6:
				ring.append(T.tile_name(sim.world.get_tile(Hex.neighbor(sim.player.pos, dir))))
			print("   dbg t%d pos %s facing %d goal %s ring [%s]"
				% [sim.tick_count, str(sim.player.pos), sim.player.facing, str(_goal),
					", ".join(ring)])

	_report(sim, stats, ticks)
	quit(0)


## The bot's whole brain: face the nearest threat, else steer toward the nearest
## interesting tile, else keep walking into open ground.
func _decide(sim: GameSim) -> void:
	var best_dir := -1
	var best_score := -1.0

	# 1. Something adjacent is hitting us — hit it back.
	for enemy_id in sim.enemies:
		var enemy: Enemy = sim.enemies[enemy_id]
		if enemy.intangible:
			continue
		var dist := Hex.distance(enemy.pos, sim.player.pos)
		if dist > 3:
			continue
		var dir := Hex.step_dir_toward(sim.player.pos, enemy.pos)
		if dir < 0:
			continue
		# Only turn on it if we can actually reach or strike it. Without this
		# the bot happily faces a creature across a lake and walks into the
		# water for the rest of the session.
		var step := Hex.neighbor(sim.player.pos, dir)
		if step != enemy.pos and not T.is_walkable_tile(sim.world.get_tile(step)):
			continue
		var score := 100.0 - float(dist)
		if score > best_score:
			best_score = score
			best_dir = dir

	# 2. Otherwise walk at whatever is worth bumping.
	if best_dir < 0:
		for dir in 6:
			var target := Hex.neighbor(sim.player.pos, dir)
			var tile := sim.world.get_tile(target)
			var score := _tile_value(tile)
			if score <= 0.0:
				continue
			if score > best_score:
				best_score = score
				best_dir = dir

	# 3. Otherwise head for the current expedition goal, so the bot explores
	# instead of circling one clearing forever (which is exactly what a naive
	# "walk somewhere walkable" rule produces).
	if best_dir < 0:
		_goal_age += 1
		if _goal == Vector2i.MAX or Hex.distance(sim.player.pos, _goal) <= 2:
			_pick_goal(sim)
		elif _goal_age > GOAL_PATIENCE_TICKS:
			# Patience ran out: the route is not working (usually a lake). Strike
			# out somewhere else rather than re-deriving the same unreachable goal.
			_wander_goal(sim)
		# Greedy walk with a short memory: pick the walkable neighbour closest to
		# the goal that is not the hex we just came from. Without the memory a
		# single wall produces a permanent two-hex oscillation.
		var best_walk := -1
		var best_dist := 1 << 30
		for dir in 6:
			var target := Hex.neighbor(sim.player.pos, dir)
			if not T.is_walkable_tile(sim.world.get_tile(target)):
				continue
			if target == _previous and _stuck < 4:
				continue
			var d := Hex.distance(target, _goal)
			if d < best_dist:
				best_dist = d
				best_walk = dir
		if best_walk < 0:
			# Boxed in: accept backtracking and re-target next tick.
			_stuck += 1
			_pick_goal(sim)
			best_walk = Hex.rotated(sim.player.facing, 3)
		else:
			_stuck = 0
		best_dir = best_walk

	# Rotation is instant and unlimited between ticks, so turn ALL the way. The
	# first version of this bot turned one step per tick and, because it also
	# walks one hex per tick, spent entire sessions orbiting a six-hex ring —
	# a very good demonstration of why the game gives the player free rotation.
	if best_dir >= 0:
		var guard := 0
		while sim.player.facing != best_dir and guard < 6:
			guard += 1
			var diff := posmod(best_dir - sim.player.facing, 6)
			sim.rotate(1 if diff <= 3 else -1)


## Where the bot is currently headed. Picking a far goal and committing to it is
## what turns "wander" into "explore" — and exploring is the only way the deeper
## content ever gets exercised.
var _goal: Vector2i = Vector2i.MAX
var _goal_age := 0
var _previous: Vector2i = Vector2i.MAX
var _stuck := 0

## How long the bot chases one goal before admitting the route is not working.
const GOAL_PATIENCE_TICKS := 400


func _pick_goal(sim: GameSim) -> void:
	_goal_age = 0
	# Inside a dungeon, finish the dungeon: the nearest key, then the sigil.
	var site = sim.world.dungeon_at(sim.player.pos)
	if site != null and sim.world.is_inside_dungeon(sim.player.pos):
		var layout = sim.world.gen.dungeon_layout(site)
		if layout != null:
			var want_key: bool = sim.player.inventory.count(
				str(Balance.dungeons().get("key_item", "warden_key"))) < layout.keys_required
			var targets: Array = layout.key_positions if want_key else [layout.boss_sigil]
			var best: Vector2i = Vector2i.MAX
			var best_dist := 1 << 30
			for target: Vector2i in targets:
				var d := Hex.distance(sim.player.pos, target)
				if d < best_dist:
					best_dist = d
					best = target
			if best != Vector2i.MAX:
				_goal = best
				return

	# Otherwise head for whatever is worth a trip: the nearest dungeon door
	# first (that is the headline content), then an unbroken crystal.
	var reach := 400
	var nearest = null
	var nearest_dist := 1 << 30
	for candidate in sim.world.gen.dungeons_near_rect(sim.player.pos.x - reach,
			sim.player.pos.y - reach, reach * 2 + 1, reach * 2 + 1):
		var d := Hex.distance(sim.player.pos, candidate.entrance)
		if d < nearest_dist:
			nearest_dist = d
			nearest = candidate
	if nearest != null:
		_goal = nearest.entrance
		return
	for area in sim.world.active_dark_areas_near(sim.player.pos, 60):
		_goal = area.crystal_pos
		return
	_wander_goal(sim)


## Nothing notable in reach: strike out, biased outward, so successive goals
## march away from the spawn instead of milling around it.
func _wander_goal(sim: GameSim) -> void:
	_goal_age = 0
	var dir := Det.range_int(sim.world_seed, [sim.tick_count], Salt.AI_WANDER_DIR, 0, 5)
	var outward := Hex.step_dir_toward(Vector2i.ZERO, sim.player.pos)
	if outward >= 0 and Det.chance(sim.world_seed, [sim.tick_count], Salt.AI_WANDER, 0.6):
		dir = outward
	_goal = sim.player.pos + Hex.DIRS[dir] * 80


func _tile_value(tile: int) -> float:
	match tile:
		T.Tile.CHEST, T.Tile.DUNGEON_CHEST:
			return 90.0
		T.Tile.CRYSTAL:
			return 85.0
		T.Tile.KEY_PEDESTAL, T.Tile.RELIC_PEDESTAL, T.Tile.SHRINE:
			return 80.0
		T.Tile.BOSS_GATE, T.Tile.SECRET_WALL:
			return 70.0
		T.Tile.DUNGEON_GATEWAY:
			return 60.0
		_:
			if T.gather_item(tile) != "":
				return 40.0
			return 0.0


## Equip the best thing owned, the way a player would while paused.
func _auto_equip(sim: GameSim) -> void:
	var best_weapon := sim.player.weapon_id
	var best_dps := 0.0
	if best_weapon != "":
		var w: Dictionary = Balance.weapons()[best_weapon]
		best_dps = float(w.get("damage", 1)) / float(maxi(1, int(w.get("period_ticks", 1))))
	for id: String in Balance.weapons():
		if sim.player.inventory.count(id) <= 0:
			continue
		var stats: Dictionary = Balance.weapons()[id]
		var dps := float(stats.get("damage", 1)) / float(maxi(1, int(stats.get("period_ticks", 1))))
		if dps > best_dps:
			best_dps = dps
			best_weapon = id
	if best_weapon != sim.player.weapon_id:
		sim.player.equip(best_weapon)

	var best_armor := sim.player.armor_id
	var best_hp := 0
	if best_armor != "":
		best_hp = int(Balance.armors()[best_armor].get("bonus_hp", 0))
	for id: String in Balance.armors():
		if sim.player.inventory.count(id) <= 0:
			continue
		var hp := int(Balance.armors()[id].get("bonus_hp", 0))
		if hp > best_hp:
			best_hp = hp
			best_armor = id
	if best_armor != sim.player.armor_id:
		sim.player.equip(best_armor)

	if sim.player.trinket_id == "":
		for id: String in Balance.uniques():
			if sim.player.inventory.count(id) > 0:
				sim.player.equip(id)
				break

	# Spend talent points as they arrive, round-robin, like an eager player.
	var tracks := Talents.track_ids()
	for i in tracks.size():
		var track: String = tracks[(sim.tick_count + i) % tracks.size()]
		if sim.player.progression.buy_rank(track):
			break


## Craft the most valuable thing currently affordable.
##
## Gear first, always. Intermediates (charcoal, rope) are only made when the
## player is clearly swimming in the input — a greedy "craft whatever is
## affordable" policy converts every stick of wood into charcoal and never saves
## the fifteen a first sword costs, which looks exactly like a broken economy.
func _auto_craft(sim: GameSim) -> void:
	if sim.tick_count % 10 != 0:
		return
	var best := ""
	var best_score := -1
	for id: String in Crafting.craftable_items():
		if not Crafting.can_craft(id, sim.player.inventory):
			continue
		var kind := Balance.item_kind(id)
		var score := Crafting.tier_of(id) * 10
		if kind == "weapon" or kind == "armor":
			# Never re-craft gear we already own something better than.
			if sim.player.inventory.count(id) > 0:
				continue
			score += 500
		elif kind == "material":
			if not _has_surplus(sim, id):
				continue
			score += 100
		elif kind == "tool":
			if sim.player.inventory.count(id) > 0:
				continue
			score += 300
		else:
			if sim.player.inventory.count(id) >= 3:
				continue
			score += 200
		if score > best_score:
			best_score = score
			best = id
	if best != "":
		sim.craft(best)


## True when every ingredient of `id` is stocked several times over.
func _has_surplus(sim: GameSim, id: String) -> bool:
	for ingredient: String in Crafting.recipe_for(id):
		if sim.player.inventory.count(ingredient) < int(Crafting.recipe_for(id)[ingredient]) * 4:
			return false
	return true


func _progress_line(sim: GameSim, stats: Dictionary) -> void:
	print("  t%5d  L%-2d  hp %d/%-2d  %-16s %-16s  xp %3d%%  dist %4d  dark %d  items %d"
		% [sim.tick_count, sim.player.progression.level, sim.player.hp, sim.player.max_hp(),
			sim.player.weapon_id if sim.player.weapon_id != "" else "(bare hands)",
			sim.player.armor_id if sim.player.armor_id != "" else "(no armor)",
			int(sim.player.progression.level_fraction() * 100.0),
			Hex.distance(sim.player.pos, Vector2i.ZERO),
			sim.world.dark_tier_at(sim.player.pos),
			sim.player.inventory.all_items().size()])


func _report(sim: GameSim, stats: Dictionary, ticks: int) -> void:
	var minutes := ticks * Balance.tick_seconds() / 60.0
	print("\n--- result after %.1f minutes ---" % minutes)
	print("  level %d (%d level-ups), %d talent points unspent"
		% [sim.player.progression.level, stats["levels"], sim.player.progression.points])
	print("  weapon %s · armor %s · trinket %s"
		% [sim.player.weapon_id if sim.player.weapon_id != "" else "none",
			sim.player.armor_id if sim.player.armor_id != "" else "none",
			sim.player.trinket_id if sim.player.trinket_id != "" else "none"])
	print("  kills %d · chests %d · crystals %d · quests %d"
		% [stats["kills"], stats["chests"], stats["crystals"], stats["quests"]])
	print("  dungeons entered %d · secrets %d · gates %d · bosses %d"
		% [stats["dungeons"], stats["secrets"], stats["gates"], stats["bosses"]])
	print("  deaths %d · damage taken %d · travelled %d tiles from spawn"
		% [stats["deaths"], stats["damage_taken"], Hex.distance(sim.player.pos, Vector2i.ZERO)])
	print("  first weapon at tick %s · first darkness %s · first kill %s · first dungeon %s"
		% [_tick_text(stats["first_weapon_tick"]), _tick_text(stats["first_dark_tick"]),
			_tick_text(stats["first_kill_tick"]), _tick_text(stats["first_dungeon_tick"])])

	var items := sim.player.inventory.all_items()
	var ids: Array = items.keys()
	ids.sort()
	var parts: PackedStringArray = []
	for id in ids:
		parts.append("%s x%d" % [id, items[id]])
	print("  inventory (%d kinds): %s" % [ids.size(), ", ".join(parts)])

	var spent: PackedStringArray = []
	for track in Talents.track_ids():
		spent.append("%s %d" % [track, sim.player.progression.ranks_in(track)])
	print("  talents: %s" % " · ".join(spent))


func _tick_text(tick: int) -> String:
	if tick < 0:
		return "never"
	return "%d (%.0fs)" % [tick, tick * Balance.tick_seconds()]
