class_name PauseMenu
extends CanvasLayer
## The pause state: the hero (screen center) becomes surrounded by four
## floating buttons — Inventory, Crafting, Equipment, Quests — as the spec
## demands. Selecting one opens its full page.
##
## The hero portrait in the middle is the fifth affordance and NOT a fifth
## button: it is the player's own face, so tapping it to ask "who am I now"
## needs no teaching. It carries the XP ring and the unspent-talent badge,
## which is why the four spec'd buttons never had to grow a "Character" one.

signal open_screen(which: String)  # "inventory" | "crafting" | "equipment" | "quests" | "character"
signal resume_pressed

const BUTTON_OFFSET := 168.0

var _hero: HeroButton
var _level := 1
var _fraction := 0.0
var _unspent := 0


class RadialButton:
	extends Button
	var kind := ""

	func _init(kind_: String, label_text: String) -> void:
		kind = kind_
		custom_minimum_size = Vector2(96, 96)
		focus_mode = Control.FOCUS_NONE
		text = ""
		add_theme_stylebox_override("normal", UiKit.panel_style(Color(0.96, 0.93, 0.86, 0.95), 48, 3))
		add_theme_stylebox_override("hover", UiKit.panel_style(Color(1, 0.98, 0.9, 1.0), 48, 3))
		add_theme_stylebox_override("pressed", UiKit.panel_style(Color(0.85, 0.8, 0.7, 1.0), 48, 4))
		var label := UiKit.title_label(label_text, 15)
		label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		label.position = Vector2(-60, 2)
		label.custom_minimum_size = Vector2(120, 0)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)

	func _draw() -> void:
		var c := size / 2.0 + Vector2(0, -4)
		var ink := Art.INK
		match kind:
			"inventory":
				# Satchel.
				draw_rect(Rect2(c.x - 18, c.y - 10, 36, 26), ink)
				draw_rect(Rect2(c.x - 15, c.y - 7, 30, 20), Art.CHEST_WOOD)
				draw_arc(c + Vector2(0, -9), 12.0, PI, TAU, 10, ink, 5.0)
				draw_rect(Rect2(c.x - 4, c.y - 2, 8, 8), Art.CHEST_TRIM)
			"crafting":
				Art._icon_hammer(self, c, 40.0)
			"equipment":
				Art._icon_armor(self, c, 40.0, "iron_armor")
			"quests":
				# Scroll.
				draw_rect(Rect2(c.x - 14, c.y - 18, 28, 36), ink)
				draw_rect(Rect2(c.x - 11, c.y - 15, 22, 30), Color("f6eedc"))
				for i in 3:
					draw_line(Vector2(c.x - 7, c.y - 8 + i * 8),
						Vector2(c.x + 7, c.y - 8 + i * 8), ink, 2.0)


## The hero at screen centre: portrait, a golden XP ring around it, and a badge
## when there are talent points waiting to be spent. Tapping it opens the
## Character sheet.
class HeroButton:
	extends Button

	var level := 1
	var fraction := 0.0
	var unspent := 0

	var _level_label: Label
	var _pulse := 0.0
	var _redraw_accum := 0.0

	func _init(diameter: float) -> void:
		custom_minimum_size = Vector2(diameter, diameter)
		pivot_offset = Vector2(diameter, diameter) / 2.0
		focus_mode = Control.FOCUS_NONE
		text = ""
		var radius := int(diameter / 2.0)
		add_theme_stylebox_override("normal",
			UiKit.panel_style(Color(0.96, 0.93, 0.86, 0.95), radius, 3))
		add_theme_stylebox_override("hover",
			UiKit.panel_style(Color(1, 0.98, 0.9, 1.0), radius, 3))
		add_theme_stylebox_override("pressed",
			UiKit.panel_style(Color(0.85, 0.8, 0.7, 1.0), radius, 4))

		_level_label = UiKit.title_label("Lv 1", 17)
		_level_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		_level_label.position = Vector2(-60, -30)
		_level_label.custom_minimum_size = Vector2(120, 0)
		_level_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_level_label)

		var caption := UiKit.title_label("Character", 15)
		caption.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
		caption.position = Vector2(-60, 4)
		caption.custom_minimum_size = Vector2(120, 0)
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(caption)

	func set_progression(level_: int, fraction_: float, unspent_: int) -> void:
		level = level_
		fraction = clampf(fraction_, 0.0, 1.0)
		unspent = maxi(unspent_, 0)
		_level_label.text = "Lv %d" % level
		if unspent <= 0:
			scale = Vector2.ONE
		queue_redraw()

	## The badge is the only animated thing in the pause menu, so it is also the
	## only reason to run a frame here: no points waiting, no work at all, and
	## the redraw is gated to the view layer's 12 Hz discipline.
	func _process(delta: float) -> void:
		if unspent <= 0:
			return
		var cfg := Balance.ui()
		_pulse = fmod(_pulse + delta * float(cfg.get("character_button_pulse_hz", 0.8)), 1.0)
		var swell := 0.5 - 0.5 * cos(_pulse * TAU)
		var peak := float(cfg.get("character_button_pulse_scale", 1.04))
		scale = Vector2.ONE * lerpf(1.0, peak, swell)
		_redraw_accum += delta
		if _redraw_accum >= 1.0 / 12.0:
			_redraw_accum = 0.0
			queue_redraw()

	func _draw() -> void:
		var center := size / 2.0
		var ring := size.x * 0.5 - 9.0
		draw_arc(center, ring, 0.0, TAU, 48, Color(0.16, 0.16, 0.2, 0.16), 6.0)
		if fraction > 0.0:
			# Starts at twelve o'clock and fills clockwise, like the XP arc the
			# player already reads under the hero in the world.
			draw_arc(center, ring, -PI / 2.0, -PI / 2.0 + TAU * fraction, 48,
				UiKit.ACCENT_WARM, 6.0)

		draw_set_transform(center + Vector2(0, -size.y * 0.07), 0.0, Vector2.ONE)
		Art.hero(self, size.y * 0.42, 0.0)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		if unspent > 0:
			_badge(center + Vector2(ring, -ring) * 0.72)

	## Same golden dot the HUD parks on the pause button, one step larger and
	## carrying the count — this is where that dot was pointing all along.
	func _badge(at: Vector2) -> void:
		var cfg: Dictionary = Balance.ui().get("talent_dot", {})
		var radius := float(cfg.get("radius_px", 9)) * 1.5
		var min_alpha := float(cfg.get("pulse_alpha_min", 0.65))
		var alpha := lerpf(min_alpha, 1.0, 0.5 - 0.5 * cos(_pulse * TAU))
		draw_circle(at, radius + float(cfg.get("outline_px", 2)), Art.INK)
		draw_circle(at, radius, Color(UiKit.ACCENT_WARM, alpha))
		var font := get_theme_default_font()
		if font == null:
			return
		var font_size := int(radius * 1.25)
		draw_string(font, at + Vector2(-radius, font_size * 0.36), str(unspent),
			HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, font_size, Art.INK)


func _ready() -> void:
	layer = 12
	visible = false

	var dim := ColorRect.new()
	dim.color = Color(0.06, 0.06, 0.12, 0.35)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)

	var title := UiKit.title_label("PAUSED", 40)
	title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title.position = Vector2(-200, 40)
	title.custom_minimum_size = Vector2(400, 0)
	add_child(title)

	var hint := UiKit.title_label("Game saved · press pause again to continue", 15)
	hint.set_anchors_preset(Control.PRESET_CENTER_TOP)
	hint.position = Vector2(-260, 96)
	hint.custom_minimum_size = Vector2(520, 0)
	add_child(hint)

	# The four buttons surround the hero, who sits at screen center.
	var anchor := Control.new()
	anchor.set_anchors_preset(Control.PRESET_CENTER)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(anchor)

	var placements := [
		["inventory", "Inventory", Vector2(-1, -0.62)],
		["crafting", "Crafting", Vector2(1, -0.62)],
		["equipment", "Equipment", Vector2(-1, 0.62)],
		["quests", "Quests", Vector2(1, 0.62)],
	]
	for p in placements:
		var button := RadialButton.new(p[0], p[1])
		var direction: Vector2 = p[2]
		button.position = direction * BUTTON_OFFSET - button.custom_minimum_size / 2.0
		var which: String = p[0]
		button.pressed.connect(func() -> void: open_screen.emit(which))
		anchor.add_child(button)

	_hero = HeroButton.new(float(Balance.ui().get("character_button_size", 148)))
	_hero.position = -_hero.custom_minimum_size / 2.0
	_hero.pressed.connect(func() -> void: open_screen.emit("character"))
	anchor.add_child(_hero)
	_hero.set_progression(_level, _fraction, _unspent)
	# The badge pulse is the only per-frame work this menu does, so it runs
	# only while the menu is actually on screen.
	_hero.set_process(visible)
	visibility_changed.connect(func() -> void: _hero.set_process(visible))

	var resume := UiKit.styled_button("Resume", UiKit.OK, 22)
	resume.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	resume.position = Vector2(-80, -110)
	resume.custom_minimum_size = Vector2(160, 56)
	resume.pressed.connect(func() -> void: resume_pressed.emit())
	add_child(resume)


## Feeds the centre portrait: level, progress toward the next level (or Echo),
## and how many talent points are waiting. Cached so a call that lands before
## _ready still shows up once the portrait exists.
func set_progression(level: int, fraction: float, unspent: int) -> void:
	_level = level
	_fraction = fraction
	_unspent = unspent
	if _hero != null:
		_hero.set_progression(level, fraction, unspent)
