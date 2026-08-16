class_name TradePopup
extends CanvasLayer
## Modal trade offer: shows what the villager wants and gives; Accept is
## disabled when the player can't afford it. Trades are repeatable.

signal finished(accepted: bool)

var sim: GameSim
var villager_id := ""
var trade: Dictionary = {}


func _ready() -> void:
	layer = 15
	var scaffold := UiKit.modal_scaffold("Villager's Trade")
	add_child(scaffold["root"])
	var content: VBoxContainer = scaffold["content"]

	content.add_child(UiKit.body_label("“Care to trade, traveler?”", 18, UiKit.TEXT_FADED))

	content.add_child(UiKit.body_label("YOU GIVE", 14, UiKit.TEXT_FADED))
	var give: Dictionary = trade.get("give", {})
	for id in give:
		var have := sim.player.inventory.count(str(id))
		var need := int(give[id])
		var row := UiKit.row_card(str(id), "%d × %s" % [need, Balance.item_name(str(id))],
			"you have %d" % have)
		if have < need:
			row.modulate = Color(1, 0.75, 0.75)
		content.add_child(row)

	content.add_child(UiKit.body_label("YOU GET", 14, UiKit.TEXT_FADED))
	var get_goods: Dictionary = trade.get("get", {})
	for id in get_goods:
		content.add_child(UiKit.row_card(str(id),
			"%d × %s" % [int(get_goods[id]), Balance.item_name(str(id))], ""))

	var affordable := sim.player.inventory.has_all(give)
	var accept := UiKit.styled_button("Accept Trade", UiKit.OK if affordable else UiKit.TEXT_FADED, 20)
	accept.disabled = not affordable
	accept.pressed.connect(func() -> void:
		var ok := sim.execute_trade(villager_id, trade)
		finished.emit(ok))
	content.add_child(accept)

	var close: Button = scaffold["close"]
	close.text = "Not today"
	close.pressed.connect(func() -> void: finished.emit(false))
