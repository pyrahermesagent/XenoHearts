class_name DungeonSite
extends RefCounted
## Cheap placement record for one dungeon: everything that can be known about a
## dungeon without carving its maze.
##
## The split from [DungeonLayout] is the whole reason dungeons are affordable.
## Chunk generation, the village/dark-area rejection rules and the quest system
## all ask "is there a dungeon near here, how big, which tier" for dungeons up
## to ~50 tiles outside the chunk being drawn; answering that from a ~2 000-tile
## raster would mean carving mazes the player may never walk into. Every one of
## those questions is answered from this record, which costs a handful of
## hashes.
##
## Geometry (CONTRACT 6.1). The maze lives on the sublattice of tiles whose
## offset from [member center] is even in *both* axial coordinates: node (a, b)
## is the tile `center + Vector2i(2a, 2b)`. Lattice space is therefore axial
## space at half scale, so [Hex.DIRS], [Hex.distance] and [Hex.ring_area] apply
## to node coordinates unchanged. With node radius R the footprint is a hex disc
## of tile radius `2R + 1`: that outermost ring sits at odd distance, so it
## consists entirely of tiles joining an inside node to an outside node — which
## are never carved. The solid shell comes for free, with no special-casing.

var id: String
var cell: Vector2i
## Axial tile at the centre of the footprint; also lattice node (0, 0).
var center: Vector2i
## 1..5, from distance to the origin over `dungeons.tier_span_tiles`.
var tier: int = 1
## R — the lattice radius of the maze.
var node_radius: int = 0
## 2R + 1 — the tile radius of the footprint, outer wall ring included.
var tile_radius: int = 0
## 0..5; the bearing of the entrance from the centre.
var gate_dir: int = 0
## The DUNGEON_GATEWAY tile: the single opening in the outer ring.
var entrance: Vector2i
## "the Ashen Warrens" — a landmark the player can hold in their head.
var display_name: String = ""


func contains(pos: Vector2i) -> bool:
	return Hex.distance(pos, center) <= tile_radius


## The per-tier content row (rooms, secrets, keys, braid, loot table ids).
func tier_cfg() -> Dictionary:
	return Balance.dungeon_tier(tier)


## How many warden keys the boss wing is sealed behind. Needed by the HUD and
## the gate interaction before any layout exists, hence its place here.
func keys_required() -> int:
	return maxi(1, int(tier_cfg().get("keys_required", 1)))


## The axial tile of lattice node (a, b).
func node_tile(a: int, b: int) -> Vector2i:
	return center + Vector2i(a * 2, b * 2)
