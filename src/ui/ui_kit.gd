class_name UiKit
## Shared UI construction helpers so every screen speaks the same visual
## language: chunky rounded panels, bold ink-outlined labels, fat buttons —
## matching the game's heavy-linework art style, and thumb-sized for touch.

const PANEL_BG := Color("f6eedc")
const PANEL_EDGE := Color("14141c")
const ACCENT := Color("5a8ad6")
const ACCENT_WARM := Color("f2c53d")
const TEXT := Color("2a2a33")
const TEXT_FADED := Color(0.16, 0.16, 0.2, 0.55)
const DANGER := Color("c85b4a")
const OK := Color("4a9a5a")
const HEART := Color("d1495b")
const PIP_EMPTY := Color(0.16, 0.16, 0.2, 0.16)

## Smallest edge any interactive control may have. The game is played with
## thumbs on a phone, so this outranks any tighter number a layout would like.
const TOUCH_MIN := 64.0


static func panel_style(bg := PANEL_BG, radius := 14, border := 3) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.set_corner_radius_all(radius)
	style.set_border_width_all(border)
	style.border_color = PANEL_EDGE
	style.set_content_margin_all(14)
	return style


static func button_style(bg: Color, pressed := false) -> StyleBoxFlat:
	var style := panel_style(bg.darkened(0.12) if pressed else bg, 12, 3)
	style.set_content_margin_all(10)
	if pressed:
		style.set_border_width_all(2)
	return style


static func styled_button(text: String, bg := ACCENT, font_size := 20) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_stylebox_override("normal", button_style(bg))
	button.add_theme_stylebox_override("hover", button_style(bg.lightened(0.08)))
	button.add_theme_stylebox_override("pressed", button_style(bg, true))
	button.add_theme_stylebox_override("disabled", button_style(Color("b8b2a8")))
	button.add_theme_color_override("font_color", Color.WHITE)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.6))
	button.add_theme_color_override("font_outline_color", PANEL_EDGE)
	button.add_theme_constant_override("outline_size", 4)
	button.add_theme_font_size_override("font_size", font_size)
	return button


static func title_label(text: String, size := 30) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_outline_color", PANEL_EDGE)
	label.add_theme_constant_override("outline_size", 8)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return label


static func body_label(text: String, size := 18, color := TEXT) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


## A Control that draws one item icon (used in lists and reveals).
class ItemIconControl:
	extends Control
	var item_id := ""

	func _init(id: String, size := 48.0) -> void:
		item_id = id
		custom_minimum_size = Vector2(size, size)

	func _draw() -> void:
		Art.item_icon(self, item_id, custom_minimum_size / 2.0, custom_minimum_size.y * 0.8)


## A fixed (non-scrolling) row for [method modal_scaffold]. It hides itself
## while empty so every screen that never asks for one keeps its old layout to
## the pixel — an empty but visible container would still spend a separation.
static func _fixed_row() -> VBoxContainer:
	var row := VBoxContainer.new()
	row.visible = false
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 6)
	# child_order_changed (not child_entered_tree) so the reveal also works for
	# a screen that fills its rows before the scaffold is added to the tree.
	row.child_order_changed.connect(func() -> void:
		row.visible = row.get_child_count() > 0)
	return row


## Full-screen dim + centered panel scaffold shared by all pause screens.
##
## Returns `root`, `content` (inside the scroll), `close`, `panel`, `column`,
## `scroll`, and the two fixed rows `header_row` / `footer_row` that sit
## immediately above and below the scroll area. The rows stay hidden until
## something is put in them, so the four v1 screens are untouched.
##
## `scroll_height` and `width` default to the v1 geometry; the character sheet
## overrides both because its talent grid is sized from `ui.character_*`.
static func modal_scaffold(title: String, scroll_height := 380.0,
		width := 560.0) -> Dictionary:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP

	var dim := ColorRect.new()
	dim.color = Color(0.06, 0.06, 0.1, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", panel_style())
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	column.custom_minimum_size = Vector2(width, 0)
	panel.add_child(column)

	var header := title_label(title, 26)
	header.add_theme_color_override("font_color", TEXT)
	header.add_theme_constant_override("outline_size", 0)
	column.add_child(header)

	var header_row := _fixed_row()
	column.add_child(header_row)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(width, scroll_height)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	scroll.add_child(content)

	var footer_row := _fixed_row()
	column.add_child(footer_row)

	var close := styled_button("Close", DANGER)
	column.add_child(close)

	return {"root": root, "content": content, "close": close, "panel": panel,
		"column": column, "scroll": scroll,
		"header_row": header_row, "footer_row": footer_row}


## One row card: icon + text column + optional action button.
static func row_card(item_id: String, title: String, subtitle: String,
		action: Button = null) -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", panel_style(Color("fffaf0"), 10, 2))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	if item_id != "":
		row.add_child(ItemIconControl.new(item_id))
	var text_column := VBoxContainer.new()
	text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text_column.add_child(body_label(title, 19))
	if subtitle != "":
		var sub := body_label(subtitle, 15, TEXT_FADED)
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text_column.add_child(sub)
	row.add_child(text_column)
	if action != null:
		action.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(action)
	return card


# --- Character-sheet building blocks -----------------------------------------

## A row of pips: the sanctioned numberless readout. Hearts show how tough you
## have become (the ONE place max health may be seen, because it is a count you
## feel rather than a number you read), dots show ranks owned in a talent track.
##
## `max_width` shrinks the pips instead of overflowing, so a level-40 hero with
## 29 hearts still fits the header a level-1 hero was laid out for.
class PipRow:
	extends Control

	var filled := 0
	var total := 0
	var shape := "dot"
	var pip_radius := 8.0
	var spacing := 6.0
	var per_row := 20
	var max_width := 0.0
	var fill_color := ACCENT

	var _radius := 8.0

	func _init(filled_: int, total_: int, shape_ := "dot", radius := 8.0,
			color := ACCENT, per_row_ := 20, max_width_ := 0.0) -> void:
		filled = filled_
		total = total_
		shape = shape_
		pip_radius = radius
		fill_color = color
		per_row = maxi(1, per_row_)
		max_width = max_width_
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_resize()

	func set_values(filled_: int, total_: int) -> void:
		if filled_ == filled and total_ == total:
			return
		filled = filled_
		total = total_
		_resize()
		queue_redraw()

	func _resize() -> void:
		var count := maxi(total, 1)
		var columns := mini(count, per_row)
		var rows := int(ceilf(float(count) / float(per_row)))
		_radius = pip_radius
		if max_width > 0.0:
			var needed := columns * (pip_radius * 2.0 + spacing)
			if needed > max_width:
				_radius = maxf(3.0, (max_width / float(columns) - spacing) / 2.0)
		var step := _radius * 2.0 + spacing
		custom_minimum_size = Vector2(columns * step, rows * step)

	func _draw() -> void:
		var step := _radius * 2.0 + spacing
		for i in total:
			var center := Vector2(
				(i % per_row) * step + step / 2.0,
				(i / per_row) * step + step / 2.0)
			if shape == "heart":
				_heart(center, _radius, fill_color if i < filled else PIP_EMPTY)
			elif i < filled:
				Art.circle(self, center, _radius * 0.8, fill_color, 2.0)
			else:
				draw_arc(center, _radius * 0.8, 0.0, TAU, 12, PANEL_EDGE, 2.0)

	## Two lobes and a wedge — the ink underlay is drawn first so overlapping
	## fills never paint over each other's outline.
	func _heart(c: Vector2, r: float, fill: Color) -> void:
		var lobe := r * 0.54
		var left := c + Vector2(-r * 0.42, -r * 0.26)
		var right := c + Vector2(r * 0.42, -r * 0.26)
		var wedge := PackedVector2Array([
			c + Vector2(-r * 0.94, -r * 0.10),
			c + Vector2(r * 0.94, -r * 0.10),
			c + Vector2(0.0, r * 1.02),
		])
		var ink_wedge := PackedVector2Array()
		for p in wedge:
			ink_wedge.append(c + (p - c) * 1.20)
		draw_circle(left, lobe + 1.8, PANEL_EDGE)
		draw_circle(right, lobe + 1.8, PANEL_EDGE)
		draw_colored_polygon(ink_wedge, PANEL_EDGE)
		draw_circle(left, lobe, fill)
		draw_circle(right, lobe, fill)
		draw_colored_polygon(wedge, fill)


## A chunky ink-outlined progress bar (XP toward the next level or Echo).
## Three draw commands, and it only redraws when the value actually moved.
class InkBar:
	extends Control

	var fraction := 0.0
	var fill_color := ACCENT_WARM
	var track_color := Color(0.16, 0.16, 0.2, 0.14)

	func _init(fraction_ := 0.0, height := 18.0, fill := ACCENT_WARM) -> void:
		fraction = clampf(fraction_, 0.0, 1.0)
		fill_color = fill
		custom_minimum_size = Vector2(0, height)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_fraction(value: float) -> void:
		var clamped := clampf(value, 0.0, 1.0)
		if absf(clamped - fraction) < 0.001:
			return
		fraction = clamped
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), PANEL_EDGE)
		var inner := Rect2(3, 3, size.x - 6, size.y - 6)
		draw_rect(inner, track_color)
		if fraction > 0.0:
			draw_rect(Rect2(inner.position, Vector2(inner.size.x * fraction, inner.size.y)),
				fill_color)


## "Label ............ value" — the plain-language stat readout. Keeping the
## value label reachable means a screen can refresh a number without rebuilding
## its whole tree (and losing the player's scroll position).
class StatLine:
	extends HBoxContainer

	var value_label: Label

	func _init(label: String, value: String, value_color := ACCENT) -> void:
		add_theme_constant_override("separation", 8)
		var name_label := UiKit.body_label(label, 15, UiKit.TEXT_FADED)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(name_label)
		value_label = UiKit.body_label(value, 16, value_color)
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		add_child(value_label)

	func set_value(text: String) -> void:
		value_label.text = text


## Category tabs for screens with more entries than one list should hold.
## Every tab is a full-height touch target; selection is visual only, the
## screen decides what a tab means.
class TabStrip:
	extends HBoxContainer

	signal tab_selected(index: int)

	var current := 0

	var _buttons: Array[Button] = []

	func _init(labels: PackedStringArray, current_ := 0) -> void:
		add_theme_constant_override("separation", 6)
		current = clampi(current_, 0, maxi(labels.size() - 1, 0))
		for i in labels.size():
			var button := UiKit.styled_button(labels[i], UiKit.ACCENT, 16)
			button.custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var index := i
			button.pressed.connect(func() -> void:
				set_current(index)
				tab_selected.emit(index))
			_buttons.append(button)
			add_child(button)
		_restyle()

	func set_current(index: int) -> void:
		if index == current:
			return
		current = index
		_restyle()

	## The unselected tabs go quiet rather than grey: a disabled-looking tab
	## reads as "you cannot have this", which is the wrong message entirely.
	func _restyle() -> void:
		for i in _buttons.size():
			var chosen := i == current
			var bg := UiKit.ACCENT if chosen else Color("c9c2b4")
			_buttons[i].add_theme_stylebox_override("normal", UiKit.button_style(bg))
			_buttons[i].add_theme_stylebox_override("hover",
				UiKit.button_style(bg.lightened(0.08)))
			_buttons[i].add_theme_stylebox_override("pressed", UiKit.button_style(bg, true))
