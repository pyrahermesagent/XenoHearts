class_name GameSim
extends RefCounted
## The complete headless game simulation.
##
## GameSim owns the world, the player, quests, creatures and the boss fight, and
## advances the whole game exactly one tick per [method step] call. It has no
## scene-tree or rendering dependencies, which keeps it unit-testable and lets
## the UI layer stay a thin observer of its signals.
##
## The tick is a fixed, documented pipeline (see [method step]). Three orderings
## in it are load-bearing rather than arbitrary:
##
## * The player moves and swings BEFORE creatures act, so every telegraph
##   published last tick can still be answered with one rotation.
## * The boss acts last, after ordinary creatures, because its seven-hex body is
##   queried through a predicate rather than the one-hex-per-id occupancy map.
## * Death is recorded, never resolved inline — respawning in the middle of a
##   boss's footprint loop corrupts the iteration it is standing in.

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
signal enemy_attacked(enemy: Enemy, tiles: Array, kind: String)
signal effect_burst(pos: Vector2i, radius: int, fx: String)
signal consumable_used(item_id: String)
signal save_requested(reason: String)

# --- progression ---
signal xp_awarded(amount: int, source: String)
signal leveled_up(level: int, points_gained: int)

# --- darkness ---
signal dark_tier_changed(tier: int, area)

# --- dungeons ---
signal dungeon_entered(dungeon_id: String, display_name: String)
signal secret_hinted(pos: Vector2i)
signal secret_revealed(pos: Vector2i)
signal gate_opened(pos: Vector2i)
signal gate_locked(pos: Vector2i, key_id: String)
signal shrine_used(pos: Vector2i)
signal relic_granted(item_id: String, source: String)

# --- boss ---
signal boss_encounter_started(boss: Boss, fight: BossFight, gear_ok: bool)
signal boss_encounter_ended(boss: Boss, reason: String)
signal boss_warning(lines: PackedStringArray)
signal boss_gate_sealed(pos: Vector2i)
signal boss_telegraphed(id: String, tiles: Array, resolve_tick: int)
signal boss_attack_resolved(id: String, tiles: Array)
signal boss_phase_changed(phase: int)
signal boss_body_changed()
signal boss_segment_hit(slot: int, damage: int, destroyed: bool)
signal boss_mote_dropped(pos: Vector2i)
signal boss_mote_taken(pos: Vector2i)
signal boss_mote_expired(pos: Vector2i)
signal boss_defeated(dungeon_id: String, boss: Boss)

var world_seed: int
var world: HexWorld
var player: PlayerState
var quests: QuestLog
var bosses: BossLog = BossLog.new()
## id -> Enemy
var enemies: Dictionary = {}
var tick_count: int = 0
## The active encounter, or null.
var boss_fight: BossFight = null

## Cosmetic RNG only. Everything that reaches persisted state uses [Det]; this
## is left for flavour text, which nothing depends on.
var rng := RandomNumberGenerator.new()

## Debug/benchmark switch: the player ignores damage (used by ?perftest=1).
var god_mode := false

var _next_enemy_id: int = 1
var _enemy_positions: Dictionary = {}
var _pending_death := false
var _pending_xp: int = 0
var _pending_xp_source: String = ""
## pos -> { "tile": int, "at": int_tick } for hazards that retract.
var _tile_restores: Array = []
var _last_dark_tier: int = -1


func _init(seed_value: int) -> void:
	world_seed = seed_value
	world = HexWorld.new(seed_value)
	player = PlayerState.new()
	player.respawn()
	quests = QuestLog.new()
	rng.seed = seed_value
	player.progression.leveled_up.connect(func(level: int, points: int) -> void:
		leveled_up.emit(level, points))


# --- Player input ------------------------------------------------------------

## Rotation is instant and unlimited between ticks.
func rotate(steps: int) -> void:
	player.facing = Hex.rotated(player.facing, steps)
	player.rotated_since_attack = true
	player_rotated.emit(player.facing)


# --- Main tick ---------------------------------------------------------------

func step() -> void:
	tick_count += 1
	player.effects.tick(tick_count)
	_restore_tiles()
	Interactions.advance_player(self)
	Combat.player_attack(self)
	_enemies_act()
	if boss_fight != null:
		boss_fight.step(self)
	Consumables.tick(self)
	_aegis_pulse()
	if boss_fight == null or not boss_fight.active:
		SpawnDirector.update(self)
	else:
		SpawnDirector.update_despawn_only(self)
	_flush_xp()
	player.tick_regen()
	_resolve_pending_death()
	_report_depth()
	if tick_count % Balance.autosave_every_ticks() == 0:
		save_requested.emit("autosave")
	ticked.emit()


## Hazard tiles retract after a while so a corridor is not permanently spent.
func _restore_tiles() -> void:
	for i in range(_tile_restores.size() - 1, -1, -1):
		if int(_tile_restores[i]["at"]) > tick_count:
			continue
		world.set_tile(_tile_restores[i]["pos"], int(_tile_restores[i]["tile"]))
		_tile_restores.remove_at(i)


func schedule_tile_restore(pos: Vector2i, tile: int, ticks: int) -> void:
	_tile_restores.append({"pos": pos, "tile": tile, "at": tick_count + ticks})


## Warden's capstone: shove every adjacent foe back a hex and burn it.
func _aegis_pulse() -> void:
	var mods := player.talent_mods()
	var period := int(mods.get("aegis_period_ticks", 0))
	if period <= 0 or tick_count % period != 0:
		return
	for enemy_id in enemies.keys():
		if not enemies.has(enemy_id):
			continue
		var enemy: Enemy = enemies[enemy_id]
		if Hex.distance(enemy.pos, player.pos) > 1:
			continue
		var away := Hex.step_dir_toward(player.pos, enemy.pos)
		if away >= 0:
			var target := Hex.neighbor(enemy.pos, away)
			if is_free_for_enemy(target):
				enemy.move_to(target, away)
		hurt_enemy(enemy, int(mods.get("aegis_damage", 1)), player.pos, "aegis")


func _report_depth() -> void:
	var tier := world.dark_tier_at(player.pos)
	if tier == _last_dark_tier:
		return
	_last_dark_tier = tier
	dark_tier_changed.emit(tier, world.active_area_containing(player.pos))


# --- Interaction helpers (called by Interactions) ----------------------------

func interact_villager(villager_id: String) -> void:
	if Offers.is_elder(villager_id):
		_interact_elder(villager_id)
		return
	if quests.is_completed(villager_id):
		villager_talked.emit(villager_id, "quest_done", {})
		return
	if quests.is_active(villager_id):
		_resolve_active_quest(villager_id)
		return

	var offer := Offers.resolve(world_seed, villager_id,
		Offers.player_tier(player.progression.level))
	match offer.get("type", Offers.OFFER_NONE):
		Offers.OFFER_QUEST:
			var quest: Dictionary = offer.get("quest", {})
			if quest.is_empty():
				villager_talked.emit(villager_id, "idle", {})
				return
			quests.start(quest)
			villager_talked.emit(villager_id, "quest_started", {"quest": quest})
		Offers.OFFER_TRADE:
			trade_offered.emit(villager_id, offer.get("trade", {}))
		_:
			villager_talked.emit(villager_id, "idle", {})


## Turns in (or reports on) a quest the player already carries.
func _resolve_active_quest(villager_id: String) -> void:
	var quest: Dictionary = quests.active[villager_id]
	if not quests.is_ready(villager_id, player.inventory):
		villager_talked.emit(villager_id, "quest_progress", {"quest": quest})
		return
	# turn_in banks the reward itself, so this only ANNOUNCES it. Granting it
	# again here paid every quest twice.
	var reward := quests.turn_in(villager_id, player.inventory)
	for item_id in reward:
		announce_item(str(item_id), int(reward[item_id]), "quest")
	var kind := str(quest.get("kind", "fetch"))
	var base := int(Balance.xp().get("quest_kill" if kind == "kill" else "quest_fetch", 60))
	award_xp(base, "quest", world.threat_rank_at(player.pos))
	villager_talked.emit(villager_id, "quest_turned_in", {"quest": quest, "reward": reward})


## Elders run a questline instead of a single errand: each stage is derived
## from (seed, elder, chain index, stage), so the arc survives any reload and
## keeps escalating forever in a world that has no ending.
func _interact_elder(elder_id: String) -> void:
	if quests.is_active(elder_id):
		var carried: Dictionary = quests.active[elder_id]
		if not quests.is_ready(elder_id, player.inventory):
			villager_talked.emit(elder_id, "quest_progress", {"quest": carried})
			return
		var reward := quests.turn_in(elder_id, player.inventory)
		for item_id in reward:
			announce_item(str(item_id), int(reward[item_id]), "quest")
		award_xp(int(Balance.xp().get("quest_kill", 90)), "quest",
			world.threat_rank_at(player.pos))
		quests.advance_chain(elder_id)
		villager_talked.emit(elder_id, "quest_turned_in", {"quest": carried, "reward": reward})
		return

	var ctx := quests.chain_context(elder_id)
	ctx["gen"] = world.gen
	ctx["granted"] = player.relic_ledger.granted.keys()
	var offer := Offers.elder_offer(world_seed, elder_id, ctx)

	if bool(offer.get("complete", false)):
		var capstone: Dictionary = offer.get("capstone", {})
		for item_id in capstone.get("reward", {}):
			grant_item(str(item_id), int(capstone["reward"][item_id]), "quest")
		var unique_id := str(capstone.get("unique", ""))
		if unique_id != "":
			grant_unique(unique_id, Relics.source_key("chain", elder_id,
				int(offer.get("chain_index", 0))))
		quests.finish_chain(elder_id)
		villager_talked.emit(elder_id, "chain_complete", offer)
		return

	if not bool(ctx.get("started", false)):
		quests.begin_chain(elder_id, int(offer.get("stage_count", 3)))
	var quest: Dictionary = offer.get("quest", {})
	if quest.is_empty():
		villager_talked.emit(elder_id, "idle", {})
		return
	quests.start(quest)
	villager_talked.emit(elder_id, "quest_started", {"quest": quest, "elder": offer})


func _nearest_dungeon(pos: Vector2i):
	var best = null
	var best_dist := 1 << 30
	var reach := 480
	for site in world.gen.dungeons_near_rect(pos.x - reach, pos.y - reach,
			reach * 2 + 1, reach * 2 + 1):
		var d := Hex.distance(pos, site.center)
		if d < best_dist:
			best_dist = d
			best = site
	return best


## Called by the UI when the player accepts an offered trade.
func execute_trade(villager_id: String, trade: Dictionary) -> bool:
	if not player.inventory.consume_all(trade.get("give", {})):
		return false
	var goods: Dictionary = trade.get("get", {})
	for item_id in goods:
		grant_item(str(item_id), int(goods[item_id]), "trade")
	return true


func craft(item_id: String) -> bool:
	if not Crafting.craft(item_id, player.inventory):
		return false
	item_gained.emit(item_id, Crafting.yield_of(item_id), "craft")
	return true


## The single funnel for every non-craft item gain. Uniques route through the
## ledger so a source can never pay the same trinket twice.
func grant_item(item_id: String, count: int, source: String) -> void:
	if item_id == "" or count <= 0:
		return
	player.inventory.add(item_id, count)
	quests.record_item_gained(item_id, count)
	item_gained.emit(item_id, count, source)


## Announces an item that is ALREADY in the inventory (a quest reward banked by
## QuestLog.turn_in). Same feedback as a grant, without a second payout.
func announce_item(item_id: String, count: int, source: String) -> void:
	if item_id == "" or count <= 0:
		return
	quests.record_item_gained(item_id, count)
	item_gained.emit(item_id, count, source)


## Grants a unique trinket exactly once per source key. Returns the item that
## was actually handed over ("" when the source was already spent).
func grant_unique(item_id: String, source_key: String) -> String:
	if not player.relic_ledger.claim(source_key):
		return ""
	var granted := item_id
	if player.inventory.count(item_id) > 0:
		# Already owned: hand over the next unowned trinket from the same source
		# family rather than a duplicate the player can never use.
		var pool := Relics.pool_for_source(str(Relics.definition(item_id).get("source", "")))
		granted = Relics.pick_unowned(world_seed, source_key, pool, player.inventory)
		if granted == "":
			var payout: Dictionary = Balance.relic_rules().get("duplicate_payout", {})
			for id in payout:
				grant_item(str(id), int(payout[id]), "relic_duplicate")
			return ""
	grant_item(granted, 1, "relic")
	relic_granted.emit(granted, source_key)
	return granted


## Opens a chest-like tile: deterministic loot, then the reveal animation.
func open_container(pos: Vector2i, table_id: String, salt: int, source: String) -> void:
	var roll := Loot.roll(table_id, world_seed, [pos.x, pos.y], salt)
	world.set_tile(pos, world.ground_under(pos))
	if source == "chest":
		world.note_chest_opened(pos)
	var item_id := str(roll["item"])
	if item_id == "":
		return
	var count := int(roll["count"])
	# Hoarder talents multiply stacks, but never turn one relic into two.
	if Balance.item_kind(item_id) == "resource" or Balance.item_kind(item_id) == "material":
		count *= maxi(1, int(player.talent_mods().get("chest_count_multiplier", 1)))
	if Relics.is_unique(item_id):
		var granted := grant_unique(item_id, Relics.source_key(source, "%d_%d" % [pos.x, pos.y]))
		if granted != "":
			chest_opened.emit(pos, granted, 1)
		return
	grant_item(item_id, count, source)
	chest_opened.emit(pos, item_id, count)
	award_xp(int(Balance.xp().get("chest", 40)), "chest", world.threat_rank_at(pos))


func break_crystal(pos: Vector2i) -> void:
	var result := world.break_crystal(pos)
	if result.is_empty():
		return
	var area_id := str(result["area_id"])
	grant_item("darkness_crystal", 1, "crystal")
	# The crystal bargain: the darkness takes its unopened hoard with it, but
	# pays for what it swallows — so ending an area early is a real choice
	# instead of a strictly worse one.
	var unopened := int(result.get("unopened", 0))
	if unopened > 0:
		var cfg := Balance.world()
		var ore := unopened * int(cfg.get("crystal_break_ore_per_unopened_chest", 1))
		var per := maxi(1, int(cfg.get("crystal_break_crystal_per_40_unopened", 1)) * 40)
		if ore > 0:
			grant_item("rare_ore", ore, "crystal")
		var extra := unopened / per
		if extra > 0:
			grant_item("darkness_crystal", extra, "crystal")
	crystal_broken.emit(area_id, pos)
	award_xp(int(Balance.xp().get("crystal", 250)), "crystal", world.threat_rank_at(pos))
	# The darkness collapses with its crystal: creatures born from it vanish.
	for enemy_id in enemies.keys():
		var enemy: Enemy = enemies[enemy_id]
		if enemy.home_area_id == area_id:
			remove_enemy(enemy, false)


func note_dungeon_gateway(pos: Vector2i) -> void:
	var site = world.dungeon_at(pos)
	if site == null:
		return
	quests.record_dungeon_entered(site.id)
	if award_discovery("dungeon", site.id):
		dungeon_entered.emit(site.id, site.display_name)


func claim_relic_pedestal(pos: Vector2i) -> void:
	var site = world.dungeon_at(pos)
	if site == null:
		return
	var tier_cfg := Balance.dungeon_tier(site.tier)
	world.set_tile(pos, T.Tile.ROOM_FLOOR)
	grant_item("hollow_heart", 1, "boss")
	grant_unique(str(tier_cfg.get("trinket", "")), Relics.source_key("boss", site.id))


# --- Boss --------------------------------------------------------------------

func awaken_boss(pos: Vector2i) -> void:
	var site = world.dungeon_at(pos)
	if site == null or bosses.is_defeated(site.id):
		return
	if boss_fight != null and boss_fight.active:
		return
	var tier_cfg := Balance.dungeon_tier(site.tier)
	var boss := Boss.new(str(tier_cfg.get("boss", "dread_heart")), pos, site.tier,
		player.progression.level)
	boss.died.connect(_on_boss_died.bind(site.id, boss))
	boss.limb_destroyed.connect(_on_limb_destroyed)
	boss.segment_hit.connect(func(slot: int, dmg: int, destroyed: bool) -> void:
		boss_segment_hit.emit(slot, dmg, destroyed))
	boss.body_changed.connect(func() -> void: boss_body_changed.emit())
	boss_fight = BossFight.new(boss, site.id, pos)
	# Every failed attempt buys a little grace on the next one, so persistence
	# converges on a win without making the first clear trivial.
	player.transient_max_hp += bosses.mercy_hp(site.id)
	bosses.note_attempt(site.id)
	player.hp = player.max_hp()
	boss_fight.begin(self, player.pos, BossFight.gear_check(player, boss))


func _on_limb_destroyed(slot: int, at: Vector2i) -> void:
	if boss_fight == null:
		return
	boss_fight.on_limb_destroyed(self, at)
	award_xp(boss_fight.boss.claim_limb_xp(slot), "boss_limb",
		world.threat_rank_at(boss_fight.boss.core))


func _on_boss_died(dungeon_id: String, boss: Boss) -> void:
	bosses.mark_defeated(dungeon_id)
	award_xp(boss.xp_value(), "boss", world.threat_rank_at(boss.core))
	# The sigil becomes the pedestal holding what the thing was guarding.
	world.set_tile(boss.core, T.Tile.RELIC_PEDESTAL)
	boss_defeated.emit(dungeon_id, boss)
	quests.record_boss_killed(dungeon_id)
	if boss_fight != null:
		boss_fight.end(self, BossFight.REASON_VICTORY)
		boss_fight = null


# --- Combat ------------------------------------------------------------------

## Kept as a thin alias so existing call sites and tests keep working; the
## geometry itself lives in [Combat].
static func attack_tiles(pos: Vector2i, facing: int, pattern: String,
		world_ref: HexWorld = null) -> Array:
	return Combat.attack_tiles(pos, facing, pattern, world_ref)


func damage_player(amount: int, from_pos: Vector2i, attacker: Enemy = null,
		source: String = "") -> void:
	if god_mode or amount <= 0 or _pending_death:
		return
	if player.effects.has("immune"):
		return
	if player.consume_braced():
		return
	var final := player.mitigate(amount, world.is_dark(player.pos))
	# Riposte and thorns both punish whatever just touched you.
	if attacker != null and not attacker.dying:
		var mods := player.combat_mods()
		var riposte := int(mods.get("riposte_damage", 0))
		if riposte > 0 and Hex.neighbor(player.pos, player.facing) == attacker.pos:
			hurt_enemy(attacker, riposte, player.pos, "riposte")
		if player.armor_id != "":
			var thorns := int(Balance.armors().get(player.armor_id, {}).get("thorns", 0))
			if thorns > 0:
				hurt_enemy(attacker, thorns, player.pos, "thorns")

	if final >= player.hp:
		# Last chances, in order: an armed heartseed, then Second Wind.
		if Consumables.try_death_save(self):
			player.hp = maxi(1, player.hp)
			player.ticks_since_damage = 0
			return
		var save := player.consume_death_save(tick_count)
		if bool(save.get("saved", false)):
			player.hp = 1
			player.ticks_since_damage = 0
			player.effects.apply("immune", 1, int(save.get("immune_ticks", 3)), tick_count)
			player.hp_changed.emit(player.hp, player.max_hp())
			return

	player.take_damage(final)
	player_damaged.emit(final, from_pos)
	if player.hp <= 0:
		# Recorded, not resolved: a respawn in the middle of the boss's
		# footprint loop would corrupt the iteration it is standing in.
		_pending_death = true


## Applies damage to a creature, running its filters and death effects.
func hurt_enemy(enemy: Enemy, amount: int, from_pos: Vector2i, source: String,
		credit_player: bool = true) -> void:
	if enemy == null or enemy.dying or amount <= 0:
		return
	var before := enemy.hp
	var died := enemy.take_damage(amount, from_pos, tick_count)
	if enemy.hp != before:
		enemy_hit.emit(enemy, before - enemy.hp)
	if not died:
		return
	_kill_enemy(enemy, source, credit_player)


func _kill_enemy(enemy: Enemy, source: String, credit_player: bool) -> void:
	quests.record_kill(enemy.type)
	enemy.run_death_effects(self)
	if credit_player and source != "burst":
		_award_kill(enemy)
	_award_drops(enemy)
	remove_enemy(enemy, true)


func _award_kill(enemy: Enemy) -> void:
	var base := enemy.xp_value()
	if player.progression.note_first_kill(enemy.type):
		base += int(Balance.xp().get("first_kill_of_type", 150))
	award_xp(base, "kill:" + enemy.type, enemy.threat_rank)
	var heal := player.heal_on_kill()
	if heal > 0:
		player.heal(heal)


## Drops are hashed from (position, tick), never from the enemy id — that
## counter restarts at 1 after a reload, and drops land in a persisted inventory.
func _award_drops(enemy: Enemy) -> void:
	var rolled := Loot.roll_drops(enemy.drops(), world_seed,
		[enemy.pos.x, enemy.pos.y, tick_count])
	for item_id in rolled:
		grant_item(str(item_id), int(rolled[item_id]), "drop")


func remove_enemy(enemy: Enemy, died: bool) -> void:
	enemies.erase(enemy.id)
	if _enemy_positions.get(enemy.pos) == enemy.id:
		_enemy_positions.erase(enemy.pos)
	if died:
		enemy_died.emit(enemy)
	else:
		enemy_despawned.emit(enemy)


func _resolve_pending_death() -> void:
	if not _pending_death:
		return
	_pending_death = false
	player_died.emit()
	player.progression.apply_death_penalty()
	if boss_fight != null and boss_fight.active:
		boss_fight.end(self, BossFight.REASON_DEATH)
		boss_fight = null
	player.respawn()
	# Chasers that followed the player home would otherwise camp the spawn hex,
	# where no weapon pattern can reach them.
	var safe_radius := int(Balance.world().get("spawn_safe_radius", 3))
	for enemy_id in enemies.keys():
		var enemy: Enemy = enemies[enemy_id]
		if Hex.distance(enemy.pos, player.pos) <= safe_radius:
			remove_enemy(enemy, false)
	player_respawned.emit()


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
		# Keep the occupancy map exact while later creatures take their turn,
		# otherwise two could step onto the same hex in one tick.
		if enemy.pos != before:
			if _enemy_positions.get(before) == enemy_id:
				_enemy_positions.erase(before)
			if not enemy.intangible:
				_enemy_positions[enemy.pos] = enemy_id


func enemy_at(pos: Vector2i) -> Enemy:
	var enemy_id: Variant = _enemy_positions.get(pos)
	if enemy_id == null:
		return null
	var enemy: Enemy = enemies.get(enemy_id)
	if enemy != null and enemy.intangible:
		return null
	return enemy


func is_free_for_enemy(pos: Vector2i) -> bool:
	if pos == player.pos or _enemy_positions.has(pos):
		return false
	if boss_fight != null and boss_fight.blocks_for_enemies(pos):
		return false
	return T.is_walkable_tile(world.get_tile(pos)) and world.villager_at(pos) == ""


## Is `pos` somewhere this creature is allowed to idle? Darkness-born creatures
## stay in the dark; dungeon creatures stay in their dungeon.
func is_enemy_home(pos: Vector2i, enemy: Enemy) -> bool:
	if enemy.home_dungeon_id != "":
		return world.is_inside_dungeon(pos)
	return world.is_dark(pos)


func count_enemies_within(pos: Vector2i, radius: int) -> int:
	var total := 0
	for enemy_id in enemies:
		if Hex.distance(enemies[enemy_id].pos, pos) <= radius:
			total += 1
	return total


## Free hexes on the ring around `center`, walked from a hashed offset so
## clusters do not always bud eastward.
func free_hexes_around(center: Vector2i, radius: int, limit: int, parts: Array) -> Array:
	var ring := Hex.ring(center, radius)
	if ring.is_empty():
		return []
	var start := Det.range_int(world_seed, parts, Salt.AI_FREE_HEX, 0, ring.size() - 1)
	var out: Array = []
	for i in ring.size():
		var pos: Vector2i = ring[(start + i) % ring.size()]
		if is_free_for_enemy(pos):
			out.append(pos)
		if out.size() >= limit:
			break
	return out


## Hexes a straight projectile leaving `from` along `dir` passes through.
func ray(from: Vector2i, dir: int, length: int) -> Array:
	return Combat.ray(world, from, dir, length,
		func(p: Vector2i) -> bool: return p == player.pos or enemy_at(p) != null)


func _rebuild_enemy_positions() -> void:
	_enemy_positions.clear()
	for enemy_id in enemies:
		var enemy: Enemy = enemies[enemy_id]
		if not enemy.intangible:
			_enemy_positions[enemy.pos] = enemy_id


# --- Spawning ----------------------------------------------------------------

## Creates a creature at `pos` with a spawn context (see [SpawnDirector]).
func spawn_at(type: String, pos: Vector2i, ctx: Dictionary) -> Enemy:
	if not Balance.enemies().has(type):
		return null
	var enemy := Enemy.new(_next_enemy_id, type, pos, ctx)
	_next_enemy_id += 1
	enemies[enemy.id] = enemy
	if not enemy.intangible:
		_enemy_positions[pos] = enemy.id
	enemy.on_spawned(self)
	enemy_spawned.emit(enemy)
	return enemy


## Test/debug helper: force-spawn a specific creature at a position.
func debug_spawn(type: String, pos: Vector2i, area_id: String = "debug") -> Enemy:
	return spawn_at(type, pos, {"area_id": area_id, "threat_rank": 0, "dark_tier": -1})


# --- Progression -------------------------------------------------------------

## Queues an XP award. Awards are batched and flushed once per tick so a swing
## that kills three creatures produces one level-up beat, not three.
func award_xp(base: int, source: String, threat_rank: int) -> void:
	if base <= 0:
		return
	var amount := base * Threat.xp_permille(threat_rank) / 1000
	# Relevance: content far below the player's level stops being worth farming.
	var content_tier := Threat.content_tier(threat_rank)
	var player_tier := player.progression.level / maxi(1, int(Balance.xp().get(
		"levels_per_tier", 5)))
	var over := clampi(player_tier - content_tier, 0,
		int(Balance.xp().get("over_level_max_tiers", 5)))
	var relevance: Array = Balance.xp().get("relevance_permille", [1000])
	amount = amount * int(relevance[clampi(over, 0, relevance.size() - 1)]) / 1000
	amount = amount * player.xp_bonus_permille() / 1000
	amount = maxi(int(Balance.xp().get("min_kill_award", 1)), amount)
	_pending_xp += amount
	_pending_xp_source = source


func award_xp_for_gather(pos: Vector2i, tile: int, _item_id: String) -> void:
	var key := "gather_ore" if tile == T.Tile.ORE or tile == T.Tile.VOID_VEIN \
		or tile == T.Tile.DUNGEON_ORE else "gather_tree"
	award_xp(int(Balance.xp().get(key, 2)), "gather", world.threat_rank_at(pos))


## First-time discoveries. Returns true when this one was new.
func award_discovery(kind: String, key: String) -> bool:
	if not player.progression.note_discovery("%s:%s" % [kind, key]):
		return false
	var table: Dictionary = Balance.xp().get("discovery", {}).get(kind, {})
	award_xp(int(table.get("xp", 0)), "discovery:" + kind, world.threat_rank_at(player.pos))
	return true


func _flush_xp() -> void:
	if _pending_xp <= 0:
		return
	var amount := _pending_xp
	var source := _pending_xp_source
	_pending_xp = 0
	_pending_xp_source = ""
	player.progression.add_xp(amount, source)
	xp_awarded.emit(amount, source)
