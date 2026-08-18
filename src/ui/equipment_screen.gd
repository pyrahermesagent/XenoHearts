class_name EquipmentScreen
extends CanvasLayer
## Full-page equipment: the three things you choose, and the one thing you do not.
##
## Weapon, armour and trinket are one slot each, and the trinket slot is the
## point of the whole relic system: ten uniques competing for one socket is a
## decision, whereas ten sockets is a checklist. Every row therefore has to say
## what it would cost you to swap, which is why armour describes its aggro,
## thorns, regen and dark-resist properties in words and a trinket never shows a
## raw modifier key.
##
## Tools get a read-only FOOTER instead of a section. They are never equipped —
## the best one you own simply applies — so listing them as choices would be a
## lie; listing them as facts tells the player why their ore piles grew.

signal closed
signal equipped(item_id: String)

const ACTION_SIZE := Vector2(104, 64)

var sim: GameSim
var _scaffold: Dictionary


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Equipment")
	add_child(_scaffold["root"])
	_scaffold["close"].custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	rebuild()


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	CraftingScreen.clear_children(content)

	_add_section(content, "Weapon", "weapon", sim.player.weapon_id, "Bare hands",
		"None yet — fifteen wood makes a sword.")
	_add_section(content, "Armor", "armor", sim.player.armor_id, "No armor",
		"None yet — craft some, or find one in a treasure chest.")
	_add_trinket_section(content)
	_add_tools_footer(content)


# --- Weapon and armour -------------------------------------------------------

func _add_section(content: VBoxContainer, title: String, kind: String,
		equipped_id: String, none_text: String, empty_text: String) -> void:
	content.add_child(UiKit.body_label(title.to_upper(), 15, UiKit.TEXT_FADED))

	var current_text := Balance.item_name(equipped_id) if equipped_id != "" else none_text
	content.add_child(UiKit.row_card(equipped_id, "Equipped:  " + current_text,
		_stats_for(equipped_id, kind)))

	var owned := _owned_of_kind(kind)
	if owned.is_empty():
		content.add_child(UiKit.body_label("    " + empty_text, 15, UiKit.TEXT_FADED))
		return
	var alternatives := 0
	for id: String in owned:
		if id == equipped_id:
			continue
		alternatives += 1
		content.add_child(UiKit.row_card(id, Balance.item_name(id), _stats_for(id, kind),
			_equip_button(id)))
	if alternatives == 0:
		content.add_child(UiKit.body_label("    Nothing else to switch to yet.",
			15, UiKit.TEXT_FADED))


# --- Trinket -----------------------------------------------------------------

func _add_trinket_section(content: VBoxContainer) -> void:
	content.add_child(UiKit.body_label("TRINKET", 15, UiKit.TEXT_FADED))

	var worn := sim.player.trinket_id
	if worn != "":
		content.add_child(UiKit.row_card(worn, "Worn:  " + Relics.display_name(worn),
			_trinket_text(worn)))
	else:
		content.add_child(UiKit.row_card("", "Worn:  nothing",
			"One socket, and no way to craft what fills it. They are buried, not built."))

	var owned := _owned_of_kind("trinket")
	if owned.is_empty():
		content.add_child(UiKit.body_label(
			"    None found yet — they wait behind false walls and under dead bosses.",
			15, UiKit.TEXT_FADED))
		return
	var alternatives := 0
	for id: String in owned:
		if id == worn:
			continue
		alternatives += 1
		content.add_child(UiKit.row_card(id, Relics.display_name(id), _trinket_text(id),
			_equip_button(id)))
	if alternatives == 0:
		content.add_child(UiKit.body_label("    The only one you have found.",
			15, UiKit.TEXT_FADED))


func _trinket_text(id: String) -> String:
	var lines: PackedStringArray = []
	var flavor := Relics.flavor(id)
	if flavor == "":
		flavor = str(Balance.item(id).get("flavor", ""))
	if flavor != "":
		lines.append(flavor)
	var effect := CraftingScreen.trinket_line(id)
	if effect != "":
		lines.append(effect)
	return "\n".join(lines)


# --- Tools -------------------------------------------------------------------

func _add_tools_footer(content: VBoxContainer) -> void:
	content.add_child(UiKit.body_label("TOOLS", 15, UiKit.TEXT_FADED))
	content.add_child(CraftingScreen.wrapped_label(
		"Never equipped. The best one you own always applies.", 15, UiKit.TEXT_FADED))

	var any := false
	for tool_id: String in Balance.tools():
		# The data section carries a leading-underscore note key; it is not a tool.
		if tool_id.begins_with("_") or sim.player.inventory.count(tool_id) <= 0:
			continue
		any = true
		content.add_child(UiKit.row_card(tool_id, Balance.item_name(tool_id),
			CraftingScreen.tool_line(tool_id)))
	if not any:
		content.add_child(UiKit.body_label(
			"    None yet — a hand axe is eight wood and four stone.", 15, UiKit.TEXT_FADED))


# --- Helpers -----------------------------------------------------------------

## Owned items of one kind, weakest first, so the list reads as an upgrade path.
func _owned_of_kind(kind: String) -> Array:
	var out: Array = []
	for id: String in sim.player.inventory.all_items():
		if Balance.item_kind(id) == kind:
			out.append(id)
	out.sort_custom(func(a: String, b: String) -> bool:
		var ta := Balance.item_tier(a)
		var tb := Balance.item_tier(b)
		if ta != tb:
			return ta < tb
		return a < b)
	return out


func _equip_button(id: String) -> Button:
	var button := UiKit.styled_button("Equip", UiKit.ACCENT, 17)
	button.custom_minimum_size = ACTION_SIZE
	button.pressed.connect(func() -> void:
		if sim.player.equip(id):
			equipped.emit(id)
			rebuild())
	return button


func _stats_for(id: String, kind: String) -> String:
	if id == "":
		if kind != "weapon":
			return ""
		return "Damage %d · %s · every tick" % [
			int(Balance.player().get("unarmed_damage", 1)),
			CraftingScreen.pattern_name("line1")]
	return CraftingScreen.stats_line(id)
