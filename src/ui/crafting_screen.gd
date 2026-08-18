class_name CraftingScreen
extends CanvasLayer
## Full-page crafting, laid out as a ladder instead of a list.
##
## Thirty-two recipes cannot stay readable in one scroll, so the page is split
## along the two axes the recipe data is already authored on: CATEGORY tabs
## across the top, and TIER headings inside a tab. Nothing here invents an
## ordering — [method Crafting.items_in_category] hands the rows over already
## sorted, so the screen can never disagree with the designer's intent.
##
## Recipes whose ingredients the player has never met stay VISIBLE but dimmed,
## naming exactly what is missing. Hiding them would teach nothing; a locked row
## that says "never found: Bile Gland" is a signpost pointing at the part of the
## world you have not walked into yet, which is the whole point of a crafting
## tree in a game with no map.
##
## This file also owns the game's "what does this item do, in words" vocabulary
## (the `*_line` statics below). The inventory and equipment pages call into it
## rather than each growing their own phrasing, so one item reads the same way
## everywhere it appears — the same reason [method pattern_name] already lived
## here before the catalogue grew.

signal closed
signal crafted(item_id: String)

## Tab order, and the labels the spec names. Categories the data adds later
## still appear (appended, title-cased), so a new category can never vanish.
const CATEGORY_ORDER: PackedStringArray = ["material", "tool", "weapon", "armor", "supply"]
const CATEGORY_LABELS := {
	"material": "Materials",
	"tool": "Tools",
	"weapon": "Weapons",
	"armor": "Armor",
	"supply": "Supplies",
}

const ACTION_SIZE := Vector2(104, 64)
const MUTED := Color("b8b2a8")

var sim: GameSim
var _scaffold: Dictionary
var _tabs: UiKit.TabStrip
var _categories: Array = []
var _category: String = ""


func _ready() -> void:
	layer = 14
	_scaffold = UiKit.modal_scaffold("Crafting")
	add_child(_scaffold["root"])
	_scaffold["close"].custom_minimum_size = Vector2(0, UiKit.TOUCH_MIN)
	_scaffold["close"].pressed.connect(func() -> void: closed.emit())
	_install_tabs()
	rebuild()


## The tab strip lives in the scaffold's fixed header, never inside the scroll:
## a tab bar that scrolls away is one you cannot reach from the bottom of a
## long tier.
func _install_tabs() -> void:
	_categories = _ordered_categories()
	if _categories.is_empty():
		return
	_category = str(_categories[0])
	var labels: PackedStringArray = []
	for category: String in _categories:
		labels.append(category_label(category))
	_tabs = UiKit.TabStrip.new(labels)
	_tabs.tab_selected.connect(func(index: int) -> void:
		_category = str(_categories[clampi(index, 0, _categories.size() - 1)])
		rebuild())
	var host: Node = _scaffold.get("header_row")
	if host == null:
		# An older scaffold with no fixed header: keep the tabs usable by
		# pinning them to the top of the scrolling area instead.
		host = _scaffold["content"]
	host.add_child(_tabs)


func rebuild() -> void:
	var content: VBoxContainer = _scaffold["content"]
	clear_children(content, _tabs)

	if _categories.is_empty():
		content.add_child(UiKit.body_label("There is nothing to build yet.", 18,
			UiKit.TEXT_FADED))
		return
	if not _categories.has(_category):
		_category = str(_categories[0])

	var known := _known_items()
	var last_tier := -1
	for item_id: String in Crafting.items_in_category(_category):
		var tier := Crafting.tier_of(item_id)
		if tier != last_tier:
			last_tier = tier
			content.add_child(UiKit.body_label("TIER %d" % tier, 14, UiKit.TEXT_FADED))
		content.add_child(_recipe_card(item_id, known))


func _recipe_card(item_id: String, known: Dictionary) -> PanelContainer:
	var recipe := Crafting.recipe_for(item_id)
	var missing := _unknown_ingredients(recipe, known)
	var locked := not missing.is_empty()
	var affordable := Crafting.can_craft(item_id, sim.player.inventory)

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UiKit.panel_style(Color("fffaf0"), 10, 2))
	if locked:
		card.modulate = Color(1, 1, 1, 0.55)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)
	row.add_child(UiKit.ItemIconControl.new(item_id))

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(column)

	var title := Balance.item_name(item_id)
	var made := Crafting.yield_of(item_id)
	if made > 1:
		# A batch recipe that does not say so reads as a terrible price.
		title += "    makes %d" % made
	column.add_child(UiKit.body_label(title, 19))

	var stats := stats_line(item_id)
	if stats != "":
		column.add_child(wrapped_label(stats, 15, UiKit.TEXT_FADED))
	column.add_child(_cost_row(recipe))

	if locked:
		column.add_child(wrapped_label("Locked · never found: " + ", ".join(missing),
			14, UiKit.DANGER))
		return card

	var button := UiKit.styled_button("Craft", UiKit.OK if affordable else MUTED, 17)
	button.custom_minimum_size = ACTION_SIZE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.disabled = not affordable
	button.pressed.connect(func() -> void:
		if sim.craft(item_id):
			crafted.emit(item_id)
			rebuild())
	row.add_child(button)
	return card


## One chip per ingredient, green when the stack is there and red when it is
## not — the cost is the part of a recipe the player re-reads most often, so it
## has to answer "can I?" without being counted.
func _cost_row(recipe: Dictionary) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 14)
	flow.add_theme_constant_override("v_separation", 2)
	for ingredient: String in recipe:
		var need := int(recipe[ingredient])
		var have := sim.player.inventory.count(ingredient)
		flow.add_child(UiKit.body_label("%s %d/%d" % [Balance.item_name(ingredient),
			mini(have, need), need], 15, UiKit.OK if have >= need else UiKit.DANGER))
	return flow


# --- What the player can be assumed to have met ------------------------------

## Ids the player has plausibly held, used only to decide which recipes read as
## "next" and which are still rumours.
##
## There is no persisted "items you have seen" ledger and adding one would be a
## save-format change this screen does not own, so the set is derived instead —
## which is also the honest answer, because it re-locks nothing the player has
## already climbed past: holding a crafted item is taken as proof they once held
## everything it cost, so spending the last glow cap on a salve does not make
## the salve mysterious again.
func _known_items() -> Dictionary:
	var known: Dictionary = {}
	# Everything the ordinary daylight world hands you for walking into it.
	# Dark-only and dungeon-only nodes are deliberately NOT seeded: void shard
	# being "known" at level 1 would flatten the whole tree into one page.
	var tiles := Balance.tiles()
	for tile_name: String in tiles:
		if tile_name.begins_with("_"):
			continue
		var props: Dictionary = tiles[tile_name]
		if bool(props.get("dark_only", false)) or bool(props.get("dungeon", false)):
			continue
		var gather: Dictionary = props.get("gather", {})
		var id := str(gather.get("item", ""))
		if id != "":
			known[id] = true
	for id: String in sim.player.inventory.all_items():
		known[id] = true
	for id in [sim.player.weapon_id, sim.player.armor_id, sim.player.trinket_id]:
		if str(id) != "":
			known[str(id)] = true
	# Owning the output proves the ingredients passed through your hands once.
	for id: String in Crafting.craftable_items():
		if not known.has(id):
			continue
		for ingredient: String in Crafting.recipe_for(id):
			known[ingredient] = true
	# Fixed point: a recipe you can read teaches you what it makes, so a chain
	# of pure intermediates (wood -> charcoal -> iron ingot) opens all at once.
	var changed := true
	while changed:
		changed = false
		for id: String in Crafting.craftable_items():
			if known.has(id):
				continue
			var recipe := Crafting.recipe_for(id)
			if recipe.is_empty() or not _unknown_ingredients(recipe, known).is_empty():
				continue
			known[id] = true
			changed = true
	return known


static func _unknown_ingredients(recipe: Dictionary, known: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	for ingredient: String in recipe:
		if not known.has(ingredient):
			out.append(Balance.item_name(ingredient))
	return out


# --- Categories --------------------------------------------------------------

func _ordered_categories() -> Array:
	var present: Array = Crafting.categories()
	var out: Array = []
	for category in CATEGORY_ORDER:
		if present.has(category):
			out.append(category)
	for category in present:
		if not out.has(category):
			out.append(category)
	return out


static func category_label(category: String) -> String:
	return str(CATEGORY_LABELS.get(category, category.capitalize()))


# --- The shared item vocabulary ----------------------------------------------

## One line saying what an item does, in the voice every pause page shares.
static func stats_line(item_id: String) -> String:
	match Balance.item_kind(item_id):
		"weapon":
			return weapon_line(item_id)
		"armor":
			return armor_line(item_id)
		"tool":
			return tool_line(item_id)
		"consumable":
			return supply_line(item_id)
		"trinket":
			return trinket_line(item_id)
	return ""


static func weapon_line(item_id: String) -> String:
	if not Balance.weapons().has(item_id):
		return ""
	var stats: Dictionary = Balance.weapons()[item_id]
	return "Damage %d · %s · %s" % [int(stats.get("damage", 1)),
		pattern_name(str(stats.get("pattern", "line1"))),
		"every other tick" if int(stats.get("period_ticks", 1)) > 1 else "every tick"]


## Armour is never just hit points: every non-HP property is spelled out, since
## "aggro_delta -3" means nothing to anyone holding a phone.
static func armor_line(item_id: String) -> String:
	if not Balance.armors().has(item_id):
		return ""
	var stats: Dictionary = Balance.armors()[item_id]
	var parts: PackedStringArray = ["+%d max health" % int(stats.get("bonus_hp", 0))]
	var aggro := int(stats.get("aggro_delta", 0))
	if aggro < 0:
		parts.append("hunters notice you %d hexes later" % -aggro)
	elif aggro > 0:
		parts.append("hunters notice you %d hexes sooner" % aggro)
	var thorns := int(stats.get("thorns", 0))
	if thorns > 0:
		parts.append("attackers take %d damage back" % thorns)
	var regen := float(stats.get("regen_seconds_delta", 0.0))
	if regen < 0.0:
		parts.append("wounds close %s seconds sooner" % _seconds(-regen))
	elif regen > 0.0:
		parts.append("wounds close %s seconds later" % _seconds(regen))
	var dark := int(stats.get("dark_resist", 0))
	if dark > 0:
		parts.append("turns aside %d damage inside the darkness" % dark)
	return " · ".join(parts)


static func tool_line(item_id: String) -> String:
	var stats: Dictionary = Balance.tools().get(item_id, {})
	if stats.is_empty():
		return ""
	var parts: PackedStringArray = []
	var bonus: Dictionary = stats.get("gather_bonus", {})
	var yields: PackedStringArray = []
	for id: String in bonus:
		yields.append("+%d %s" % [int(bonus[id]), Balance.item_name(id)])
	if not yields.is_empty():
		parts.append("%s from every node you break" % ", ".join(yields))
	if int(stats.get("secret_bump_override", 0)) > 0:
		parts.append("false walls give way in a single blow")
	var radius := int(stats.get("secret_reveal_radius", 0))
	if radius > 0:
		parts.append("false walls glow within %d hexes" % radius)
	return " · ".join(parts)


## Supplies are fired by the simulation, never by a button, so the only thing
## worth printing is the policy: when it goes off, and what it costs to wait.
static func supply_line(item_id: String) -> String:
	var def := Consumables.definition(item_id)
	if def.is_empty():
		return ""
	var line := "%s — %s" % [trigger_sentence(item_id), effect_phrase(def.get("effect", {}))]
	var cooldown := int(def.get("cooldown_ticks", 0))
	if cooldown > 0:
		line += " · ready again after %s s" % _seconds(cooldown * Balance.tick_seconds())
	return line


static func trigger_sentence(item_id: String) -> String:
	var trigger: Dictionary = Consumables.definition(item_id).get("trigger", {})
	match str(trigger.get("kind", "")):
		"hp_below":
			return "When badly hurt"
		"in_darkness":
			return "In darkness"
		"adjacent_enemies":
			return "When surrounded"
		"threatened":
			return "When hurt and outnumbered"
		"lethal":
			return "On a killing blow"
	return "When the moment comes"


static func effect_phrase(effect: Dictionary) -> String:
	match str(effect.get("kind", "")):
		"heal":
			return "it patches you up"
		"burst":
			return "it bursts for %d and stuns everything beside you" \
				% int(effect.get("damage", 0))
		"revive":
			return "it buys you one more heartbeat"
		"effect":
			match str(effect.get("key", "")):
				"torch":
					return "it lifts the veil a band"
				"aggro_delta":
					return "it hides your scent for a while"
			return "it steadies you"
	return "it helps"


## Trinket modifiers described in words. A raw mod key must never reach the
## screen: the player never learns the vocabulary, only the effect.
static func trinket_line(item_id: String) -> String:
	var mods := Relics.mods_for(item_id)
	var parts: PackedStringArray = []
	for key: String in mods:
		var phrase := mod_phrase(key, mods[key])
		if phrase != "":
			parts.append(phrase)
	return " · ".join(parts)


static func mod_phrase(key: String, value: Variant) -> String:
	match key:
		"damage_add":
			return "+%d damage on every swing" % int(value)
		"bonus_hp":
			return "+%d max health" % int(value)
		"damage_reduction":
			return "turns aside %d damage from every blow" % int(value)
		"heal_on_kill":
			return "every kill mends you a little"
		"xp_bonus_permille":
			return "+%d%% experience" % (int(value) / 10)
		"gather_bonus":
			return "+%d from every node you break" % int(value)
		"regen_seconds_delta":
			var seconds := float(value)
			if seconds < 0.0:
				return "wounds close %s seconds sooner" % _seconds(-seconds)
			return "wounds close %s seconds later" % _seconds(seconds)
		"reveal_secret_walls_radius":
			return "false walls glow within %d hexes" % int(value)
		"walk_water":
			return "you walk on water" if bool(value) else ""
		"key_compass":
			return "you feel where the nearest dungeon key lies" if bool(value) else ""
	return ""


static func pattern_name(pattern: String) -> String:
	# The pattern sentences live in balance.json so the data and the UI can
	# never drift; they are authored as sentences, so trim them into a clause.
	var text := str(Balance.pattern_flags(pattern).get("text", ""))
	if text != "":
		text = text.trim_suffix(".")
		return text.substr(0, 1).to_lower() + text.substr(1)
	match pattern:
		"line2":
			return "reaches two hexes ahead"
		"arc3":
			return "sweeps a three-hex arc"
		"all6":
			return "hits all six neighbours"
	return "strikes the hex ahead"


# --- Small shared helpers shared with the other pause pages -------------------

static func _seconds(value: float) -> String:
	return "%.0f" % value


## A body label that wraps instead of stretching its card off the panel.
static func wrapped_label(text: String, size: int, color: Color) -> Label:
	var label := UiKit.body_label(text, size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


## Detaches before freeing so a rebuild never shows the old rows for a frame.
static func clear_children(container: Node, keep: Node = null) -> void:
	for child in container.get_children():
		if child == keep:
			continue
		container.remove_child(child)
		child.queue_free()
