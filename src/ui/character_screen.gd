class_name CharacterScreen
extends CanvasLayer
## The Character sheet — the home of the "become stronger and stronger" loop,
## opened by tapping the hero at the centre of the radial pause menu.
##
## It is written as a reward screen, not a spreadsheet: the fixed header answers
## "how far have I come" (level, the XP bar, Echoes, and a row of hearts that is
## the ONE sanctioned view of how much tougher you are), the scroll answers
## "what did that buy me" in plain language, and the four talent cards answer
## "what do I want next". Nothing here is a menu of numbers you must decode.
##
## The strict no-numeric-HP rule still holds: hearts are a count you feel, and
## current health is never shown at all — the red vignette remains the health
## display. Everything else the screen prints is a derived stat in words.
##
## The whole sheet is passive except for two touch targets: a Learn button per
## track and one Reforge button. There is no fourth input, and no keyboard.

signal closed
signal talent_learned(track_id: String)

var sim: GameSim

## Talent cards sit two-up, so the modal is as wide as two cards plus the
## scrollbar the ScrollContainer steals from its child.
const GRID_SEPARATION := 8.0
const SCROLLBAR_ALLOWANCE := 16.0

## "Out of combat" is not a simulation concept, so the screen defines it the way
## a player would: nothing hunting you nearby, no boss awake, and long enough
## since the last blow that the world has gone quiet again.
const COMBAT_RADIUS := 5
const COMBAT_QUIET_TICKS := 20

var _scaffold: Dictionary
var _level_label: Label
var _echo_label: Label
var _points_label: Label
var _xp_caption: Label
var _xp_bar: UiKit.InkBar
var _hearts: UiKit.PipRow
var _stat_lines: Dictionary = {}
var _cards: Dictionary = {}
var _respec: Button
## Reforging refunds the whole tree, so it asks once before it does it.
var _respec_armed := false


## The four track glyphs, drawn in code like everything else in the game.
## They are deliberately hand-rolled rather than routed through the item icon
## table: a talent track is not an item, and these read at 40 px.
class TrackIcon:
	extends Control

	const STEEL := Color("cdd3dc")
	const GOLD := Color("e0b040")
	const ROCK := Color("7c818e")
	const GEM := Color("7ee8fa")
	const SHIELD := Color("5a8ad6")
	const GRIP := Color("8a6238")

	var icon := "gem"

	func _init(icon_: String, size := 40.0) -> void:
		icon = icon_
		custom_minimum_size = Vector2(size, size)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := custom_minimum_size / 2.0
		var r := custom_minimum_size.y * 0.42
		match icon:
			"heart":
				_heart(c, r)
			"sword":
				_sword(c, r)
			"ore":
				_ore(c, r)
			"armor":
				_shield(c, r)
			_:
				_gem(c, r)

	func _heart(c: Vector2, r: float) -> void:
		var lobe := r * 0.54
		var left := c + Vector2(-r * 0.42, -r * 0.26)
		var right := c + Vector2(r * 0.42, -r * 0.26)
		var wedge := PackedVector2Array([
			c + Vector2(-r * 0.94, -r * 0.10),
			c + Vector2(r * 0.94, -r * 0.10),
			c + Vector2(0.0, r * 1.02),
		])
		var ink := PackedVector2Array()
		for p in wedge:
			ink.append(c + (p - c) * 1.18)
		draw_circle(left, lobe + 2.0, Art.INK)
		draw_circle(right, lobe + 2.0, Art.INK)
		draw_colored_polygon(ink, Art.INK)
		draw_circle(left, lobe, UiKit.HEART)
		draw_circle(right, lobe, UiKit.HEART)
		draw_colored_polygon(wedge, UiKit.HEART)

	func _sword(c: Vector2, r: float) -> void:
		var tip := c + Vector2(0, -r * 1.05)
		var guard := c + Vector2(0, r * 0.30)
		draw_line(guard, tip, Art.INK, 11.0)
		draw_line(guard, tip, STEEL, 6.0)
		draw_line(c + Vector2(-r * 0.62, r * 0.30), c + Vector2(r * 0.62, r * 0.30),
			Art.INK, 10.0)
		draw_line(c + Vector2(-r * 0.62, r * 0.30), c + Vector2(r * 0.62, r * 0.30),
			GOLD, 5.0)
		draw_line(guard, c + Vector2(0, r * 1.05), Art.INK, 9.0)
		draw_line(guard, c + Vector2(0, r * 1.05), GRIP, 4.0)

	func _ore(c: Vector2, r: float) -> void:
		var rock := PackedVector2Array([
			c + Vector2(-r * 0.95, r * 0.15),
			c + Vector2(-r * 0.55, -r * 0.75),
			c + Vector2(r * 0.45, -r * 0.85),
			c + Vector2(r * 0.98, -r * 0.05),
			c + Vector2(r * 0.60, r * 0.90),
			c + Vector2(-r * 0.60, r * 0.88),
		])
		Art.poly(self, rock, ROCK, 3.0)
		Art.circle(self, c + Vector2(-r * 0.22, -r * 0.10), r * 0.20, GEM, 2.0)
		Art.circle(self, c + Vector2(r * 0.30, r * 0.28), r * 0.15, GEM, 2.0)

	func _shield(c: Vector2, r: float) -> void:
		Art.poly(self, PackedVector2Array([
			c + Vector2(-r * 0.78, -r * 0.85),
			c + Vector2(r * 0.78, -r * 0.85),
			c + Vector2(r * 0.72, r * 0.15),
			c + Vector2(0.0, r * 1.02),
			c + Vector2(-r * 0.72, r * 0.15),
		]), SHIELD, 3.0)
		draw_line(c + Vector2(0, -r * 0.60), c + Vector2(0, r * 0.62), Art.INK, 3.0)

	func _gem(c: Vector2, r: float) -> void:
		Art.poly(self, PackedVector2Array([
			c + Vector2(0, -r), c + Vector2(r * 0.8, 0),
			c + Vector2(0, r), c + Vector2(-r * 0.8, 0),
		]), GEM, 3.0)


## One talent track: what you own, what comes next, and one fat button that
## either buys it or says plainly why it cannot.
class TrackCard:
	extends PanelContainer

	signal learn_pressed(track_id: String)

	var track_id := ""

	var _rank_note: Label
	var _pips: UiKit.PipRow
	var _next_title: Label
	var _next_text: Label
	var _button: Button

	func _init(id: String, card_size: Vector2, button_height: float) -> void:
		track_id = id
		custom_minimum_size = card_size
		# Tighter padding than a list row: four cards two-up have to leave the
		# talent text room to breathe inside the height the layout budgets.
		var style := UiKit.panel_style(Color("fffaf0"), 12, 2)
		style.set_content_margin_all(10)
		add_theme_stylebox_override("panel", style)

		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 4)
		add_child(column)

		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 8)
		column.add_child(head)
		head.add_child(TrackIcon.new(Talents.track_icon(id), 40.0))

		var titles := VBoxContainer.new()
		titles.add_theme_constant_override("separation", 0)
		titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(titles)
		titles.add_child(UiKit.body_label(Talents.track_name(id), 19))
		titles.add_child(UiKit.body_label(Talents.track_blurb(id), 13, UiKit.TEXT_FADED))

		# Pips say how far down the track you are; the name beside them says what
		# that actually made you, which is the part worth feeling proud of.
		var ranks_row := HBoxContainer.new()
		ranks_row.add_theme_constant_override("separation", 8)
		column.add_child(ranks_row)
		_pips = UiKit.PipRow.new(0, Talents.max_rank(id), "dot", 7.0, UiKit.ACCENT_WARM)
		_pips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ranks_row.add_child(_pips)
		_rank_note = UiKit.body_label("", 13, UiKit.TEXT_FADED)
		_rank_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rank_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_rank_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ranks_row.add_child(_rank_note)

		_next_title = UiKit.body_label("", 15, UiKit.ACCENT)
		column.add_child(_next_title)

		_next_text = UiKit.body_label("", 13, UiKit.TEXT_FADED)
		_next_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_next_text.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_next_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
		column.add_child(_next_text)

		_button = UiKit.styled_button("Learn", UiKit.OK, 18)
		_button.custom_minimum_size = Vector2(0, button_height)
		_button.pressed.connect(func() -> void: learn_pressed.emit(track_id))
		column.add_child(_button)

	## Re-reads the track against the current level and point pool. Called for
	## EVERY card after any purchase, because spending a point changes what the
	## other three can afford.
	func refresh(level: int, points: int, owned: int) -> void:
		var top := Talents.max_rank(track_id)
		_pips.set_values(owned, top)
		if owned > 0:
			_rank_note.text = str(Talents.rank_data(track_id, owned).get("name", ""))
			_rank_note.add_theme_color_override("font_color", UiKit.TEXT)
		else:
			_rank_note.text = "not begun"
			_rank_note.add_theme_color_override("font_color", UiKit.TEXT_FADED)

		if owned >= top:
			_next_title.text = "Mastered"
			_next_text.text = "Every rank of this track is yours."
			_button.text = "Mastered"
			_button.disabled = true
			return

		var next := owned + 1
		var data := Talents.rank_data(track_id, next)
		var cost := Talents.rank_cost(next)
		var need_level := Talents.rank_min_level(next)
		_next_title.text = "%s  ·  %d point%s" % [
			str(data.get("name", "")), cost, "" if cost == 1 else "s"]
		_next_text.text = str(data.get("text", ""))
		if level < need_level:
			_button.text = "Reach Level %d" % need_level
			_button.disabled = true
		elif points < cost:
			_button.text = "Needs %d point%s" % [cost, "" if cost == 1 else "s"]
			_button.disabled = true
		else:
			_button.text = "Learn  ·  %d point%s" % [cost, "" if cost == 1 else "s"]
			_button.disabled = false

	## A one-shot golden bloom so a purchase lands as a reward, not a form
	## submission. Cheap: one tween on one modulate, no extra nodes.
	func flash() -> void:
		modulate = Color(1.7, 1.55, 1.05)
		create_tween().tween_property(self, "modulate", Color.WHITE, 0.4)


func _ready() -> void:
	layer = 14
	var card := _card_size()
	var width := card.x * 2.0 + GRID_SEPARATION + SCROLLBAR_ALLOWANCE
	_scaffold = UiKit.modal_scaffold("Character",
		float(Balance.ui().get("character_scroll_height", 376)), width)
	add_child(_scaffold["root"])
	_scaffold["close"].custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


## Builds the whole sheet from scratch. Buying a rank does NOT come through
## here: it calls [method _refresh], which rewrites the values in place so the
## player never loses their scroll position mid-shopping-trip.
func rebuild() -> void:
	_stat_lines.clear()
	_cards.clear()
	for key in ["content", "header_row", "footer_row"]:
		for child in (_scaffold[key] as Node).get_children():
			(_scaffold[key] as Node).remove_child(child)
			child.queue_free()

	_build_header(_scaffold["header_row"])
	_build_stats(_scaffold["content"])
	_build_talents(_scaffold["content"])
	_build_respec(_scaffold["footer_row"])
	_refresh()


# --- Construction ------------------------------------------------------------

## Level, the XP bar and the heart row: the three things that answer "am I
## stronger than I was an hour ago" without a single hit-point number.
func _build_header(row: VBoxContainer) -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	row.add_child(top)

	var level_column := VBoxContainer.new()
	level_column.add_theme_constant_override("separation", 0)
	level_column.custom_minimum_size = Vector2(120, 0)
	top.add_child(level_column)
	_level_label = UiKit.body_label("", 30)
	level_column.add_child(_level_label)
	_echo_label = UiKit.body_label("", 14, UiKit.ACCENT_WARM)
	level_column.add_child(_echo_label)

	var xp_column := VBoxContainer.new()
	xp_column.add_theme_constant_override("separation", 4)
	xp_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	xp_column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(xp_column)
	_xp_caption = UiKit.body_label("", 14, UiKit.TEXT_FADED)
	xp_column.add_child(_xp_caption)
	_xp_bar = UiKit.InkBar.new(0.0, 18.0)
	xp_column.add_child(_xp_bar)
	_points_label = UiKit.body_label("", 16, UiKit.ACCENT_WARM)
	xp_column.add_child(_points_label)

	var hearts_row := HBoxContainer.new()
	hearts_row.add_theme_constant_override("separation", 10)
	row.add_child(hearts_row)
	var hearts_label := UiKit.body_label("TOUGHNESS", 13, UiKit.TEXT_FADED)
	hearts_label.custom_minimum_size = Vector2(120, 0)
	hearts_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hearts_row.add_child(hearts_label)
	# Hearts, never a number and never the current value: this is how much
	# punishment the build can absorb, which is a reward, not a status bar.
	_hearts = UiKit.PipRow.new(0, 0, "heart", 8.0, UiKit.HEART, 20,
		_card_size().x * 2.0 - 120.0)
	hearts_row.add_child(_hearts)


func _build_stats(content: VBoxContainer) -> void:
	content.add_child(UiKit.body_label("WHAT THAT MAKES YOU", 13, UiKit.TEXT_FADED))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 2)
	content.add_child(grid)
	for entry in [
		["attack", "Attack damage"],
		["reduction", "Damage reduction"],
		["gather", "Gather bonus"],
		["regen", "Recovery wait"],
		["xp", "Experience bonus"],
	]:
		var line := UiKit.StatLine.new(str(entry[1]), "—")
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_stat_lines[str(entry[0])] = line
		grid.add_child(line)


func _build_talents(content: VBoxContainer) -> void:
	content.add_child(UiKit.body_label("TALENTS", 13, UiKit.TEXT_FADED))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", int(GRID_SEPARATION))
	grid.add_theme_constant_override("v_separation", int(GRID_SEPARATION))
	content.add_child(grid)
	var button_height := _talent_button_height()
	for track_id in Talents.track_ids():
		var card := TrackCard.new(track_id, _card_size(), button_height)
		card.learn_pressed.connect(_on_learn)
		_cards[track_id] = card
		grid.add_child(card)


func _build_respec(row: VBoxContainer) -> void:
	if not bool(Balance.talents().get("respec_enabled", true)):
		return
	_respec = UiKit.styled_button("Reforge Talents", UiKit.DANGER, 18)
	_respec.custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
	_respec.pressed.connect(_on_respec)
	row.add_child(_respec)


# --- Live values -------------------------------------------------------------

## Rewrites every displayed value in place. Cheap enough to call on any change:
## a few label assignments plus at most five gated redraws.
func _refresh() -> void:
	var progression := sim.player.progression
	_level_label.text = "Lv %d" % progression.level
	_echo_label.text = "" if progression.echoes <= 0 else "✦ %d Echo%s" % [
		progression.echoes, "" if progression.echoes == 1 else "es"]
	_xp_caption.text = _xp_caption_text()
	_xp_bar.set_fraction(progression.level_fraction())
	_points_label.text = "" if progression.points <= 0 else "%d point%s to spend" % [
		progression.points, "" if progression.points == 1 else "s"]
	_hearts.set_values(sim.player.max_hp(), sim.player.max_hp())

	var values := _stat_values()
	for key: String in _stat_lines:
		_stat_lines[key].set_value(str(values.get(key, "—")))

	for track_id: String in _cards:
		_cards[track_id].refresh(progression.level, progression.points,
			progression.ranks_in(track_id))

	_refresh_respec()


func _xp_caption_text() -> String:
	var progression := sim.player.progression
	var percent := int(progression.level_fraction() * 100.0)
	if not progression.at_max_level():
		return "%d%% toward Level %d" % [percent, progression.level + 1]
	if progression.echoes >= int(Balance.leveling().get("max_echoes", 5)):
		return "Every Echo earned — nothing left to prove."
	return "%d%% toward Echo %d" % [percent, progression.echoes + 1]


## Derived stats in plain language. The gather bonus deliberately counts only
## talents and trinkets: tool bonuses depend on which node you are standing at,
## and the Equipment screen is where tools are explained.
func _stat_values() -> Dictionary:
	var player := sim.player
	var talent := player.talent_mods()
	var relic := player.relic_mods()
	var gather := int(talent.get("bonus_gather_yield", 0)) \
		+ int(relic.get("gather_bonus", 0))
	var reduction := player.damage_reduction(false)
	var xp_bonus := (player.xp_bonus_permille() - 1000) / 10
	return {
		"attack": "%d per swing" % player.attack_damage(),
		"reduction": "—" if reduction <= 0 else "−%d per blow" % reduction,
		"gather": "—" if gather <= 0 else "+%d per node" % gather,
		"regen": "%d s of quiet" % int(roundf(player.regen_seconds())),
		"xp": "—" if xp_bonus <= 0 else "+%d%%" % xp_bonus,
	}


func _refresh_respec() -> void:
	if _respec == null:
		return
	if sim.player.progression.spent.is_empty():
		_respec.text = "Nothing to reforge yet"
		_respec.disabled = true
	elif not _respec_allowed():
		_respec.text = "Reforging needs a quiet moment"
		_respec.disabled = true
	elif _respec_armed:
		_respec.text = "Tap again to refund every point"
		_respec.disabled = false
	else:
		_respec.text = "Reforge Talents"
		_respec.disabled = false


## Reforging rewrites the build, so it may not happen with a fight in progress.
func _respec_allowed() -> bool:
	if not bool(Balance.talents().get("respec_requires_out_of_combat", true)):
		return true
	return _out_of_combat()


func _out_of_combat() -> bool:
	if sim.boss_fight != null and sim.boss_fight.active:
		return false
	if sim.count_enemies_within(sim.player.pos, COMBAT_RADIUS) > 0:
		return false
	return sim.player.ticks_since_damage >= COMBAT_QUIET_TICKS


# --- Actions -----------------------------------------------------------------

func _on_learn(track_id: String) -> void:
	if not sim.player.progression.buy_rank(track_id):
		return
	_respec_armed = false
	_refresh()
	_cards[track_id].flash()
	talent_learned.emit(track_id)


func _on_respec() -> void:
	if sim.player.progression.spent.is_empty() or not _respec_allowed():
		return
	if not _respec_armed:
		_respec_armed = true
		_refresh_respec()
		return
	_respec_armed = false
	sim.player.progression.respec()
	# Giving back Vigor ranks lowers maximum health, so clamp what the hero is
	# carrying: without this a player could bank health by reforging in and out
	# of Vigor. (The clamp belongs in the sim the day anything else respecs.)
	sim.player.hp = clampi(sim.player.hp, 1, sim.player.max_hp())
	sim.player.hp_changed.emit(sim.player.hp, sim.player.max_hp())
	_refresh()


# --- Config ------------------------------------------------------------------

func _card_size() -> Vector2:
	var raw: Array = Balance.ui().get("character_card_size", [272, 184])
	if raw.size() < 2:
		return Vector2(272, 184)
	return Vector2(float(raw[0]), float(raw[1]))


## The configured card layout wants a 56 px button; the touch minimum wins,
## because a thumb does not care how neatly a column adds up.
func _talent_button_height() -> float:
	return maxf(UiKit.TOUCH_MIN, float(Balance.ui().get("talent_button_height", 56)))
