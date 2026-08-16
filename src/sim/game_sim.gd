class_name GameSim
extends RefCounted
## The complete headless game simulation.
##
## GameSim owns the world, the player, quests and enemies, and advances the
## whole game exactly one tick per [method step] call. It has no scene-tree
## or rendering dependencies, which keeps it unit-testable and lets the UI
## layer stay a thin observer of its signals.
##
## Tick order: player move/bump -> player auto-attack -> enemy AI ->
## spawning -> regen -> autosave bookkeeping.

const SALT_CHEST_LOOT := 501

signal ticked()
signal player_moved(from: Vector2i, to: Vector2i)
signal player_blocked(target: Vector2i)
signal player_rotated(facing: int)
signal player_attacked(tiles: Array, weapon_id: String)
signal player_damaged(amount: int, from_pos: Vector2i)
signal player_died()
signal player_respawned()
signal item_gained(item_id: String, count: int, source: String)
signal chest_opened(pos: Vector2i, item_id: String, count: int)
signal crystal_broken(area_id: String, pos: Vector2i)
signal trade_offered(villager_id: String, trade: Dictionary)
signal villager_talked(villager_id: String, kind: String, data: Dictionary)
signal enemy_spawned(enemy: Enemy)
signal enemy_hit(enemy: Enemy, damage: int)
signal enemy_died(enemy: Enemy)
signal enemy_despawned(enemy: Enemy)
signal save_requested(reason: String)

var world_seed: int
var world: HexWorld
var player: PlayerState
var quests: QuestLog
## id -> Enemy
var enemies: Dictionary = {}
var tick_count: int = 0

## Enemy behavior RNG. Seeded from the world seed for reproducible sessions;
## not persisted, because enemies themselves are transient.
var rng := RandomNumberGenerator.new()

## Debug/benchmark switch: the player ignores damage (used by ?perftest=1).
var god_mode := false

var _next_enemy_id: int = 1
var _enemy_positions: Dictionary = {}


func _init(seed_value: int) -> void:
	world_seed = seed_value
	world = HexWorld.new(seed_value)
	player = PlayerState.new()
	player.respawn()
	quests = QuestLog.new()
	rng.seed = seed_value


# --- Player input ------------------------------------------------------------

## Rotation is instant and unlimited between ticks.
func rotate(steps: int) -> void:
	player.facing = Hex.rotated(player.facing, steps)
	player_rotated.emit(player.facing)


# --- Main tick ---------------------------------------------------------------

func step() -> void:
	tick_count += 1
	_player_advance()
	_player_attack()
	_enemies_act()
	_update_spawning()
	player.tick_regen()
	if tick_count % Balance.autosave_every_ticks() == 0:
		save_requested.emit("autosave")
	ticked.emit()


# --- Player movement & interaction -------------------------------------------

func _player_advance() -> void:
	var target := Hex.neighbor(player.pos, player.facing)

	if _enemy_positions.has(target):
		player_blocked.emit(target)
		return

	var villager_id := world.villager_at(target)
	if villager_id != "":
		_interact_villager(villager_id)
		player_blocked.emit(target)
		return

	var tile := world.get_tile(target)
	match tile:
		T.Tile.GRASS, T.Tile.PATH:
			var from := player.pos
			player.pos = target
			player_moved.emit(from, target)
		T.Tile.TREE:
			_gather(target, "wood", int(Balance.world().get("tree_yield", 3)), "tree")
			player_blocked.emit(target)
		T.Tile.ORE:
			_gather(target, "rare_ore", int(Balance.world().get("ore_yield", 3)), "ore")
			player_blocked.emit(target)
		T.Tile.CHEST:
			_open_chest(target)
			player_blocked.emit(target)
		T.Tile.CRYSTAL:
			_break_crystal(target)
			player_blocked.emit(target)
		_:
			player_blocked.emit(target)


func _gather(pos: Vector2i, item_id: String, full_yield: int, source: String) -> void:
	player.inventory.add(item_id, 1)
	item_gained.emit(item_id, 1, source)
	var remaining := world.remaining_yield(pos, full_yield) - 1
	if remaining <= 0:
		world.clear_remaining_yield(pos)
		world.set_tile(pos, T.Tile.GRASS)
	else:
		world.set_remaining_yield(pos, remaining)


func _open_chest(pos: Vector2i) -> void:
	# Chest contents are sealed at world creation (seed + position), so
	# re-rolling by reloading is impossible.
	var loot_table := Balance.chest_loot()
	if loot_table.is_empty():
		world.set_tile(pos, T.Tile.GRASS)
		return
	var weights: Array = []
	for entry in loot_table:
		weights.append(entry.get("weight", 1))
	var entry: Dictionary = loot_table[
		Det.weighted_index(world_seed, [pos.x, pos.y], SALT_CHEST_LOOT, weights)]
	var item_id := str(entry.get("item", "wood"))
	var count := int(entry.get("count", 1))
	world.set_tile(pos, T.Tile.GRASS)
	player.inventory.add(item_id, count)
	chest_opened.emit(pos, item_id, count)
	item_gained.emit(item_id, count, "chest")


func _break_crystal(pos: Vector2i) -> void:
	var area_id := world.break_crystal(pos)
	if area_id == "":
		return
	player.inventory.add("darkness_crystal", 1)
	item_gained.emit("darkness_crystal", 1, "crystal")
	crystal_broken.emit(area_id, pos)
	# The darkness collapses with its crystal: creatures born from it vanish.
	for enemy_id in enemies.keys():
		var enemy: Enemy = enemies[enemy_id]
		if enemy.home_area_id == area_id:
			_remove_enemy(enemy, false)


func _interact_villager(villager_id: String) -> void:
	if quests.is_completed(villager_id):
		villager_talked.emit(villager_id, "quest_done", {})
		return
	if quests.is_active(villager_id):
		var quest: Dictionary = quests.active[villager_id]
		if quests.is_ready(villager_id, player.inventory):
			var reward := quests.turn_in(villager_id, player.inventory)
			for item_id in reward:
				item_gained.emit(str(item_id), int(reward[item_id]), "quest")
			villager_talked.emit(villager_id, "quest_turned_in", {"quest": quest, "reward": reward})
		else:
			villager_talked.emit(villager_id, "quest_progress", {"quest": quest})
		return

	var offer := Offers.resolve(world_seed, villager_id)
	match offer["type"]:
		Offers.OFFER_QUEST:
			var quest: Dictionary = offer["quest"]
			if quest.is_empty():
				villager_talked.emit(villager_id, "idle", {})
				return
			quests.start(quest)
			villager_talked.emit(villager_id, "quest_started", {"quest": quest})
		Offers.OFFER_TRADE:
			trade_offered.emit(villager_id, offer["trade"])
		_:
			villager_talked.emit(villager_id, "idle", {})


## Called by the UI when the player accepts an offered trade.
func execute_trade(villager_id: String, trade: Dictionary) -> bool:
	if not player.inventory.consume_all(trade.get("give", {})):
		return false
	var goods: Dictionary = trade.get("get", {})
	player.inventory.add_all(goods)
	for item_id in goods:
		item_gained.emit(str(item_id), int(goods[item_id]), "trade")
	return true


func craft(item_id: String) -> bool:
	if not Crafting.craft(item_id, player.inventory):
		return false
	item_gained.emit(item_id, 1, "craft")
	return true


# --- Combat ------------------------------------------------------------------

## The hexes covered by an attack pattern from `pos` facing `facing`.
static func attack_tiles(pos: Vector2i, facing: int, pattern: String) -> Array:
	match pattern:
		"line2":
			var ahead := Hex.neighbor(pos, facing)
			return [ahead, Hex.neighbor(ahead, facing)]
		"arc3":
			return [
				Hex.neighbor(pos, Hex.rotated(facing, -1)),
				Hex.neighbor(pos, facing),
				Hex.neighbor(pos, Hex.rotated(facing, 1)),
			]
		"all6":
			var out: Array = []
			for dir in 6:
				out.append(Hex.neighbor(pos, dir))
			return out
		_:
			return [Hex.neighbor(pos, facing)]


func _player_attack() -> void:
	if not player.try_attack():
		return
	var stats := player.weapon_stats()
	var tiles := attack_tiles(player.pos, player.facing, str(stats.get("pattern", "line1")))
	var damage := int(stats.get("damage", 1))
	var hit_any := false
	for enemy_id in enemies.keys():
		var enemy: Enemy = enemies[enemy_id]
		if enemy.pos in tiles:
			hit_any = true
			enemy_hit.emit(enemy, damage)
			if enemy.take_damage(damage):
				_kill_enemy(enemy)
	# Only show a swing when it connects — a constant idle swing every tick
	# would be pure noise.
	if hit_any:
		player_attacked.emit(tiles, player.weapon_id)


func damage_player(amount: int, attacker: Enemy) -> void:
	if god_mode:
		return
	player.take_damage(amount)
	player_damaged.emit(amount, attacker.pos)
	if player.hp <= 0:
		player_died.emit()
		player.respawn()
		# Chasers that followed the player home would otherwise camp the
		# spawn hex — where no weapon pattern can reach them (patterns only
		# cover neighbors, never the player's own tile).
		var safe_radius := int(Balance.world().get("spawn_safe_radius", 3))
		for enemy_id in enemies.keys():
			var enemy: Enemy = enemies[enemy_id]
			if Hex.distance(enemy.pos, player.pos) <= safe_radius:
				_remove_enemy(enemy, false)
		player_respawned.emit()


func _kill_enemy(enemy: Enemy) -> void:
	quests.record_kill(enemy.type)
	_remove_enemy(enemy, true)


func _remove_enemy(enemy: Enemy, died: bool) -> void:
	enemies.erase(enemy.id)
	if _enemy_positions.get(enemy.pos) == enemy.id:
		_enemy_positions.erase(enemy.pos)
	if died:
		enemy_died.emit(enemy)
	else:
		enemy_despawned.emit(enemy)


# --- Enemy AI ----------------------------------------------------------------

func _enemies_act() -> void:
	var ids := enemies.keys()
	ids.sort()
	for enemy_id in ids:
		if not enemies.has(enemy_id):
			continue
		var enemy: Enemy = enemies[enemy_id]
		var before := enemy.pos
		enemy.step(self)
		# Keep the occupancy map exact while later enemies take their turn,
		# otherwise two enemies could step onto the same hex in one tick.
		if enemy.pos != before:
			if _enemy_positions.get(before) == enemy_id:
				_enemy_positions.erase(before)
			_enemy_positions[enemy.pos] = enemy_id


func enemy_at(pos: Vector2i) -> Enemy:
	var enemy_id: Variant = _enemy_positions.get(pos)
	return enemies.get(enemy_id) if enemy_id != null else null


func is_free_for_enemy(pos: Vector2i) -> bool:
	if pos == player.pos or _enemy_positions.has(pos):
		return false
	return T.is_walkable_tile(world.get_tile(pos)) and world.villager_at(pos) == ""


func _rebuild_enemy_positions() -> void:
	_enemy_positions.clear()
	for enemy_id in enemies:
		_enemy_positions[enemies[enemy_id].pos] = enemy_id


# --- Spawning ----------------------------------------------------------------

func _update_spawning() -> void:
	var cfg := Balance.spawning()
	var despawn_distance := int(cfg.get("despawn_distance", 24))
	for enemy_id in enemies.keys():
		var enemy: Enemy = enemies[enemy_id]
		if Hex.distance(enemy.pos, player.pos) > despawn_distance:
			_remove_enemy(enemy, false)
	_rebuild_enemy_positions()

	if enemies.size() >= int(cfg.get("max_enemies_global", 20)):
		return
	if rng.randf() >= float(cfg.get("spawn_chance_per_tick", 0.35)):
		return

	var min_dist := int(cfg.get("spawn_min_distance_from_player", 3))
	var max_dist := int(cfg.get("spawn_max_distance_from_player", 8))
	var max_per_area := int(cfg.get("max_enemies_per_area", 8))

	for _attempt in 6:
		var dq := rng.randi_range(-max_dist, max_dist)
		var dr := rng.randi_range(-max_dist, max_dist)
		var pos := player.pos + Vector2i(dq, dr)
		var dist := Hex.distance(pos, player.pos)
		if dist < min_dist or dist > max_dist:
			continue
		if not is_free_for_enemy(pos):
			continue
		var area := _active_area_containing(pos)
		if area == null:
			continue
		if _area_enemy_count(area.id) >= max_per_area:
			continue
		_spawn_enemy(pos, area.id)
		return


func _active_area_containing(pos: Vector2i) -> WorldGen.DarkArea:
	for area in world.active_dark_areas_near(pos):
		if area.contains(pos):
			return area
	return null


func _area_enemy_count(area_id: String) -> int:
	var count := 0
	for enemy_id in enemies:
		if enemies[enemy_id].home_area_id == area_id:
			count += 1
	return count


func _spawn_enemy(pos: Vector2i, area_id: String) -> Enemy:
	var weights: Dictionary = Balance.spawning().get("enemy_weights", {"zombie": 1})
	var types := weights.keys()
	types.sort()
	var weight_values: Array = []
	for type in types:
		weight_values.append(weights[type])
	var roll := rng.randf() * _sum(weight_values)
	var chosen: String = types[0]
	var acc := 0.0
	for i in types.size():
		acc += float(weight_values[i])
		if roll < acc:
			chosen = types[i]
			break
	var enemy := Enemy.new(_next_enemy_id, chosen, pos, area_id)
	_next_enemy_id += 1
	enemies[enemy.id] = enemy
	_enemy_positions[pos] = enemy.id
	enemy_spawned.emit(enemy)
	return enemy


## Test/debug helper: force-spawn a specific enemy at a position.
func debug_spawn(type: String, pos: Vector2i, area_id: String = "debug") -> Enemy:
	var enemy := Enemy.new(_next_enemy_id, type, pos, area_id)
	_next_enemy_id += 1
	enemies[enemy.id] = enemy
	_enemy_positions[pos] = enemy.id
	enemy_spawned.emit(enemy)
	return enemy


static func _sum(values: Array) -> float:
	var total := 0.0
	for v in values:
		total += float(v)
	return total
