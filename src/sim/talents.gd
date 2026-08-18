class_name Talents
## Static catalogue over `balance.json -> talents`.
##
## Four tracks of seven ranks each. Ranks are bought strictly in order within a
## track, cost more the deeper they go, and gate on player level so a lucky
## early XP spike cannot buy a capstone. The whole tree costs 52 points and a
## level-40 player with every Echo has 47 — the tree is deliberately
## un-completable, which is what makes the choice a choice.
##
## [method aggregate] folds a `{track: ranks_owned}` dictionary into one flat
## modifier dictionary that [PlayerState] and [GameSim] read. Numeric effects
## accumulate down a track; keys in [constant SET_KEYS] are instead taken from
## the deepest owned rank (a "treasure stacks x2 then x3" upgrade must not
## become x5).

## Effect keys where the deepest owned rank replaces shallower ones.
const SET_KEYS: PackedStringArray = [
	"second_wind_cooldown_ticks", "second_wind_immune_ticks",
	"braced_ticks", "rhythm_period", "execute_threshold_permille",
	"bulwark_threshold_permille", "bulwark_grace_permille",
	"aegis_period_ticks", "divining_radius", "chest_count_multiplier",
]

## Effect keys that are flags rather than amounts.
const BOOL_KEYS: PackedStringArray = ["second_wind", "aegis_push"]

## Keys that are text, not effects, and are never aggregated.
const META_KEYS: PackedStringArray = ["name", "text", "icon", "blurb"]

static var _revision := -1
static var _cfg: Dictionary = {}
static var _track_ids: PackedStringArray = []


static func _ensure() -> void:
	if _revision == Balance.revision():
		return
	_revision = Balance.revision()
	_cfg = Balance.talents()
	var tracks: Dictionary = _cfg.get("tracks", {})
	# Config order is authoritative for display, but a sorted fallback keeps the
	# catalogue deterministic if a hand-edited config loses its ordering.
	_track_ids = PackedStringArray()
	var order: Array = _cfg.get("track_order", [])
	for id in order:
		if tracks.has(id):
			_track_ids.append(str(id))
	if _track_ids.is_empty():
		var keys: Array = tracks.keys()
		keys.sort()
		for id in keys:
			_track_ids.append(str(id))


static func track_ids() -> PackedStringArray:
	_ensure()
	return _track_ids


static func track(id: String) -> Dictionary:
	_ensure()
	return _cfg.get("tracks", {}).get(id, {})


static func track_name(id: String) -> String:
	return str(track(id).get("name", id.capitalize()))


static func track_icon(id: String) -> String:
	return str(track(id).get("icon", "gem"))


static func track_blurb(id: String) -> String:
	return str(track(id).get("blurb", ""))


static func ranks(id: String) -> Array:
	return track(id).get("ranks", [])


static func max_rank(id: String) -> int:
	return ranks(id).size()


## Data for rank number `rank` (1-based) of a track; {} when out of range.
static func rank_data(id: String, rank: int) -> Dictionary:
	var list := ranks(id)
	if rank < 1 or rank > list.size():
		return {}
	return list[rank - 1]


## Point cost of buying rank `rank` (1-based).
static func rank_cost(rank: int) -> int:
	_ensure()
	var costs: Array = _cfg.get("rank_costs", [])
	if costs.is_empty():
		return 1
	return int(costs[clampi(rank - 1, 0, costs.size() - 1)])


## Minimum player level required to buy rank `rank` (1-based).
static func rank_min_level(rank: int) -> int:
	_ensure()
	var levels: Array = _cfg.get("rank_min_levels", [])
	if levels.is_empty():
		return 1
	return int(levels[clampi(rank - 1, 0, levels.size() - 1)])


## Total points needed to own every rank of every track.
static func total_tree_cost() -> int:
	_ensure()
	var total := 0
	for id in track_ids():
		for rank in range(1, max_rank(id) + 1):
			total += rank_cost(rank)
	return total


## Can `spent` buy one more rank of `track_id` right now?
static func can_buy(track_id: String, spent: Dictionary, level: int, points: int) -> bool:
	_ensure()
	var owned := int(spent.get(track_id, 0))
	var next := owned + 1
	if next > max_rank(track_id):
		return false
	if level < rank_min_level(next):
		return false
	return points >= rank_cost(next)


## Folds `{track_id: ranks_owned}` into one flat modifier dictionary.
static func aggregate(spent: Dictionary) -> Dictionary:
	_ensure()
	var mods: Dictionary = {}
	for track_id in track_ids():
		var owned := int(spent.get(track_id, 0))
		for rank in range(1, mini(owned, max_rank(track_id)) + 1):
			var data := rank_data(track_id, rank)
			for key: String in data:
				if key in META_KEYS:
					continue
				var value: Variant = data[key]
				if key in BOOL_KEYS or typeof(value) == TYPE_BOOL:
					mods[key] = bool(value) or bool(mods.get(key, false))
				elif key in SET_KEYS:
					mods[key] = value
				elif typeof(value) == TYPE_FLOAT:
					mods[key] = float(mods.get(key, 0.0)) + float(value)
				else:
					mods[key] = int(mods.get(key, 0)) + int(value)
	return mods
