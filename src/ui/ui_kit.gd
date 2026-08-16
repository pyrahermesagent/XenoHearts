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


## Full-screen dim + centered panel scaffold shared by all pause screens.
static func modal_scaffold(title: String) -> Dictionary:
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
	column.custom_minimum_size = Vector2(560, 0)
	panel.add_child(column)

	var header := title_label(title, 26)
	header.add_theme_color_override("font_color", TEXT)
	header.add_theme_constant_override("outline_size", 0)
	column.add_child(header)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(560, 380)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 8)
	scroll.add_child(content)

	var close := styled_button("Close", DANGER)
	column.add_child(close)

	return {"root": root, "content": content, "close": close, "panel": panel}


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
