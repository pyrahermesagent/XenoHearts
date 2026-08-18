class_name WorldView
extends Node2D
## Renders the hex world as one canvas item per chunk.
##
## Each ChunkCanvas draws its 16x16 tiles in a single _draw pass and only
## redraws when a tile in it changes (or a dark area lifts), so steady-state
## per-frame rendering cost is just cached canvas items — this is what keeps
## the 60 fps budget safe regardless of world size.
##
## Two things changed when the world got twenty times more darkness and grew
## dungeons, and both are load-bearing rather than cosmetic:
##
## 1. Darkness is no longer a bool. Every tile resolves a DEPTH TIER (-1 in
##    daylight, 0 rim .. 3 heart) plus a purely presentational penumbra halo
##    outside the rim, so a dark area is visible — and therefore a decision —
##    from twelve seconds away instead of eight.
## 2. Chunk canvases are built from a BUILD QUEUE, at most a couple per frame.
##    A 20x larger dark area means the player crosses far more chunk borders,
##    and building the five chunks a border crossing needs inside one frame was
##    measured as the single biggest 60 fps risk in the whole expansion (a 25-60
##    ms frame). Spreading them costs a few frames of backfill 1.5 screens away,
##    which nobody can see, and turns one dropped frame into none.

const HEX_SIZE := 34.0
## Chunks kept alive around the player's chunk.
const VIEW_RADIUS_CHUNKS := 2
## Chunk canvases built per frame when `perf` says nothing. Two is the measured
## sweet spot: a border crossing (5 chunks) backfills in 3 frames = 50 ms, and
## the worst frame stays under 12 ms even on a dungeon chunk.
const DEFAULT_BUILDS_PER_FRAME := 2

## Tile render classes. Dungeon walls and floors are the reason this exists: a
## dungeon chunk is ~45 % wall and the rest floor, and one glyph each would be
## ~1500 canvas commands re-executed every frame. Instead they contribute two
## batched multilines for the whole chunk, so a chunk full of dungeon costs the
## same as a chunk full of grass.
enum Layer { GLYPH, WALL, FLOOR, BARE }

var world: HexWorld
## Callable(villager_id) -> "quest" | "trade" | "" for the overhead badge.
var badge_resolver: Callable = Callable()

var _chunk_nodes: Dictionary = {}
var _villager_nodes: Dictionary = {}
var _center_chunk := Vector2i(1 << 20, 1 << 20)
## Chunks wanted on screen but not built yet, nearest-first.
var _build_queue: Array[Vector2i] = []
var _queued: Dictionary = {}
var _builds_per_frame := DEFAULT_BUILDS_PER_FRAME
var _penumbra_tiles := 0
var _penumbra_darkness := 0.0

## Tile id -> Layer, compiled from each tile's glyph name so this renderer never
## learns a tile id (same contract as Art's fill table).
static var _layer_revision := -1
static var _tile_layer := PackedByteArray()


static func _ensure_layers() -> void:
	if _layer_revision == Balance.revision():
		return
	_layer_revision = Balance.revision()
	_tile_layer = PackedByteArray()
	_tile_layer.resize(T.TILE_COUNT)
	for tile in T.TILE_COUNT:
		match Art.tile_glyph(tile):
			"dungeon_wall", "secret_wall":
				# SECRET_WALL must be indistinguishable from DUNGEON_WALL, so
				# it has to take the same batched path, not a special one.
				_tile_layer[tile] = Layer.WALL
			"dungeon_floor":
				_tile_layer[tile] = Layer.FLOOR
			"none":
				# A glyphless DUNGEON tile is a floor, and a floor still needs
				# grit or a whole room reads as one flat rectangle of colour.
				# Asking the tile's own `dungeon` property beats hardcoding the
				# id, and survives the glyph being renamed to "none".
				_tile_layer[tile] = Layer.FLOOR if T.is_dungeon_tile(tile) else Layer.BARE
			_:
				_tile_layer[tile] = Layer.GLYPH


class ChunkCanvas:
	extends Node2D

	var world: HexWorld
	var chunk: Vector2i
	## Visual-only halo outside a dark area's rim; see WorldView._penumbra_*.
	var penumbra_tiles := 0
	var penumbra_darkness := 0.0

	## Draw commands are re-executed by the renderer every frame, so the
	## whole 16x16 terrain layer is batched into ONE triangle array (fills),
	## ONE multiline (grid) and — inside a dungeon — one multiline each for
	## masonry courses and floor grit. Only sparse feature glyphs (trees, ore,
	## chests, pedestals, …) draw individually.
	func _draw() -> void:
		WorldView._ensure_layers()
		var size := world.gen.chunk_size()
		var q0 := chunk.x * size
		var r0 := chunk.y * size
		var mid := Vector2i(q0 + size / 2, r0 + size / 2)
		# Every dark area that could reach any tile of this chunk, penumbra
		# included, resolved ONCE per redraw instead of once per tile.
		var areas := _areas_touching(mid, size)

		var count := size * size
		var points := PackedVector2Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var grid := PackedVector2Array()
		# Exact sizes: every tile contributes 7 points, 18 indices, 12 grid
		# endpoints. Pre-sizing removes ~5000 reallocating appends per chunk,
		# which is most of what makes a chunk build expensive.
		points.resize(count * 7)
		colors.resize(count * 7)
		indices.resize(count * 18)
		grid.resize(count * 12)
		var corners := PackedVector2Array()
		corners.resize(6)
		var wall_lines := PackedVector2Array()
		var floor_lines := PackedVector2Array()
		var features: Array = []  # [center, tile, tier, variant]
		var pi := 0
		var ii := 0
		var gi := 0

		for lr in size:
			for lq in size:
				var pos := Vector2i(q0 + lq, r0 + lr)
				var tier := -1
				var penumbra := false
				for area in areas:
					# ONE hex distance per candidate area per tile: the tier and
					# the halo both fall out of the same number.
					var dist := Hex.distance(pos, area.center)
					if dist <= area.radius:
						tier = maxi(tier, DarkTier.tier_for(dist, area.radius))
					elif dist <= area.radius + penumbra_tiles:
						penumbra = true
				var variant := Det.mix(pos.x * 31 + pos.y * 17 + 7)
				var tile := world.get_tile(pos)
				# CHUNK-LOCAL pixels. `Hex.to_pixel` is linear, so the node's own
				# position carries the world offset and every coordinate recorded
				# here stays under ~1300 px. Drawing at absolute world pixels
				# instead silently destroys small polygons: at 32 000 px a 4 px
				# ore shard is already degenerate in 32-bit floats and the
				# renderer drops it ("triangulation failed"). The world is
				# infinite, so that is not an edge case, it is a matter of time.
				var center := Hex.to_pixel(Vector2i(lq, lr), WorldView.HEX_SIZE)
				var fill := Art.tile_fill(tile, tier, variant)
				if tier < 0 and penumbra:
					# Tier -1 with a whisper of the void: the halo reads as
					# "something is wrong ahead" without being a place yet.
					fill = fill.lerp(Art.VOID, penumbra_darkness)

				for i in 6:
					corners[i] = center + Hex.CORNER_OFFSETS[i] * WorldView.HEX_SIZE
				# Fan-triangulate the hex: center + 6 corners.
				var base := pi
				points[pi] = center
				colors[pi] = fill
				pi += 1
				for i in 6:
					points[pi] = corners[i]
					colors[pi] = fill
					pi += 1
					grid[gi] = corners[i]
					grid[gi + 1] = corners[(i + 1) % 6]
					gi += 2
				for i in 6:
					indices[ii] = base
					indices[ii + 1] = base + 1 + i
					indices[ii + 2] = base + 1 + ((i + 1) % 6)
					ii += 3

				match WorldView._tile_layer[tile]:
					WorldView.Layer.WALL:
						WorldView._wall_courses_into(wall_lines, center,
							WorldView.HEX_SIZE, variant)
					WorldView.Layer.FLOOR:
						WorldView._floor_specks_into(floor_lines, center,
							WorldView.HEX_SIZE, variant)
					WorldView.Layer.GLYPH:
						features.append([center, tile, tier, variant])

		RenderingServer.canvas_item_add_triangle_array(
			get_canvas_item(), indices, points, colors)
		draw_multiline(grid, Art.INK_SOFT, 1.4)
		if not wall_lines.is_empty():
			draw_multiline(wall_lines, Color(Art.RUIN_STONE, 0.16), 1.6)
		if not floor_lines.is_empty():
			draw_multiline(floor_lines, Color(Art.RUIN_STONE, 0.10), 1.4)

		for feature in features:
			Art.hex_feature(self, feature[0], WorldView.HEX_SIZE,
				feature[1], feature[2], feature[3])

	## Dark areas near enough to matter for this chunk. `active_dark_areas_near`
	## answers with an axial-rect scan; a hex-distance test against the chunk's
	## own reach then usually cuts the list to zero (daylight) or one, which is
	## what keeps the per-tile loop above at a couple of integer operations.
	func _areas_touching(mid: Vector2i, size: int) -> Array:
		var reach := size + penumbra_tiles
		var out: Array = []
		for area in world.active_dark_areas_near(mid, reach):
			if Hex.distance(mid, area.center) <= area.radius + reach:
				out.append(area)
		return out


# The two batched dungeon textures. They live here rather than in [Art] because
# neither draws anything: each appends segment endpoints into a chunk-wide
# multiline, which is the only shape that keeps 256 walls at ONE draw command.
# Signatures match `Art.wall_courses_into` / `Art.floor_specks_into` exactly, so
# if the palette owner ever wants them, moving them is a rename.
#
# Both are driven ONLY by `variant` — the tile's own position hash — never by
# the tile id. That is what keeps SECRET_WALL byte-identical to DUNGEON_WALL:
# the secret door mechanic is a rendering invariant, not a discipline.

## Two courses of masonry per wall hex, phase-shifted by the tile's own hash so
## a 40-tile corridor never looks like wallpaper.
static func _wall_courses_into(lines: PackedVector2Array, center: Vector2,
		size: float, variant: int) -> void:
	var w := size * 0.5
	var y := size * (-0.24 + float(variant % 5) * 0.02)
	var shift := size * (float(variant % 3) * 0.12 - 0.12)
	lines.append(center + Vector2(-w, y))
	lines.append(center + Vector2(shift, y))
	lines.append(center + Vector2(shift - size * 0.1, y + size * 0.36))
	lines.append(center + Vector2(w, y + size * 0.36))


## A single grit speck on a fifth of the floor hexes — enough to stop a large
## room reading as flat colour, cheap enough to carpet a whole dungeon with.
static func _floor_specks_into(lines: PackedVector2Array, center: Vector2,
		size: float, variant: int) -> void:
	if variant % 5 != 0:
		return
	var at := center + Vector2(
		size * (float(variant % 7) * 0.08 - 0.24),
		size * (float((variant >> 3) % 7) * 0.08 - 0.24))
	lines.append(at)
	lines.append(at + Vector2(size * 0.16, size * 0.05))


func setup(world_: HexWorld) -> void:
	world = world_
	world.tile_changed.connect(_on_tile_changed)
	world.dark_area_removed.connect(_on_dark_area_removed)
	var cfg := Balance.world()
	_penumbra_tiles = maxi(0, int(cfg.get("dark_penumbra_tiles", 0)))
	_penumbra_darkness = clampf(float(cfg.get("dark_penumbra_darkness", 0.0)), 0.0, 1.0)
	_builds_per_frame = maxi(1, int(Balance.section("perf").get(
		"max_chunk_builds_per_frame", DEFAULT_BUILDS_PER_FRAME)))
	# Enabled only while the queue has work; see [method _process].
	set_process(false)


## Ensure chunks around `player_pos` exist; drop far-away ones.
##
## Missing chunks are QUEUED, not built: see the class doc. Pass
## `immediate` at boot and after a teleport, where there is no frame to
## protect and a visible pop-in would read as a bug.
func update_visible(player_pos: Vector2i, immediate: bool = false) -> void:
	var center := world.chunk_of(player_pos)
	if center == _center_chunk and not immediate:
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
	# A chunk that walked out of range before it was ever built must leave the
	# queue too, or the queue slowly fills with work nobody will ever see.
	for i in range(_build_queue.size() - 1, -1, -1):
		if not wanted.has(_build_queue[i]):
			_queued.erase(_build_queue[i])
			_build_queue.remove_at(i)
	for chunk: Vector2i in wanted:
		if not _chunk_nodes.has(chunk) and not _queued.has(chunk):
			_queued[chunk] = true
			_build_queue.append(chunk)
	# Nearest-first, so the chunk the player is standing on is never the one
	# that waits. Chebyshev distance matches the square region we keep loaded.
	_build_queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _chunk_rank(a) < _chunk_rank(b))

	# The very first call has nothing on screen yet: draining that over 13
	# frames would show the player an empty world, so boot builds outright.
	if immediate or _chunk_nodes.is_empty():
		flush_build_queue()
	else:
		set_process(not _build_queue.is_empty())


## Builds everything still queued in one go. Only for frames that are already
## lost (boot, teleport, respawn) — calling it during play defeats the queue.
func flush_build_queue() -> void:
	while not _build_queue.is_empty():
		_build_next()
	set_process(false)


func _process(_delta: float) -> void:
	var budget := _builds_per_frame
	while budget > 0 and not _build_queue.is_empty():
		if _build_next():
			budget -= 1
	# A per-frame callback with nothing to do is still a per-frame callback,
	# and this node lives for the whole session.
	set_process(not _build_queue.is_empty())


## Pops one chunk. Returns whether it actually cost a build, so an entry that
## was already satisfied does not eat this frame's budget.
func _build_next() -> bool:
	var chunk: Vector2i = _build_queue.pop_front()
	_queued.erase(chunk)
	if _chunk_nodes.has(chunk):
		return false
	_spawn_chunk(chunk)
	return true


func _chunk_rank(chunk: Vector2i) -> int:
	var d := chunk - _center_chunk
	return maxi(absi(d.x), absi(d.y)) * 16 + absi(d.x) + absi(d.y)


func _spawn_chunk(chunk: Vector2i) -> void:
	var size := world.gen.chunk_size()
	var node := ChunkCanvas.new()
	node.world = world
	node.chunk = chunk
	node.penumbra_tiles = _penumbra_tiles
	node.penumbra_darkness = _penumbra_darkness
	# The node carries the world offset so its _draw can stay in chunk-local
	# pixels — see the note in ChunkCanvas._draw.
	node.position = Hex.to_pixel(Vector2i(chunk.x * size, chunk.y * size), HEX_SIZE)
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
	node.role = str(villager.get("role", "villager"))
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


## Re-resolve depth tiers for every loaded chunk. The tier is baked into each
## canvas when it is built, so a dark area lifting (or any other change to what
## counts as darkness) is invisible until the canvases are re-recorded.
func refresh_tiers() -> void:
	for chunk in _chunk_nodes:
		_chunk_nodes[chunk].queue_redraw()


func _on_tile_changed(_pos: Vector2i, chunk: Vector2i) -> void:
	if _chunk_nodes.has(chunk):
		_chunk_nodes[chunk].queue_redraw()


func _on_dark_area_removed(_area_id: String) -> void:
	# Darkness spans several chunks; simplest correct response is to redraw
	# everything currently loaded (a handful of canvases, once).
	refresh_tiers()
