class_name Art
## Code-generated "ink look" vector art library.
##
## Every visual in the game is drawn in code with bold, clean dark outlines:
## thick silhouette strokes for major shapes, thinner strokes for interior
## detail (variable line weight), flat fills, no textures. This keeps the
## whole game inside the wasm+pck (great for Playables size limits) and
## scales crisply at any resolution.
##
## Helpers take a CanvasItem and draw at a given center/size so both chunk
## renderers (batch _draw) and entity nodes reuse the same shape functions.

const INK := Color("14141c")
const INK_SOFT := Color(0.078, 0.078, 0.11, 0.45)

# Terrain palette
const GRASS_A := Color("94d160")
const GRASS_B := Color("88c854")
const GRASS_DARK_A := Color("585672")
const GRASS_DARK_B := Color("504e68")
const WATER_COL := Color("5cabdc")
const WATER_DARK := Color("3c4668")
const HILL_COL := Color("b8a98e")
const HILL_DARK := Color("6e6880")
const PATH_COL := Color("dcc492")
const PATH_DARK := Color("8a7f88")

const TREE_CANOPY := Color("4f9e40")
const TREE_CANOPY_DARK := Color("3f5158")
const TREE_TRUNK := Color("8a6238")
const ORE_ROCK := Color("7c818e")
const ORE_GEM := Color("7ee8fa")
const CHEST_WOOD := Color("b5813f")
const CHEST_TRIM := Color("eec95c")
const CRYSTAL_COL := Color("8a4ae8")
const CRYSTAL_GLOW := Color(0.62, 0.38, 1.0, 0.28)
const BUILDING_WALL := Color("ecdfc8")
const BUILDING_ROOF := Color("c85b4a")

# Character palette
const SKIN := Color("ffd9b8")
const HAIR := Color("4a3928")
const TUNIC := Color("5a8ad6")
const PANTS := Color("3e5a8a")
const ZOMBIE_SKIN := Color("7aa85a")
const ZOMBIE_CLOTH := Color("6a6a74")
const WOLF_FUR := Color("8d8d97")
const WOLF_BELLY := Color("d8d8de")
const VILLAGER_ROBES: Array[Color] = [
	Color("c8784a"), Color("7a58b8"), Color("4a9a8a"), Color("b8527a"), Color("968a3e"),
]


## Ink-outlined circle: fat dark rim, flat fill on top.
static func circle(c: CanvasItem, center: Vector2, radius: float, fill: Color,
		outline_width: float = 2.5) -> void:
	c.draw_circle(center, radius + outline_width, INK)
	c.draw_circle(center, radius, fill)


## Ink-outlined polygon (closed).
static func poly(c: CanvasItem, points: PackedVector2Array, fill: Color,
		outline_width: float = 2.5) -> void:
	c.draw_colored_polygon(points, fill)
	var closed := PackedVector2Array(points)
	closed.append(points[0])
	c.draw_polyline(closed, INK, outline_width)


static func _shift(points: PackedVector2Array, offset: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in points:
		out.append(p + offset)
	return out


static func _scaled(points: PackedVector2Array, factor: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in points:
		out.append(p * factor)
	return out


# --- Terrain tiles -----------------------------------------------------------

## Full tile: fill + grid line + feature glyph. Chunk renderers batch the
## fill/grid themselves and call [method hex_feature] directly.
static func hex_tile(c: CanvasItem, center: Vector2, size: float, tile: int,
		dark: bool, variant: int) -> void:
	var pts := Hex.corners(center, size)
	var fill := _tile_fill(tile, dark, variant)
	c.draw_colored_polygon(pts, fill)
	# Sharp, geometric grid line (thin — contrast with the organic features).
	var closed := PackedVector2Array(pts)
	closed.append(pts[0])
	c.draw_polyline(closed, INK_SOFT, 1.4)
	hex_feature(c, center, size, tile, dark, variant)


## Just the glyph that sits on top of a tile's flat fill.
static func hex_feature(c: CanvasItem, center: Vector2, size: float, tile: int,
		dark: bool, variant: int) -> void:
	match tile:
		T.Tile.GRASS:
			if variant % 4 == 0:
				_grass_tuft(c, center + _jitter(variant, size * 0.35), size, dark)
		T.Tile.WATER:
			# Sparse waves: seas are big, and every glyph is a draw command.
			if variant % 3 == 0:
				_waves(c, center, size, dark)
		T.Tile.HILL:
			_hill(c, center, size, dark)
		T.Tile.TREE:
			tree(c, center, size, dark, variant)
		T.Tile.ORE:
			ore(c, center, size, variant)
		T.Tile.CHEST:
			chest(c, center, size)
		T.Tile.CRYSTAL:
			crystal(c, center, size)
		T.Tile.BUILDING:
			building(c, center, size, variant)
		T.Tile.PATH:
			if variant % 3 == 0:
				_pebbles(c, center, size, variant)


static func _tile_fill(tile: int, dark: bool, variant: int) -> Color:
	var alt := variant % 2 == 0
	match tile:
		T.Tile.WATER:
			return WATER_DARK if dark else WATER_COL
		T.Tile.HILL:
			return (HILL_DARK if dark else HILL_COL)
		T.Tile.PATH:
			return PATH_DARK if dark else PATH_COL
		T.Tile.BUILDING:
			return PATH_DARK if dark else PATH_COL
		_:
			if dark:
				return GRASS_DARK_A if alt else GRASS_DARK_B
			return GRASS_A if alt else GRASS_B


static func _jitter(variant: int, spread: float) -> Vector2:
	return Vector2(
		(float(Det.mix(variant * 7 + 1) % 1000) / 1000.0 - 0.5) * 2.0 * spread,
		(float(Det.mix(variant * 13 + 5) % 1000) / 1000.0 - 0.5) * 2.0 * spread)


static func _grass_tuft(c: CanvasItem, at: Vector2, size: float, dark: bool) -> void:
	var col := Color("3f6a58") if dark else Color("5aa838")
	var h := size * 0.28
	for i in 3:
		var x := at.x + (i - 1) * size * 0.1
		var lean := (i - 1) * size * 0.06
		c.draw_line(Vector2(x, at.y), Vector2(x + lean, at.y - h), col, 1.6)


static func _waves(c: CanvasItem, center: Vector2, size: float, dark: bool) -> void:
	var col := Color(1, 1, 1, 0.35) if not dark else Color(1, 1, 1, 0.18)
	for i in 2:
		var y := center.y + (i * 2 - 1) * size * 0.22
		var x0 := center.x - size * 0.4
		c.draw_arc(Vector2(x0 + size * 0.2, y + size * 0.1), size * 0.22,
			PI + 0.4, TAU - 0.4, 6, col, 1.8)
		c.draw_arc(Vector2(x0 + size * 0.62, y + size * 0.1), size * 0.22,
			PI + 0.4, TAU - 0.4, 6, col, 1.8)


static func _hill(c: CanvasItem, center: Vector2, size: float, dark: bool) -> void:
	var base := center + Vector2(0, size * 0.32)
	var rock := Color("57536a") if dark else Color("9a8f7c")
	var back := PackedVector2Array([
		base + Vector2(-size * 0.15, 0), base + Vector2(size * 0.28, -size * 0.85),
		base + Vector2(size * 0.72, 0),
	])
	poly(c, back, rock.darkened(0.12), 2.2)
	var front := PackedVector2Array([
		base + Vector2(-size * 0.75, 0), base + Vector2(-size * 0.2, -size * 1.05),
		base + Vector2(size * 0.35, 0),
	])
	poly(c, front, rock, 3.0)
	# Interior detail: thin ridge line.
	c.draw_line(base + Vector2(-size * 0.2, -size * 1.05),
		base + Vector2(-size * 0.05, -size * 0.55), INK, 1.2)


static func tree(c: CanvasItem, center: Vector2, size: float, dark: bool, variant: int) -> void:
	var trunk_top := center + Vector2(0, -size * 0.1)
	c.draw_rect(Rect2(center.x - size * 0.09 - 1.5, trunk_top.y - 2,
		size * 0.18 + 3, size * 0.62 + 3), INK)
	c.draw_rect(Rect2(center.x - size * 0.09, trunk_top.y,
		size * 0.18, size * 0.62), TREE_TRUNK)
	var canopy := TREE_CANOPY_DARK if dark else TREE_CANOPY
	var wobble := float(variant % 3) * 0.04
	# Silhouette pass (thick ink rim), then fills — reads as one organic blob.
	var blobs := [
		[trunk_top + Vector2(-size * 0.26, -size * 0.18), size * (0.32 + wobble)],
		[trunk_top + Vector2(size * 0.26, -size * 0.16), size * 0.3],
		[trunk_top + Vector2(0, -size * 0.46), size * (0.36 - wobble)],
	]
	for b in blobs:
		c.draw_circle(b[0], b[1] + 3.0, INK)
	for b in blobs:
		c.draw_circle(b[0], b[1], canopy)
	# Thin interior detail: two leaf notches.
	c.draw_arc(trunk_top + Vector2(-size * 0.1, -size * 0.34), size * 0.16,
		0.6, 2.2, 6, INK.lightened(0.12), 1.2)


static func ore(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var base := center + Vector2(0, size * 0.18)
	var rock := PackedVector2Array([
		base + Vector2(-size * 0.5, size * 0.22), base + Vector2(-size * 0.42, -size * 0.3),
		base + Vector2(-size * 0.05, -size * 0.52), base + Vector2(size * 0.42, -size * 0.26),
		base + Vector2(size * 0.5, size * 0.22),
	])
	poly(c, rock, ORE_ROCK, 3.0)
	# Gem shards (thin outlines = interior detail).
	var shard_at := [
		base + Vector2(-size * 0.18, -size * 0.1),
		base + Vector2(size * 0.14, -size * 0.22),
		base + Vector2(size * 0.05, size * 0.05),
	]
	for i in shard_at.size():
		var p: Vector2 = shard_at[i]
		var s := size * (0.13 + 0.03 * ((variant + i) % 3))
		var gem := PackedVector2Array([
			p + Vector2(0, -s), p + Vector2(s * 0.8, 0), p + Vector2(0, s), p + Vector2(-s * 0.8, 0),
		])
		poly(c, gem, ORE_GEM, 1.4)


static func chest(c: CanvasItem, center: Vector2, size: float) -> void:
	var w := size * 0.95
	var h := size * 0.72
	var top_left := center + Vector2(-w * 0.5, -h * 0.42)
	c.draw_rect(Rect2(top_left - Vector2(3, 3), Vector2(w + 6, h + 6)), INK)
	c.draw_rect(Rect2(top_left, Vector2(w, h)), CHEST_WOOD)
	c.draw_rect(Rect2(top_left, Vector2(w, h * 0.34)), CHEST_WOOD.lightened(0.12))
	# Lid seam + trim (interior lines, thinner).
	c.draw_line(top_left + Vector2(0, h * 0.34), top_left + Vector2(w, h * 0.34), INK, 1.8)
	c.draw_rect(Rect2(center.x - size * 0.1, top_left.y + h * 0.2, size * 0.2, h * 0.34), INK)
	c.draw_rect(Rect2(center.x - size * 0.07, top_left.y + h * 0.24, size * 0.14, h * 0.24), CHEST_TRIM)


static func crystal(c: CanvasItem, center: Vector2, size: float) -> void:
	c.draw_circle(center, size * 1.05, CRYSTAL_GLOW)
	var tip := center + Vector2(0, -size * 0.78)
	var bottom := center + Vector2(0, size * 0.5)
	var body := PackedVector2Array([
		tip, center + Vector2(size * 0.42, -size * 0.1), bottom,
		center + Vector2(-size * 0.42, -size * 0.1),
	])
	poly(c, body, CRYSTAL_COL, 3.0)
	# Facets: thin interior linework.
	c.draw_line(tip, bottom, INK, 1.2)
	c.draw_line(center + Vector2(-size * 0.42, -size * 0.1),
		center + Vector2(size * 0.42, -size * 0.1), INK, 1.2)
	var side := PackedVector2Array([
		tip, center + Vector2(size * 0.42, -size * 0.1), center + Vector2(0, size * 0.02),
	])
	c.draw_colored_polygon(side, CRYSTAL_COL.lightened(0.25))
	# Small shards at the base.
	for offset: Vector2 in [Vector2(-size * 0.55, size * 0.32), Vector2(size * 0.55, size * 0.35)]:
		var p := center + offset
		var s := size * 0.2
		poly(c, PackedVector2Array([
			p + Vector2(0, -s * 1.4), p + Vector2(s * 0.7, s * 0.4), p + Vector2(-s * 0.7, s * 0.4),
		]), CRYSTAL_COL.darkened(0.12), 1.6)


static func building(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var w := size * 1.05
	var wall_h := size * 0.62
	var wall_top := center + Vector2(-w * 0.5, -size * 0.18)
	# Walls.
	c.draw_rect(Rect2(wall_top - Vector2(3, 3), Vector2(w + 6, wall_h + 6)), INK)
	c.draw_rect(Rect2(wall_top, Vector2(w, wall_h)), BUILDING_WALL)
	# Roof (thick silhouette).
	var roof := PackedVector2Array([
		wall_top + Vector2(-size * 0.14, 0),
		wall_top + Vector2(w * 0.5, -size * 0.62),
		wall_top + Vector2(w + size * 0.14, 0),
	])
	poly(c, roof, BUILDING_ROOF if variant % 3 != 1 else Color("7a6ab8"), 3.2)
	# Door + window: thin interior detail.
	c.draw_rect(Rect2(center.x - size * 0.13, wall_top.y + wall_h - size * 0.4,
		size * 0.26, size * 0.4), INK)
	c.draw_rect(Rect2(center.x - size * 0.1, wall_top.y + wall_h - size * 0.36,
		size * 0.2, size * 0.36), Color("6a4a2e"))
	if variant % 2 == 0:
		circle(c, wall_top + Vector2(w * 0.24, wall_h * 0.4), size * 0.1, Color("9ac8e8"), 1.6)


static func _pebbles(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	for i in 3:
		var p := center + _jitter(variant * 3 + i, size * 0.45)
		c.draw_circle(p, size * 0.06, Color(0.36, 0.32, 0.3, 0.5))


# --- Items (inventory icons, chest reveal) -----------------------------------

## Draws an item icon centered at `center`, roughly `size` px tall.
static func item_icon(c: CanvasItem, item_id: String, center: Vector2, size: float) -> void:
	match item_id:
		"wood":
			_icon_wood(c, center, size)
		"rare_ore":
			var p := PackedVector2Array([
				center + Vector2(0, -size * 0.42), center + Vector2(size * 0.36, 0),
				center + Vector2(0, size * 0.42), center + Vector2(-size * 0.36, 0),
			])
			poly(c, p, ORE_GEM, 2.2)
			c.draw_line(center + Vector2(0, -size * 0.42), center + Vector2(0, size * 0.42), INK, 1.2)
		"darkness_crystal":
			crystal(c, center + Vector2(0, size * 0.05), size * 0.5)
		"wooden_sword", "iron_sword", "ultimate_sword":
			_icon_sword(c, center, size, item_id)
		"spear":
			_icon_spear(c, center, size)
		"axe":
			_icon_axe(c, center, size)
		"hammer":
			_icon_hammer(c, center, size)
		"wooden_armor", "iron_armor", "ultimate_armor":
			_icon_armor(c, center, size, item_id)
		_:
			circle(c, center, size * 0.3, Color.WHITE, 2.0)


static func _icon_wood(c: CanvasItem, center: Vector2, size: float) -> void:
	for i in 2:
		var offset := Vector2(-size * 0.08, size * 0.14) if i == 0 else Vector2(size * 0.08, -size * 0.1)
		var log_center := center + offset
		var half := Vector2(size * 0.42, size * 0.14)
		c.draw_rect(Rect2(log_center - half - Vector2(2, 2), half * 2 + Vector2(4, 4)), INK)
		c.draw_rect(Rect2(log_center - half, half * 2), TREE_TRUNK)
		circle(c, log_center + Vector2(half.x, 0), size * 0.13, Color("d8b088"), 1.6)


static func _blade_color(item_id: String) -> Color:
	match item_id:
		"wooden_sword":
			return TREE_TRUNK.lightened(0.2)
		"ultimate_sword":
			return CRYSTAL_COL.lightened(0.3)
		_:
			return Color("c8ccd8")


static func _icon_sword(c: CanvasItem, center: Vector2, size: float, item_id: String) -> void:
	var blade := _blade_color(item_id)
	var tip := center + Vector2(0, -size * 0.48)
	var guard_y := center.y + size * 0.14
	poly(c, PackedVector2Array([
		tip, Vector2(center.x + size * 0.1, guard_y), Vector2(center.x - size * 0.1, guard_y),
	]), blade, 2.0)
	c.draw_line(Vector2(center.x, tip.y + size * 0.1), Vector2(center.x, guard_y - size * 0.04),
		INK, 1.1)
	c.draw_rect(Rect2(center.x - size * 0.2, guard_y - size * 0.035, size * 0.4, size * 0.09), INK)
	c.draw_rect(Rect2(center.x - size * 0.045, guard_y, size * 0.09, size * 0.3), INK)
	c.draw_rect(Rect2(center.x - size * 0.025, guard_y + size * 0.02, size * 0.05, size * 0.24),
		CHEST_WOOD)
	if item_id == "ultimate_sword":
		c.draw_circle(center + Vector2(0, -size * 0.1), size * 0.32, CRYSTAL_GLOW)


static func _icon_spear(c: CanvasItem, center: Vector2, size: float) -> void:
	var top := center + Vector2(size * 0.16, -size * 0.48)
	var bottom := center + Vector2(-size * 0.16, size * 0.48)
	c.draw_line(top, bottom, INK, 5.0)
	c.draw_line(top.lerp(bottom, 0.06), bottom, TREE_TRUNK, 2.6)
	var dir := (top - bottom).normalized()
	var normal := Vector2(-dir.y, dir.x)
	poly(c, PackedVector2Array([
		top + dir * size * 0.22, top + normal * size * 0.09, top - normal * size * 0.09,
	]), Color("c8ccd8"), 1.8)


static func _icon_axe(c: CanvasItem, center: Vector2, size: float) -> void:
	var top := center + Vector2(size * 0.1, -size * 0.42)
	var bottom := center + Vector2(-size * 0.1, size * 0.46)
	c.draw_line(top, bottom, INK, 5.0)
	c.draw_line(top, bottom, TREE_TRUNK, 2.6)
	var head_center := top + Vector2(-size * 0.16, size * 0.1)
	poly(c, PackedVector2Array([
		head_center + Vector2(size * 0.1, -size * 0.2), head_center + Vector2(-size * 0.3, -size * 0.12),
		head_center + Vector2(-size * 0.34, size * 0.18), head_center + Vector2(size * 0.12, size * 0.16),
	]), Color("c8ccd8"), 2.0)


static func _icon_hammer(c: CanvasItem, center: Vector2, size: float) -> void:
	c.draw_line(center + Vector2(0, -size * 0.26), center + Vector2(0, size * 0.48), INK, 5.0)
	c.draw_line(center + Vector2(0, -size * 0.26), center + Vector2(0, size * 0.48), TREE_TRUNK, 2.6)
	var head := Rect2(center.x - size * 0.3, center.y - size * 0.48, size * 0.6, size * 0.3)
	c.draw_rect(head.grow(2.5), INK)
	c.draw_rect(head, Color("9aa0ae"))
	c.draw_line(head.position + Vector2(size * 0.12, 0),
		head.position + Vector2(size * 0.12, head.size.y), INK, 1.1)


static func _icon_armor(c: CanvasItem, center: Vector2, size: float, item_id: String) -> void:
	var col: Color
	match item_id:
		"wooden_armor":
			col = TREE_TRUNK.lightened(0.15)
		"ultimate_armor":
			col = CRYSTAL_COL.lightened(0.2)
		_:
			col = Color("aab0be")
	var w := size * 0.62
	var pts := PackedVector2Array([
		center + Vector2(-w * 0.5, -size * 0.4), center + Vector2(w * 0.5, -size * 0.4),
		center + Vector2(w * 0.62, -size * 0.08), center + Vector2(w * 0.34, size * 0.42),
		center + Vector2(-w * 0.34, size * 0.42), center + Vector2(-w * 0.62, -size * 0.08),
	])
	poly(c, pts, col, 2.4)
	c.draw_line(center + Vector2(0, -size * 0.34), center + Vector2(0, size * 0.36), INK, 1.2)
	if item_id == "ultimate_armor":
		c.draw_circle(center, size * 0.4, CRYSTAL_GLOW)


# --- Characters --------------------------------------------------------------

## The hero: a cute chubby anime boy — big head, short brown hair, rosy
## cheeks, simple blue tunic. `bob` is 0..1 walk-cycle phase.
static func hero(c: CanvasItem, size: float, bob: float) -> void:
	var dy := -sin(bob * TAU) * size * 0.06
	var body_center := Vector2(0, size * 0.34 + dy * 0.4)
	var head_center := Vector2(0, -size * 0.22 + dy)

	# Feet (stubby, alternate with the walk cycle).
	var lift := sin(bob * TAU) * size * 0.08
	circle(c, Vector2(-size * 0.18, size * 0.66 - maxf(lift, 0)), size * 0.12, PANTS, 2.0)
	circle(c, Vector2(size * 0.18, size * 0.66 + minf(lift, 0)), size * 0.12, PANTS, 2.0)

	# Chubby body.
	circle(c, body_center, size * 0.36, TUNIC, 3.0)
	c.draw_arc(body_center + Vector2(0, size * 0.1), size * 0.22, 0.5, PI - 0.5, 8,
		INK.lightened(0.1), 1.2)
	# Stubby arms.
	circle(c, body_center + Vector2(-size * 0.36, dy * 0.5), size * 0.11, SKIN, 2.0)
	circle(c, body_center + Vector2(size * 0.36, dy * 0.5), size * 0.11, SKIN, 2.0)

	# Big head.
	circle(c, head_center, size * 0.42, SKIN, 3.0)
	# Short hair: a clean semicircle cap plus three fringe spikes.
	# (Kept as simple convex polygons — concave zigzags fail triangulation.)
	var cap_center := head_center + Vector2(0, -size * 0.08)
	var cap := PackedVector2Array()
	for i in 11:
		var a := PI + PI * i / 10.0
		cap.append(cap_center + Vector2(cos(a), sin(a)) * size * 0.45)
	poly(c, cap, HAIR, 2.2)
	for i in 3:
		var x := size * 0.22 * (i - 1)
		poly(c, PackedVector2Array([
			head_center + Vector2(x - size * 0.1, -size * 0.1),
			head_center + Vector2(x + size * 0.1, -size * 0.1),
			head_center + Vector2(x + size * 0.02, size * 0.04),
		]), HAIR, 1.6)

	# Face: big anime eyes, tiny mouth, rosy cheeks.
	_anime_eye(c, head_center + Vector2(-size * 0.16, size * 0.06), size * 0.09)
	_anime_eye(c, head_center + Vector2(size * 0.16, size * 0.06), size * 0.09)
	c.draw_circle(head_center + Vector2(-size * 0.28, size * 0.18), size * 0.07, Color(1, 0.6, 0.6, 0.5))
	c.draw_circle(head_center + Vector2(size * 0.28, size * 0.18), size * 0.07, Color(1, 0.6, 0.6, 0.5))
	c.draw_arc(head_center + Vector2(0, size * 0.2), size * 0.08, 0.4, PI - 0.4, 6, INK, 1.6)


static func _anime_eye(c: CanvasItem, at: Vector2, radius: float) -> void:
	c.draw_circle(at, radius, INK)
	c.draw_circle(at + Vector2(-radius * 0.3, -radius * 0.35), radius * 0.35, Color.WHITE)


## Weapon held by the hero, drawn along +X (rotate the node to aim).
static func held_weapon(c: CanvasItem, weapon_id: String, size: float) -> void:
	var blade := _blade_color(weapon_id)
	match weapon_id:
		"spear":
			c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 1.25, 0), INK, 4.6)
			c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 1.2, 0), TREE_TRUNK, 2.4)
			poly(c, PackedVector2Array([
				Vector2(size * 1.42, 0), Vector2(size * 1.16, -size * 0.09),
				Vector2(size * 1.16, size * 0.09),
			]), Color("c8ccd8"), 1.6)
		"axe":
			c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 0.95, 0), INK, 4.6)
			c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 0.9, 0), TREE_TRUNK, 2.4)
			poly(c, PackedVector2Array([
				Vector2(size * 0.78, -size * 0.3), Vector2(size * 1.12, -size * 0.16),
				Vector2(size * 1.12, size * 0.16), Vector2(size * 0.78, size * 0.3),
			]), Color("c8ccd8"), 2.0)
		"hammer":
			c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 0.85, 0), INK, 4.6)
			c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 0.8, 0), TREE_TRUNK, 2.4)
			var head := Rect2(size * 0.72, -size * 0.24, size * 0.4, size * 0.48)
			c.draw_rect(head.grow(2.5), INK)
			c.draw_rect(head, Color("9aa0ae"))
		"":
			pass  # bare hands
		_:
			# Swords (wooden / ore / ultimate).
			c.draw_rect(Rect2(size * 0.12, -size * 0.035, size * 0.2, size * 0.07), INK)
			poly(c, PackedVector2Array([
				Vector2(size * 0.3, -size * 0.09), Vector2(size * 1.05, -size * 0.06),
				Vector2(size * 1.18, 0), Vector2(size * 1.05, size * 0.06),
				Vector2(size * 0.3, size * 0.09),
			]), blade, 2.0)
			c.draw_line(Vector2(size * 0.34, 0), Vector2(size * 1.05, 0), INK, 1.1)
			if weapon_id == "ultimate_sword":
				c.draw_circle(Vector2(size * 0.7, 0), size * 0.4, CRYSTAL_GLOW)


## Zombie: hunched green chibi with X eyes and forward arms.
static func zombie(c: CanvasItem, size: float, bob: float) -> void:
	var dy := -sin(bob * TAU) * size * 0.05
	var body_center := Vector2(0, size * 0.32 + dy)
	var head_center := Vector2(size * 0.04, -size * 0.18 + dy * 1.4)
	circle(c, Vector2(-size * 0.16, size * 0.64), size * 0.11, ZOMBIE_CLOTH, 2.0)
	circle(c, Vector2(size * 0.16, size * 0.64), size * 0.11, ZOMBIE_CLOTH, 2.0)
	circle(c, body_center, size * 0.32, ZOMBIE_CLOTH, 2.8)
	# Both arms reach forward (to the right; the view node flips/rotates).
	circle(c, body_center + Vector2(size * 0.4, -size * 0.06), size * 0.1, ZOMBIE_SKIN, 2.0)
	circle(c, body_center + Vector2(size * 0.42, size * 0.1), size * 0.1, ZOMBIE_SKIN, 2.0)
	circle(c, head_center, size * 0.36, ZOMBIE_SKIN, 2.8)
	_x_eye(c, head_center + Vector2(-size * 0.13, 0), size * 0.07)
	_x_eye(c, head_center + Vector2(size * 0.15, 0.02), size * 0.07)
	c.draw_arc(head_center + Vector2(0.02, size * 0.18), size * 0.07, PI + 0.5, TAU - 0.5, 6, INK, 1.6)
	# Stitch detail (thin).
	c.draw_line(head_center + Vector2(size * 0.1, -size * 0.28),
		head_center + Vector2(size * 0.28, -size * 0.18), INK, 1.1)


static func _x_eye(c: CanvasItem, at: Vector2, radius: float) -> void:
	c.draw_line(at + Vector2(-radius, -radius), at + Vector2(radius, radius), INK, 1.8)
	c.draw_line(at + Vector2(-radius, radius), at + Vector2(radius, -radius), INK, 1.8)


## Wolf: four-legged silhouette, drawn facing +X.
static func wolf(c: CanvasItem, size: float, bob: float) -> void:
	var dy := -absf(sin(bob * TAU)) * size * 0.05
	var body_center := Vector2(0, size * 0.1 + dy)
	# Legs.
	var stride := sin(bob * TAU) * size * 0.08
	for i in 4:
		var x := body_center.x - size * 0.32 + i * size * 0.21
		var sway := stride if i % 2 == 0 else -stride
		c.draw_line(Vector2(x, body_center.y + size * 0.1),
			Vector2(x + sway, body_center.y + size * 0.52), INK, 4.6)
		c.draw_line(Vector2(x, body_center.y + size * 0.1),
			Vector2(x + sway, body_center.y + size * 0.5), WOLF_FUR, 2.4)
	# Tail.
	poly(c, PackedVector2Array([
		body_center + Vector2(-size * 0.42, -size * 0.06),
		body_center + Vector2(-size * 0.78, -size * 0.3),
		body_center + Vector2(-size * 0.6, size * 0.06),
	]), WOLF_FUR, 2.2)
	# Body.
	var body := PackedVector2Array([
		body_center + Vector2(-size * 0.46, size * 0.12), body_center + Vector2(-size * 0.4, -size * 0.18),
		body_center + Vector2(0, -size * 0.26), body_center + Vector2(size * 0.36, -size * 0.16),
		body_center + Vector2(size * 0.44, size * 0.1), body_center + Vector2(0, size * 0.2),
	])
	poly(c, body, WOLF_FUR, 2.8)
	c.draw_circle(body_center + Vector2(size * 0.02, size * 0.08), size * 0.14, WOLF_BELLY)
	# Head with snout and ear.
	var head_center := body_center + Vector2(size * 0.5, -size * 0.24)
	poly(c, PackedVector2Array([
		head_center + Vector2(-size * 0.2, -size * 0.16), head_center + Vector2(size * 0.12, -size * 0.14),
		head_center + Vector2(size * 0.34, size * 0.02), head_center + Vector2(size * 0.3, size * 0.12),
		head_center + Vector2(-size * 0.16, size * 0.18),
	]), WOLF_FUR, 2.6)
	poly(c, PackedVector2Array([
		head_center + Vector2(-size * 0.16, -size * 0.14), head_center + Vector2(-size * 0.04, -size * 0.34),
		head_center + Vector2(size * 0.04, -size * 0.12),
	]), WOLF_FUR, 2.0)
	c.draw_circle(head_center + Vector2(size * 0.32, size * 0.04), size * 0.05, INK)
	c.draw_circle(head_center + Vector2(size * 0.04, -size * 0.02), size * 0.045, INK)


## Villager: robed chibi; robe color varies per villager.
static func villager(c: CanvasItem, size: float, variant: int, bob: float) -> void:
	var robe := VILLAGER_ROBES[posmod(variant, VILLAGER_ROBES.size())]
	var dy := -sin(bob * TAU) * size * 0.03
	var head_center := Vector2(0, -size * 0.2 + dy)
	# Robe: bell shape.
	var robe_pts := PackedVector2Array([
		Vector2(-size * 0.34, size * 0.66), Vector2(-size * 0.22, size * 0.02 + dy),
		Vector2(0, -size * 0.08 + dy), Vector2(size * 0.22, size * 0.02 + dy),
		Vector2(size * 0.34, size * 0.66),
	])
	poly(c, robe_pts, robe, 2.8)
	circle(c, Vector2(-size * 0.3, size * 0.24 + dy), size * 0.09, SKIN, 1.8)
	circle(c, Vector2(size * 0.3, size * 0.24 + dy), size * 0.09, SKIN, 1.8)
	circle(c, head_center, size * 0.34, SKIN, 2.6)
	# Hood.
	c.draw_arc(head_center, size * 0.36, PI * 0.75, PI * 2.25, 12, robe.darkened(0.2), 4.0)
	_anime_eye(c, head_center + Vector2(-size * 0.12, size * 0.05), size * 0.06)
	_anime_eye(c, head_center + Vector2(size * 0.12, size * 0.05), size * 0.06)
	c.draw_arc(head_center + Vector2(0, size * 0.16), size * 0.06, 0.4, PI - 0.4, 6, INK, 1.4)


## Small "!" badge for villagers with something to offer.
static func offer_badge(c: CanvasItem, at: Vector2, size: float, kind: String) -> void:
	var col: Color
	match kind:
		"quest":
			col = Color("f2c53d")
		"trade":
			col = Color("5ad68a")
		_:
			return
	circle(c, at, size * 0.22, col, 2.0)
	if kind == "quest":
		c.draw_rect(Rect2(at.x - size * 0.03, at.y - size * 0.13, size * 0.06, size * 0.15), INK)
		c.draw_circle(at + Vector2(0, size * 0.09), size * 0.035, INK)
	else:
		# Tiny coin.
		c.draw_arc(at, size * 0.1, 0, TAU, 10, INK, 1.6)
