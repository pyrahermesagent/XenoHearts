class_name T
## Tile identities and their data-driven properties.
##
## The [enum Tile] values are FROZEN and append-only: they are written raw into
## per-chunk [PackedByteArray]s and persisted verbatim inside save deltas
## ([HexWorld.deltas]), so renumbering one would silently turn a saved treasure
## chest into a wall. Ids 30..63 are reserved for future tiles.
##
## Everything a tile *does* — whether you can walk on it, whether bumping it
## interacts, what it yields when mined, whether it hurts — lives in
## `data/balance.json → tiles.<NAME>`, keyed by the enum's own name. This class
## compiles that table once into flat lookup arrays (and 64-bit bitmasks for the
## boolean predicates, which are queried in the hottest loops in the game) and
## rebuilds them automatically whenever the config is replaced.

enum Tile {
	# --- overworld base (0-8): frozen since v1 --------------------------------
	GRASS = 0,
	WATER = 1,
	HILL = 2,
	TREE = 3,
	ORE = 4,
	CHEST = 5,
	CRYSTAL = 6,
	BUILDING = 7,
	PATH = 8,
	# --- gathering nodes (9-14) ----------------------------------------------
	BOULDER = 9,
	REED = 10,
	GLOWCAP = 11,
	IRONWOOD = 12,
	VOID_VEIN = 13,
	BONE_PILE = 14,
	# --- dungeon structure (15-19) -------------------------------------------
	RUIN_WALL = 15,
	DUNGEON_WALL = 16,
	DUNGEON_FLOOR = 17,
	ROOM_FLOOR = 18,
	SECRET_WALL = 19,
	# --- dungeon contents (20-29) --------------------------------------------
	DUNGEON_CHEST = 20,
	KEY_PEDESTAL = 21,
	BOSS_GATE = 22,
	GATE_OPEN = 23,
	BOSS_SIGIL = 24,
	RELIC_PEDESTAL = 25,
	SHRINE = 26,
	DUNGEON_GATEWAY = 27,
	DUNGEON_ORE = 28,
	SPIKE_TRAP = 29,
}

const TILE_COUNT := 30

## Enum name per tile id — the key into `balance.json → tiles`.
const NAMES: PackedStringArray = [
	"GRASS", "WATER", "HILL", "TREE", "ORE", "CHEST", "CRYSTAL", "BUILDING", "PATH",
	"BOULDER", "REED", "GLOWCAP", "IRONWOOD", "VOID_VEIN", "BONE_PILE",
	"RUIN_WALL", "DUNGEON_WALL", "DUNGEON_FLOOR", "ROOM_FLOOR", "SECRET_WALL",
	"DUNGEON_CHEST", "KEY_PEDESTAL", "BOSS_GATE", "GATE_OPEN", "BOSS_SIGIL",
	"RELIC_PEDESTAL", "SHRINE", "DUNGEON_GATEWAY", "DUNGEON_ORE", "SPIKE_TRAP",
]

# --- Compiled lookup tables --------------------------------------------------
# Rebuilt whenever Balance.revision() changes. TILE_COUNT <= 63, so every
# boolean property fits in one int used as a bitmask: `(mask >> tile) & 1` beats
# a Dictionary probe by a wide margin in the per-tile chunk loops.

static var _revision := -1
static var _walkable_mask := 0
static var _interactable_mask := 0
static var _blocks_sight_mask := 0
static var _dungeon_mask := 0
static var _dark_only_mask := 0
static var _hazard_mask := 0
static var _gather_item: PackedStringArray = []
static var _gather_yield: PackedInt32Array = []
static var _hazard_damage: PackedInt32Array = []
static var _hazard_retract: PackedInt32Array = []
static var _by_name: Dictionary = {}
static var _props: Array = []


static func _ensure() -> void:
	if _revision == Balance.revision():
		return
	_compile()


static func _compile() -> void:
	_revision = Balance.revision()
	var table: Dictionary = Balance.section("tiles")

	_walkable_mask = 0
	_interactable_mask = 0
	_blocks_sight_mask = 0
	_dungeon_mask = 0
	_dark_only_mask = 0
	_hazard_mask = 0
	_gather_item = PackedStringArray()
	_gather_yield = PackedInt32Array()
	_hazard_damage = PackedInt32Array()
	_hazard_retract = PackedInt32Array()
	_gather_item.resize(TILE_COUNT)
	_gather_yield.resize(TILE_COUNT)
	_hazard_damage.resize(TILE_COUNT)
	_hazard_retract.resize(TILE_COUNT)
	_by_name = {}
	_props = []
	_props.resize(TILE_COUNT)

	for tile in TILE_COUNT:
		var name := NAMES[tile]
		_by_name[name] = tile
		var entry: Dictionary = table.get(name, {})
		if entry.is_empty() and not table.is_empty():
			# A missing entry is a data bug, not a crash: fail closed (solid,
			# inert rock) so the world stays traversable-ish and tests catch it.
			push_error("T: tiles.%s missing from balance.json" % name)
		_props[tile] = entry
		if bool(entry.get("walkable", false)):
			_walkable_mask |= 1 << tile
		if bool(entry.get("interactable", false)):
			_interactable_mask |= 1 << tile
		if bool(entry.get("blocks_sight", false)):
			_blocks_sight_mask |= 1 << tile
		if bool(entry.get("dungeon", false)):
			_dungeon_mask |= 1 << tile
		if bool(entry.get("dark_only", false)):
			_dark_only_mask |= 1 << tile
		var gather: Dictionary = entry.get("gather", {})
		_gather_item[tile] = str(gather.get("item", ""))
		_gather_yield[tile] = int(gather.get("yield", 0))
		var hazard: Dictionary = entry.get("hazard", {})
		_hazard_damage[tile] = int(hazard.get("damage", 0))
		_hazard_retract[tile] = int(hazard.get("retract_ticks", 0))
		if _hazard_damage[tile] > 0:
			_hazard_mask |= 1 << tile


# --- Predicates (hot paths) --------------------------------------------------

static func is_walkable_tile(tile: int) -> bool:
	_ensure()
	return tile >= 0 and tile < TILE_COUNT and (_walkable_mask >> tile) & 1 == 1


static func is_interactable_tile(tile: int) -> bool:
	_ensure()
	return tile >= 0 and tile < TILE_COUNT and (_interactable_mask >> tile) & 1 == 1


static func blocks_sight(tile: int) -> bool:
	_ensure()
	return tile >= 0 and tile < TILE_COUNT and (_blocks_sight_mask >> tile) & 1 == 1


static func is_dungeon_tile(tile: int) -> bool:
	_ensure()
	return tile >= 0 and tile < TILE_COUNT and (_dungeon_mask >> tile) & 1 == 1


static func is_dark_only(tile: int) -> bool:
	_ensure()
	return tile >= 0 and tile < TILE_COUNT and (_dark_only_mask >> tile) & 1 == 1


static func is_hazard(tile: int) -> bool:
	_ensure()
	return tile >= 0 and tile < TILE_COUNT and (_hazard_mask >> tile) & 1 == 1


# --- Data accessors ----------------------------------------------------------

## Item id a bump on this tile yields, or "" when it is not a gathering node.
static func gather_item(tile: int) -> String:
	_ensure()
	if tile < 0 or tile >= TILE_COUNT:
		return ""
	return _gather_item[tile]


## Total units a fresh node of this tile holds (one is taken per bump).
static func gather_yield(tile: int) -> int:
	_ensure()
	if tile < 0 or tile >= TILE_COUNT:
		return 0
	return _gather_yield[tile]


static func hazard_damage(tile: int) -> int:
	_ensure()
	if tile < 0 or tile >= TILE_COUNT:
		return 0
	return _hazard_damage[tile]


static func hazard_retract_ticks(tile: int) -> int:
	_ensure()
	if tile < 0 or tile >= TILE_COUNT:
		return 0
	return _hazard_retract[tile]


## The whole config entry (used by the renderer for fills and glyph names).
static func props(tile: int) -> Dictionary:
	_ensure()
	if tile < 0 or tile >= TILE_COUNT:
		return {}
	return _props[tile]


static func tile_name(tile: int) -> String:
	if tile < 0 or tile >= TILE_COUNT:
		return "UNKNOWN"
	return NAMES[tile]


## Enum value for a SCREAMING_SNAKE tile name, or -1. Lets balance.json refer to
## tiles by name (decoration tables, dungeon room contents) without duplicating
## the numbering.
static func tile_by_name(name: String) -> int:
	_ensure()
	return int(_by_name.get(name, -1))


## Bitmask of every walkable tile — handy for tests and for callers that want to
## check many tiles without a function call each.
static func walkable_mask() -> int:
	_ensure()
	return _walkable_mask


static func interactable_mask() -> int:
	_ensure()
	return _interactable_mask
