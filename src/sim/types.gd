class_name T
## Shared enums and small value types used across the simulation.

enum Tile {
	GRASS = 0,
	WATER = 1,
	HILL = 2,
	TREE = 3,
	ORE = 4,
	CHEST = 5,
	CRYSTAL = 6,
	BUILDING = 7,
	PATH = 8,
}

## Tiles the player (and enemies) can stand on.
const WALKABLE := [Tile.GRASS, Tile.PATH]

## Tiles that trigger an interaction when bumped into.
const INTERACTABLE := [Tile.TREE, Tile.ORE, Tile.CHEST, Tile.CRYSTAL]


static func is_walkable_tile(tile: int) -> bool:
	return tile == Tile.GRASS or tile == Tile.PATH


static func is_interactable_tile(tile: int) -> bool:
	return tile in INTERACTABLE
