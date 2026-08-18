class_name InventoryScreen
extends CanvasLayer
## Full-page inventory: everything you carry, grouped by what it is for.
##
## Sixty-one items in one flat icon grid is a wall, so the page is sectioned by
## KIND in the order a player thinks about them — raw stuff first, then the
## things you make from it, then the things you fight with. Inside a section
## the icon grid survives untouched, because scanning icons is faster than
## reading names and that is what an inventory is for.
##
## Two kinds earn full-width rows instead of grid cells, because a picture
## cannot say what they need to say:
##
## * SUPPLIES carry the only interactive control on this page — the Auto-use
##   toggle. The game has three inputs and none of them is "use item", so a
##   supply fires itself; the player's decision is a POLICY, set while paused.
##   The trigger is therefore spelled out in a plain sentence next to the
##   switch: arming something you cannot predict is not a decision.
## * TRINKETS carry their flavour line, which is the only place in the game it
##   is ever shown, and the reason a one-slot socket feels like a keepsake.

signal closed

## Section order. Raw materials first (what you just picked up), gear last
## (what you already chose). Kinds the data adds later are appended under a
## catch-all header rather than silently vanishing.
const KIND_ORDER: PackedStringArray = ["resource", "material", "tool", "consumable",
	"weapon", "armor", "trinket", "key"]
const KIND_LABELS := {
	"resource": "RESOURCES",
	"material": "MATERIALS",
	"tool": "TOOLS",
	"consumable": "SUPPLIES",
	"weapon": "WEAPONS",
	"armor": "ARMOR",
	"trinket": "TRINKETS",
	"key": "KEYS",
}

const GRID_COLUMNS := 3
const CARD_WIDTH := 176.0
const TOGGLE_SIZE := Vector2(128, 64)

var sim: GameSim
var _scaffold: Dictionary


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Inventory")
	add_child(_scaffold["root"])
	_scaffold["close"].custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	CraftingScreen.clear_children(content)

	var items := sim.player.inventory.all_items()
	if items.is_empty():
		var empty := UiKit.body_label("Your pockets are empty.\nBump into trees to gather wood!",
			18, UiKit.TEXT_FADED)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		content.add_child(empty)
		return

	for kind: String in _kinds_present(items):
		var ids := _ids_of_kind(items, kind)
		if ids.is_empty():
			continue
		content.add_child(UiKit.body_label(_kind_label(kind), 15, UiKit.TEXT_FADED))
		match kind:
			"consumable":
				for id: String in ids:
					content.add_child(_supply_row(id, int(items[id])))
			"trinket":
				for id: String in ids:
					content.add_child(_trinket_row(id))
			_:
				content.add_child(_icon_grid(ids, items))


# --- Sections ----------------------------------------------------------------

## Every kind actually held, spec'd order first and anything unforeseen last.
func _kinds_present(items: Dictionary) -> Array:
	var out: Array = []
	for kind in KIND_ORDER:
		out.append(kind)
	for id: String in items:
		var kind := Balance.item_kind(id)
		if not out.has(kind):
			out.append(kind)
	return out


## Ids of one kind, in tier order — so a section reads as the ladder the player
## climbed rather than as an alphabet.
func _ids_of_kind(items: Dictionary, kind: String) -> Array:
	var out: Array = []
	for id: String in items:
		if Balance.item_kind(id) == kind:
			out.append(id)
	out.sort_custom(func(a: String, b: String) -> bool:
		var ta := Balance.item_tier(a)
		var tb := Balance.item_tier(b)
		if ta != tb:
			return ta < tb
		return a < b)
	return out


static func _kind_label(kind: String) -> String:
	return str(KIND_LABELS.get(kind, kind.to_upper()))


func _icon_grid(ids: Array, items: Dictionary) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = GRID_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	for id: String in ids:
		grid.add_child(_grid_card(id, int(items[id])))
	return grid


func _grid_card(id: String, count: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UiKit.panel_style(Color("fffaf0"), 10, 2))
	card.custom_minimum_size = Vector2(CARD_WIDTH, 0)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	card.add_child(column)
	var icon_center := CenterContainer.new()
	icon_center.add_child(UiKit.ItemIconControl.new(id, 52.0))
	column.add_child(icon_center)
	column.add_child(_centered(Balance.item_name(id), 16, UiKit.TEXT))
	column.add_child(_centered("× %d" % count, 18, UiKit.ACCENT))
	if _is_equipped(id):
		column.add_child(_centered("worn", 13, UiKit.ACCENT_WARM))
	return card


## Full-width row: icon, what it is, when it goes off, and the switch that
## decides whether it may.
func _supply_row(id: String, count: int) -> PanelContainer:
	var armed := Consumables.is_armed(sim.player, id)

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UiKit.panel_style(Color("fffaf0"), 10, 2))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	row.add_child(UiKit.ItemIconControl.new(id))

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(column)
	column.add_child(UiKit.body_label("%s   × %d" % [Balance.item_name(id), count], 19))
	column.add_child(CraftingScreen.wrapped_label(
		CraftingScreen.supply_line(id), 15, UiKit.TEXT_FADED))

	var toggle := UiKit.styled_button("", UiKit.OK if armed else CraftingScreen.MUTED, 15)
	toggle.custom_minimum_size = TOGGLE_SIZE
	toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toggle.toggle_mode = true
	toggle.button_pressed = armed
	_style_toggle(toggle, armed)
	# Restyled in place rather than through rebuild(): flipping a switch must
	# not throw the player back to the top of a long inventory.
	toggle.toggled.connect(func(on: bool) -> void:
		Consumables.set_armed(sim.player, id, on)
		_style_toggle(toggle, on))
	row.add_child(toggle)
	return card


static func _style_toggle(toggle: Button, armed: bool) -> void:
	toggle.text = "Auto-use\nON" if armed else "Auto-use\nOFF"
	var bg := UiKit.OK if armed else CraftingScreen.MUTED
	toggle.add_theme_stylebox_override("normal", UiKit.button_style(bg))
	toggle.add_theme_stylebox_override("hover", UiKit.button_style(bg.lightened(0.08)))
	toggle.add_theme_stylebox_override("pressed", UiKit.button_style(bg, true))


func _trinket_row(id: String) -> PanelContainer:
	var lines: PackedStringArray = []
	var flavor := Relics.flavor(id)
	if flavor == "":
		flavor = str(Balance.item(id).get("flavor", ""))
	if flavor != "":
		lines.append(flavor)
	var effect := CraftingScreen.trinket_line(id)
	if effect != "":
		lines.append(effect)
	var title := Relics.display_name(id)
	if _is_equipped(id):
		title += "    · worn"
	return UiKit.row_card(id, title, "\n".join(lines))


# --- Helpers -----------------------------------------------------------------

func _is_equipped(id: String) -> bool:
	return id != "" and (id == sim.player.weapon_id or id == sim.player.armor_id
		or id == sim.player.trinket_id)


static func _centered(text: String, size: int, color: Color) -> Label:
	var label := UiKit.body_label(text, size, color)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return label
