class_name PauseMenu
extends CanvasLayer
## The pause state: the hero (screen center) becomes surrounded by four
## floating buttons — Inventory, Crafting, Equipment, Quests — as the spec
## demands. Selecting one opens its full page.

signal open_screen(which: String)  # "inventory" | "crafting" | "equipment" | "quests"
signal resume_pressed

const BUTTON_OFFSET := 168.0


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

	var resume := UiKit.styled_button("Resume", UiKit.OK, 22)
	resume.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	resume.position = Vector2(-80, -110)
	resume.custom_minimum_size = Vector2(160, 56)
	resume.pressed.connect(func() -> void: resume_pressed.emit())
	add_child(resume)
