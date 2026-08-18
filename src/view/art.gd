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
##
## Terrain is DATA-DRIVEN. `balance.json -> tiles.<NAME>` owns every fill and
## names the tile's glyph, so a new tile is a JSON entry plus one branch in
## [method hex_feature] — this file never learns a tile id. Fills are compiled
## once into a flat [PackedColorArray] (see [method _compile]) because the chunk
## renderer asks for one per hex, 256 hexes per chunk, every rebuild.
##
## Two consequences of the data-driven dispatch are load-bearing, not
## incidental: SECRET_WALL declares byte-identical fills and the same glyph name
## as DUNGEON_WALL, so the two can never drift apart across future art edits
## (that indistinguishability *is* the secret-door mechanic); and DUNGEON_WALL /
## DUNGEON_FLOOR deliberately draw NO per-tile glyph, because inside a dungeon
## every one of a chunk's 256 tiles is non-grass and a glyph each would re-execute
## ~1500 canvas commands per frame — the exact failure mode DESIGN_DECISIONS.md
## records as the original fps killer. Their texture comes instead from two
## batched multilines the chunk renderer builds for a whole chunk at once.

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

## The colour every terrain fill sinks toward as the dark bands deepen. HOW FAR
## it sinks is `dark_tiers[t].darkness`, read from the config — this constant is
## only the destination of that lerp, i.e. palette, not balance.
const VOID := Color("120e1c")

# Gathering-node palette (BOULDER..BONE_PILE).
const STONE_A := Color("9aa0ac")
const STONE_B := Color("6f7482")
const REED_GREEN := Color("7fae5a")
const REED_SEED := Color("c8b06a")
const GLOWCAP_COL := Color("6fd6c8")
const GLOWCAP_STEM := Color("d8e8e0")
## Alpha halo: GLOWCAP is the only light source in the deep bands, so it is the
## one terrain glyph that gets brighter as everything around it gets darker.
const GLOWCAP_GLOW := Color(0.44, 0.86, 0.78, 0.34)
const IRONWOOD_CANOPY := Color("4a3f5c")
const IRONWOOD_TRUNK := Color("2a2233")
const IRONWOOD_SHEEN := Color("b7bcc8")
const VOID_CRYSTAL := Color("8b5cf6")
const VOID_GLOW := Color(0.55, 0.36, 0.96, 0.22)
const BONE := Color("e8e2cc")

# Dungeon palette. Walls are near-black slate, floors dim grey-violet; the loud
# colours are reserved for the four tiles the player must find.
const RUIN_STONE := Color("b3ae9c")
const DUNGEON_STONE := Color("2a2634")
const DUNGEON_CHEST_WOOD := Color("6a4a30")
const GOLD := Color("e0b040")
const GOLD_GLOW := Color(0.88, 0.69, 0.25, 0.26)
const GATE_IRON := Color("6a2b32")
const GATE_BAR := Color("c8a86a")
const SIGIL_MAGENTA := Color("ff6ab8")
const SHRINE_CYAN := Color("bff2f6")
const SHRINE_GLOW := Color(0.44, 0.85, 0.88, 0.26)
const GATEWAY_GREEN := Color("9ce0c0")
const RUST := Color("c47a4a")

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
const ELDER_ROBE := Color("2e2a55")
const ELDER_GOLD := Color("e8c25a")

# Monster palette (one silhouette cue each — see the body functions).
const SPITTER_HIDE := Color("6f8f4a")
const BILE := Color("c9f24a")
const BLOAT_FLESH := Color("a5706b")
const BLOAT_BLISTER := Color("d4c26a")
const SENTINEL_A := Color("7b7f8f")
const SENTINEL_B := Color("5c6070")
const RUNE := Color("f2a03d")
const VOID_BODY := Color("2a2140")
const VOID_EDGE := Color("b06cf0")
const SHEPHERD_ROBE := Color("cfd6e6")
const SHEPHERD_DARK := Color("4a4a68")

# Boss palette.
const BOSS_FLESH := Color("8e2740")
const BOSS_FLESH_DARK := Color("5c1a2c")
const BOSS_BONE := Color("e8dcc0")
const BOSS_EYE := Color("ffe066")
const BOSS_SOCKET := Color("2a1018")
const TELEGRAPH_FILL := Color(0.95, 0.25, 0.28, 0.30)
const TELEGRAPH_EDGE := Color(1.0, 0.40, 0.32, 0.90)


## Ink-outlined circle: fat dark rim, flat fill on top.
static func circle(c: CanvasItem, center: Vector2, radius: float, fill: Color,
		outline_width: float = 2.5) -> void:
	c.draw_circle(center, radius + outline_width, INK)
	c.draw_circle(center, radius, fill)


## Ink-outlined polygon (closed). Keep the points CONVEX: concave zigzags fail
## triangulation and silently disappear.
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


## Ink underlay + coloured core: the two-command "one stroke" of this style.
static func _stroke(c: CanvasItem, from: Vector2, to: Vector2, fill: Color,
		width: float) -> void:
	c.draw_line(from, to, INK, width + 2.4)
	c.draw_line(from, to, fill, width)


## A wooden haft, drawn exactly like the shipped weapon icons do it.
static func _haft(c: CanvasItem, from: Vector2, to: Vector2) -> void:
	c.draw_line(from, to, INK, 5.0)
	c.draw_line(from, to, TREE_TRUNK, 2.6)


# --- Compiled tile table -----------------------------------------------------
# One flat PackedColorArray, rebuilt only when Balance.revision() moves. Slots
# per tile: [lit, lit_alt, then (dark, dark_alt) per depth band]. The renderer's
# inner loop is then a single indexed read instead of a match plus a lerp.

## Depth bands the fill table caches. Reads clamp into this, so a config with
## more bands still renders (it just stops getting darker past the last cached).
const DARK_BANDS := 4
const FILL_SLOTS := 2 + DARK_BANDS * 2

static var _revision := -1
static var _fills := PackedColorArray()
static var _glyphs := PackedStringArray()


static func _ensure() -> void:
	if _revision == Balance.revision():
		return
	_compile()


static func _compile() -> void:
	_revision = Balance.revision()
	_fills = PackedColorArray()
	_fills.resize(T.TILE_COUNT * FILL_SLOTS)
	_glyphs = PackedStringArray()
	_glyphs.resize(T.TILE_COUNT)
	for tile in T.TILE_COUNT:
		var props := T.props(tile)
		# A tile with no glyph key draws nothing rather than falling back to
		# some other tile's art: a missing entry must look wrong-but-safe, and
		# T already push_error()s about it.
		_glyphs[tile] = str(props.get("glyph", "none"))
		var lit := _config_color(props, "fill", GRASS_A)
		var lit_alt := _config_color(props, "fill_alt", lit)
		var dark := _config_color(props, "dark_fill", GRASS_DARK_A)
		var dark_alt := _config_color(props, "dark_fill_alt", dark)
		var base := tile * FILL_SLOTS
		_fills[base] = lit
		_fills[base + 1] = lit_alt
		for band in DARK_BANDS:
			var amount := DarkTier.darkness(band)
			_fills[base + 2 + band * 2] = dark.lerp(VOID, amount)
			_fills[base + 3 + band * 2] = dark_alt.lerp(VOID, amount)


static func _config_color(props: Dictionary, key: String, fallback: Color) -> Color:
	var raw := str(props.get(key, ""))
	if not Color.html_is_valid(raw):
		return fallback
	return Color(raw)


## Normalises the two ways callers name depth. `dark` is either the legacy bool
## (with the band in `dark_tier`) or the band itself as an int, where -1 is
## daylight. Both spellings exist because the renderer and the item/UI screens
## converted at different times, and a bool silently coercing to band 0 would
## paint daylight tiles as gloom with no error anywhere.
static func _tier_of(dark: Variant, dark_tier: int) -> int:
	match typeof(dark):
		TYPE_BOOL:
			return dark_tier if bool(dark) else -1
		TYPE_INT, TYPE_FLOAT:
			return int(dark)
		_:
			return -1


## Terrain fill for one hex. `dark` is a bool (legacy) or a depth band int
## (-1 = daylight, 0 = rim .. 3 = heart); `variant` is the tile's stable hash,
## whose parity picks the alternate fill that gives grass its checker.
static func tile_fill(tile: int, dark: Variant, variant: int,
		dark_tier: int = 0) -> Color:
	_ensure()
	if tile < 0 or tile >= T.TILE_COUNT:
		return GRASS_A
	var alt := 1 if variant % 2 != 0 else 0
	var tier := _tier_of(dark, dark_tier)
	if tier < 0:
		return _fills[tile * FILL_SLOTS + alt]
	return _fills[tile * FILL_SLOTS + 2 + clampi(tier, 0, DARK_BANDS - 1) * 2 + alt]


## Deprecated spelling of [method tile_fill], kept so an un-migrated call site
## keeps compiling. Same arguments, same result.
static func _tile_fill(tile: int, dark: Variant, variant: int,
		dark_tier: int = 0) -> Color:
	return tile_fill(tile, dark, variant, dark_tier)


## The glyph name a tile draws, straight from the config. Exposed because the
## chunk renderer wants to skip the walls and floors before it ever calls
## [method hex_feature].
static func tile_glyph(tile: int) -> String:
	_ensure()
	if tile < 0 or tile >= T.TILE_COUNT:
		return "none"
	return _glyphs[tile]


## Sinks a fill toward [constant VOID] by `dark_tiers[t].darkness`. Band 0 is
## the hand-tuned rim palette and is returned untouched, so the shipped look at
## the rim is bit-identical to before depth bands existed.
static func _deepen(base: Color, dark_tier: int) -> Color:
	if dark_tier <= 0:
		return base
	return base.lerp(VOID, DarkTier.darkness(dark_tier))


# --- Terrain tiles -----------------------------------------------------------

## Full tile: fill + grid line + feature glyph. Chunk renderers batch the
## fill/grid themselves and call [method hex_feature] directly.
static func hex_tile(c: CanvasItem, center: Vector2, size: float, tile: int,
		dark: Variant, variant: int, dark_tier: int = 0) -> void:
	var pts := Hex.corners(center, size)
	var fill := tile_fill(tile, dark, variant, dark_tier)
	c.draw_colored_polygon(pts, fill)
	# Sharp, geometric grid line (thin — contrast with the organic features).
	var closed := PackedVector2Array(pts)
	closed.append(pts[0])
	c.draw_polyline(closed, INK_SOFT, 1.4)
	hex_feature(c, center, size, tile, dark, variant, dark_tier)


## Just the glyph that sits on top of a tile's flat fill.
##
## Dispatch is on the tile's GLYPH NAME, never its id: that is what lets
## SECRET_WALL be pixel-identical to DUNGEON_WALL by data instead of by
## discipline, and what makes a new tile a JSON edit plus one branch.
##
## Interactables (ore, chest, crystal, pedestals, shrine) keep full brightness
## at every depth band by design: in the heart of a dark area, only the things
## that matter are visible. That is a feature — do not "fix" it.
static func hex_feature(c: CanvasItem, center: Vector2, size: float, tile: int,
		dark: Variant, variant: int, dark_tier: int = 0) -> void:
	_ensure()
	if tile < 0 or tile >= T.TILE_COUNT:
		return
	var tier := _tier_of(dark, dark_tier)
	match _glyphs[tile]:
		"grass_tuft":
			if variant % 4 == 0:
				_grass_tuft(c, center + _jitter(variant, size * 0.35), size, tier)
		"waves":
			# Sparse waves: seas are big, and every glyph is a draw command.
			if variant % 3 == 0:
				_waves(c, center, size, tier)
		"hill":
			_hill(c, center, size, tier)
		"tree":
			tree(c, center, size, tier, variant)
		"ore":
			ore(c, center, size, variant)
		"chest":
			chest(c, center, size)
		"crystal":
			crystal(c, center, size)
		"building":
			building(c, center, size, variant)
		"pebbles":
			if variant % 3 == 0:
				_pebbles(c, center, size, variant)
		"boulder":
			boulder(c, center, size, variant)
		"reed":
			reed(c, center, size, variant)
		"glowcap":
			glowcap(c, center, size)
		"ironwood":
			ironwood(c, center, size, variant)
		"void_vein":
			void_vein(c, center, size, variant)
		"bone_pile":
			bone_pile(c, center, size, variant)
		"ruin_wall":
			ruin_wall(c, center, size, variant)
		"dungeon_wall", "secret_wall":
			# Nothing, on purpose — see the class doc. A secret wall must be
			# byte-identical to a plain wall, and 256 walls per chunk must cost
			# 0 commands; the chunk renderer batches their masonry courses
			# into one multiline for the whole chunk instead.
			pass
		"none", "dungeon_floor":
			pass
		"floor_inlay", "room_floor":
			# One command on a fifth of the room tiles: enough to feel like a
			# floor you paved, cheap enough to carpet a whole room with.
			if variant % 5 == 0:
				_floor_inlay(c, center, size)
		"dungeon_chest":
			dungeon_chest(c, center, size)
		"key_pedestal":
			key_pedestal(c, center, size)
		"boss_gate":
			boss_gate(c, center, size)
		"gate_open":
			gate_open(c, center, size)
		"boss_sigil":
			boss_sigil(c, center, size)
		"relic_pedestal":
			relic_pedestal(c, center, size)
		"shrine":
			shrine(c, center, size)
		"gateway", "dungeon_gateway":
			dungeon_gateway(c, center, size)
		"dungeon_ore":
			dungeon_ore(c, center, size, variant)
		"spike_trap":
			spike_trap(c, center, size, variant)


static func _jitter(variant: int, spread: float) -> Vector2:
	return Vector2(
		(float(Det.mix(variant * 7 + 1) % 1000) / 1000.0 - 0.5) * 2.0 * spread,
		(float(Det.mix(variant * 13 + 5) % 1000) / 1000.0 - 0.5) * 2.0 * spread)


static func _grass_tuft(c: CanvasItem, at: Vector2, size: float, dark_tier: int) -> void:
	var col := _deepen(Color("3f6a58"), dark_tier) if dark_tier >= 0 else Color("5aa838")
	var h := size * 0.28
	for i in 3:
		var x := at.x + (i - 1) * size * 0.1
		var lean := (i - 1) * size * 0.06
		c.draw_line(Vector2(x, at.y), Vector2(x + lean, at.y - h), col, 1.6)


static func _waves(c: CanvasItem, center: Vector2, size: float, dark_tier: int) -> void:
	var col := Color(1, 1, 1, 0.35) if dark_tier < 0 else Color(1, 1, 1, 0.18)
	for i in 2:
		var y := center.y + (i * 2 - 1) * size * 0.22
		var x0 := center.x - size * 0.4
		c.draw_arc(Vector2(x0 + size * 0.2, y + size * 0.1), size * 0.22,
			PI + 0.4, TAU - 0.4, 6, col, 1.8)
		c.draw_arc(Vector2(x0 + size * 0.62, y + size * 0.1), size * 0.22,
			PI + 0.4, TAU - 0.4, 6, col, 1.8)


static func _hill(c: CanvasItem, center: Vector2, size: float, dark_tier: int) -> void:
	var base := center + Vector2(0, size * 0.32)
	var rock := _deepen(Color("57536a"), dark_tier) if dark_tier >= 0 else Color("9a8f7c")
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


## Broadleaf tree. `dark` is a bool (legacy) or a depth band int.
static func tree(c: CanvasItem, center: Vector2, size: float, dark: Variant,
		variant: int, dark_tier: int = 0) -> void:
	var tier := _tier_of(dark, dark_tier)
	var canopy := _deepen(TREE_CANOPY_DARK, tier) if tier >= 0 else TREE_CANOPY
	_tree_body(c, center, size, canopy, TREE_TRUNK, variant)


## Shared trunk + three-blob canopy. Ironwood is the same silhouette in a
## different palette, which is exactly the point: it reads as "a tree, but
## wrong" at a glance.
static func _tree_body(c: CanvasItem, center: Vector2, size: float, canopy: Color,
		trunk: Color, variant: int) -> void:
	var trunk_top := center + Vector2(0, -size * 0.1)
	c.draw_rect(Rect2(center.x - size * 0.09 - 1.5, trunk_top.y - 2,
		size * 0.18 + 3, size * 0.62 + 3), INK)
	c.draw_rect(Rect2(center.x - size * 0.09, trunk_top.y,
		size * 0.18, size * 0.62), trunk)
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
	_ore_body(c, center, size, variant, ORE_ROCK, ORE_GEM)


## Rock wedge with three embedded gem shards. The dungeon's void ore is the same
## silhouette in violet, so "this is a mining node" is learned once.
static func _ore_body(c: CanvasItem, center: Vector2, size: float, variant: int,
		rock: Color, gem: Color) -> void:
	var base := center + Vector2(0, size * 0.18)
	var rock_pts := PackedVector2Array([
		base + Vector2(-size * 0.5, size * 0.22), base + Vector2(-size * 0.42, -size * 0.3),
		base + Vector2(-size * 0.05, -size * 0.52), base + Vector2(size * 0.42, -size * 0.26),
		base + Vector2(size * 0.5, size * 0.22),
	])
	poly(c, rock_pts, rock, 3.0)
	# Gem shards (thin outlines = interior detail).
	var shard_at := [
		base + Vector2(-size * 0.18, -size * 0.1),
		base + Vector2(size * 0.14, -size * 0.22),
		base + Vector2(size * 0.05, size * 0.05),
	]
	for i in shard_at.size():
		var p: Vector2 = shard_at[i]
		var s := size * (0.13 + 0.03 * ((variant + i) % 3))
		var gem_pts := PackedVector2Array([
			p + Vector2(0, -s), p + Vector2(s * 0.8, 0), p + Vector2(0, s), p + Vector2(-s * 0.8, 0),
		])
		poly(c, gem_pts, gem, 1.4)


static func chest(c: CanvasItem, center: Vector2, size: float) -> void:
	_chest_body(c, center, size, CHEST_WOOD, CHEST_TRIM)


static func _chest_body(c: CanvasItem, center: Vector2, size: float, wood: Color,
		trim: Color) -> void:
	var w := size * 0.95
	var h := size * 0.72
	var top_left := center + Vector2(-w * 0.5, -h * 0.42)
	c.draw_rect(Rect2(top_left - Vector2(3, 3), Vector2(w + 6, h + 6)), INK)
	c.draw_rect(Rect2(top_left, Vector2(w, h)), wood)
	c.draw_rect(Rect2(top_left, Vector2(w, h * 0.34)), wood.lightened(0.12))
	# Lid seam + trim (interior lines, thinner).
	c.draw_line(top_left + Vector2(0, h * 0.34), top_left + Vector2(w, h * 0.34), INK, 1.8)
	c.draw_rect(Rect2(center.x - size * 0.1, top_left.y + h * 0.2, size * 0.2, h * 0.34), INK)
	c.draw_rect(Rect2(center.x - size * 0.07, top_left.y + h * 0.24, size * 0.14, h * 0.24), trim)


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


# --- Gathering nodes ---------------------------------------------------------

## Scree pile: three rounded stones, biggest on top so it reads as volume.
static func boulder(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var base := center + Vector2(0, size * 0.16)
	var lean := float(variant % 3 - 1) * size * 0.06
	circle(c, base + Vector2(-size * 0.26 + lean, size * 0.04), size * 0.24, STONE_B, 2.6)
	circle(c, base + Vector2(size * 0.28, size * 0.02), size * 0.21, STONE_B.lightened(0.08), 2.6)
	circle(c, base + Vector2(lean * 0.5, -size * 0.3), size * 0.28, STONE_A, 3.0)
	c.draw_arc(base + Vector2(lean * 0.5, -size * 0.3), size * 0.18, PI * 1.1, PI * 1.75, 6,
		Color(1, 1, 1, 0.35), 1.6)


## Marsh reeds: three curved blades, taller than a grass tuft so a shoreline
## patch never reads as decoration.
static func reed(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var base := center + Vector2(0, size * 0.44)
	var sway := float(variant % 3 - 1) * 0.12
	for i in 3:
		var side := float(i - 1) + sway
		var blade := PackedVector2Array([
			base + Vector2(side * size * 0.12, 0),
			base + Vector2(side * size * 0.16, -size * 0.5),
			base + Vector2(side * size * 0.36, -size * (0.9 - absf(side) * 0.14)),
		])
		c.draw_polyline(blade, INK, 4.4)
		c.draw_polyline(blade, REED_GREEN, 2.2)
	c.draw_circle(base + Vector2(sway * size * 0.36, -size * 0.9), size * 0.075, INK)
	c.draw_circle(base + Vector2(sway * size * 0.36, -size * 0.9), size * 0.05, REED_SEED)


## Bioluminescent cap. The halo is drawn at full strength at every depth: this
## is the only light source in the deep bands, and finding one is the reward for
## walking into the gloom.
static func glowcap(c: CanvasItem, center: Vector2, size: float) -> void:
	c.draw_circle(center + Vector2(0, -size * 0.06), size * 0.66, GLOWCAP_GLOW)
	var stem := Rect2(center.x - size * 0.07, center.y - size * 0.08, size * 0.14, size * 0.4)
	c.draw_rect(stem.grow(2.0), INK)
	c.draw_rect(stem, GLOWCAP_STEM)
	poly(c, PackedVector2Array([
		center + Vector2(-size * 0.42, -size * 0.06), center + Vector2(-size * 0.3, -size * 0.34),
		center + Vector2(0, -size * 0.46), center + Vector2(size * 0.3, -size * 0.34),
		center + Vector2(size * 0.42, -size * 0.06),
	]), GLOWCAP_COL, 2.6)
	for i in 3:
		c.draw_circle(center + Vector2((i - 1) * size * 0.16, -size * (0.2 + 0.06 * (i % 2))),
			size * 0.05, Color(1, 1, 1, 0.8))


## The same tree silhouette in a wrong palette — that is the read: "a tree, but
## it grew down here". Two metallic slivers sell the name.
static func ironwood(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	_tree_body(c, center, size, IRONWOOD_CANOPY, IRONWOOD_TRUNK, variant)
	c.draw_line(center + Vector2(-size * 0.06, size * 0.08),
		center + Vector2(-size * 0.02, size * 0.42), IRONWOOD_SHEEN, 1.4)
	c.draw_line(center + Vector2(size * 0.05, size * 0.12),
		center + Vector2(size * 0.02, size * 0.4), IRONWOOD_SHEEN.darkened(0.25), 1.2)


## Violet shards in a broken rock wedge. Kept darker and more angular than the
## area CRYSTAL so it can never be mistaken for the thing you came to break.
static func void_vein(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	c.draw_circle(center, size * 0.78, VOID_GLOW)
	var base := center + Vector2(0, size * 0.24)
	poly(c, PackedVector2Array([
		base + Vector2(-size * 0.48, size * 0.16), base + Vector2(-size * 0.34, -size * 0.36),
		base + Vector2(size * 0.2, -size * 0.5), base + Vector2(size * 0.5, size * 0.16),
	]), STONE_B.darkened(0.28), 3.0)
	for i in 2:
		var p := base + Vector2(float(i * 2 - 1) * size * 0.16, -size * (0.18 + 0.14 * i))
		var s := size * (0.19 + 0.05 * ((variant + i) % 3))
		poly(c, PackedVector2Array([
			p + Vector2(0, -s), p + Vector2(s * 0.42, -s * 0.1),
			p + Vector2(s * 0.12, s * 0.5), p + Vector2(-s * 0.34, s * 0.1),
		]), VOID_CRYSTAL, 1.6)
	c.draw_line(base + Vector2(-size * 0.2, -size * 0.08),
		base + Vector2(size * 0.16, size * 0.06), VOID_CRYSTAL.lightened(0.3), 1.2)


## Skull over two crossed bones: the universal "something died here", and the
## dungeon's grave_dust node.
static func bone_pile(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var base := center + Vector2(0, size * 0.24)
	for i in 2:
		var tilt := float(i * 2 - 1) * size * 0.14
		var a := base + Vector2(-size * 0.44, tilt)
		var b := base + Vector2(size * 0.44, -tilt)
		_stroke(c, a, b, BONE, 3.0)
		c.draw_circle(a, size * 0.075, BONE)
	circle(c, base + Vector2(float(variant % 3 - 1) * size * 0.06, -size * 0.36), size * 0.21,
		BONE, 2.6)
	var skull := base + Vector2(float(variant % 3 - 1) * size * 0.06, -size * 0.36)
	c.draw_circle(skull + Vector2(-size * 0.08, -size * 0.02), size * 0.05, INK)
	c.draw_circle(skull + Vector2(size * 0.08, -size * 0.02), size * 0.05, INK)
	c.draw_line(skull + Vector2(-size * 0.07, size * 0.13), skull + Vector2(size * 0.07, size * 0.13),
		INK, 1.4)


# --- Dungeon structure -------------------------------------------------------

## Weathered surface masonry. Two convex blocks, never one stepped outline: a
## merlon silhouette is concave and would fail triangulation and vanish.
static func ruin_wall(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var base := center + Vector2(0, size * 0.42)
	poly(c, PackedVector2Array([
		base + Vector2(-size * 0.62, 0), base + Vector2(-size * 0.58, -size * 0.5),
		base + Vector2(size * 0.6, -size * 0.44), base + Vector2(size * 0.64, 0),
	]), RUIN_STONE, 3.0)
	var side := 1.0 if variant % 2 == 0 else -1.0
	poly(c, PackedVector2Array([
		base + Vector2(side * size * 0.08, -size * 0.44),
		base + Vector2(side * size * 0.14, -size * 0.92),
		base + Vector2(side * size * 0.52, -size * 0.84),
		base + Vector2(side * size * 0.48, -size * 0.42),
	]), RUIN_STONE.darkened(0.1), 2.6)
	c.draw_line(base + Vector2(-size * 0.56, -size * 0.22), base + Vector2(size * 0.58, -size * 0.2),
		INK, 1.2)
	c.draw_line(base + Vector2(-size * 0.12, -size * 0.46), base + Vector2(-size * 0.08, 0),
		INK, 1.2)


## One command on a fifth of the room floors: paving you notice only when you
## cross the threshold out of a corridor, which is the whole job.
static func _floor_inlay(c: CanvasItem, center: Vector2, size: float) -> void:
	var r := size * 0.16
	c.draw_polyline(PackedVector2Array([
		center + Vector2(0, -r), center + Vector2(r, 0), center + Vector2(0, r),
		center + Vector2(-r, 0), center + Vector2(0, -r),
	]), INK_SOFT, 1.6)


# --- Dungeon contents --------------------------------------------------------

## Shared plinth for every monument that hands the player something. One shape
## learned once, so a pedestal is always "walk here, bump it, take it".
static func _pedestal(c: CanvasItem, center: Vector2, size: float, halo: Color) -> void:
	c.draw_circle(center + Vector2(0, -size * 0.2), size * 0.7, halo)
	var base := center + Vector2(0, size * 0.5)
	poly(c, PackedVector2Array([
		base + Vector2(-size * 0.42, 0), base + Vector2(-size * 0.26, -size * 0.42),
		base + Vector2(size * 0.26, -size * 0.42), base + Vector2(size * 0.42, 0),
	]), STONE_B, 2.8)
	c.draw_line(base + Vector2(-size * 0.3, -size * 0.42), base + Vector2(size * 0.3, -size * 0.42),
		INK, 1.6)


## The same chest, banded shut in iron: dungeon loot looks locked away.
static func dungeon_chest(c: CanvasItem, center: Vector2, size: float) -> void:
	_chest_body(c, center, size, DUNGEON_CHEST_WOOD, GOLD)
	for i in 2:
		var x := center.x + float(i * 2 - 1) * size * 0.3
		c.draw_line(Vector2(x, center.y - size * 0.32), Vector2(x, center.y + size * 0.3),
			STONE_B, 2.2)


## Brass key on a plinth. Brass deliberately breaks the dungeon's desaturated
## palette: a key you walk past is a maze you walk twice.
static func key_pedestal(c: CanvasItem, center: Vector2, size: float) -> void:
	_pedestal(c, center, size, GOLD_GLOW)
	var head := center + Vector2(0, -size * 0.36)
	circle(c, head, size * 0.13, GOLD, 2.2)
	c.draw_circle(head, size * 0.05, INK)
	_stroke(c, head + Vector2(0, size * 0.12), head + Vector2(0, size * 0.5), GOLD, 2.4)
	c.draw_line(head + Vector2(0, size * 0.36), head + Vector2(size * 0.15, size * 0.36), GOLD, 2.4)
	c.draw_line(head + Vector2(0, size * 0.5), head + Vector2(size * 0.12, size * 0.5), GOLD, 2.4)


## Portcullis in a heavy frame: a wall with a lock, never a doorway you could
## try to walk through.
static func boss_gate(c: CanvasItem, center: Vector2, size: float) -> void:
	var frame := Rect2(center.x - size * 0.52, center.y - size * 0.56, size * 1.04, size * 1.12)
	c.draw_rect(frame.grow(2.5), INK)
	c.draw_rect(frame, GATE_IRON)
	for i in 3:
		var x := center.x + float(i - 1) * size * 0.28
		c.draw_line(Vector2(x, frame.position.y + 4.0), Vector2(x, frame.end.y - 4.0),
			GATE_BAR, 3.0)
	c.draw_line(Vector2(frame.position.x, center.y - size * 0.06),
		Vector2(frame.end.x, center.y - size * 0.06), INK, 2.0)
	circle(c, center + Vector2(0, size * 0.18), size * 0.11, GATE_BAR, 2.0)
	c.draw_circle(center + Vector2(0, size * 0.18), size * 0.05, INK)


## The spent gate: both leaves swung back against the jambs. Still a landmark
## when backtracking, never mistakable for a locked one.
static func gate_open(c: CanvasItem, center: Vector2, size: float) -> void:
	for i in 2:
		var side := float(i * 2 - 1)
		poly(c, PackedVector2Array([
			center + Vector2(side * size * 0.56, -size * 0.5),
			center + Vector2(side * size * 0.3, -size * 0.34),
			center + Vector2(side * size * 0.3, size * 0.36),
			center + Vector2(side * size * 0.56, size * 0.5),
		]), GATE_IRON, 2.6)
	c.draw_line(center + Vector2(-size * 0.3, size * 0.46),
		center + Vector2(size * 0.3, size * 0.46), INK_SOFT, 2.0)


## Six-point sigil inscribed in the floor: the one tile the player must find,
## and the one tile they must not bump by accident.
static func boss_sigil(c: CanvasItem, center: Vector2, size: float) -> void:
	c.draw_circle(center, size * 0.62, Color(1.0, 0.42, 0.72, 0.20))
	for i in 2:
		var flip := 1.0 if i == 0 else -1.0
		poly(c, PackedVector2Array([
			center + Vector2(0, -size * 0.5 * flip),
			center + Vector2(size * 0.44, size * 0.26 * flip),
			center + Vector2(-size * 0.44, size * 0.26 * flip),
		]), Color(0.85, 0.2, 0.5, 0.55), 2.4)
	c.draw_arc(center, size * 0.52, 0, TAU, 18, SIGIL_MAGENTA, 2.2)
	c.draw_circle(center, size * 0.1, SIGIL_MAGENTA)


## What the corpse leaves behind: the brightest value in the tile table, because
## it is the victory beacon at the bottom of a maze.
static func relic_pedestal(c: CanvasItem, center: Vector2, size: float) -> void:
	_pedestal(c, center, size, GOLD_GLOW)
	var at := center + Vector2(0, -size * 0.32)
	poly(c, PackedVector2Array([
		at + Vector2(0, -size * 0.3), at + Vector2(size * 0.24, 0),
		at + Vector2(0, size * 0.28), at + Vector2(-size * 0.24, 0),
	]), GOLD, 2.4)
	c.draw_line(at + Vector2(0, -size * 0.3), at + Vector2(0, size * 0.28), INK, 1.2)
	for i in 4:
		var a := TAU * float(i) / 4.0 + PI * 0.25
		var dir := Vector2(cos(a), sin(a))
		c.draw_line(at + dir * size * 0.4, at + dir * size * 0.52, GOLD.lightened(0.3), 1.8)


## Cold flame in a basin. Cyan reads as "safe" against a palette where every
## other loud tile is warm or magenta.
static func shrine(c: CanvasItem, center: Vector2, size: float) -> void:
	c.draw_circle(center, size * 0.72, SHRINE_GLOW)
	poly(c, PackedVector2Array([
		center + Vector2(-size * 0.4, -size * 0.04), center + Vector2(size * 0.4, -size * 0.04),
		center + Vector2(size * 0.24, size * 0.3), center + Vector2(-size * 0.24, size * 0.3),
	]), STONE_B.lightened(0.12), 2.8)
	c.draw_rect(Rect2(center.x - size * 0.12, center.y + size * 0.28, size * 0.24, size * 0.22), INK)
	poly(c, PackedVector2Array([
		center + Vector2(0, -size * 0.62), center + Vector2(size * 0.2, -size * 0.16),
		center + Vector2(-size * 0.2, -size * 0.16),
	]), SHRINE_CYAN, 2.2)
	c.draw_circle(center + Vector2(0, -size * 0.3), size * 0.08, Color(1, 1, 1, 0.85))


## The way in and the way out: an arch dark enough to read as a hole in the
## world from across a room.
static func dungeon_gateway(c: CanvasItem, center: Vector2, size: float) -> void:
	poly(c, PackedVector2Array([
		center + Vector2(-size * 0.46, size * 0.46), center + Vector2(-size * 0.46, -size * 0.1),
		center + Vector2(size * 0.46, -size * 0.1), center + Vector2(size * 0.46, size * 0.46),
	]), GATEWAY_GREEN.darkened(0.4), 2.8)
	c.draw_arc(center + Vector2(0, -size * 0.1), size * 0.46, PI, TAU, 14, INK, 5.0)
	c.draw_arc(center + Vector2(0, -size * 0.1), size * 0.46, PI, TAU, 14, GATEWAY_GREEN, 2.6)
	c.draw_rect(Rect2(center.x - size * 0.22, center.y - size * 0.08, size * 0.44, size * 0.54),
		Color(0.05, 0.06, 0.09, 0.85))
	c.draw_line(center + Vector2(-size * 0.3, size * 0.46),
		center + Vector2(size * 0.3, size * 0.46), GATEWAY_GREEN, 2.0)


## Void ore: the mining node the player already knows, in the dungeon's violet.
static func dungeon_ore(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	c.draw_circle(center, size * 0.66, VOID_GLOW)
	_ore_body(c, center, size, variant, STONE_B.darkened(0.32), VOID_CRYSTAL)


## Always drawn, never hidden: with three inputs and no map, an invisible trap
## is a coin flip instead of a decision.
static func spike_trap(c: CanvasItem, center: Vector2, size: float, variant: int) -> void:
	var plate := Rect2(center.x - size * 0.46, center.y + size * 0.16, size * 0.92, size * 0.24)
	c.draw_rect(plate.grow(2.0), INK)
	c.draw_rect(plate, RUST.darkened(0.4))
	for i in 3:
		var x := center.x + float(i - 1) * size * 0.3
		poly(c, PackedVector2Array([
			Vector2(x, center.y - size * (0.32 + 0.08 * float((variant + i) % 2))),
			Vector2(x + size * 0.13, center.y + size * 0.18),
			Vector2(x - size * 0.13, center.y + size * 0.18),
		]), RUST, 2.0)


# --- Items (inventory icons, chest reveal) -----------------------------------

## Draws an item icon centered at `center`, roughly `size` px tall.
##
## The twelve shipped items keep their hand-drawn branches. Everything added
## since declares `items.<id>.icon = {shape, tint}` in balance.json and is drawn
## by [method _icon_shape]: 49 more hand-drawn icons would be art debt nobody
## can pay, and a data-driven icon makes a new item one JSON line.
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
			var entry: Dictionary = Balance.items().get(item_id, {})
			var icon: Dictionary = entry.get("icon", {})
			_icon_shape(c, str(icon.get("shape", "gem")),
				_config_color(icon, "tint", Color("c8ccd8")), center, size)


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


# --- Data-driven item shapes -------------------------------------------------

## One readable silhouette per `items.<id>.icon.shape`, tinted by the item.
##
## The rule that keeps 49 icons legible in a 48 px inventory cell: shapes differ
## by OUTLINE, never by colour alone — a player scanning a full bag reads the
## silhouette first and the tint second. Every branch stays under ~12 draw calls
## because the crafting screen shows dozens at once.
static func _icon_shape(c: CanvasItem, shape: String, tint: Color, center: Vector2,
		size: float) -> void:
	match shape:
		"gem":
			poly(c, PackedVector2Array([
				center + Vector2(0, -size * 0.44), center + Vector2(size * 0.34, -size * 0.06),
				center + Vector2(0, size * 0.44), center + Vector2(-size * 0.34, -size * 0.06),
			]), tint, 2.4)
			c.draw_line(center + Vector2(-size * 0.34, -size * 0.06),
				center + Vector2(size * 0.34, -size * 0.06), INK, 1.2)
			c.draw_line(center + Vector2(0, -size * 0.44), center + Vector2(0, size * 0.44), INK, 1.1)
			c.draw_colored_polygon(PackedVector2Array([
				center + Vector2(0, -size * 0.44), center + Vector2(-size * 0.34, -size * 0.06),
				center + Vector2(0, -size * 0.04),
			]), tint.lightened(0.3))
		"shard":
			poly(c, PackedVector2Array([
				center + Vector2(size * 0.04, -size * 0.48), center + Vector2(size * 0.3, size * 0.1),
				center + Vector2(-size * 0.06, size * 0.44), center + Vector2(-size * 0.28, -size * 0.04),
			]), tint, 2.4)
			c.draw_line(center + Vector2(size * 0.04, -size * 0.48),
				center + Vector2(-size * 0.06, size * 0.44), INK, 1.2)
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.36, size * 0.42), center + Vector2(-size * 0.16, size * 0.2),
				center + Vector2(-size * 0.12, size * 0.46),
			]), tint.darkened(0.15), 1.6)
		"stone":
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.42, size * 0.06), center + Vector2(-size * 0.24, -size * 0.34),
				center + Vector2(size * 0.2, -size * 0.4), center + Vector2(size * 0.42, -size * 0.02),
				center + Vector2(size * 0.24, size * 0.38), center + Vector2(-size * 0.26, size * 0.34),
			]), tint, 3.0)
			c.draw_arc(center + Vector2(-size * 0.04, -size * 0.1), size * 0.2, PI * 1.05, PI * 1.8,
				6, Color(1, 1, 1, 0.35), 1.6)
			c.draw_line(center + Vector2(size * 0.08, size * 0.06),
				center + Vector2(size * 0.3, size * 0.24), INK, 1.2)
		"fiber":
			for i in 3:
				var bow := float(i - 1) * size * 0.26
				var strand := PackedVector2Array([
					center + Vector2(bow * 0.35, -size * 0.46),
					center + Vector2(bow, -size * 0.08),
					center + Vector2(bow * 0.9, size * 0.16),
					center + Vector2(bow * 0.25, size * 0.46),
				])
				c.draw_polyline(strand, INK, 6.4)
				c.draw_polyline(strand, tint, 4.0)
			# The tie is what makes it a bundle of fibre rather than three weeds.
			c.draw_rect(Rect2(center.x - size * 0.34, center.y - size * 0.06,
				size * 0.68, size * 0.2), INK)
			c.draw_rect(Rect2(center.x - size * 0.3, center.y - size * 0.02,
				size * 0.6, size * 0.12), tint.darkened(0.3))
		"cap":
			var stem := Rect2(center.x - size * 0.08, center.y - size * 0.04, size * 0.16, size * 0.44)
			c.draw_rect(stem.grow(2.0), INK)
			c.draw_rect(stem, Color("efe6d8"))
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.44, -size * 0.02), center + Vector2(-size * 0.3, -size * 0.32),
				center + Vector2(0, -size * 0.44), center + Vector2(size * 0.3, -size * 0.32),
				center + Vector2(size * 0.44, -size * 0.02),
			]), tint, 2.6)
			for i in 2:
				c.draw_circle(center + Vector2(float(i * 2 - 1) * size * 0.16, -size * 0.2),
					size * 0.06, Color(1, 1, 1, 0.75))
		"log":
			var half := Vector2(size * 0.4, size * 0.2)
			c.draw_rect(Rect2(center - half - Vector2(2.5, 2.5), half * 2 + Vector2(5, 5)), INK)
			c.draw_rect(Rect2(center - half, half * 2), tint)
			circle(c, center + Vector2(half.x, 0), size * 0.19, tint.lightened(0.22), 2.2)
			c.draw_circle(center + Vector2(half.x, 0), size * 0.08, tint.darkened(0.2))
			c.draw_line(center + Vector2(-half.x, -size * 0.06),
				center + Vector2(half.x * 0.6, -size * 0.06), INK, 1.1)
		"hide":
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.26, -size * 0.44), center + Vector2(size * 0.26, -size * 0.44),
				center + Vector2(size * 0.44, 0), center + Vector2(size * 0.24, size * 0.44),
				center + Vector2(-size * 0.24, size * 0.44), center + Vector2(-size * 0.44, 0),
			]), tint, 3.0)
			for i in 2:
				var side := float(i * 2 - 1)
				poly(c, PackedVector2Array([
					center + Vector2(side * size * 0.24, -size * 0.44),
					center + Vector2(side * size * 0.46, -size * 0.34),
					center + Vector2(side * size * 0.3, -size * 0.2),
				]), tint.darkened(0.1), 1.8)
			c.draw_line(center + Vector2(-size * 0.12, -size * 0.2),
				center + Vector2(size * 0.12, size * 0.24), INK, 1.2)
		"dust":
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.4, size * 0.42), center + Vector2(0, -size * 0.16),
				center + Vector2(size * 0.4, size * 0.42),
			]), tint, 2.8)
			c.draw_line(center + Vector2(-size * 0.2, size * 0.18),
				center + Vector2(size * 0.16, size * 0.24), INK, 1.2)
			for i in 3:
				c.draw_circle(center + Vector2(float(i - 1) * size * 0.26, -size * (0.3 + 0.1 * (i % 2))),
					size * 0.055, tint.lightened(0.25))
		"ingot":
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.44, size * 0.3), center + Vector2(-size * 0.3, -size * 0.06),
				center + Vector2(size * 0.3, -size * 0.06), center + Vector2(size * 0.44, size * 0.3),
			]), tint, 3.0)
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.3, -size * 0.06), center + Vector2(-size * 0.18, -size * 0.3),
				center + Vector2(size * 0.42, -size * 0.3), center + Vector2(size * 0.3, -size * 0.06),
			]), tint.lightened(0.2), 2.2)
			c.draw_line(center + Vector2(-size * 0.22, size * 0.16),
				center + Vector2(size * 0.24, size * 0.16), Color(1, 1, 1, 0.35), 1.6)
		"rope":
			for i in 2:
				var r := size * (0.4 - 0.13 * i)
				c.draw_arc(center, r, 0, TAU, 20, INK, 5.4)
				c.draw_arc(center, r, 0, TAU, 20, tint, 3.0)
			_stroke(c, center + Vector2(size * 0.3, size * 0.28),
				center + Vector2(size * 0.48, size * 0.46), tint, 3.0)
		"sword":
			poly(c, PackedVector2Array([
				center + Vector2(0, -size * 0.48), center + Vector2(size * 0.11, -size * 0.24),
				center + Vector2(size * 0.09, size * 0.12), center + Vector2(-size * 0.09, size * 0.12),
				center + Vector2(-size * 0.11, -size * 0.24),
			]), tint, 2.4)
			c.draw_line(center + Vector2(0, -size * 0.36), center + Vector2(0, size * 0.08), INK, 1.1)
			c.draw_rect(Rect2(center.x - size * 0.22, center.y + size * 0.1, size * 0.44, size * 0.09),
				INK)
			c.draw_rect(Rect2(center.x - size * 0.05, center.y + size * 0.19, size * 0.1, size * 0.28),
				INK)
			c.draw_rect(Rect2(center.x - size * 0.03, center.y + size * 0.21, size * 0.06, size * 0.24),
				CHEST_WOOD)
		"axe":
			_haft(c, center + Vector2(size * 0.16, -size * 0.44), center + Vector2(-size * 0.08, size * 0.48))
			poly(c, PackedVector2Array([
				center + Vector2(size * 0.1, -size * 0.42), center + Vector2(-size * 0.2, -size * 0.44),
				center + Vector2(-size * 0.48, -size * 0.18), center + Vector2(-size * 0.44, size * 0.12),
				center + Vector2(-size * 0.12, size * 0.18), center + Vector2(size * 0.04, -size * 0.04),
			]), tint, 2.4)
			c.draw_line(center + Vector2(-size * 0.34, -size * 0.28),
				center + Vector2(-size * 0.3, size * 0.1), Color(1, 1, 1, 0.35), 1.8)
		"spear":
			_haft(c, center + Vector2(size * 0.18, -size * 0.18), center + Vector2(-size * 0.2, size * 0.48))
			poly(c, PackedVector2Array([
				center + Vector2(size * 0.34, -size * 0.5), center + Vector2(size * 0.42, -size * 0.14),
				center + Vector2(size * 0.16, -size * 0.02), center + Vector2(size * 0.02, -size * 0.32),
			]), tint, 2.4)
			c.draw_line(center + Vector2(size * 0.3, -size * 0.44),
				center + Vector2(size * 0.16, -size * 0.08), INK, 1.2)
			# Cross-guard: a polearm, not a thrown dart.
			c.draw_line(center + Vector2(size * 0.02, -size * 0.14),
				center + Vector2(size * 0.26, -size * 0.02), INK, 3.0)
		"whip":
			var lash := PackedVector2Array([
				center + Vector2(-size * 0.34, size * 0.4), center + Vector2(size * 0.06, size * 0.18),
				center + Vector2(-size * 0.14, -size * 0.14), center + Vector2(size * 0.34, -size * 0.44),
			])
			c.draw_polyline(lash, INK, 6.0)
			c.draw_polyline(lash, tint, 3.2)
			c.draw_line(center + Vector2(-size * 0.46, size * 0.48),
				center + Vector2(-size * 0.28, size * 0.34), INK, 6.4)
			c.draw_line(center + Vector2(-size * 0.46, size * 0.48),
				center + Vector2(-size * 0.28, size * 0.34), CHEST_WOOD, 3.6)
			for i in 2:
				var at: Vector2 = lash[i + 1]
				poly(c, PackedVector2Array([
					at + Vector2(-size * 0.02, -size * 0.04), at + Vector2(size * 0.14, -size * 0.1),
					at + Vector2(size * 0.02, size * 0.06),
				]), tint.darkened(0.2), 1.4)
		"bolt":
			_stroke(c, center + Vector2(-size * 0.34, size * 0.34),
				center + Vector2(size * 0.24, -size * 0.24), Color("b9a17a"), 2.6)
			poly(c, PackedVector2Array([
				center + Vector2(size * 0.46, -size * 0.46), center + Vector2(size * 0.14, -size * 0.3),
				center + Vector2(size * 0.3, -size * 0.14),
			]), tint, 2.2)
			for i in 2:
				var back := center + Vector2(-size * (0.3 - 0.12 * i), size * (0.3 - 0.12 * i))
				poly(c, PackedVector2Array([
					back, back + Vector2(-size * 0.2, size * 0.02), back + Vector2(-size * 0.04, size * 0.2),
				]), tint.lightened(0.25), 1.4)
		"hammer":
			_haft(c, center + Vector2(0, -size * 0.2), center + Vector2(0, size * 0.48))
			var head := Rect2(center.x - size * 0.32, center.y - size * 0.46, size * 0.64, size * 0.28)
			c.draw_rect(head.grow(2.5), INK)
			c.draw_rect(head, tint)
			c.draw_line(head.position + Vector2(size * 0.14, 0),
				head.position + Vector2(size * 0.14, head.size.y), INK, 1.1)
			c.draw_line(head.position + Vector2(size * 0.5, 0),
				head.position + Vector2(size * 0.5, head.size.y), INK, 1.1)
		"armor":
			var w := size * 0.58
			poly(c, PackedVector2Array([
				center + Vector2(-w * 0.5, -size * 0.36), center + Vector2(w * 0.5, -size * 0.36),
				center + Vector2(w * 0.62, -size * 0.04), center + Vector2(w * 0.34, size * 0.44),
				center + Vector2(-w * 0.34, size * 0.44), center + Vector2(-w * 0.62, -size * 0.04),
			]), tint, 2.6)
			# Pauldrons + belt. A plain tapered slab reads as a headstone; the
			# shoulders are what say "this goes on a body".
			for i in 2:
				var side := float(i * 2 - 1)
				circle(c, center + Vector2(side * w * 0.62, -size * 0.3), size * 0.14,
					tint.lightened(0.18), 2.2)
			c.draw_line(center + Vector2(-w * 0.5, size * 0.1), center + Vector2(w * 0.5, size * 0.1),
				INK, 2.4)
			c.draw_line(center + Vector2(0, -size * 0.3), center + Vector2(0, size * 0.08), INK, 1.2)
			c.draw_arc(center + Vector2(0, -size * 0.36), size * 0.16, PI * 0.15, PI * 0.85, 8, INK, 1.4)
		"pick":
			_haft(c, center + Vector2(0, -size * 0.3), center + Vector2(0, size * 0.5))
			for i in 2:
				var side := float(i * 2 - 1)
				poly(c, PackedVector2Array([
					center + Vector2(side * size * 0.5, -size * 0.06),
					center + Vector2(side * size * 0.18, -size * 0.42),
					center + Vector2(0, -size * 0.34), center + Vector2(0, -size * 0.16),
				]), tint, 2.2)
			c.draw_rect(Rect2(center.x - size * 0.09, center.y - size * 0.36,
				size * 0.18, size * 0.24), INK)
		"lantern":
			c.draw_circle(center + Vector2(0, size * 0.02), size * 0.46, Color(tint.r, tint.g, tint.b, 0.22))
			c.draw_arc(center + Vector2(0, -size * 0.3), size * 0.16, PI, TAU, 8, INK, 2.6)
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.26, -size * 0.28), center + Vector2(size * 0.26, -size * 0.28),
				center + Vector2(size * 0.32, size * 0.34), center + Vector2(-size * 0.32, size * 0.34),
			]), Color("3a3448"), 2.8)
			poly(c, PackedVector2Array([
				center + Vector2(0, -size * 0.18), center + Vector2(size * 0.16, size * 0.14),
				center + Vector2(-size * 0.16, size * 0.14),
			]), tint, 1.8)
			c.draw_line(center + Vector2(-size * 0.3, size * 0.34), center + Vector2(size * 0.3, size * 0.34),
				INK, 3.0)
		"flask":
			circle(c, center + Vector2(0, size * 0.14), size * 0.32, tint, 2.8)
			c.draw_rect(Rect2(center.x - size * 0.12, center.y - size * 0.38, size * 0.24, size * 0.28), INK)
			c.draw_rect(Rect2(center.x - size * 0.09, center.y - size * 0.35, size * 0.18, size * 0.24),
				tint.lightened(0.3))
			c.draw_rect(Rect2(center.x - size * 0.15, center.y - size * 0.48, size * 0.3, size * 0.12), INK)
			c.draw_rect(Rect2(center.x - size * 0.12, center.y - size * 0.45, size * 0.24, size * 0.08),
				CHEST_WOOD)
			c.draw_arc(center + Vector2(-size * 0.08, size * 0.12), size * 0.16, PI * 0.9, PI * 1.5, 6,
				Color(1, 1, 1, 0.5), 2.0)
		"bomb":
			circle(c, center + Vector2(0, size * 0.1), size * 0.34, tint, 3.0)
			c.draw_rect(Rect2(center.x - size * 0.1, center.y - size * 0.34, size * 0.2, size * 0.14), INK)
			var fuse := PackedVector2Array([
				center + Vector2(0, -size * 0.34), center + Vector2(size * 0.16, -size * 0.44),
				center + Vector2(size * 0.3, -size * 0.32),
			])
			c.draw_polyline(fuse, INK, 3.0)
			c.draw_circle(center + Vector2(size * 0.3, -size * 0.32), size * 0.09, Color("ffd166"))
			c.draw_circle(center + Vector2(-size * 0.12, size * 0.0), size * 0.07, Color(1, 1, 1, 0.4))
		"seed":
			poly(c, PackedVector2Array([
				center + Vector2(0, size * 0.46), center + Vector2(size * 0.28, size * 0.06),
				center + Vector2(0, -size * 0.34), center + Vector2(-size * 0.28, size * 0.06),
			]), tint, 2.8)
			c.draw_line(center + Vector2(0, size * 0.3), center + Vector2(0, -size * 0.2), INK, 1.2)
			_stroke(c, center + Vector2(0, -size * 0.3), center + Vector2(size * 0.06, -size * 0.48),
				Color("6aa84a"), 2.2)
			poly(c, PackedVector2Array([
				center + Vector2(size * 0.06, -size * 0.44), center + Vector2(size * 0.34, -size * 0.44),
				center + Vector2(size * 0.1, -size * 0.28),
			]), Color("6aa84a"), 1.6)
		"ring":
			c.draw_arc(center + Vector2(0, size * 0.08), size * 0.32, 0, TAU, 24, INK, 7.0)
			c.draw_arc(center + Vector2(0, size * 0.08), size * 0.32, 0, TAU, 24, tint, 4.0)
			poly(c, PackedVector2Array([
				center + Vector2(0, -size * 0.48), center + Vector2(size * 0.18, -size * 0.26),
				center + Vector2(0, -size * 0.06), center + Vector2(-size * 0.18, -size * 0.26),
			]), tint.lightened(0.35), 2.0)
		"amulet":
			c.draw_arc(center + Vector2(0, -size * 0.18), size * 0.34, PI * 1.15, PI * 1.85, 10, INK, 4.6)
			c.draw_arc(center + Vector2(0, -size * 0.18), size * 0.34, PI * 1.15, PI * 1.85, 10,
				Color("8a7f6a"), 2.4)
			for i in 2:
				var side := float(i * 2 - 1)
				c.draw_line(center + Vector2(side * size * 0.31, -size * 0.3),
					center + Vector2(side * size * 0.1, size * 0.02), Color("8a7f6a"), 2.4)
			poly(c, PackedVector2Array([
				center + Vector2(0, -size * 0.04), center + Vector2(size * 0.26, size * 0.16),
				center + Vector2(0, size * 0.48), center + Vector2(-size * 0.26, size * 0.16),
			]), tint, 2.6)
			c.draw_line(center + Vector2(-size * 0.26, size * 0.16),
				center + Vector2(size * 0.26, size * 0.16), INK, 1.2)
		"key":
			circle(c, center + Vector2(-size * 0.2, -size * 0.24), size * 0.16, tint, 2.4)
			c.draw_circle(center + Vector2(-size * 0.2, -size * 0.24), size * 0.06, INK)
			_stroke(c, center + Vector2(-size * 0.1, -size * 0.12),
				center + Vector2(size * 0.34, size * 0.36), tint, 3.0)
			c.draw_line(center + Vector2(size * 0.14, size * 0.16),
				center + Vector2(size * 0.28, size * 0.02), tint, 3.6)
			c.draw_line(center + Vector2(size * 0.26, size * 0.28),
				center + Vector2(size * 0.4, size * 0.14), tint, 3.6)
		"heart":
			_heart_shape(c, center, size, tint)
		"core":
			c.draw_circle(center, size * 0.46, Color(tint.r, tint.g, tint.b, 0.22))
			circle(c, center, size * 0.26, tint, 3.0)
			c.draw_arc(center, size * 0.16, 0, TAU, 16, INK, 1.4)
			for i in 4:
				var a := TAU * float(i) / 4.0 + PI * 0.25
				var dir := Vector2(cos(a), sin(a))
				c.draw_line(center + dir * size * 0.3, center + dir * size * 0.46, tint.lightened(0.2), 2.4)
		"chime":
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.3, size * 0.22), center + Vector2(-size * 0.18, -size * 0.26),
				center + Vector2(size * 0.18, -size * 0.26), center + Vector2(size * 0.3, size * 0.22),
			]), tint, 2.8)
			c.draw_line(center + Vector2(-size * 0.3, size * 0.22), center + Vector2(size * 0.3, size * 0.22),
				INK, 2.4)
			c.draw_circle(center + Vector2(0, size * 0.34), size * 0.09, INK)
			c.draw_line(center + Vector2(0, -size * 0.26), center + Vector2(0, -size * 0.44), INK, 2.6)
			for i in 2:
				c.draw_arc(center + Vector2(0, -size * 0.02), size * (0.42 + 0.14 * i),
					PI * 1.15, PI * 1.85, 8, Color(tint.r, tint.g, tint.b, 0.5 - 0.2 * i), 2.0)
		"boots":
			c.draw_rect(Rect2(center.x - size * 0.26, center.y - size * 0.42, size * 0.34, size * 0.5), INK)
			c.draw_rect(Rect2(center.x - size * 0.23, center.y - size * 0.39, size * 0.28, size * 0.47), tint)
			c.draw_rect(Rect2(center.x - size * 0.26, center.y + size * 0.08, size * 0.68, size * 0.24), INK)
			c.draw_rect(Rect2(center.x - size * 0.23, center.y + size * 0.11, size * 0.62, size * 0.18),
				tint.lightened(0.1))
			c.draw_rect(Rect2(center.x - size * 0.3, center.y + size * 0.3, size * 0.74, size * 0.1),
				INK)
			c.draw_line(center + Vector2(-size * 0.26, -size * 0.28), center + Vector2(size * 0.08, -size * 0.28),
				INK, 2.0)
		"eye":
			poly(c, PackedVector2Array([
				center + Vector2(-size * 0.46, 0), center + Vector2(0, -size * 0.3),
				center + Vector2(size * 0.46, 0), center + Vector2(0, size * 0.3),
			]), Color("f4f0e6"), 3.0)
			circle(c, center, size * 0.18, tint, 2.2)
			c.draw_circle(center, size * 0.08, INK)
			c.draw_circle(center + Vector2(-size * 0.06, -size * 0.07), size * 0.045, Color(1, 1, 1, 0.9))
			c.draw_arc(center + Vector2(0, -size * 0.06), size * 0.4, PI * 1.2, PI * 1.8, 8, INK, 1.6)
		"crown":
			c.draw_rect(Rect2(center.x - size * 0.4, center.y + size * 0.12, size * 0.8, size * 0.2), INK)
			c.draw_rect(Rect2(center.x - size * 0.37, center.y + size * 0.15, size * 0.74, size * 0.14),
				tint)
			for i in 3:
				var x := center.x + float(i - 1) * size * 0.28
				poly(c, PackedVector2Array([
					Vector2(x - size * 0.16, center.y + size * 0.14),
					Vector2(x, center.y - size * (0.42 - 0.08 * absf(float(i - 1)))),
					Vector2(x + size * 0.16, center.y + size * 0.14),
				]), tint, 2.2)
			c.draw_circle(center + Vector2(0, size * 0.22), size * 0.07, tint.lightened(0.4))
		_:
			# Unknown shape: a plain disc, exactly as before, so a typo in the
			# config is visible in-game instead of crashing the inventory.
			circle(c, center, size * 0.3, tint, 2.0)


## Two lobes and a point — the heart used by the `heart` icon, the HUD pips and
## the Vigor talent, so all three are the same shape at three sizes.
static func _heart_shape(c: CanvasItem, center: Vector2, size: float, tint: Color) -> void:
	var l := center + Vector2(-size * 0.18, -size * 0.1)
	var r := center + Vector2(size * 0.18, -size * 0.1)
	c.draw_circle(l, size * 0.23 + 2.5, INK)
	c.draw_circle(r, size * 0.23 + 2.5, INK)
	c.draw_colored_polygon(PackedVector2Array([
		center + Vector2(-size * 0.44, -size * 0.06), center + Vector2(size * 0.44, -size * 0.06),
		center + Vector2(0, size * 0.5),
	]), INK)
	c.draw_circle(l, size * 0.23, tint)
	c.draw_circle(r, size * 0.23, tint)
	c.draw_colored_polygon(PackedVector2Array([
		center + Vector2(-size * 0.4, -size * 0.06), center + Vector2(size * 0.4, -size * 0.06),
		center + Vector2(0, size * 0.44),
	]), tint)
	c.draw_circle(l + Vector2(-size * 0.06, -size * 0.06), size * 0.06, Color(1, 1, 1, 0.5))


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


## Silhouette + blade colour a weapon is held with. New weapons declare
## `items.<id>.icon` in balance.json and are held correctly with no branch here;
## the three shipped swords declare no icon and fall back to the old colours,
## which is what keeps them pixel-identical.
static func _weapon_look(weapon_id: String) -> Dictionary:
	var entry: Dictionary = Balance.items().get(weapon_id, {})
	var icon: Dictionary = entry.get("icon", {})
	return {
		"shape": str(icon.get("shape", "")),
		"tint": _config_color(icon, "tint", _blade_color(weapon_id)),
	}


## Weapon held by the hero, drawn along +X (rotate the node to aim).
static func held_weapon(c: CanvasItem, weapon_id: String, size: float) -> void:
	match weapon_id:
		"spear":
			_held_spear(c, size, Color("c8ccd8"))
		"axe":
			_held_axe(c, size, Color("c8ccd8"))
		"hammer":
			_held_hammer(c, size, Color("9aa0ae"))
		"":
			pass  # bare hands
		_:
			var look := _weapon_look(weapon_id)
			var tint: Color = look["tint"]
			match str(look["shape"]):
				"spear":
					_held_spear(c, size, tint)
				"axe":
					_held_axe(c, size, tint)
				"hammer":
					_held_hammer(c, size, tint)
				"whip":
					_held_whip(c, size, tint)
				"bolt":
					_held_bolter(c, size, tint)
				_:
					# Swords (wooden / ore / ultimate / everything blade-shaped).
					_held_sword(c, size, tint, weapon_id)


static func _held_spear(c: CanvasItem, size: float, tint: Color) -> void:
	c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 1.25, 0), INK, 4.6)
	c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 1.2, 0), TREE_TRUNK, 2.4)
	poly(c, PackedVector2Array([
		Vector2(size * 1.42, 0), Vector2(size * 1.16, -size * 0.09),
		Vector2(size * 1.16, size * 0.09),
	]), tint, 1.6)


static func _held_axe(c: CanvasItem, size: float, tint: Color) -> void:
	c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 0.95, 0), INK, 4.6)
	c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 0.9, 0), TREE_TRUNK, 2.4)
	poly(c, PackedVector2Array([
		Vector2(size * 0.78, -size * 0.3), Vector2(size * 1.12, -size * 0.16),
		Vector2(size * 1.12, size * 0.16), Vector2(size * 0.78, size * 0.3),
	]), tint, 2.0)


static func _held_hammer(c: CanvasItem, size: float, tint: Color) -> void:
	c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 0.85, 0), INK, 4.6)
	c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 0.8, 0), TREE_TRUNK, 2.4)
	var head := Rect2(size * 0.72, -size * 0.24, size * 0.4, size * 0.48)
	c.draw_rect(head.grow(2.5), INK)
	c.draw_rect(head, tint)


static func _held_sword(c: CanvasItem, size: float, blade: Color, weapon_id: String) -> void:
	c.draw_rect(Rect2(size * 0.12, -size * 0.035, size * 0.2, size * 0.07), INK)
	poly(c, PackedVector2Array([
		Vector2(size * 0.3, -size * 0.09), Vector2(size * 1.05, -size * 0.06),
		Vector2(size * 1.18, 0), Vector2(size * 1.05, size * 0.06),
		Vector2(size * 0.3, size * 0.09),
	]), blade, 2.0)
	c.draw_line(Vector2(size * 0.34, 0), Vector2(size * 1.05, 0), INK, 1.1)
	if weapon_id == "ultimate_sword":
		c.draw_circle(Vector2(size * 0.7, 0), size * 0.4, CRYSTAL_GLOW)


## A whip reads as a curve, never a line — that is how the player tells at a
## glance that this weapon hits the two flanking hexes and not the one ahead.
static func _held_whip(c: CanvasItem, size: float, tint: Color) -> void:
	c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 0.34, 0), INK, 5.0)
	c.draw_line(Vector2(size * 0.12, 0), Vector2(size * 0.32, 0), TREE_TRUNK, 2.6)
	var lash := PackedVector2Array([
		Vector2(size * 0.34, 0), Vector2(size * 0.7, -size * 0.26),
		Vector2(size * 1.0, size * 0.14), Vector2(size * 1.28, -size * 0.1),
	])
	c.draw_polyline(lash, INK, 5.0)
	c.draw_polyline(lash, tint, 2.6)


static func _held_bolter(c: CanvasItem, size: float, tint: Color) -> void:
	c.draw_line(Vector2(size * 0.1, 0), Vector2(size * 0.86, 0), INK, 5.4)
	c.draw_line(Vector2(size * 0.14, 0), Vector2(size * 0.82, 0), TREE_TRUNK, 3.0)
	poly(c, PackedVector2Array([
		Vector2(size * 0.5, -size * 0.34), Vector2(size * 0.66, -size * 0.1),
		Vector2(size * 0.66, size * 0.1), Vector2(size * 0.5, size * 0.34),
	]), tint, 2.2)
	poly(c, PackedVector2Array([
		Vector2(size * 1.2, 0), Vector2(size * 0.9, -size * 0.08), Vector2(size * 0.9, size * 0.08),
	]), tint.lightened(0.25), 1.8)


## Zombie: hunched green chibi with X eyes and forward arms.
## `state` is accepted (and ignored) so every enemy body shares one signature.
static func zombie(c: CanvasItem, size: float, bob: float, _state: Dictionary = {}) -> void:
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
static func wolf(c: CanvasItem, size: float, bob: float, _state: Dictionary = {}) -> void:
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


# --- Dark-world monsters -----------------------------------------------------
# Each body is built around ONE silhouette cue, because the player has three
# inputs and no bestiary: they must know what is coming from the shape alone,
# at a glance, at 28 px. `state` carries what the sim already knows:
# {"hp": fraction, "tele": ability id being telegraphed, "intangible": bool,
#  "facing": dir}. Every key is optional — a bare (c, size, bob) call still
# draws a correct, readable creature.

## Bile spitter — the swollen sac IS the tell. It inflates a full tick before
## the ranged line lands, which is the whole counterplay.
static func bile_spitter(c: CanvasItem, size: float, bob: float, state: Dictionary = {}) -> void:
	var dy := -sin(bob * TAU) * size * 0.05
	var charging := str(state.get("tele", "")) == "ranged_line" or bool(state.get("charge", false))
	var body := Vector2(0, size * 0.18 + dy)
	var sac_r := size * (0.46 if charging else 0.32)
	for i in 2:
		var x := float(i * 2 - 1) * size * 0.18
		c.draw_line(Vector2(x, body.y + sac_r * 0.6), Vector2(x * 1.5, body.y + size * 0.58), INK, 3.4)
	circle(c, body, sac_r, SPITTER_HIDE, 2.8)
	c.draw_arc(body, sac_r * 0.62, PI * 0.15, PI * 0.85, 8, BILE, 2.2)
	var head := body + Vector2(0, -sac_r * 0.92)
	circle(c, head, size * 0.19, SPITTER_HIDE.lightened(0.12), 2.4)
	c.draw_circle(head + Vector2(size * 0.02, -size * 0.02), size * 0.1, INK)
	c.draw_circle(head + Vector2(size * 0.02, -size * 0.02), size * 0.075, BILE)
	c.draw_circle(head + Vector2(-size * 0.01, -size * 0.05), size * 0.028, Color(1, 1, 1, 0.9))
	# Funnel maw along +X: it always points where the bile goes.
	poly(c, PackedVector2Array([
		head + Vector2(size * 0.12, -size * 0.04), head + Vector2(size * 0.6, -size * 0.2),
		head + Vector2(size * 0.6, size * 0.22),
	]), SPITTER_HIDE.darkened(0.45), 2.4)
	if charging:
		# Wound up: the sac is fat, the muzzle is lit and it is dripping. All
		# three land a full tick before the line does.
		c.draw_arc(body, sac_r + 3.0, 0, TAU, 22, BILE, 2.6)
		c.draw_circle(head + Vector2(size * 0.56, size * 0.02), size * 0.08, BILE)
		c.draw_line(head + Vector2(size * 0.5, size * 0.16),
			head + Vector2(size * 0.58, size * 0.42), BILE, 3.0)


## Rot bloat — straining seams and blisters on a body too big for its skin.
## When it is about to burst it visibly swells: the death burst is never a
## surprise, only a race.
static func rot_bloat(c: CanvasItem, size: float, bob: float, state: Dictionary = {}) -> void:
	var swell_at := float(Balance.enemy("rot_bloat").get("swell_hp_fraction", 0.7))
	var swelling := str(state.get("tele", "")) == "swell" \
		or float(state.get("hp", 1.0)) <= swell_at
	var dy := -absf(sin(bob * TAU)) * size * 0.04
	var body := Vector2(0, size * 0.14 + dy)
	var r := size * (0.48 if swelling else 0.42)
	for i in 2:
		var x := float(i * 2 - 1) * size * 0.22
		c.draw_line(Vector2(x, body.y + r * 0.5), Vector2(x, body.y + r + size * 0.16), INK, 6.0)
	circle(c, body, r, BLOAT_FLESH, 3.0)
	for i in 3:
		c.draw_circle(body + Vector2(size * 0.19 * float(i - 1), -size * (0.04 + 0.13 * float(i % 2))),
			size * 0.1, BLOAT_BLISTER)
	# The stitched seam: thin interior line, the thing that is about to give.
	c.draw_arc(body, r * 0.74, PI * 0.92, PI * 1.68, 8, INK, 1.4)
	c.draw_circle(body + Vector2(-size * 0.13, -size * 0.16), size * 0.045, INK)
	c.draw_circle(body + Vector2(size * 0.13, -size * 0.16), size * 0.045, INK)
	if swelling:
		c.draw_arc(body, r + 3.0, 0, TAU, 22, BLOAT_BLISTER, 2.6)


## Stone sentinel — the shield plate is drawn on the FACING side, because the
## whole fight is "get behind it": front hits are almost free, back hits double.
## Pass `state.facing` for a self-contained body; leave it out when the view
## draws [method sentinel_shield] in its own rotated marker node instead.
static func stone_sentinel(c: CanvasItem, size: float, bob: float, state: Dictionary = {}) -> void:
	var dy := -absf(sin(bob * TAU)) * size * 0.03
	var base := Vector2(0, size * 0.16 + dy)
	for i in 2:
		var leg := float(i * 2 - 1) * size * 0.18
		c.draw_line(Vector2(leg, base.y + size * 0.24), Vector2(leg, base.y + size * 0.52), INK, 7.0)
	# Torso WIDER at the shoulders than at the waist: a golem, not a cone. The
	# top-heavy silhouette is what makes it read as slow and armoured before it
	# has done anything.
	poly(c, PackedVector2Array([
		base + Vector2(-size * 0.26, size * 0.3), base + Vector2(-size * 0.42, -size * 0.32),
		base + Vector2(size * 0.42, -size * 0.32), base + Vector2(size * 0.26, size * 0.3),
	]), SENTINEL_A, 3.2)
	for i in 2:
		var side := float(i * 2 - 1)
		poly(c, PackedVector2Array([
			base + Vector2(side * size * 0.4, -size * 0.28), base + Vector2(side * size * 0.62, -size * 0.2),
			base + Vector2(side * size * 0.56, size * 0.2), base + Vector2(side * size * 0.34, size * 0.12),
		]), SENTINEL_B, 2.6)
	poly(c, PackedVector2Array([
		base + Vector2(-size * 0.19, -size * 0.34), base + Vector2(-size * 0.15, -size * 0.64),
		base + Vector2(size * 0.15, -size * 0.64), base + Vector2(size * 0.19, -size * 0.34),
	]), SENTINEL_B, 2.6)
	c.draw_line(base + Vector2(-size * 0.11, -size * 0.5), base + Vector2(size * 0.11, -size * 0.5),
		RUNE, 3.0)
	c.draw_line(base + Vector2(-size * 0.3, -size * 0.02), base + Vector2(size * 0.3, -size * 0.02),
		INK, 1.6)
	if state.has("facing"):
		sentinel_shield(c, size, state, Hex.dir_angle(int(state["facing"])))


## The sentinel's plate, drawn along +X and rotated to `angle` — by its own
## points, never by [method CanvasItem.draw_set_transform]: the transform is
## global canvas state, so setting it here would silently move whatever the
## caller was drawing (a batch of enemies, a whole chunk) as well.
static func sentinel_shield(c: CanvasItem, size: float, state: Dictionary = {},
		angle: float = 0.0) -> void:
	var push := size * 0.15 if str(state.get("tele", "")) == "telegraphed_slam" else 0.0
	var at := Vector2(size * 0.5 + push, 0).rotated(angle)
	var plate := PackedVector2Array()
	for p: Vector2 in [Vector2(-size * 0.12, -size * 0.42), Vector2(size * 0.2, -size * 0.26),
			Vector2(size * 0.2, size * 0.26), Vector2(-size * 0.12, size * 0.42)]:
		plate.append(at + p.rotated(angle))
	poly(c, plate, SENTINEL_A.lightened(0.12), 3.2)
	c.draw_arc(at, size * 0.19, angle - PI * 0.5, angle + PI * 0.5, 8, RUNE, 2.4)
	c.draw_circle(at, size * 0.07, RUNE)


## Void stalker — low, fast, and half-there. While phased it loses its ink rim
## entirely and trails two wisps: you can still track it, which is the promise
## that its ambush is dodgeable.
static func void_stalker(c: CanvasItem, size: float, bob: float, state: Dictionary = {}) -> void:
	var phased := bool(state.get("intangible", false)) or str(state.get("tele", "")) == "phase_move"
	var alpha := 0.35 if phased else 1.0
	var dy := -absf(sin(bob * TAU)) * size * 0.04
	var body := Vector2(0, size * 0.12 + dy)
	var stride := sin(bob * TAU) * size * 0.08
	var ink := Color(INK.r, INK.g, INK.b, alpha)
	for i in 4:
		var x := body.x - size * 0.3 + float(i) * size * 0.2
		var sway := stride if i % 2 == 0 else -stride
		c.draw_line(Vector2(x, body.y + size * 0.04), Vector2(x + sway, body.y + size * 0.5), ink, 3.4)
	var shape := PackedVector2Array([
		body + Vector2(-size * 0.62, -size * 0.06), body + Vector2(-size * 0.26, -size * 0.34),
		body + Vector2(size * 0.3, -size * 0.32), body + Vector2(size * 0.62, -size * 0.04),
		body + Vector2(size * 0.36, size * 0.22), body + Vector2(-size * 0.42, size * 0.22),
	])
	if phased:
		c.draw_colored_polygon(shape, Color(VOID_BODY.r, VOID_BODY.g, VOID_BODY.b, alpha))
		for i in 2:
			c.draw_arc(body + Vector2(-size * (0.4 + 0.2 * float(i)), 0), size * 0.22,
				PI * 0.6, PI * 1.4, 6, Color(VOID_EDGE, 0.3), 2.0)
	else:
		poly(c, shape, VOID_BODY, 2.8)
	# A violet edge along the back at every phase: the body is nearly black, and
	# a shape you cannot separate from a dungeon floor is a shape you cannot dodge.
	c.draw_polyline(PackedVector2Array([
		body + Vector2(-size * 0.6, -size * 0.06), body + Vector2(-size * 0.26, -size * 0.32),
		body + Vector2(size * 0.3, -size * 0.3), body + Vector2(size * 0.6, -size * 0.04),
	]), Color(VOID_EDGE, alpha * 0.8), 2.0)
	c.draw_line(body + Vector2(size * 0.24, -size * 0.1), body + Vector2(size * 0.5, -size * 0.06),
		Color(VOID_EDGE, alpha), 3.0)
	c.draw_circle(body + Vector2(size * 0.5, -size * 0.06), size * 0.05, Color(VOID_EDGE, alpha))


## Pale shepherd — tall, hooded and pale, a head above everything else on
## screen. It never attacks; the height is the warning that everything near it
## is being shielded.
static func pale_shepherd(c: CanvasItem, size: float, bob: float, _state: Dictionary = {}) -> void:
	var dy := -sin(bob * TAU) * size * 0.03
	var head := Vector2(0, -size * 0.36 + dy)
	poly(c, PackedVector2Array([
		Vector2(-size * 0.36, size * 0.74), Vector2(-size * 0.22, -size * 0.08 + dy),
		Vector2(0, -size * 0.22 + dy), Vector2(size * 0.22, -size * 0.08 + dy),
		Vector2(size * 0.36, size * 0.74),
	]), SHEPHERD_ROBE, 3.0)
	circle(c, head, size * 0.26, SHEPHERD_DARK, 2.6)
	c.draw_arc(head, size * 0.32, PI * 0.72, PI * 2.28, 14, SHEPHERD_ROBE.darkened(0.12), 5.0)
	for i in 2:
		c.draw_circle(head + Vector2(float(i * 2 - 1) * size * 0.1, size * 0.02), size * 0.045,
			Color(1, 1, 1, 0.95))
	var staff_top := Vector2(size * 0.44, -size * 0.74 + dy)
	_stroke(c, Vector2(size * 0.36, size * 0.68), staff_top, Color("6a6272"), 2.6)
	c.draw_arc(staff_top, size * 0.12, 0, TAU, 12, SHEPHERD_ROBE, 2.4)
	c.draw_circle(staff_top, size * 0.3, Color(0.80, 0.85, 1.0, 0.22))


# --- Villagers, badges and UI glyphs -----------------------------------------

## Villager: robed chibi; robe color varies per villager. `archetype` is
## "villager" or "elder" — the elder inverts the palette (dark robe, gold trim)
## and gains a staff, so a quest-giver is a different silhouette from two hexes
## away, not the same body with a different badge.
static func villager(c: CanvasItem, size: float, variant: int, bob: float,
		archetype: String = "villager") -> void:
	if archetype == "elder":
		elder(c, size, variant, bob)
		return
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


## The quest-giver: taller, darker robe, gold hem, ember-topped staff. The dark
## robe against a bright village is the whole point — an elder is the person you
## walk across the plaza for, and that has to be a silhouette, not a tooltip.
## Only the three rune dots move with `bob` (phase-shifted by `variant`, so two
## elders never pulse in lockstep), which keeps the redraw cost of an elder
## identical to a plain villager's.
static func elder(c: CanvasItem, size: float, variant: int, bob: float) -> void:
	var dy := -sin(bob * TAU) * size * 0.02
	var head_center := Vector2(0, -size * 0.26 + dy)
	var robe_pts := PackedVector2Array([
		Vector2(-size * 0.4, size * 0.74), Vector2(-size * 0.24, size * 0.02 + dy),
		Vector2(0, -size * 0.12 + dy), Vector2(size * 0.24, size * 0.02 + dy),
		Vector2(size * 0.4, size * 0.74),
	])
	poly(c, robe_pts, ELDER_ROBE, 3.0)
	c.draw_line(Vector2(-size * 0.4, size * 0.74), Vector2(size * 0.4, size * 0.74), ELDER_GOLD, 3.0)
	circle(c, head_center, size * 0.32, SKIN, 2.6)
	c.draw_arc(head_center, size * 0.4, PI * 0.72, PI * 2.28, 14, ELDER_ROBE.darkened(0.25), 5.0)
	poly(c, PackedVector2Array([
		head_center + Vector2(-size * 0.16, size * 0.1), head_center + Vector2(size * 0.16, size * 0.1),
		head_center + Vector2(0, size * 0.62),
	]), Color("e6e2d8"), 2.0)
	_anime_eye(c, head_center + Vector2(-size * 0.12, size * 0.0), size * 0.055)
	_anime_eye(c, head_center + Vector2(size * 0.12, size * 0.0), size * 0.055)
	var staff_top := Vector2(size * 0.4, -size * 0.92)
	c.draw_line(Vector2(size * 0.46, size * 0.72), staff_top, INK, 6.0)
	c.draw_line(Vector2(size * 0.46, size * 0.72), staff_top, TREE_TRUNK, 4.0)
	c.draw_circle(staff_top, size * 0.2, Color(0.91, 0.76, 0.35, 0.22))
	circle(c, staff_top, size * 0.11, ELDER_GOLD, 2.0)
	for i in 3:
		var a := bob * TAU + TAU * (float(i) + float(posmod(variant, 3)) * 0.33) / 3.0
		c.draw_circle(head_center + Vector2(cos(a), sin(a)) * size * 0.52, size * 0.045, ELDER_GOLD)


## Overhead badge. The elder kinds are 36 % larger and invert the palette (dark
## disc, gold glyph) so "this one runs a chain" is legible before the player is
## close enough to read anything else.
static func offer_badge(c: CanvasItem, at: Vector2, size: float, kind: String) -> void:
	match kind:
		"quest":
			circle(c, at, size * 0.22, Color("f2c53d"), 2.0)
			_glyph_bang(c, at, size, INK)
		"quest_ready":
			circle(c, at, size * 0.22, Color("f2c53d"), 2.0)
			_glyph_hook(c, at, size, INK)
		"trade":
			circle(c, at, size * 0.22, Color("5ad68a"), 2.0)
			c.draw_arc(at, size * 0.1, 0, TAU, 10, INK, 1.6)
		"elder":
			circle(c, at, size * 0.3, ELDER_ROBE, 2.4)
			_glyph_bang(c, at, size * 1.2, ELDER_GOLD)
			for i in 3:
				var a := TAU * float(i) / 3.0 - PI * 0.5
				c.draw_circle(at + Vector2(cos(a), sin(a)) * size * 0.44, size * 0.05, ELDER_GOLD)
		"elder_active":
			circle(c, at, size * 0.3, ELDER_ROBE, 2.4)
			# A square spiral: the chain is running, and the maze is the reward.
			c.draw_polyline(PackedVector2Array([
				at + Vector2(size * 0.1, size * 0.12), at + Vector2(-size * 0.12, size * 0.12),
				at + Vector2(-size * 0.12, -size * 0.12), at + Vector2(size * 0.12, -size * 0.12),
				at + Vector2(size * 0.12, size * 0.02), at + Vector2(-size * 0.02, size * 0.02),
			]), ELDER_GOLD, 2.4)
		"elder_ready":
			circle(c, at, size * 0.3, ELDER_ROBE, 2.4)
			_glyph_hook(c, at, size * 1.2, ELDER_GOLD)
			c.draw_arc(at, size * 0.4, 0, TAU, 20, Color(0.91, 0.76, 0.35, 0.45), 3.0)
		"elder_done":
			circle(c, at, size * 0.22, Color(ELDER_ROBE, 0.45), 2.0)
			c.draw_polyline(PackedVector2Array([
				at + Vector2(-size * 0.1, 0), at + Vector2(-size * 0.02, size * 0.09),
				at + Vector2(size * 0.11, -size * 0.1),
			]), ELDER_GOLD, 2.6)
		_:
			return


static func _glyph_bang(c: CanvasItem, at: Vector2, size: float, col: Color) -> void:
	c.draw_rect(Rect2(at.x - size * 0.03, at.y - size * 0.13, size * 0.06, size * 0.15), col)
	c.draw_circle(at + Vector2(0, size * 0.09), size * 0.035, col)


## The "?" hook: a bar bent over a dot. Deliberately the same weight as the "!"
## so ready and available badges read as one family.
static func _glyph_hook(c: CanvasItem, at: Vector2, size: float, col: Color) -> void:
	c.draw_arc(at + Vector2(0, -size * 0.07), size * 0.07, PI, TAU + 0.6, 8, col, 2.4)
	c.draw_line(at + Vector2(size * 0.02, -size * 0.02), at + Vector2(0, size * 0.03), col, 2.4)
	c.draw_circle(at + Vector2(0, size * 0.09), size * 0.035, col)


## Gold shaft marking a quest target. `phase` advances on the villager bob timer,
## so the beacon costs one canvas item and no extra tick.
static func quest_beacon(c: CanvasItem, size: float, phase: float) -> void:
	for i in 4:
		var y0 := -size * (0.8 + 0.6 * float(i))
		var y1 := -size * (0.8 + 0.6 * float(i + 1))
		var w0 := size * (0.34 - 0.06 * float(i))
		var w1 := size * (0.34 - 0.06 * float(i + 1))
		c.draw_colored_polygon(PackedVector2Array([
			Vector2(-w0, y0), Vector2(w0, y0), Vector2(w1, y1), Vector2(-w1, y1),
		]), Color(ELDER_GOLD, 0.55 - 0.15 * float(i)))
	c.draw_arc(Vector2(0, -size * 0.6), size * (0.5 + 0.25 * sin(phase)), 0, TAU, 20,
		Color(ELDER_GOLD, 0.5), 2.6)


## Screen-edge chevron pointing at something off-camera (crystal compass,
## pathfinder's eye). `angle` is in radians, `fill` carries the meaning.
static func wayfinder_arrow(c: CanvasItem, center: Vector2, radius: float, angle: float,
		fill: Color, scale: float = 1.0) -> void:
	var dir := Vector2(cos(angle), sin(angle))
	var normal := Vector2(-dir.y, dir.x)
	var r := radius * scale
	poly(c, PackedVector2Array([
		center + dir * r, center + normal * r * 0.62 - dir * r * 0.5,
		center - dir * r * 0.16, center - normal * r * 0.62 - dir * r * 0.5,
	]), fill, 2.6)


## Talent track icon. `icon_id` comes from `talents.tracks.<track>.icon`, so the
## catalogue owns which glyph a track wears.
static func talent_icon(c: CanvasItem, icon_id: String, center: Vector2, size: float) -> void:
	match icon_id:
		"heart":
			_heart_shape(c, center, size, Color("e0546a"))
		"sword":
			_icon_shape(c, "sword", Color("c8ccd8"), center, size)
		"ore":
			_icon_shape(c, "pick", Color("b7bcc8"), center, size)
		"armor":
			_icon_shape(c, "armor", Color("9ab0d8"), center, size)
		_:
			circle(c, center, size * 0.3, Color("c8ccd8"), 2.0)


## One max-HP pip. Max health is expressed as SHAPE and never as a numeral —
## the hidden-HP rule is about the player's current health, but the ceiling
## still has to be countable at a glance.
static func heart_pip(c: CanvasItem, at: Vector2, size: float, filled: bool = true,
		half: bool = false) -> void:
	if filled and not half:
		_heart_shape(c, at, size, Color("e0546a"))
		return
	_heart_shape(c, at, size, Color(0.35, 0.32, 0.38, 0.55))
	if half:
		# Clip the left lobe only: a half pip must read as half a heart, not as
		# a smaller one.
		c.draw_circle(at + Vector2(-size * 0.18, -size * 0.1), size * 0.23, Color("e0546a"))
		c.draw_colored_polygon(PackedVector2Array([
			at + Vector2(-size * 0.4, -size * 0.06), at + Vector2(0, -size * 0.06),
			at + Vector2(0, size * 0.44),
		]), Color("e0546a"))


# --- Boss --------------------------------------------------------------------
# The Dread Heart is seven hexes drawn by exactly two canvas items (see
# BossView): a rotating ring of six limbs and an upright core. These three
# functions are the ring's and the core's entire vocabulary.

## The heart itself. `pulse` in [0,1) drives a 2 % breathing scale; the phase
## drives how many eyes are open, which is the only progress bar the fight has
## that the player can read without looking away from their own hex.
static func boss_core(c: CanvasItem, size: float, phase: int, pulse: float) -> void:
	var r := size * 0.78 * (1.0 + 0.02 * sin(pulse * TAU))
	c.draw_circle(Vector2.ZERO, r + size * 0.08, INK)
	c.draw_circle(Vector2.ZERO, r, BOSS_FLESH)
	c.draw_circle(Vector2(-size * 0.3, size * 0.14), size * 0.26, BOSS_FLESH_DARK)
	c.draw_circle(Vector2(size * 0.28, size * 0.2), size * 0.22, BOSS_FLESH_DARK)
	var eyes := clampi(phase, 1, 3)
	for i in eyes:
		var at := Vector2((float(i) - float(eyes - 1) * 0.5) * size * 0.34, -size * 0.16)
		c.draw_circle(at, size * 0.15, INK)
		c.draw_circle(at, size * 0.11, BOSS_EYE)
		c.draw_circle(at + Vector2(-size * 0.035, -size * 0.035), size * 0.04, Color(1, 1, 1, 0.85))
	if phase >= 3:
		# It is coming apart, and the player has earned the right to see that.
		c.draw_line(Vector2(-size * 0.5, -size * 0.42), Vector2(-size * 0.12, size * 0.2), INK, 2.2)
		c.draw_line(Vector2(size * 0.46, -size * 0.34), Vector2(size * 0.1, size * 0.32), INK, 2.2)
	c.draw_arc(Vector2.ZERO, r * 0.7, PI * 0.85, PI * 1.7, 10, BOSS_FLESH_DARK, 1.4)


## One limb, centred on its own hex and drawn along +X so the ring node's
## rotation aims it. `role` is 0 front (half damage, armour plate), 3 rear
## (double damage, exposed nub), anything else a flank — the multipliers are
## invisible numbers, so each one gets a shape.
static func boss_limb(c: CanvasItem, size: float, hp_frac: float, role: int) -> void:
	poly(c, PackedVector2Array([
		Vector2(-size * 0.95, -size * 0.4), Vector2(size * 0.2, -size * 0.52),
		Vector2(size * 0.72, 0), Vector2(size * 0.2, size * 0.52),
		Vector2(-size * 0.95, size * 0.4),
	]), BOSS_FLESH, 3.2)
	for i in 2:
		var side := float(i * 2 - 1)
		poly(c, PackedVector2Array([
			Vector2(size * 0.72, 0), Vector2(size * 0.22, side * size * 0.5),
			Vector2(size * 0.4, side * size * 0.12),
		]), BOSS_BONE, 1.6)
	if role == 0:
		poly(c, PackedVector2Array([
			Vector2(size * 0.0, -size * 0.44), Vector2(size * 0.56, -size * 0.16),
			Vector2(size * 0.56, size * 0.16), Vector2(size * 0.0, size * 0.44),
		]), BOSS_BONE, 2.4)
	elif role == 3:
		circle(c, Vector2(size * 0.1, 0), size * 0.2, BOSS_EYE, 2.6)
		c.draw_circle(Vector2(size * 0.1, 0), size * 0.09, INK)
	if hp_frac < 0.4:
		c.draw_line(Vector2(-size * 0.5, -size * 0.24), Vector2(size * 0.1, size * 0.14), INK, 2.2)
		c.draw_line(Vector2(-size * 0.2, size * 0.32), Vector2(size * 0.36, -size * 0.04), INK, 1.8)


## A destroyed limb: the way in. Drawn as a hole with a torn rim so "walk here"
## is unmistakable, plus the heal mote the socket drops.
static func boss_socket(c: CanvasItem, size: float, mote: bool = false) -> void:
	c.draw_circle(Vector2.ZERO, size * 0.55, BOSS_SOCKET)
	c.draw_arc(Vector2.ZERO, size * 0.55, 0, TAU, 20, INK, 3.0)
	if mote:
		c.draw_circle(Vector2.ZERO, size * 0.32, Color(1.0, 0.48, 0.54, 0.28))
		circle(c, Vector2.ZERO, size * 0.16, Color("ff7a8a"), 2.0)


## One painted hex of an attack telegraph. `t` in [0,1] is how far the wind-up
## has run: the marker fills toward the resolve, which is the single most
## important readability element in the boss fight.
static func telegraph_hex(c: CanvasItem, center: Vector2, size: float, t: float) -> void:
	var pts := Hex.corners(center, size * 0.94)
	var fade := 0.4 + 0.6 * clampf(t, 0.0, 1.0)
	c.draw_colored_polygon(pts, Color(TELEGRAPH_FILL, TELEGRAPH_FILL.a * fade))
	var closed := PackedVector2Array(pts)
	closed.append(pts[0])
	c.draw_polyline(closed, Color(TELEGRAPH_EDGE, TELEGRAPH_EDGE.a * fade), 3.0)
