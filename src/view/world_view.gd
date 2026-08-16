class_name WorldView
extends Node2D
## Renders the hex world as one canvas item per chunk.
##
## Each ChunkCanvas draws its 16x16 tiles in a single _draw pass and only
## redraws when a tile in it changes (or a dark area lifts), so steady-state
## per-frame rendering cost is just cached canvas items — this is what keeps
## the 60 fps budget safe regardless of world size.

const HEX_SIZE := 34.0
## Chunks kept alive around the player's chunk.
const VIEW_RADIUS_CHUNKS := 2

var world: HexWorld
## Callable(villager_id) -> "quest" | "trade" | "" for the overhead badge.
var badge_resolver: Callable = Callable()

var _chunk_nodes: Dictionary = {}
var _villager_nodes: Dictionary = {}
var _center_chunk := Vector2i(1 << 20, 1 << 20)


class ChunkCanvas:
	extends Node2D

	var world: HexWorld
	var chunk: Vector2i

	## Draw commands are re-executed by the renderer every frame, so the
	## whole 16x16 terrain layer is batched into ONE triangle array (fills)
	## plus ONE multiline (grid), keeping per-frame command counts tiny.
	## Only sparse feature glyphs (trees, ore, chests, …) draw individually.
	func _draw() -> void:
		var size := world.gen.chunk_size()
		var q0 := chunk.x * size
		var r0 := chunk.y * size
		# Resolve the dark areas overlapping this chunk once per redraw.
		var dark_areas := world.active_dark_areas_near(
			Vector2i(q0 + size / 2, r0 + size / 2), size)

		var points := PackedVector2Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var grid := PackedVector2Array()
		var features: Array = []  # [pos, tile, dark, variant]

		for lr in size:
			for lq in size:
				var pos := Vector2i(q0 + lq, r0 + lr)
				var dark := false
				for area in dark_areas:
					if area.contains(pos):
						dark = true
						break
				var variant := Det.mix(pos.x * 31 + pos.y * 17 + 7)
				var tile := world.get_tile(pos)
				var center := Hex.to_pixel(pos, WorldView.HEX_SIZE)
				var corners := Hex.corners(center, WorldView.HEX_SIZE)
				var fill := Art._tile_fill(tile, dark, variant)

				# Fan-triangulate the hex: center + 6 corners.
				var base := points.size()
				points.append(center)
				colors.append(fill)
				for corner in corners:
					points.append(corner)
					colors.append(fill)
				for i in 6:
					indices.append(base)
					indices.append(base + 1 + i)
					indices.append(base + 1 + ((i + 1) % 6))

				for i in 6:
					grid.append(corners[i])
					grid.append(corners[(i + 1) % 6])

				if tile != T.Tile.GRASS or variant % 4 == 0:
					features.append([pos, tile, dark, variant])

		RenderingServer.canvas_item_add_triangle_array(
			get_canvas_item(), indices, points, colors)
		draw_multiline(grid, Art.INK_SOFT, 1.4)

		for feature in features:
			Art.hex_feature(self, Hex.to_pixel(feature[0], WorldView.HEX_SIZE),
				WorldView.HEX_SIZE, feature[1], feature[2], feature[3])


func setup(world_: HexWorld) -> void:
	world = world_
	world.tile_changed.connect(_on_tile_changed)
	world.dark_area_removed.connect(_on_dark_area_removed)


## Ensure chunks around `player_pos` exist; drop far-away ones.
func update_visible(player_pos: Vector2i) -> void:
	var center := world.chunk_of(player_pos)
	if center == _center_chunk:
		return
	_center_chunk = center
	var wanted: Dictionary = {}
	for dy in range(-VIEW_RADIUS_CHUNKS, VIEW_RADIUS_CHUNKS + 1):
		for dx in range(-VIEW_RADIUS_CHUNKS, VIEW_RADIUS_CHUNKS + 1):
			wanted[center + Vector2i(dx, dy)] = true

	for chunk in _chunk_nodes.keys():
		if not wanted.has(chunk):
			_chunk_nodes[chunk].queue_free()
			_chunk_nodes.erase(chunk)
			_free_chunk_villagers(chunk)
	for chunk in wanted:
		if not _chunk_nodes.has(chunk):
			_spawn_chunk(chunk)


func _spawn_chunk(chunk: Vector2i) -> void:
	var node := ChunkCanvas.new()
	node.world = world
	node.chunk = chunk
	node.z_index = -10
	add_child(node)
	_chunk_nodes[chunk] = node
	for villager in world.villagers_in_chunk(chunk):
		_spawn_villager(chunk, villager)


func _spawn_villager(chunk: Vector2i, villager: Dictionary) -> void:
	var id: String = villager["id"]
	if _villager_nodes.has(id):
		return
	var node := VillagerView.new()
	node.villager_id = id
	node.badge_resolver = badge_resolver
	node.position = Hex.to_pixel(villager["pos"], HEX_SIZE)
	add_child(node)
	_villager_nodes[id] = {"node": node, "chunk": chunk}


func _free_chunk_villagers(chunk: Vector2i) -> void:
	for id in _villager_nodes.keys():
		if _villager_nodes[id]["chunk"] == chunk:
			_villager_nodes[id]["node"].queue_free()
			_villager_nodes.erase(id)


## Re-evaluate villager badges (e.g. after a quest starts or completes).
func refresh_badges() -> void:
	for id in _villager_nodes:
		_villager_nodes[id]["node"].queue_redraw()


func _on_tile_changed(_pos: Vector2i, chunk: Vector2i) -> void:
	if _chunk_nodes.has(chunk):
		_chunk_nodes[chunk].queue_redraw()


func _on_dark_area_removed(_area_id: String) -> void:
	# Darkness spans several chunks; simplest correct response is to redraw
	# everything currently loaded (a handful of canvases, once).
	for chunk in _chunk_nodes:
		_chunk_nodes[chunk].queue_redraw()
