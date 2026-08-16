class_name InventoryScreen
extends CanvasLayer
## Full-page inventory: every item with its icon, name and count.

signal closed

var sim: GameSim
var _scaffold: Dictionary


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Inventory")
	add_child(_scaffold["root"])
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	for child in content.get_children():
		child.queue_free()

	var items := sim.player.inventory.all_items()
	if items.is_empty():
		var empty := UiKit.body_label("Your pockets are empty.\nBump into trees to gather wood!",
			18, UiKit.TEXT_FADED)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		content.add_child(empty)
		return

	var ids := items.keys()
	ids.sort_custom(func(a: String, b: String) -> bool:
		var kind_order := {"resource": 0, "weapon": 1, "armor": 2}
		var ka: int = kind_order.get(Balance.item_kind(a), 3)
		var kb: int = kind_order.get(Balance.item_kind(b), 3)
		if ka != kb:
			return ka < kb
		return a < b)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	content.add_child(grid)

	for id in ids:
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UiKit.panel_style(Color("fffaf0"), 10, 2))
		card.custom_minimum_size = Vector2(176, 0)
		var column := VBoxContainer.new()
		column.alignment = BoxContainer.ALIGNMENT_CENTER
		card.add_child(column)
		var icon_center := CenterContainer.new()
		icon_center.add_child(UiKit.ItemIconControl.new(id, 52.0))
		column.add_child(icon_center)
		var name_label := UiKit.body_label(Balance.item_name(id), 16)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(name_label)
		var count_label := UiKit.body_label("× %d" % items[id], 18, UiKit.ACCENT)
		count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(count_label)
		grid.add_child(card)
