class_name Interactions
## Everything that happens when the hero walks into something.
##
## The hero moves forward one hex every tick, automatically, and *bumping* is
## the game's only verb: it is how you chop, mine, open, unlock, trade, accept a
## quest and break a crystal. Concentrating every outcome here means this file is
## the only writer of `player.pos`, and adding an interactive tile is one match
## arm plus its entry in the tile table.


## Advances the player one hex, or resolves whatever is in the way.
static func advance_player(sim) -> void:
	var player: PlayerState = sim.player
	var target := Hex.neighbor(player.pos, player.facing)

	if sim.boss_fight != null and sim.boss_fight.blocks(target):
		sim.player_blocked.emit(target)
		return

	if sim.enemy_at(target) != null:
		sim.player_blocked.emit(target)
		return

	var villager_id: String = sim.world.villager_at(target)
	if villager_id != "":
		sim.interact_villager(villager_id)
		sim.player_blocked.emit(target)
		return

	var tile: int = sim.world.get_tile(target)

	if T.is_walkable_tile(tile) or _can_walk_specially(player, tile):
		_step_onto(sim, target, tile)
		return

	var gather_item := T.gather_item(tile)
	if gather_item != "":
		_gather(sim, target, tile, gather_item)
		sim.player_blocked.emit(target)
		return

	match tile:
		T.Tile.CHEST:
			_open_chest(sim, target)
		T.Tile.DUNGEON_CHEST:
			_open_dungeon_chest(sim, target)
		T.Tile.CRYSTAL:
			sim.break_crystal(target)
		T.Tile.SECRET_WALL:
			_bump_secret_wall(sim, target)
		T.Tile.KEY_PEDESTAL:
			_take_key(sim, target)
		T.Tile.BOSS_GATE:
			_unlock_gate(sim, target)
		T.Tile.BOSS_SIGIL:
			sim.awaken_boss(target)
		T.Tile.RELIC_PEDESTAL:
			_claim_relic(sim, target)
		T.Tile.SHRINE:
			_use_shrine(sim, target)
		_:
			pass
	sim.player_blocked.emit(target)


## Trinkets can grant passage over tiles nobody else can cross.
static func _can_walk_specially(player: PlayerState, tile: int) -> bool:
	var extra := player.extra_walkable()
	if extra.is_empty():
		return false
	return extra.has(T.tile_name(tile))


static func _step_onto(sim, target: Vector2i, tile: int) -> void:
	var player: PlayerState = sim.player
	var from := player.pos
	player.pos = target
	sim.player_moved.emit(from, target)

	if T.is_hazard(tile):
		var damage := T.hazard_damage(tile)
		if damage > 0:
			sim.damage_player(damage, target, null, "hazard")
		var retract := T.hazard_retract_ticks(tile)
		if retract > 0:
			sim.world.set_tile(target, T.Tile.DUNGEON_FLOOR)
			sim.schedule_tile_restore(target, tile, retract)

	if tile == T.Tile.DUNGEON_GATEWAY:
		sim.note_dungeon_gateway(target)


static func _gather(sim, pos: Vector2i, tile: int, item_id: String) -> void:
	var player: PlayerState = sim.player
	var bonus: int = player.gather_bonus(item_id)
	var amount := 1 + bonus
	player.inventory.add(item_id, amount)
	sim.item_gained.emit(item_id, amount, T.tile_name(tile).to_lower())
	sim.award_xp_for_gather(pos, tile, item_id)

	var remaining: int = sim.world.remaining_yield(pos, T.gather_yield(tile)) - 1
	if remaining <= 0:
		sim.world.clear_remaining_yield(pos)
		sim.world.set_tile(pos, sim.world.ground_under(pos))
	else:
		sim.world.set_remaining_yield(pos, remaining)


static func _open_chest(sim, pos: Vector2i) -> void:
	var table: String = DarkTier.chest_loot_table(sim.world.dark_tier_at(pos))
	sim.open_container(pos, table, Salt.CHEST_LOOT, "chest")


static func _open_dungeon_chest(sim, pos: Vector2i) -> void:
	var site = sim.world.dungeon_at(pos)
	var tier: int = 1 if site == null else site.tier
	var secret: bool = sim.world.is_in_secret_room(pos)
	var table := "dungeon_secret_t%d" % tier if secret else "dungeon_chest_t%d" % tier
	var salt := Salt.SECRET_LOOT if secret else Salt.DUNGEON_CHEST_LOOT
	sim.open_container(pos, table, salt, "dungeon_secret" if secret else "dungeon_chest")


## Secret walls look exactly like ordinary walls until they give.
static func _bump_secret_wall(sim, pos: Vector2i) -> void:
	var cfg := Balance.dungeons()
	var needed := int(cfg.get("secret_wall_bumps", 3))
	var override: int = sim.player.tool_flag("secret_bump_override")
	if override > 0:
		needed = mini(needed, override)
	var hits: int = sim.world.remaining_yield(pos, needed) - 1
	if hits <= 0:
		sim.world.clear_remaining_yield(pos)
		sim.world.set_tile(pos, T.Tile.ROOM_FLOOR)
		sim.secret_revealed.emit(pos)
		sim.award_discovery("secret", "%d_%d" % [pos.x, pos.y])
	else:
		sim.world.set_remaining_yield(pos, hits)
		if needed - hits >= int(cfg.get("secret_hint_after_bumps", 2)):
			sim.secret_hinted.emit(pos)


static func _take_key(sim, pos: Vector2i) -> void:
	var key_id := str(Balance.dungeons().get("key_item", "warden_key"))
	sim.world.set_tile(pos, T.Tile.ROOM_FLOOR)
	sim.grant_item(key_id, 1, "pedestal")


static func _unlock_gate(sim, pos: Vector2i) -> void:
	var key_id := str(Balance.dungeons().get("key_item", "warden_key"))
	if not sim.player.inventory.remove(key_id, 1):
		sim.gate_locked.emit(pos, key_id)
		return
	sim.world.set_tile(pos, T.Tile.GATE_OPEN)
	sim.gate_opened.emit(pos)


static func _claim_relic(sim, pos: Vector2i) -> void:
	sim.claim_relic_pedestal(pos)


static func _use_shrine(sim, pos: Vector2i) -> void:
	var cfg := Balance.dungeons()
	var player: PlayerState = sim.player
	player.transient_max_hp += int(cfg.get("shrine_bonus_hp", 2))
	player.hp = player.max_hp()
	player.hp_changed.emit(player.hp, player.max_hp())
	sim.world.set_tile(pos, T.Tile.ROOM_FLOOR)
	sim.shrine_used.emit(pos)
