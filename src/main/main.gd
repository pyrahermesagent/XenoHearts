class_name Main
extends Node2D
## Scene root and conductor: boots the platform save flow, owns the tick timer,
## and wires the headless [GameSim] to the view and UI layers.
##
## Everything below this line is presentation. The simulation never calls up
## into the scene tree; it emits signals and this file decides what they look
## and sound like. That separation is what lets the whole game be unit-tested
## headlessly, and what keeps a new mechanic from needing renderer surgery.
##
## Game states:
##   BOOTING -> RUNNING <-> PAUSED (radial menu / pages; tree is paused)
##                 └-> DIALOG (trade offer or chest reveal; ticks held only)

enum State { BOOTING, RUNNING, PAUSED, DIALOG }

const IDLE_LINES: Array[String] = [
	"“Lovely weather on the hexes today.”",
	"“I hear the dark woods sparkle with treasure…”",
	"“You look like you could use a bigger sword.”",
	"“Stay off the hills, they're steeper than they look.”",
	"“Welcome to our little village!”",
	"“They say the mazes out east were here before the villages.”",
	"“Never chase a wolf. Let it come to you.”",
]

var state := State.BOOTING
var sim: GameSim

var _tick_timer: Timer
var _world_view: WorldView
var _entity_layer: Node2D
var _player_view: PlayerView
var _enemy_views: Dictionary = {}
var _boss_view: BossView
var _camera: Camera2D
var _hud: Hud
var _pause_menu: PauseMenu
var _sfx: Sfx
var _open_screen: CanvasLayer
var _open_dialog: CanvasLayer
var _death_layer: CanvasLayer
var _perf_test := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_stage()
	_boot()


func _build_stage() -> void:
	_world_view = WorldView.new()
	_world_view.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_world_view)

	_entity_layer = Node2D.new()
	_entity_layer.y_sort_enabled = true
	_entity_layer.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_entity_layer)

	_player_view = PlayerView.new()
	_entity_layer.add_child(_player_view)

	_camera = Camera2D.new()
	_camera.position_smoothing_enabled = true
	_camera.position_smoothing_speed = 6.0
	_player_view.add_child(_camera)

	_hud = Hud.new()
	_hud.process_mode = Node.PROCESS_MODE_ALWAYS
	_hud.rotate_left_pressed.connect(func() -> void: _rotate(-1))
	_hud.rotate_right_pressed.connect(func() -> void: _rotate(1))
	_hud.pause_pressed.connect(_toggle_pause)
	add_child(_hud)

	_pause_menu = PauseMenu.new()
	_pause_menu.process_mode = Node.PROCESS_MODE_ALWAYS
	_pause_menu.open_screen.connect(_open_pause_screen)
	_pause_menu.resume_pressed.connect(_toggle_pause)
	add_child(_pause_menu)

	_sfx = Sfx.new()
	_sfx.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_sfx)

	_tick_timer = Timer.new()
	_tick_timer.wait_time = Balance.tick_seconds()
	_tick_timer.process_mode = Node.PROCESS_MODE_PAUSABLE
	_tick_timer.timeout.connect(_on_tick)
	add_child(_tick_timer)


## Boot-stage beacon, readable as window.__xh_stage in web builds — makes a
## silent boot failure diagnosable from the browser console / test harness.
func _mark(stage: String) -> void:
	print("[boot] ", stage)
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__xh_stage = '%s';" % stage)


func _boot() -> void:
	_mark("loading_save")
	var saved: String = await Platform.load_save()
	_mark("save_loaded")
	sim = SaveCodec.from_json(saved)
	var forced_seed := _debug_param("seed")
	if forced_seed != "" and (sim == null or sim.world_seed != forced_seed.to_int()):
		sim = GameSim.new(forced_seed.to_int())
	if sim == null:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		sim = GameSim.new(rng.randi())
	var goto_param := _debug_param("goto")
	if goto_param.contains(","):
		sim.player.pos = Vector2i(
			goto_param.get_slice(",", 0).to_int(), goto_param.get_slice(",", 1).to_int())
	_mark("sim_ready")
	_wire_sim()

	_world_view.setup(sim.world)
	_world_view.badge_resolver = _badge_for_villager
	_mark("world_wired")
	_world_view.update_visible(sim.player.pos)
	_mark("chunks_ready")
	_player_view.position = Hex.to_pixel(sim.player.pos, WorldView.HEX_SIZE)
	_player_view.set_facing(sim.player.facing)
	_player_view.set_weapon(sim.player.weapon_id)
	_camera.reset_smoothing()
	_hud.set_health_fraction(float(sim.player.hp) / sim.player.max_hp())
	_refresh_progression_ui()
	_refresh_depth_ui()

	# YouTube resume is intentionally not auto-resuming gameplay: staying in
	# the pause menu until the player taps Resume is both compliant and kind.
	Platform.yt_paused.connect(_on_youtube_paused)
	Platform.late_save_arrived.connect(_on_late_save)

	state = State.RUNNING
	_tick_timer.start()
	Platform.notify_game_ready()
	_setup_web_hooks()
	# An onPause that fired while we were still loading was latched by
	# Platform — honor it now instead of running while backgrounded.
	if Platform.yt_is_paused:
		_toggle_pause()


## The YouTube cloud load answered *after* its timeout already started a
## fresh session. If the player has barely begun, restart into the real
## save (Platform cached it); after that, the new session takes precedence.
func _on_late_save(_json_text: String) -> void:
	if sim != null and sim.tick_count <= 30 and state != State.DIALOG:
		get_tree().reload_current_scene()


## Reads a ?key=value debug parameter from the page URL (web builds only).
func _debug_param(key: String) -> String:
	if not OS.has_feature("web"):
		return ""
	var value: Variant = JavaScriptBridge.eval(
		"new URLSearchParams(location.search).get('%s') || ''" % key)
	return str(value)


## Debug/CI hooks for the browser test harness (and Playables perf checks).
func _setup_web_hooks() -> void:
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval("window.__xh_booted = true; window.__xh_seed = %d;" % sim.world_seed)
	var search := str(JavaScriptBridge.eval("location.search"))
	if search.contains("perftest"):
		_perf_test = true
		sim.god_mode = true
		var placed := 0
		var types := ["zombie", "wolf", "bile_spitter", "rot_bloat", "stone_sentinel"]
		for pos in Hex.ring_area(sim.player.pos, 4):
			if placed >= 20:
				break
			if pos != sim.player.pos and sim.is_free_for_enemy(pos):
				sim.debug_spawn(types[placed % types.size()], pos)
				placed += 1


var _perf_report_countdown := 0


func _process(_delta: float) -> void:
	if _perf_test:
		# JS eval is a synchronous round trip; reporting every 10th frame is
		# plenty for the harness and keeps the probe out of the measurement.
		_perf_report_countdown -= 1
		if _perf_report_countdown <= 0:
			_perf_report_countdown = 10
			JavaScriptBridge.eval("window.__xh_fps = %d; window.__xh_enemies = %d;"
				% [Engine.get_frames_per_second(), sim.enemies.size()])


# --- Sim wiring --------------------------------------------------------------

func _wire_sim() -> void:
	sim.player_moved.connect(_on_player_moved)
	sim.player_blocked.connect(_on_player_blocked)
	sim.player_rotated.connect(func(facing: int) -> void: _player_view.set_facing(facing))
	sim.player_attacked.connect(_on_player_attacked)
	sim.player_damaged.connect(_on_player_damaged)
	sim.player_died.connect(_on_player_died)
	sim.item_gained.connect(_on_item_gained)
	sim.chest_opened.connect(_on_chest_opened)
	sim.crystal_broken.connect(_on_crystal_broken)
	sim.trade_offered.connect(_on_trade_offered)
	sim.villager_talked.connect(_on_villager_talked)
	sim.enemy_spawned.connect(_on_enemy_spawned)
	sim.enemy_hit.connect(_on_enemy_hit)
	sim.enemy_died.connect(_on_enemy_died)
	sim.enemy_despawned.connect(_on_enemy_despawned)
	sim.enemy_attacked.connect(_on_enemy_attacked)
	sim.effect_burst.connect(_on_effect_burst)
	sim.consumable_used.connect(_on_consumable_used)
	sim.save_requested.connect(func(_reason: String) -> void: _save())
	sim.quests.quest_progress.connect(_on_quest_progress)
	sim.player.hp_changed.connect(func(hp: int, max_hp: int) -> void:
		_hud.set_health_fraction(float(hp) / max_hp))
	sim.player.equipment_changed.connect(func() -> void:
		_player_view.set_weapon(sim.player.weapon_id))

	# Progression
	sim.xp_awarded.connect(_on_xp_awarded)
	sim.leveled_up.connect(_on_leveled_up)

	# Darkness
	sim.dark_tier_changed.connect(_on_dark_tier_changed)

	# Dungeons
	sim.dungeon_entered.connect(_on_dungeon_entered)
	sim.secret_hinted.connect(_on_secret_hinted)
	sim.secret_revealed.connect(_on_secret_revealed)
	sim.gate_opened.connect(_on_gate_opened)
	sim.gate_locked.connect(_on_gate_locked)
	sim.shrine_used.connect(_on_shrine_used)
	sim.relic_granted.connect(_on_relic_granted)

	# Boss
	sim.boss_encounter_started.connect(_on_boss_started)
	sim.boss_encounter_ended.connect(_on_boss_ended)
	sim.boss_warning.connect(_on_boss_warning)
	sim.boss_gate_sealed.connect(_on_boss_gate_sealed)
	sim.boss_telegraphed.connect(_on_boss_telegraphed)
	sim.boss_attack_resolved.connect(_on_boss_attack_resolved)
	sim.boss_phase_changed.connect(_on_boss_phase_changed)
	sim.boss_body_changed.connect(_on_boss_body_changed)
	sim.boss_defeated.connect(_on_boss_defeated)
	sim.boss_mote_dropped.connect(func(pos: Vector2i) -> void:
		_entity_layer.add_child(Fx.Poof.new(_px(pos), UiKit.OK.lightened(0.4))))


func _px(pos: Vector2i) -> Vector2:
	return Hex.to_pixel(pos, WorldView.HEX_SIZE)


func _on_tick() -> void:
	if state != State.RUNNING:
		return
	sim.step()
	# Keep creature facings in sync after their AI turns, and surface any
	# telegraph they published this tick — the warning must be on screen for the
	# whole tick the player has to react in.
	for enemy_id in _enemy_views:
		if not sim.enemies.has(enemy_id):
			continue
		var enemy: Enemy = sim.enemies[enemy_id]
		var view: EnemyView = _enemy_views[enemy_id]
		view.set_facing(enemy.facing)
		view.set_state(enemy)
		if not enemy.telegraph.is_empty():
			_show_telegraph(enemy.telegraph)
	if sim.boss_fight != null and sim.boss_fight.active:
		_hud.update_boss(sim.boss_fight.boss)
		if is_instance_valid(_boss_view):
			_boss_view.position = _px(sim.boss_fight.boss.core)
			_boss_view.set_facing(sim.boss_fight.boss.facing)
	_refresh_depth_ui()
	_refresh_supplies()


func _show_telegraph(telegraph: Dictionary) -> void:
	var tiles: Array = telegraph.get("tiles", [])
	if tiles.is_empty():
		return
	var points: Array = []
	for tile: Vector2i in tiles:
		points.append(_px(tile))
	_entity_layer.add_child(Fx.Telegraph.new(points, str(telegraph.get("kind", "slam")),
		Balance.tick_seconds()))
	if str(telegraph.get("kind", "")) != "tether":
		_sfx.play("telegraph", -10.0)


# --- Input -------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if state == State.BOOTING:
		return
	if event.is_action_pressed("rotate_left"):
		_rotate(-1)
	elif event.is_action_pressed("rotate_right"):
		_rotate(1)
	elif event.is_action_pressed("pause"):
		_toggle_pause()


func _rotate(steps: int) -> void:
	if state != State.RUNNING:
		return
	sim.rotate(steps)
	_refresh_depth_ui()


# --- Pause & screens ---------------------------------------------------------

func _toggle_pause() -> void:
	match state:
		State.RUNNING:
			state = State.PAUSED
			get_tree().paused = true
			_refresh_progression_ui()
			_pause_menu.visible = true
			_save()
			_sfx.play("ui")
		State.PAUSED:
			_close_open_screen()
			state = State.RUNNING
			get_tree().paused = false
			_pause_menu.visible = false
			# Save again on the way out: crafting/equipping happened after
			# the save-on-entry, and "paused" must always mean "saved".
			_save()
			_sfx.play("ui")
		State.DIALOG:
			# Esc/pause dismisses an open modal (declines the trade /
			# skips the chest fanfare) instead of being swallowed.
			_end_dialog()
		_:
			pass


func _on_youtube_paused() -> void:
	# Playables: halt everything and save within the pause window. An open
	# trade/chest dialog is dismissed first so the game lands in the real
	# (tree-paused) pause state.
	if state == State.DIALOG:
		_end_dialog()
	if state == State.RUNNING:
		_toggle_pause()
	else:
		_save()


func _begin_dialog(dialog: CanvasLayer) -> void:
	state = State.DIALOG
	_tick_timer.stop()
	_open_dialog = dialog
	add_child(dialog)


func _end_dialog() -> void:
	if is_instance_valid(_open_dialog):
		_open_dialog.queue_free()
	_open_dialog = null
	if state == State.DIALOG:
		state = State.RUNNING
		_tick_timer.start()


func _open_pause_screen(which: String) -> void:
	_close_open_screen()
	_pause_menu.visible = false
	var screen: CanvasLayer
	match which:
		"inventory":
			screen = InventoryScreen.new()
		"crafting":
			screen = CraftingScreen.new()
			screen.crafted.connect(func(_id: String) -> void: _sfx.play("craft"))
		"equipment":
			screen = EquipmentScreen.new()
			screen.equipped.connect(func(_id: String) -> void: _sfx.play("ui"))
		"quests":
			screen = QuestsScreen.new()
		"character":
			screen = CharacterScreen.new()
			screen.talent_learned.connect(func(_track: String) -> void:
				_sfx.play("level_up", -6.0)
				_refresh_progression_ui())
		_:
			_pause_menu.visible = true
			return
	screen.sim = sim
	screen.process_mode = Node.PROCESS_MODE_ALWAYS
	screen.closed.connect(func() -> void:
		_close_open_screen()
		_refresh_progression_ui()
		_pause_menu.visible = true)
	add_child(screen)
	_open_screen = screen
	_sfx.play("ui")


func _close_open_screen() -> void:
	if is_instance_valid(_open_screen):
		_open_screen.queue_free()
	_open_screen = null


# --- Saving ------------------------------------------------------------------

func _save() -> void:
	if sim != null:
		Platform.store_save(SaveCodec.to_json(sim))


# --- HUD refreshers ----------------------------------------------------------

func _refresh_progression_ui() -> void:
	var progression := sim.player.progression
	_player_view.set_xp_fraction(progression.level_fraction())
	_hud.set_unspent_points(progression.points)
	_pause_menu.set_progression(progression.level, progression.level_fraction(),
		progression.points)


## Compass + veil. Cheap enough to run per tick: one area lookup and, when the
## player carries a quest marker, one vector.
func _refresh_depth_ui() -> void:
	var tier := sim.world.dark_tier_at(sim.player.pos)
	_hud.set_dark_tier(tier)
	var area = sim.world.active_area_containing(sim.player.pos)
	if area == null and sim.world.broken_crystals.size() \
			>= int(Balance.world().get("dark_compass_min_broken", 1)):
		# Once you have held a crystal you can feel the others, within range.
		var reach := int(Balance.world().get("dark_compass_outside_range", 60))
		for candidate in sim.world.active_dark_areas_near(sim.player.pos):
			if Hex.distance(sim.player.pos, candidate.crystal_pos) <= reach:
				area = candidate
				break
	if area != null:
		_hud.set_compass(area.crystal_pos, sim.player.pos, "crystal")
	else:
		_hud.clear_compass("crystal")

	var tracked := sim.quests.tracked_quest(sim.player.pos)
	var marker := Offers.target_of(tracked,
		"" if sim.world.dungeon_at(sim.player.pos) == null
		else sim.world.dungeon_at(sim.player.pos).id) if not tracked.is_empty() \
		else Vector2i.MAX
	if marker != Vector2i.MAX:
		_hud.set_compass(marker, sim.player.pos, "quest")
	else:
		_hud.clear_compass("quest")


func _refresh_supplies() -> void:
	var entries: Array = []
	for id in Consumables.ids():
		var count := sim.player.inventory.count(str(id))
		if count <= 0 or not Consumables.is_armed(sim.player, str(id)):
			continue
		entries.append({
			"id": str(id),
			"count": count,
			"ready": not Consumables.on_cooldown(sim.player, str(id)),
		})
	_hud.set_supplies(entries)


# --- Sim event handlers ------------------------------------------------------

func _tick_span() -> float:
	return Balance.tick_seconds()


func _on_player_moved(_from: Vector2i, to: Vector2i) -> void:
	_player_view.glide_to(_px(to), _tick_span() * 0.5)
	_world_view.update_visible(to)
	if sim.boss_fight != null and sim.boss_fight.active:
		sim.boss_fight.on_player_moved(sim, to)


func _on_player_blocked(target: Vector2i) -> void:
	_player_view.bump_toward(_px(target), _tick_span() * 0.4)


func _on_player_attacked(tiles: Array, _weapon_id: String) -> void:
	_player_view.swing()
	var points: Array = []
	for tile: Vector2i in tiles:
		points.append(_px(tile))
	_entity_layer.add_child(Fx.Slash.new(tiles))
	_sfx.play("swing", -6.0)


func _on_player_damaged(amount: int, _from_pos: Vector2i) -> void:
	if amount <= 0:
		return
	_player_view.hurt_flash()
	_hud.damage_flash()
	_sfx.play("hurt")


func _on_player_died() -> void:
	# Hold ticks during the fade, or the respawned sim starts walking and the
	# view glides/camera-streaks across the world before the screen is black.
	_tick_timer.stop()
	_sfx.play("death")
	_drop_boss_view()
	_hud.hide_boss()
	_show_death_transition()


func _show_death_transition() -> void:
	_death_layer = CanvasLayer.new()
	_death_layer.layer = 20
	_death_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	var black := ColorRect.new()
	black.color = Color(0.04, 0.03, 0.08, 0.0)
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_layer.add_child(black)
	var title := UiKit.title_label("The darkness takes you…", 34)
	title.set_anchors_preset(Control.PRESET_CENTER)
	title.position = Vector2(-300, -40)
	title.custom_minimum_size = Vector2(600, 0)
	title.modulate.a = 0.0
	_death_layer.add_child(title)
	var subtitle := UiKit.title_label("…but your belongings stay with you.", 18)
	subtitle.set_anchors_preset(Control.PRESET_CENTER)
	subtitle.position = Vector2(-300, 20)
	subtitle.custom_minimum_size = Vector2(600, 0)
	subtitle.modulate.a = 0.0
	_death_layer.add_child(subtitle)
	add_child(_death_layer)

	var tween := _death_layer.create_tween()
	tween.tween_property(black, "color:a", 1.0, 0.55)
	tween.parallel().tween_property(title, "modulate:a", 1.0, 0.55)
	tween.parallel().tween_property(subtitle, "modulate:a", 1.0, 0.55)
	tween.tween_callback(func() -> void:
		# Teleport the view to the spawn while hidden.
		_player_view.position = _px(sim.player.pos)
		_player_view.set_facing(sim.player.facing)
		_world_view.update_visible(sim.player.pos)
		_camera.reset_smoothing())
	tween.tween_interval(0.9)
	tween.tween_property(black, "color:a", 0.0, 0.5)
	tween.parallel().tween_property(title, "modulate:a", 0.0, 0.5)
	tween.parallel().tween_property(subtitle, "modulate:a", 0.0, 0.5)
	tween.tween_callback(_death_layer.queue_free)
	tween.tween_callback(func() -> void:
		if state == State.RUNNING:
			_tick_timer.start())


func _on_item_gained(item_id: String, count: int, source: String) -> void:
	if source == "chest" or source == "dungeon_chest" or source == "dungeon_secret":
		return  # the reveal is the announcement
	if source == "craft" or get_tree().paused:
		return  # pause-menu screens provide their own feedback
	var label := "+%d %s" % [count, Balance.item_name(item_id)]
	var above_player := _player_view.position + Vector2(0, -46)
	_entity_layer.add_child(Fx.FloatText.new(above_player, label, UiKit.ACCENT_WARM))
	match source:
		"crystal", "relic":
			pass  # these have their own fanfare
		"drop":
			_sfx.play("pickup", -8.0)
		_:
			if T.gather_item(sim.world.get_tile(Hex.neighbor(sim.player.pos, sim.player.facing))) != "":
				_sfx.play("chop", -4.0)
			else:
				_sfx.play("pickup", -4.0)


func _on_chest_opened(_pos: Vector2i, item_id: String, count: int) -> void:
	_sfx.play("chest")
	var reveal := ChestReveal.new()
	reveal.item_id = item_id
	reveal.count = count
	reveal.finished.connect(_end_dialog)
	_begin_dialog(reveal)


func _on_crystal_broken(_area_id: String, pos: Vector2i) -> void:
	_entity_layer.add_child(Fx.CrystalBurst.new(_px(pos)))
	_sfx.play("crystal")
	_hud.toast("The darkness lifts from this land!", UiKit.ACCENT_WARM)
	_world_view.refresh_tiers()


func _on_trade_offered(villager_id: String, trade: Dictionary) -> void:
	var popup := TradePopup.new()
	popup.sim = sim
	popup.villager_id = villager_id
	popup.trade = trade
	popup.finished.connect(func(accepted: bool) -> void:
		if accepted:
			_sfx.play("pickup")
			_hud.toast("Trade complete!", UiKit.OK.lightened(0.4))
		_end_dialog())
	_begin_dialog(popup)


func _on_villager_talked(_villager_id: String, kind: String, data: Dictionary) -> void:
	match kind:
		"idle":
			_hud.toast(IDLE_LINES[sim.rng.randi() % IDLE_LINES.size()])
		"quest_started":
			_sfx.play("quest")
			_hud.toast("New quest:  " + Offers.quest_text(data["quest"]), UiKit.ACCENT_WARM)
			_hud.toast("Reward:  " + Offers.reward_text(data["quest"].get("reward", {})))
			_world_view.refresh_badges()
		"quest_progress":
			var quest: Dictionary = data["quest"]
			_hud.toast("“%s”" % Offers.progress_text(quest, sim))
		"quest_turned_in":
			_sfx.play("quest")
			_hud.toast("Quest complete!  Reward: " + Offers.reward_text(data["reward"]),
				UiKit.ACCENT_WARM)
			_world_view.refresh_badges()
		"quest_done":
			_hud.toast("“Thanks again, hero!”")
		"chain_complete":
			_sfx.play("quest")
			_hud.banner(str(data.get("title", "The questline ends")),
				"Reward: " + Offers.reward_text(
					data.get("capstone", {}).get("reward", {})))
			_world_view.refresh_badges()


func _on_quest_progress(quest: Dictionary) -> void:
	_hud.toast("Quest:  " + Offers.progress_text(quest, sim))


func _badge_for_villager(villager_id: String) -> String:
	if sim.quests.is_completed(villager_id):
		return ""
	if sim.quests.is_active(villager_id):
		return "quest"
	var offer := Offers.resolve(sim.world_seed, villager_id)
	match offer.get("type", Offers.OFFER_NONE):
		Offers.OFFER_QUEST:
			return "elder" if sim.world.villager_role(villager_id) == "elder" else "quest"
		Offers.OFFER_TRADE:
			return "trade"
		_:
			return ""


# --- Progression feedback ----------------------------------------------------

func _on_xp_awarded(_amount: int, _source: String) -> void:
	_player_view.set_xp_fraction(sim.player.progression.level_fraction())


func _on_leveled_up(level: int, points: int) -> void:
	_sfx.play("level_up")
	_entity_layer.add_child(Fx.LevelUp.new(_player_view.position))
	_hud.banner("Level %d" % level,
		"+%d talent point%s — open the Character sheet" % [points, "" if points == 1 else "s"])
	_refresh_progression_ui()


# --- Darkness feedback -------------------------------------------------------

func _on_dark_tier_changed(tier: int, area) -> void:
	if tier < 0:
		_hud.toast(str(Balance.world().get("dark_exit_line", "Sunlight. You are out.")))
		return
	var line := DarkTier.enter_line(tier)
	if tier == 0 and area != null:
		# On the way in, name the size of what the player is committing to.
		for entry in Balance.world().get("dark_area_names", []):
			if area.radius >= int(entry.get("min_radius", 0)):
				line = str(entry.get("text", line))
				break
	if line != "":
		_hud.toast(line, UiKit.ACCENT.lightened(0.3))


# --- Dungeon feedback --------------------------------------------------------

func _on_dungeon_entered(_dungeon_id: String, display_name: String) -> void:
	_sfx.play("gate")
	_hud.banner("You enter %s" % display_name, "Something down here is still awake.")


func _on_secret_hinted(pos: Vector2i) -> void:
	_entity_layer.add_child(Fx.Poof.new(_px(pos), Color(0.8, 0.75, 0.6)))
	_sfx.play("chop", -8.0)


func _on_secret_revealed(pos: Vector2i) -> void:
	_sfx.play("secret")
	_entity_layer.add_child(Fx.Burst.new(_px(pos), 1, "dust"))
	_hud.toast("A hidden chamber opens.", UiKit.ACCENT_WARM)


func _on_gate_opened(pos: Vector2i) -> void:
	_sfx.play("gate")
	_entity_layer.add_child(Fx.Poof.new(_px(pos), UiKit.ACCENT_WARM))
	_hud.toast("The seal gives way.", UiKit.ACCENT_WARM)


func _on_gate_locked(_pos: Vector2i, key_id: String) -> void:
	_hud.toast("Sealed. You need %s." % Balance.item_name(key_id), UiKit.DANGER.lightened(0.3))


func _on_shrine_used(pos: Vector2i) -> void:
	_sfx.play("shrine")
	_entity_layer.add_child(Fx.Poof.new(_px(pos), UiKit.OK.lightened(0.5)))
	_hud.toast("The shrine mends you.", UiKit.OK.lightened(0.4))


func _on_relic_granted(item_id: String, _source: String) -> void:
	_sfx.play("relic")
	var reveal := ChestReveal.new()
	reveal.item_id = item_id
	reveal.count = 1
	reveal.finished.connect(_end_dialog)
	_begin_dialog(reveal)
	_hud.toast(Relics.flavor(item_id), UiKit.ACCENT_WARM)


# --- Boss --------------------------------------------------------------------

func _on_boss_started(boss: Boss, _fight: BossFight, _gear_ok: bool) -> void:
	_sfx.play("boss_roar")
	_drop_boss_view()
	_boss_view = BossView.new()
	_boss_view.setup(boss)
	_boss_view.position = _px(boss.core)
	_entity_layer.add_child(_boss_view)
	_hud.show_boss(boss)
	_hud.banner(boss.display_name(), "Break its limbs. Get inside.")


func _on_boss_ended(_boss: Boss, reason: String) -> void:
	_hud.hide_boss()
	if reason != BossFight.REASON_VICTORY:
		_drop_boss_view()


func _on_boss_warning(lines: PackedStringArray) -> void:
	for line in lines:
		_hud.toast(line, UiKit.DANGER.lightened(0.35))


func _on_boss_gate_sealed(_pos: Vector2i) -> void:
	_sfx.play("gate")
	_hud.toast("The way back closes.", UiKit.DANGER.lightened(0.3))


func _on_boss_telegraphed(kind: String, tiles: Array, _resolve_tick: int) -> void:
	var points: Array = []
	for tile: Vector2i in tiles:
		points.append(_px(tile))
	_entity_layer.add_child(Fx.Telegraph.new(points, kind, Balance.tick_seconds()))
	_sfx.play("telegraph", -8.0)


func _on_boss_attack_resolved(_kind: String, tiles: Array) -> void:
	if tiles.is_empty():
		return
	_entity_layer.add_child(Fx.Slash.new(tiles))
	_sfx.play("hit", -2.0)


func _on_boss_phase_changed(phase: int) -> void:
	_sfx.play("boss_phase")
	if is_instance_valid(_boss_view):
		_boss_view.set_phase(phase)
	_hud.toast("It changes.", UiKit.DANGER.lightened(0.3))


func _on_boss_body_changed() -> void:
	if is_instance_valid(_boss_view):
		_boss_view.refresh_body()


func _on_boss_defeated(_dungeon_id: String, boss: Boss) -> void:
	_sfx.play("crystal")
	_entity_layer.add_child(Fx.CrystalBurst.new(_px(boss.core)))
	_hud.banner("%s falls" % boss.display_name(), "Something it was guarding remains.")
	_drop_boss_view()


func _drop_boss_view() -> void:
	if is_instance_valid(_boss_view):
		_boss_view.queue_free()
	_boss_view = null


# --- Creature visuals --------------------------------------------------------

func _on_enemy_spawned(enemy: Enemy) -> void:
	var view := EnemyView.new(enemy.type)
	view.position = _px(enemy.pos)
	view.set_facing(enemy.facing)
	view.set_state(enemy)
	_entity_layer.add_child(view)
	_enemy_views[enemy.id] = view
	enemy.moved.connect(func(_from: Vector2i, to: Vector2i) -> void:
		if is_instance_valid(view):
			view.glide_to(_px(to), _tick_span() * 0.5))
	# Spawn poof so creatures don't blink into existence.
	_entity_layer.add_child(Fx.Poof.new(view.position, Color(0.3, 0.28, 0.4)))


func _on_enemy_hit(enemy: Enemy, _damage: int) -> void:
	if _enemy_views.has(enemy.id):
		_enemy_views[enemy.id].hit_flash()
	_sfx.play("hit", -3.0)


func _on_enemy_attacked(enemy: Enemy, tiles: Array, kind: String) -> void:
	if tiles.is_empty():
		return
	_entity_layer.add_child(Fx.Slash.new(tiles))
	_sfx.play("beam" if kind == "beam" else "hit", -5.0)
	if _enemy_views.has(enemy.id):
		_enemy_views[enemy.id].hit_flash()


func _on_effect_burst(pos: Vector2i, radius: int, fx: String) -> void:
	_entity_layer.add_child(Fx.Burst.new(_px(pos), radius, fx))
	_sfx.play("burst", -3.0)


func _on_consumable_used(item_id: String) -> void:
	_sfx.play("pickup", -2.0)
	_hud.toast("%s used." % Balance.item_name(item_id), UiKit.OK.lightened(0.4))
	_refresh_supplies()


func _on_enemy_died(enemy: Enemy) -> void:
	_drop_enemy_view(enemy, true)


func _on_enemy_despawned(enemy: Enemy) -> void:
	_drop_enemy_view(enemy, false)


func _drop_enemy_view(enemy: Enemy, poof: bool) -> void:
	if not _enemy_views.has(enemy.id):
		return
	var view: EnemyView = _enemy_views[enemy.id]
	if poof:
		_entity_layer.add_child(Fx.Poof.new(view.position))
	view.queue_free()
	_enemy_views.erase(enemy.id)
