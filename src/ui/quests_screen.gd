class_name QuestsScreen
extends CanvasLayer
## Full-page quest journal: the Elder's questline first, then errands, then the
## roll of finished work.
##
## The questline is separated out because it is not one more errand — it is the
## only thing in an endless world that says "go THAT way, and here is why". It
## therefore leads, and it always states the stage it is on, so a five-stage
## chain reads as a story with a length rather than as a villager who keeps
## asking for one more favour.
##
## Every quest that names a place prints its direction and distance. There is no
## map in this game and no third input to open one, so a written bearing is the
## whole navigation system: without it a quest pointing at a dungeon four
## hundred tiles away is indistinguishable from one pointing nowhere.

signal closed

## Compass words in [Hex] direction order (0 = east, clockwise in screen space),
## so the journal names bearings with the same six words the player steers by.
const DIRECTION_WORDS: PackedStringArray = ["east", "south-east", "south-west",
	"west", "north-west", "north-east"]

var sim: GameSim
var _scaffold: Dictionary
## Dungeon the player is standing in, resolved once per rebuild: asking the
## world per card would walk the dungeon lookup a dozen times for one answer.
var _here_dungeon: String = ""


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Quest Journal")
	add_child(_scaffold["root"])
	_scaffold["close"].custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	CraftingScreen.clear_children(content)
	_here_dungeon = _current_dungeon_id()

	var chain: Array = []
	var errands: Array = []
	for villager_id: String in _active_ids():
		var quest: Dictionary = sim.quests.active[villager_id]
		if bool(quest.get("chain", false)) or bool(quest.get("elder", false)):
			chain.append(quest)
		else:
			errands.append(quest)

	_add_questline(content, chain)
	_add_errands(content, errands)
	_add_completed(content)


# --- Sections ----------------------------------------------------------------

func _add_questline(content: VBoxContainer, chain: Array) -> void:
	content.add_child(UiKit.body_label("QUESTLINE", 15, UiKit.TEXT_FADED))
	if chain.is_empty():
		var done := _chains_finished()
		if done > 0:
			content.add_child(CraftingScreen.wrapped_label(
				"    %d questline%s finished. Every Elder has another one, longer than the last."
				% [done, "" if done == 1 else "s"], 15, UiKit.TEXT_FADED))
		else:
			content.add_child(CraftingScreen.wrapped_label(
				"    No Elder has set you a task yet. One stands at the centre of a village,"
				+ " and always has work.", 15, UiKit.TEXT_FADED))
		return
	for quest: Dictionary in chain:
		content.add_child(UiKit.row_card(_quest_icon(quest), _stage_title(quest),
			_detail_text(quest)))


func _add_errands(content: VBoxContainer, errands: Array) -> void:
	content.add_child(UiKit.body_label("ACTIVE", 15, UiKit.TEXT_FADED))
	if errands.is_empty():
		content.add_child(UiKit.body_label(
			"    No errands. Villagers with a golden “!” have work for you.",
			15, UiKit.TEXT_FADED))
		return
	for quest: Dictionary in errands:
		content.add_child(UiKit.row_card(_quest_icon(quest), Offers.quest_text(quest),
			_detail_text(quest)))


func _add_completed(content: VBoxContainer) -> void:
	content.add_child(UiKit.body_label("COMPLETED", 15, UiKit.TEXT_FADED))
	if sim.quests.completed.is_empty():
		content.add_child(UiKit.body_label("    Nothing yet.", 15, UiKit.TEXT_FADED))
		return
	# Newest first: the tail of a bounded history is the part still worth reading.
	for i in range(sim.quests.completed.size() - 1, -1, -1):
		var quest: Dictionary = sim.quests.completed[i]
		var card := UiKit.row_card(_quest_icon(quest), "✓  " + Offers.quest_text(quest),
			"Reward claimed: " + _reward_text(quest))
		card.modulate = Color(1, 1, 1, 0.65)
		content.add_child(card)


# --- One quest, in words -----------------------------------------------------

## "Stage 2 of 4 · Reach the Ashen Warrens". The numbers are read from the quest
## first and from the log's chain record only as a fallback, so a quest restored
## from an older save still reads as part of something rather than as an orphan.
func _stage_title(quest: Dictionary) -> String:
	var elder_id := str(quest.get("villager_id", ""))
	var stage := int(quest.get("stage", -1))
	var total := int(quest.get("stage_count", 0))
	if stage < 0:
		stage = sim.quests.chain_stage(elder_id)
	if total <= 0:
		total = sim.quests.chain_stage_count(elder_id)
	if total <= 0:
		return Offers.quest_text(quest)
	return "Stage %d of %d · %s" % [clampi(stage + 1, 1, total), total,
		Offers.quest_text(quest)]


## Objective, bearing and reward — the three things a journal entry has to
## answer, in the order the player asks them.
func _detail_text(quest: Dictionary) -> String:
	var lines: PackedStringArray = [_progress_text(quest)]
	var place := _place_line(quest)
	if place != "":
		lines.append(place)
	lines.append("Reward: " + _reward_text(quest))
	return "\n".join(lines)


func _progress_text(quest: Dictionary) -> String:
	var need := maxi(1, int(quest.get("count", 1)))
	var done := int(quest.get("progress", 0))
	var ready := _is_ready(quest)
	var line := ""
	match str(quest.get("kind", Offers.KIND_FETCH)):
		Offers.KIND_KILL:
			line = "Defeated %d of %d" % [mini(done, need), need]
		Offers.KIND_DELVE:
			line = "Found it" if ready else "Not found yet"
		Offers.KIND_SLAY_BOSS:
			line = "Slain" if ready else "It is still down there"
		Offers.KIND_RETRIEVE:
			line = "Recovered" if ready else "Not recovered yet"
			if not bool(quest.get("consume", false)):
				line += " — it is only shown, never handed over"
		_:
			line = "Carrying %d of %d" % [
				mini(sim.player.inventory.count(str(quest.get("item", ""))), need), need]
	if ready:
		line += " · return to %s" % _giver(quest)
	return line


## The bearing to whatever place the quest names, or "" when it names none.
func _place_line(quest: Dictionary) -> String:
	var target := Offers.target_of(quest, _here_dungeon)
	if target == Vector2i.MAX:
		return ""
	var place := str(quest.get("target_name", ""))
	if place == "":
		place = "The darkness" if str(quest.get("target_kind", "")) == Offers.TARGET_DARK \
			else "The place"
	place = place.substr(0, 1).to_upper() + place.substr(1)
	var distance := Hex.distance(sim.player.pos, target)
	if distance <= int(Balance.quests().get("arrival_radius", 3)):
		return "%s — you are standing in it." % place
	return "%s — %d tiles to the %s." % [place, distance,
		compass_word(sim.player.pos, target)]


func _reward_text(quest: Dictionary) -> String:
	var parts: PackedStringArray = []
	var goods := Offers.reward_text(quest.get("reward", {}))
	if goods != "":
		parts.append(goods)
	var xp := int(quest.get("xp", 0))
	if xp > 0:
		parts.append("%d experience" % xp)
	if parts.is_empty():
		return "the Elder's regard"
	return "  ·  ".join(parts)


## Readiness is asked of the log, never re-derived here: a fetch quest is ready
## because the items are in the pack right now, and a second implementation of
## that rule would eventually disagree with the one that pays out.
func _is_ready(quest: Dictionary) -> bool:
	return sim.quests.is_ready(str(quest.get("villager_id", "")), sim.player.inventory)


func _giver(quest: Dictionary) -> String:
	if not (bool(quest.get("chain", false)) or bool(quest.get("elder", false))):
		return "the villager who asked"
	return "the " + Offers.elder_title(int(quest.get("chain_index", 0)))


func _quest_icon(quest: Dictionary) -> String:
	match str(quest.get("kind", Offers.KIND_FETCH)):
		Offers.KIND_KILL:
			return "iron_sword"
		Offers.KIND_DELVE:
			return "torch"
		Offers.KIND_SLAY_BOSS:
			return "hollow_heart"
	return str(quest.get("item", "wood"))


# --- Helpers -----------------------------------------------------------------

## Bearing from one hex to another as one of the six words the world is built
## on. Measured in pixel space because that is where "south-east" is defined;
## the hex axes are not orthogonal and would name the wrong quadrant.
static func compass_word(from: Vector2i, to: Vector2i) -> String:
	var delta := Hex.to_pixel(to, 1.0) - Hex.to_pixel(from, 1.0)
	if delta.is_zero_approx():
		return "here"
	var sector := int(roundf(rad_to_deg(delta.angle()) / 60.0))
	return DIRECTION_WORDS[posmod(sector, DIRECTION_WORDS.size())]


## Active quests in a stable order, so the journal never reshuffles itself
## between two openings.
func _active_ids() -> Array:
	var ids: Array = sim.quests.active.keys()
	ids.sort()
	return ids


func _current_dungeon_id() -> String:
	var site: Variant = sim.world.dungeon_at(sim.player.pos)
	if site == null:
		return ""
	return str(site.id)


func _chains_finished() -> int:
	var total := 0
	for elder_id in sim.quests.chains_done:
		total += int(sim.quests.chains_done[elder_id])
	return total
