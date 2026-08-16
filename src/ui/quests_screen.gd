class_name QuestsScreen
extends CanvasLayer
## Full-page quest journal: active side quests with live progress, then the
## roll of completed ones.

signal closed

var sim: GameSim
var _scaffold: Dictionary


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Side Quests")
	add_child(_scaffold["root"])
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	for child in content.get_children():
		child.queue_free()

	content.add_child(UiKit.body_label("ACTIVE", 15, UiKit.TEXT_FADED))
	if sim.quests.active.is_empty():
		content.add_child(UiKit.body_label(
			"    No active quests. Villagers with a golden “!” have work for you.",
			15, UiKit.TEXT_FADED))
	for villager_id in sim.quests.active:
		var quest: Dictionary = sim.quests.active[villager_id]
		content.add_child(UiKit.row_card(_quest_icon(quest), Offers.quest_text(quest),
			"%s\nReward: %s" % [_progress_text(quest), Offers.reward_text(quest.get("reward", {}))]))

	content.add_child(UiKit.body_label("COMPLETED", 15, UiKit.TEXT_FADED))
	if sim.quests.completed.is_empty():
		content.add_child(UiKit.body_label("    Nothing yet.", 15, UiKit.TEXT_FADED))
	for quest in sim.quests.completed:
		var card := UiKit.row_card(_quest_icon(quest), "✓  " + Offers.quest_text(quest),
			"Reward claimed: " + Offers.reward_text(quest.get("reward", {})))
		card.modulate = Color(1, 1, 1, 0.65)
		content.add_child(card)


func _quest_icon(quest: Dictionary) -> String:
	if quest.get("kind", "") == "fetch":
		return str(quest.get("item", "wood"))
	return "iron_sword"


func _progress_text(quest: Dictionary) -> String:
	var needed := int(quest.get("count", 1))
	if quest.get("kind", "") == "kill":
		return "Defeated: %d / %d — return to the villager when done." % [
			int(quest.get("progress", 0)), needed]
	var have := sim.player.inventory.count(str(quest.get("item", "")))
	return "Carrying: %d / %d — bring them to the villager." % [mini(have, needed), needed]
