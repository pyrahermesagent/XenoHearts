class_name DungeonLayout
extends RefCounted
## One carved dungeon: a dense immutable tile raster plus the handful of
## landmarks the sim asks about by name.
##
## The raster is a [PackedByteArray] and not a Dictionary because a tier-5 maze
## is 1 951 tiles and chunk generation probes every one of its 256 tiles against
## every nearby dungeon — a Dictionary lookup per probe is both slower and about
## six times fatter. Indexing is the same row-major hex-disc enumeration
## [Hex.ring_area] uses, so raster order and iteration order agree everywhere;
## [method index_of] is O(1) via a prefix-summed table of row starts.
##
## The layout carries no mutable state. Everything the player changes (a key
## taken, a gate opened, a secret broken, a chest looted) is a tile delta in
## [HexWorld], so a layout can be evicted from the cache and rebuilt at any time
## without losing a byte of progress.

var site: DungeonSite
var tiles: PackedByteArray = PackedByteArray()
## KEY_PEDESTAL tiles, deepest dead end first.
var key_positions: Array = []
## BOSS_GATE tiles, in series from the maze inward.
var gate_positions: Array = []
## SECRET_WALL tiles, index-aligned with [member secret_rooms].
var secret_walls: Array = []
## [{ "center": Vector2i, "radius": int, "index": int }] — tile space.
var secret_rooms: Array = []
## [{ "center": Vector2i, "radius": int, "kind": String }] — tile space.
var rooms: Array = []
## Ordinary DUNGEON_CHEST tiles out in the maze (not room or secret loot).
var chest_positions: Array = []
## Floor tiles of the gated antechamber between the maze and the arena.
var vestibule_tiles: Array = []
## Centre of the arena; also the BOSS_SIGIL / RELIC_PEDESTAL anchor whose tile
## is the three-state "boss alive / dead / looted" flag.
var boss_center: Vector2i
var boss_sigil: Vector2i
## Tile radius of the arena, `2 * boss_room_node_radius`. A lattice disc of
## radius n maps exactly onto the tile disc of radius 2n — its 3n²+3n+1 nodes
## plus its 9n²+3n internal edges are the 12n²+6n+1 tiles of that disc, with
## nothing left over — so "inside the boss room" is one distance test.
var boss_room_radius: int = 0
## Warden keys the boss wing is sealed behind; also the number of BOSS_GATEs.
var keys_required: int = 1

var _radius: int = 0
var _row_start: PackedInt32Array = PackedInt32Array()


## Sizes the raster for `site_` and fills it with solid rock. Called once by
## [DungeonBuilder] before any pass writes a tile.
func prepare(site_: DungeonSite) -> void:
	site = site_
	_radius = maxi(0, site_.tile_radius)
	_row_start = row_starts(_radius)
	tiles = PackedByteArray()
	tiles.resize(3 * _radius * _radius + 3 * _radius + 1)
	tiles.fill(T.Tile.DUNGEON_WALL)


## Prefix-summed start index of every row of a hex disc, so a (dq, dr) offset
## resolves to a raster index without a search. Row `dq` holds
## `2 * radius + 1 - |dq|` tiles, matching [Hex.ring_area]'s enumeration.
static func row_starts(radius: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(radius * 2 + 1)
	var acc := 0
	for i in radius * 2 + 1:
		out[i] = acc
		acc += radius * 2 + 1 - absi(i - radius)
	return out


## Raster index of `pos`, or -1 when it falls outside the footprint.
func index_of(pos: Vector2i) -> int:
	var dq := pos.x - site.center.x
	var dr := pos.y - site.center.y
	# Cube-form hex distance is max(|dq|, |dr|, |dq+dr|), so this rejection is
	# exact rather than conservative — and it is three compares instead of a
	# Hex.distance call, which matters at 256 probes per chunk per dungeon.
	if absi(dq) > _radius or absi(dr) > _radius or absi(dq + dr) > _radius:
		return -1
	return _row_start[dq + _radius] + dr - maxi(-_radius, -dq - _radius)


## Tile id at `pos`, or -1 outside the footprint. Chunk generation treats any
## non-negative answer as "the dungeon owns this tile".
func tile_at(pos: Vector2i) -> int:
	var idx := index_of(pos)
	if idx < 0:
		return -1
	return tiles[idx]


func contains(pos: Vector2i) -> bool:
	return index_of(pos) >= 0


## Raster writer for [DungeonBuilder]. Silently drops writes outside the disc so
## the stamping passes can lay down whole shapes without clipping them first.
func write(pos: Vector2i, tile: int) -> void:
	var idx := index_of(pos)
	if idx >= 0:
		tiles[idx] = tile


## Index of the secret chamber containing `pos`, or -1. Chamber discs are kept
## two tiles clear of every other special disc, so the test is unambiguous.
func is_in_secret_room(pos: Vector2i) -> int:
	for i in secret_rooms.size():
		var room: Dictionary = secret_rooms[i]
		if Hex.distance(pos, room["center"]) <= int(room["radius"]):
			return int(room["index"])
	return -1


func is_in_boss_room(pos: Vector2i) -> bool:
	return Hex.distance(pos, boss_center) <= boss_room_radius


## True inside the boss wing: the arena itself, or the gated antechamber behind
## the first BOSS_GATE. There is no maze past the arena, so this is exactly the
## region the deep spawn table owns.
func is_past_first_gate(pos: Vector2i) -> bool:
	if is_in_boss_room(pos):
		return true
	return vestibule_tiles.has(pos) or gate_positions.has(pos)
