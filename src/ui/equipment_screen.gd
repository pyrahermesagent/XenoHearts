class_name EquipmentScreen
extends CanvasLayer
## Full-page equipment: equip owned weapons and armor.

signal closed
signal equipped(item_id: String)

var sim: GameSim
var _scaffold: Dictionary


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Equipment")
	add_child(_scaffold["root"])
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	for child in content.get_children():
		child.queue_free()

	_add_section(content, "Weapon", "weapon", sim.player.weapon_id, "Bare hands")
	_add_section(content, "Armor", "armor", sim.player.armor_id,
		"No armor (%d HP)" % sim.player.base_hp())


func _add_section(content: VBoxContainer, title: String, kind: String,
		equipped_id: String, none_text: String) -> void:
	var header := UiKit.body_label(title.to_upper(), 15, UiKit.TEXT_FADED)
	content.add_child(header)

	var current_text := Balance.item_name(equipped_id) if equipped_id != "" else none_text
	var current := UiKit.row_card(equipped_id, "Equipped:  " + current_text,
		_stats_for(equipped_id, kind))
	content.add_child(current)

	var owned: Array[String] = []
	for id in sim.player.inventory.all_items():
		if Balance.item_kind(id) == kind:
			owned.append(id)
	owned.sort()

	if owned.is_empty():
		content.add_child(UiKit.body_label(
			"    None owned yet — craft some, or find one in a treasure chest.",
			15, UiKit.TEXT_FADED))
		return

	for id in owned:
		if id == equipped_id:
			continue
		var button := UiKit.styled_button("Equip", UiKit.ACCENT, 17)
		button.pressed.connect(func() -> void:
			if sim.player.equip(id):
				equipped.emit(id)
				rebuild())
		content.add_child(UiKit.row_card(id, Balance.item_name(id), _stats_for(id, kind), button))


func _stats_for(id: String, kind: String) -> String:
	if id == "":
		return "Damage %d · hits the hex ahead" % int(Balance.player().get("unarmed_damage", 1)) \
			if kind == "weapon" else ""
	if kind == "weapon" and Balance.weapons().has(id):
		var w: Dictionary = Balance.weapons()[id]
		return "Damage %d · %s · %s" % [int(w.get("damage", 1)),
			CraftingScreen.pattern_name(str(w.get("pattern", "line1"))),
			"attacks every 2nd tick" if int(w.get("period_ticks", 1)) > 1 else "attacks every tick"]
	if kind == "armor" and Balance.armors().has(id):
		return "+%d HP (max %d)" % [int(Balance.armors()[id].get("bonus_hp", 0)),
			sim.player.base_hp() + int(Balance.armors()[id].get("bonus_hp", 0))]
	return ""
