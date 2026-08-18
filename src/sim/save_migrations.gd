class_name SaveMigrations
## Pure version steps for the save dictionary: Dictionary in, Dictionary out.
##
## Nothing here touches a [GameSim], a scene tree or the filesystem, and that is
## the entire point. A migration bug is only ever discovered by a player whose
## save is already months old, long after the code that wrote it was deleted, so
## the only honest way to test one is against a literal save dictionary frozen
## into a test file — which is impossible if migrating needs a live world first.
##
## Every step is TOTAL: it never throws, never crashes on garbage, and either
## advances "version" or gives up honestly by returning `{}`, which [SaveCodec]
## reads as "start a fresh world". Saves come back from browser localStorage,
## which the player can edit, so "garbage" is a real input, not a hypothetical.
##
## The single outside read is the `leveling.migration_*` pair (a plain
## dictionary lookup with defaults) — a hardcoded veteran level would be the one
## tunable in the game that `balance.json` could not reach.

## The format this build writes. Bumping it means adding a `_vN_to_vN+1` step
## and a `match` arm below; nothing else in the codebase learns the number.
const CURRENT_VERSION := 2

## What a save that never carried a "version" key is: the field shipped with v1,
## so its absence can only mean the very first format.
const OLDEST_VERSION := 1


## Brings any save dictionary up to [constant CURRENT_VERSION].
## Returns `{}` when the data cannot be salvaged at all — the caller starts a
## fresh world rather than a half-loaded one.
static func migrate(data: Dictionary) -> Dictionary:
	if data.is_empty():
		return {}
	var out: Dictionary = data.duplicate(true)
	var version := _as_int(out.get("version"), OLDEST_VERSION)

	if version > CURRENT_VERSION:
		# A player who ran a newer build and then got served an older one (the
		# Playables edge that a cached bundle makes routine). Every importer
		# reads field-by-field with defaults, so loading what we understand
		# beats wiping a run that is probably still mostly readable.
		push_warning("SaveMigrations: save from a newer version (%d)" % version)
		return _normalized(out)

	var steps := 0
	while version < CURRENT_VERSION:
		steps += 1
		if steps > CURRENT_VERSION:
			# Unreachable while every step advances by exactly one, but a
			# migration chain that ever looped would hang the load screen
			# forever, which is worse than losing the save.
			push_error("SaveMigrations: migration did not terminate")
			return {}
		match version:
			1:
				out = _v1_to_v2(out)
			_:
				# Version 0 or negative: nothing this game ever wrote.
				return {}
		var next := _as_int(out.get("version"), version)
		if next <= version:
			push_error("SaveMigrations: step %d did not advance the version" % version)
			return {}
		version = next

	return _normalized(out)


# --- v1 -> v2 ----------------------------------------------------------------

## The expansion step: adds the progression, trinket, dungeon, chain and boss
## fields, and resets exactly one thing.
##
## What it must never touch is the list the player would notice: seed, tick,
## position, facing, hp, the whole inventory, the equipped weapon and armor,
## the quest log and every world delta all carry over verbatim. A migration is
## allowed to reset the world's *contents*; it is never allowed to cost someone
## an item or a level they earned.
##
## The one deliberate loss is `world.broken` — see [method _v1_to_v2] body.
static func _v1_to_v2(data: Dictionary) -> Dictionary:
	var out: Dictionary = data.duplicate(true)
	out["version"] = 2
	var tick := maxi(0, _as_int(out.get("tick"), 0))

	var player := _as_dict(out.get("player"))
	# v1 had no trinket slot, no auto-use toggles and no respawn anchor; the
	# defaults are "nothing equipped, config decides, spawn point".
	player["trinket"] = _as_string(player.get("trinket"), "")
	player["auto_use"] = _as_flag_map(player.get("auto_use"))
	player["respawn"] = _as_pair(player.get("respawn"))
	player["progression"] = _legacy_progression(tick)
	player["relics"] = {"granted": _as_id_list(_as_dict(player.get("relics")).get("granted"))}
	out["player"] = player

	var world := _as_dict(out.get("world"))
	# THE ONE RESET. v1 dark-area ids were minted from a 3-chunk feature grid;
	# the expansion moved it to 10 chunks, so cell "d_1_-2" now names a
	# completely different patch of the world. Keeping the ids would silently
	# mark an area the player has never seen as already looted — strictly worse
	# than re-darkening one they cleared. Nothing in this list is an item, a
	# level or a piece of gear: the crystals simply stand again, and every
	# chest the player already opened is still opened, because that lives in
	# `deltas`, which carries over untouched.
	world["broken"] = []
	world["dungeons"] = _norm_dungeons(_as_dict(world.get("dungeons")))
	out["world"] = world

	var quests := _as_dict(out.get("quests"))
	quests["chains"] = _as_dict(quests.get("chains"))
	out["quests"] = quests

	# No v1 player ever met a boss.
	out["bosses"] = _as_dict(out.get("bosses"))
	return out


## The only derived value in the whole migration.
##
## A v1 save carries no progression at all, and dropping someone who has been
## playing for two hours to level 1 reads as a punishment for having played
## early. `tick` is the one honest record of play time such a save holds, so it
## buys levels at the configured rate, capped well under the level ceiling so
## the new curve is still something to climb rather than something already
## spent. The points come with the levels and are all UNSPENT: the migration
## picks a build for nobody.
static func _legacy_progression(tick: int) -> Dictionary:
	var cfg: Dictionary = Balance.leveling()
	var ticks_per_level := maxi(1, _as_int(cfg.get("migration_ticks_per_level"), 900))
	var cap := maxi(1, _as_int(cfg.get("migration_max_level"), 20))
	cap = mini(cap, maxi(1, _as_int(cfg.get("max_level"), 40)))
	# Level 1 is the floor, then one level per completed interval: a fresh v1
	# save (tick 0) starts exactly where a new game does.
	var level := clampi(1 + maxi(0, tick) / ticks_per_level, 1, cap)

	var per_level := maxi(0, _as_int(cfg.get("points_per_level"), 1))
	var bonus_every := _as_int(cfg.get("bonus_point_every"), 5)
	var points := 0
	# Replays [Progression]'s award loop instead of a closed form, so the two
	# can never drift apart when the grant rule changes. Points are paid on
	# level-UP, which is why level 1 earns nothing.
	for reached in range(2, level + 1):
		points += per_level
		if bonus_every > 0 and reached % bonus_every == 0:
			points += 1

	return {
		"level": level,
		"xp": 0,
		"points": points,
		"spent": {},
		"echoes": 0,
		"seen_kills": [],
		"discoveries": [],
	}


# --- Shape normalization -----------------------------------------------------

## Forces the known v2 keys to their contract types, leaving unknown keys alone.
##
## This is the last thing every path through [method migrate] does, because the
## importers read the save with typed locals (`var p: Array = state["pos"]`) and
## a String where an Array belongs is a hard runtime error in GDScript, not a
## catchable one. There is no try/except to fall back on, so the shape has to be
## true before the first importer sees it — that, and nothing else, is what makes
## "an unreadable save starts a fresh world, never a crash" an actual guarantee.
static func _normalized(data: Dictionary) -> Dictionary:
	var out: Dictionary = data
	out["version"] = _as_int(out.get("version"), CURRENT_VERSION)
	out["seed"] = _seed_text(out.get("seed"))
	out["tick"] = maxi(0, _as_int(out.get("tick"), 0))
	out["player"] = _norm_player(_as_dict(out.get("player")))
	out["world"] = _norm_world(_as_dict(out.get("world")))
	out["quests"] = _norm_quests(_as_dict(out.get("quests")))
	out["bosses"] = _norm_bosses(_as_dict(out.get("bosses")))
	return out


static func _norm_player(player: Dictionary) -> Dictionary:
	player["pos"] = _as_pair(player.get("pos"))
	player["respawn"] = _as_pair(player.get("respawn"))
	player["facing"] = posmod(_as_int(player.get("facing"), 0), 6)
	# hp and grace are only coerced when present: PlayerState reads their
	# ABSENCE as "full health, full grace", and inventing a 1 would hand a
	# returning player a near-death sim.
	if player.has("hp"):
		player["hp"] = maxi(0, _as_int(player.get("hp"), 1))
	if player.has("grace"):
		player["grace"] = maxi(0, _as_int(player.get("grace"), 0))
	player["inventory"] = _as_count_map(player.get("inventory"))
	player["weapon"] = _as_string(player.get("weapon"), "")
	player["armor"] = _as_string(player.get("armor"), "")
	player["trinket"] = _as_string(player.get("trinket"), "")
	player["auto_use"] = _as_flag_map(player.get("auto_use"))
	player["progression"] = _norm_progression(_as_dict(player.get("progression")))
	player["relics"] = {"granted": _as_id_list(_as_dict(player.get("relics")).get("granted"))}
	return player


static func _norm_progression(prog: Dictionary) -> Dictionary:
	prog["level"] = maxi(1, _as_int(prog.get("level"), 1))
	prog["xp"] = maxi(0, _as_int(prog.get("xp"), 0))
	prog["points"] = maxi(0, _as_int(prog.get("points"), 0))
	prog["echoes"] = maxi(0, _as_int(prog.get("echoes"), 0))
	prog["spent"] = _as_count_map(prog.get("spent"))
	prog["seen_kills"] = _as_id_list(prog.get("seen_kills"))
	prog["discoveries"] = _as_id_list(prog.get("discoveries"))
	return prog


static func _norm_world(world: Dictionary) -> Dictionary:
	world["seed"] = _seed_text(world.get("seed"))
	world["deltas"] = _norm_deltas(_as_dict(world.get("deltas")))
	world["broken"] = _as_id_list(world.get("broken"))
	world["dungeons"] = _norm_dungeons(_as_dict(world.get("dungeons")))
	return world


## Deltas are the one part of a save that is genuinely large, and the only part
## a corrupted entry could feed straight into a `PackedByteArray` write, so both
## the chunk keys and the tile/yield indices are forced to the string-keyed,
## int-valued shape the world writes.
static func _norm_deltas(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in raw:
		var entry := _as_dict(raw[key])
		if not entry.has("t") and not entry.has("y"):
			continue
		if entry.has("t"):
			entry["t"] = _as_index_map(entry.get("t"))
		if entry.has("y"):
			entry["y"] = _as_index_map(entry.get("y"))
		out[str(key)] = entry
	return out


## Per-dungeon state that tile deltas cannot express. Only the three contract
## keys are coerced; anything else a dungeon chooses to remember rides along
## untouched, because this module must never become the schema's second owner.
static func _norm_dungeons(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for id in raw:
		var entry := _as_dict(raw[id])
		entry["secrets"] = _as_array(entry.get("secrets"))
		entry["gates"] = _as_array(entry.get("gates"))
		entry["keys"] = maxi(0, _as_int(entry.get("keys"), 0))
		out[str(id)] = entry
	return out


static func _norm_quests(quests: Dictionary) -> Dictionary:
	var raw_active := _as_dict(quests.get("active"))
	var active: Dictionary = {}
	for villager_id in raw_active:
		var quest: Variant = raw_active[villager_id]
		if typeof(quest) != TYPE_DICTIONARY:
			continue
		active[str(villager_id)] = quest
	quests["active"] = active

	var completed: Array = []
	for quest: Variant in _as_array(quests.get("completed")):
		if typeof(quest) == TYPE_DICTIONARY:
			completed.append(quest)
	quests["completed"] = completed

	quests["chains"] = _as_dict(quests.get("chains"))
	return quests


static func _norm_bosses(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for id in raw:
		var entry := _as_dict(raw[id])
		out[str(id)] = {
			"dead": _as_bool(entry.get("dead"), false),
			"attempts": maxi(0, _as_int(entry.get("attempts"), 0)),
		}
	return out


# --- Total value coercion ----------------------------------------------------
#
# Every helper below answers "what is this Variant, really" without ever letting
# a bad answer reach a typed assignment. They are the reason this file has no
# error paths: there is nothing to fail.

static func _as_int(value: Variant, fallback: int) -> int:
	match typeof(value):
		TYPE_INT:
			return int(value)
		TYPE_FLOAT:
			return int(value)
		TYPE_BOOL:
			return 1 if bool(value) else 0
		TYPE_STRING, TYPE_STRING_NAME:
			var text := str(value).strip_edges()
			return text.to_int() if text.is_valid_int() else fallback
	return fallback


static func _as_bool(value: Variant, fallback: bool) -> bool:
	match typeof(value):
		TYPE_BOOL:
			return bool(value)
		TYPE_INT, TYPE_FLOAT:
			return _as_int(value, 0) != 0
		TYPE_STRING, TYPE_STRING_NAME:
			return str(value).strip_edges().to_lower() == "true"
	return fallback


static func _as_string(value: Variant, fallback: String) -> String:
	match typeof(value):
		TYPE_STRING, TYPE_STRING_NAME:
			return str(value)
	return fallback


static func _as_dict(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = value
	return out


static func _as_array(value: Variant) -> Array:
	if typeof(value) != TYPE_ARRAY:
		return []
	var out: Array = value
	return out


## Exactly two ints, always — importers index `pos[0]` and `pos[1]` blind.
static func _as_pair(value: Variant) -> Array:
	var raw := _as_array(value)
	if raw.size() < 2:
		return [0, 0]
	return [_as_int(raw[0], 0), _as_int(raw[1], 0)]


## `{id: count}` with every id a String and every count an int.
static func _as_count_map(value: Variant) -> Dictionary:
	var raw := _as_dict(value)
	var out: Dictionary = {}
	for id in raw:
		out[str(id)] = _as_int(raw[id], 0)
	return out


## `{id: bool}` — the auto-use toggles.
static func _as_flag_map(value: Variant) -> Dictionary:
	var raw := _as_dict(value)
	var out: Dictionary = {}
	for id in raw:
		out[str(id)] = _as_bool(raw[id], false)
	return out


## `{index: int}` keyed by string, as the chunk delta maps are written.
static func _as_index_map(value: Variant) -> Dictionary:
	var raw := _as_dict(value)
	var out: Dictionary = {}
	for index in raw:
		out[str(index)] = _as_int(raw[index], 0)
	return out


## A flat list of ids with the duplicates and the containers removed; the
## importers turn these straight back into set-shaped dictionaries.
static func _as_id_list(value: Variant) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for entry: Variant in _as_array(value):
		if typeof(entry) == TYPE_DICTIONARY or typeof(entry) == TYPE_ARRAY:
			continue
		var id := str(entry)
		if seen.has(id):
			continue
		seen[id] = true
		out.append(id)
	return out


## Seeds are persisted as decimal STRINGS: JSON numbers are float64 and would
## silently round any seed past 2^53 into a different world. An unparseable seed
## returns "", which [SaveCodec] reads as "this save has no world".
static func _seed_text(value: Variant) -> String:
	match typeof(value):
		TYPE_INT:
			return str(int(value))
		TYPE_FLOAT:
			return str(int(value))
		TYPE_STRING, TYPE_STRING_NAME:
			var text := str(value).strip_edges()
			return text if text.is_valid_int() else ""
	return ""
