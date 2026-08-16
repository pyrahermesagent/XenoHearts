class_name CraftingScreen
extends CanvasLayer
## Full-page crafting: one row per recipe with costs and a Craft button.

signal closed
signal crafted(item_id: String)

var sim: GameSim
var _scaffold: Dictionary


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Crafting")
	add_child(_scaffold["root"])
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	for child in content.get_children():
		child.queue_free()

	for item_id: String in Crafting.craftable_items():
		var recipe := Crafting.recipe_for(item_id)
		var can := Crafting.can_craft(item_id, sim.player.inventory)

		var cost_parts: PackedStringArray = []
		for res_id in recipe:
			cost_parts.append("%d/%d %s" % [
				sim.player.inventory.count(res_id), int(recipe[res_id]),
				Balance.item_name(str(res_id))])
		var subtitle := "Needs:  " + "  ·  ".join(cost_parts) + "\n" + _stats_line(item_id)

		var button := UiKit.styled_button("Craft", UiKit.OK if can else UiKit.TEXT_FADED, 17)
		button.disabled = not can
		button.pressed.connect(func() -> void:
			if sim.craft(item_id):
				crafted.emit(item_id)
				rebuild())

		content.add_child(UiKit.row_card(item_id, Balance.item_name(item_id), subtitle, button))


static func _stats_line(item_id: String) -> String:
	if Balance.weapons().has(item_id):
		var w: Dictionary = Balance.weapons()[item_id]
		return "Damage %d · %s · %s" % [int(w.get("damage", 1)),
			pattern_name(str(w.get("pattern", "line1"))),
			"slow" if int(w.get("period_ticks", 1)) > 1 else "every tick"]
	if Balance.armors().has(item_id):
		return "+%d HP" % int(Balance.armors()[item_id].get("bonus_hp", 0))
	return ""


static func pattern_name(pattern: String) -> String:
	match pattern:
		"line2":
			return "reaches 2 hexes ahead"
		"arc3":
			return "sweeps a 3-hex arc"
		"all6":
			return "hits all 6 neighbors"
		_:
			return "hits the hex ahead"
