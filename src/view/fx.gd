class_name Fx
## Small, self-freeing effect nodes: attack slashes, death poofs, floating
## pickup text, telegraphs, and the progression fanfare. All fire-and-forget:
## add one to the scene and it cleans itself up.
##
## Two budget rules hold everywhere in this file, because a dungeon floor can
## have a dozen of these alive at once inside a single-threaded wasm frame:
##
## 1. GEOMETRY REDRAWS AT [constant REDRAW_HZ], never per frame. The view layer
##    already runs on a 12 Hz redraw discipline (see world_view.gd) and an
##    effect is not more important than the terrain.
## 2. ANYTHING THAT MUST LOOK SMOOTH RIDES A NODE PROPERTY. `position`,
##    `scale` and `modulate` are applied by the renderer without re-recording
##    a single draw command, so a flying mote or a brightening warning costs
##    nothing between redraws.

## Shared redraw gate for animated effects (see the class docs).
const REDRAW_HZ := 12.0


## White slash arc flashed over the attacked hexes.
class Slash:
	extends Node2D
	var tiles: Array = []
	var _life := 1.0

	func _init(tile_positions: Array) -> void:
		tiles = tile_positions
		z_index = 8

	func _process(delta: float) -> void:
		_life -= delta * 5.0
		if _life <= 0.0:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		for tile: Vector2i in tiles:
			var center := Hex.to_pixel(tile, WorldView.HEX_SIZE)
			var alpha := _life * 0.85
			draw_arc(center, WorldView.HEX_SIZE * (0.62 - _life * 0.2), -2.4, 0.6, 10,
				Color(1, 1, 1, alpha), 5.0)
			draw_arc(center, WorldView.HEX_SIZE * (0.4 - _life * 0.12), -2.0, 0.2, 8,
				Color(1, 1, 1, alpha * 0.6), 3.0)


## Expanding smoke ring for deaths/despawns.
class Poof:
	extends Node2D
	var color := Color(0.9, 0.9, 0.95)
	var _life := 1.0

	func _init(at: Vector2, color_ := Color(0.9, 0.9, 0.95)) -> void:
		position = at
		color = color_
		z_index = 8

	func _process(delta: float) -> void:
		_life -= delta * 3.2
		if _life <= 0.0:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var t := 1.0 - _life
		for i in 6:
			var angle := TAU * i / 6.0 + 0.4
			var at := Vector2(cos(angle), sin(angle)) * (10.0 + t * 26.0)
			draw_circle(at, 7.0 * _life + 2.0, Color(color.r, color.g, color.b, _life * 0.8))


## Floating "+1 Wood" style text above the player.
class FloatText:
	extends Node2D
	var text := ""
	var color := Color.WHITE
	var _life := 1.0
	var _font: Font

	func _init(at: Vector2, text_: String, color_ := Color.WHITE) -> void:
		position = at
		text = text_
		color = color_
		z_index = 20
		_font = ThemeDB.fallback_font

	func _process(delta: float) -> void:
		_life -= delta * 0.85
		position.y -= delta * 34.0
		if _life <= 0.0:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var alpha := clampf(_life * 2.0, 0.0, 1.0)
		var text_size := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, 17)
		var at := Vector2(-text_size.x / 2.0, 0)
		# Ink outline behind the text keeps it readable on any terrain.
		for offset: Vector2 in [Vector2(-1.5, 0), Vector2(1.5, 0), Vector2(0, -1.5), Vector2(0, 1.5)]:
			draw_string(_font, at + offset, text, HORIZONTAL_ALIGNMENT_CENTER, -1, 17,
				Color(Art.INK.r, Art.INK.g, Art.INK.b, alpha))
		draw_string(_font, at, text, HORIZONTAL_ALIGNMENT_CENTER, -1, 17,
			Color(color.r, color.g, color.b, alpha))


## Brief purple burst when a darkness crystal shatters.
class CrystalBurst:
	extends Node2D
	var _life := 1.0

	func _init(at: Vector2) -> void:
		position = at
		z_index = 9

	func _process(delta: float) -> void:
		_life -= delta * 1.6
		if _life <= 0.0:
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var t := 1.0 - _life
		draw_circle(Vector2.ZERO, 14.0 + t * 90.0, Color(0.6, 0.35, 1.0, _life * 0.3))
		for i in 8:
			var angle := TAU * i / 8.0
			var dir := Vector2(cos(angle), sin(angle))
			var shard := dir * (16.0 + t * 70.0)
			var s := 8.0 * _life + 2.0
			draw_colored_polygon(PackedVector2Array([
				shard + dir * s, shard + dir.orthogonal() * s * 0.5, shard - dir * s * 0.6,
				shard - dir.orthogonal() * s * 0.5,
			]), Color(0.66, 0.42, 1.0, _life))


## One tick of warning paint on a set of world hexes.
##
## This is the readability spine of the whole expansion. Every attack big enough
## to matter — an ogre-sized enemy slam, a spitter's beam, a stalker's ambush
## mark, a shepherd's tethers, all five boss shapes, the arena vents and the
## rotation crush — is announced by exactly this node, one full tick before it
## lands. Three properties make that promise legible:
##
## 1. TWO-TONE OUTLINE. An ink stroke *inside* a bright stroke survives both
##    pale grass and near-black dungeon stone, so the warning can never sink
##    into the floor it is painted on. A single-colour outline always loses on
##    one of the two.
## 2. THE FILL IS A CLOCK, NOT A FADE. The inner hex grows out of the centre and
##    touches the rim exactly when the attack resolves. A fade-out says "this is
##    over"; a fill says "this is coming", and the player reads the remaining
##    time as a distance rather than as a brightness.
## 3. KIND-SPECIFIC DECORATION. Slams converge, beams point, rifts crack, vents
##    rise, novas expand from the centre, rotations sweep. Shape carries the
##    meaning so the colour is free to stay "danger".
##
## Points may be given as pixel centres (what main.gd passes) or as world hexes;
## both are accepted, because a telegraph payload is a hex list everywhere in
## the sim and a pixel list everywhere in the view.
class Telegraph:
	extends Node2D
	var kind := "slam"
	var points := PackedVector2Array()
	var _span := 0.7
	var _elapsed := 0.0
	var _redraw_accum := 1.0
	var _fill: Color
	var _edge: Color
	var _centroid := Vector2.ZERO
	## Lane direction, for the kinds that point somewhere (beam, vent, rotate).
	var _lane := Vector2.RIGHT

	func _init(points_: Array, kind_ := "slam", seconds := -1.0) -> void:
		kind = Fx.telegraph_kind(kind_)
		points = Fx.pixel_points(points_)
		_span = seconds if seconds > 0.0 else Balance.tick_seconds()
		var palette := Fx.telegraph_palette(kind)
		_fill = palette["fill"]
		_edge = palette["edge"]
		for point in points:
			_centroid += point
		if points.size() > 0:
			_centroid /= float(points.size())
		if points.size() > 1:
			var lane := points[points.size() - 1] - points[0]
			if lane.length_squared() > 1.0:
				_lane = lane.normalized()
		# Under the entities: a warning must never hide the thing warning you.
		z_index = -1

	func _process(delta: float) -> void:
		_elapsed += delta
		if _elapsed >= _span:
			queue_free()
			return
		var t := _elapsed / _span
		# The brightness ramp rides `modulate` so it stays perfectly smooth at
		# zero draw cost, leaving the geometry on the 12 Hz budget. The last
		# 18% of the tick blows past white — that is the "NOW" frame.
		var flash := smoothstep(0.82, 1.0, t) * 0.7
		modulate = Color(1.0 + flash, 1.0 + flash, 1.0 + flash, 0.55 + 0.45 * t)
		_redraw_accum += delta
		if _redraw_accum < 1.0 / Fx.REDRAW_HZ:
			return
		_redraw_accum = 0.0
		queue_redraw()

	func _draw() -> void:
		if points.is_empty():
			return
		var t := clampf(_elapsed / _span, 0.0, 1.0)
		var size := WorldView.HEX_SIZE
		var ink := Color(Art.INK.r, Art.INK.g, Art.INK.b, 0.6)
		for point in points:
			var corners := Hex.corners(point, size * 0.94)
			draw_colored_polygon(_grown(corners, point, 0.14 + 0.86 * t), _fill)
			_ring(corners, ink, 5.0)
			_ring(corners, _edge, 2.0)
			_decorate(point, size, t)
		if kind == "nova":
			# One shared shockwave through the whole painted ring reads as a
			# single expanding event instead of twelve unrelated hexes.
			draw_arc(_centroid, _centroid.distance_to(points[0]) * (0.25 + 0.75 * t),
				0.0, TAU, 28, Color(_edge.r, _edge.g, _edge.b, 0.7), 4.0)

	## Per-hex flourish. Kept to at most three commands: this runs once per
	## painted hex and a pulse_nova paints twelve of them.
	func _decorate(at: Vector2, size: float, t: float) -> void:
		match kind:
			"beam":
				var half := _lane * size * 0.85
				draw_line(at - half, at + half, _edge, 4.0)
				var head := at + half
				draw_colored_polygon(PackedVector2Array([
					head + _lane * size * 0.22,
					head + _lane.orthogonal() * size * 0.18,
					head - _lane.orthogonal() * size * 0.18,
				]), _edge)
			"rift":
				# A fissure, drawn from the hex's own position so neighbouring
				# hexes never crack identically.
				var seed_x := sin(at.x * 0.031 + at.y * 0.017)
				draw_polyline(PackedVector2Array([
					at + Vector2(-size * 0.7, size * 0.2 * seed_x),
					at + Vector2(-size * 0.2, -size * 0.34),
					at + Vector2(size * 0.22, size * 0.3),
					at + Vector2(size * 0.72, -size * 0.18 * seed_x),
				]), _edge, 3.0)
			"vent":
				# Three spikes rising out of the floor as the tick runs out.
				for i in 3:
					var x := at.x + (float(i) - 1.0) * size * 0.44
					var top := at.y - size * (0.18 + 0.5 * t)
					draw_colored_polygon(PackedVector2Array([
						Vector2(x, top),
						Vector2(x - size * 0.15, at.y + size * 0.32),
						Vector2(x + size * 0.15, at.y + size * 0.32),
					]), _edge)
			"rotate":
				# A sweep arrow: the body is about to turn INTO this hex.
				var base := (at - _centroid).angle()
				draw_arc(at, size * 0.5, base - 1.1, base + 1.1, 10, _edge, 3.5)
				var tip_angle := base + 1.1
				var tip := at + Vector2(cos(tip_angle), sin(tip_angle)) * size * 0.5
				var tangent := Vector2(-sin(tip_angle), cos(tip_angle))
				draw_colored_polygon(PackedVector2Array([
					tip + tangent * size * 0.24,
					tip + tangent.orthogonal() * size * 0.16,
					tip - tangent.orthogonal() * size * 0.16,
				]), _edge)
			"tether":
				draw_line(_centroid, at, Color(_edge.r, _edge.g, _edge.b, 0.55), 2.5)
				draw_arc(at, size * 0.36, 0.0, TAU, 12, _edge, 2.5)
			"nova":
				pass  # the shared shockwave in _draw carries this one
			_:
				# slam: a ring collapsing onto the hex, arriving as it resolves.
				draw_arc(at, size * (0.95 - 0.55 * t), 0.0, TAU, 14, _edge, 3.5)

	func _ring(corners: PackedVector2Array, color: Color, width: float) -> void:
		var loop := PackedVector2Array()
		loop.resize(7)
		for i in 6:
			loop[i] = corners[i]
		loop[6] = corners[0]
		draw_polyline(loop, color, width)

	func _grown(corners: PackedVector2Array, center: Vector2, factor: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		out.resize(6)
		for i in 6:
			out[i] = center + (corners[i] - center) * factor
		return out


## Pale threads from a shepherd to every creature it is shielding.
##
## Separate from a [Telegraph] on purpose: a tether is not a warning, it is an
## explanation. It says "that one is why this one will not die", which is the
## whole counterplay against an aura_shield escort, and it must therefore look
## calm — thin, cool, low-contrast — so it never competes with a red warning
## painted in the same frame.
class Tether:
	extends Node2D
	var _from := Vector2.ZERO
	var _to := PackedVector2Array()
	var _span := 0.7
	var _elapsed := 0.0
	var _redraw_accum := 1.0

	func _init(from: Vector2, targets: Array, seconds := -1.0) -> void:
		_from = from
		_to = Fx.pixel_points(targets)
		_span = seconds if seconds > 0.0 else Balance.tick_seconds()
		z_index = -1

	func _process(delta: float) -> void:
		_elapsed += delta
		if _elapsed >= _span:
			queue_free()
			return
		# Threads breathe rather than fade: the shield is still up.
		modulate.a = 0.55 + 0.25 * sin(_elapsed * 7.0)
		_redraw_accum += delta
		if _redraw_accum < 1.0 / Fx.REDRAW_HZ:
			return
		_redraw_accum = 0.0
		queue_redraw()

	func _draw() -> void:
		var pale := Color(0.86, 0.91, 1.0, 0.85)
		for point in _to:
			var mid := (_from + point) * 0.5
			# A slight sag makes the thread read as a thread and not as a beam.
			mid += (point - _from).orthogonal().normalized() * 7.0
			draw_polyline(PackedVector2Array([_from, mid, point]), pale, 2.0)
			draw_circle(point, 4.0, pale)
		draw_circle(_from, 6.0, pale)


## The rot-bloat / ash-bomb explosion: one hard ring plus debris.
##
## The radius is given in HEXES because that is what the sim knows, and the ring
## must land exactly on the outermost hex it damaged — an explosion that looks
## bigger than its blast is a lie the player pays for.
class Burst:
	extends Node2D
	var fx_name := "ash"
	var _radius_px := 0.0
	var _span := 0.45
	var _elapsed := 0.0
	var _redraw_accum := 1.0
	var _core: Color
	var _rim: Color

	func _init(at: Vector2, radius_hexes: int, fx_name_ := "ash") -> void:
		position = at
		fx_name = fx_name_
		# Adjacent hex centres sit SQRT3 * size apart on a pointy-top grid.
		_radius_px = maxi(1, radius_hexes) * WorldView.HEX_SIZE * Hex.SQRT3
		var palette := Fx.burst_palette(fx_name_)
		_core = palette["core"]
		_rim = palette["rim"]
		z_index = 9

	func _process(delta: float) -> void:
		_elapsed += delta
		if _elapsed >= _span:
			queue_free()
			return
		_redraw_accum += delta
		if _redraw_accum < 1.0 / Fx.REDRAW_HZ:
			return
		_redraw_accum = 0.0
		queue_redraw()

	func _draw() -> void:
		var t := clampf(_elapsed / _span, 0.0, 1.0)
		var fade := 1.0 - t
		draw_circle(Vector2.ZERO, _radius_px * t,
			Color(_core.r, _core.g, _core.b, fade * 0.28))
		draw_arc(Vector2.ZERO, _radius_px * t, 0.0, TAU, 32,
			Color(_rim.r, _rim.g, _rim.b, fade), 5.0)
		for i in 8:
			var angle := TAU * i / 8.0 + 0.3
			var at := Vector2(cos(angle), sin(angle)) * _radius_px * (0.35 + 0.7 * t)
			draw_circle(at, 6.0 * fade + 2.0, Color(_core.r, _core.g, _core.b, fade * 0.9))


## Level-up fanfare at the hero: a warm burst and a ring rising off the ground.
##
## Deliberately short and non-blocking. The real notification is the full heal
## clearing the red vignette and the golden dot appearing on the pause button;
## this only has to say "that mattered" without holding a single tick.
class LevelUp:
	extends Node2D
	var _span := 0.9
	var _elapsed := 0.0
	var _redraw_accum := 1.0

	func _init(at := Vector2.ZERO, seconds := -1.0) -> void:
		position = at
		_span = seconds if seconds > 0.0 else float(Balance.ui().get("level_up_fx_seconds", 0.9))
		z_index = 9

	func _process(delta: float) -> void:
		_elapsed += delta
		if _elapsed >= _span:
			queue_free()
			return
		_redraw_accum += delta
		if _redraw_accum < 1.0 / Fx.REDRAW_HZ:
			return
		_redraw_accum = 0.0
		queue_redraw()

	func _draw() -> void:
		var t := clampf(_elapsed / _span, 0.0, 1.0)
		var fade := 1.0 - t
		var size := WorldView.HEX_SIZE
		var gold := Color(0.98, 0.82, 0.36)
		# Two rings leaving the ground, the second chasing the first.
		draw_arc(Vector2(0, -t * size * 1.5), size * (0.45 + t * 1.05), 0.0, TAU, 24,
			Color(gold.r, gold.g, gold.b, fade * 0.85), 5.0)
		draw_arc(Vector2(0, -t * size * 0.8), size * (0.3 + t * 0.7), 0.0, TAU, 20,
			Color(1, 1, 1, fade * 0.5), 3.0)
		for i in 12:
			var angle := TAU * i / 12.0 + t
			var reach := size * (0.3 + t * 1.15)
			var at := Vector2(cos(angle) * reach, sin(angle) * reach * 0.55 - t * size * 1.2)
			draw_circle(at, 5.0 * fade + 1.5, Color(gold.r, gold.g, gold.b, fade))


## A single XP mote flying from where the XP was earned to the hero.
##
## Never a number: the mote landing IS the award, and the arc under the hero is
## where it accumulates. `follow` keeps the mote honest while the hero glides —
## the target must share a parent with the mote (both live on the entity layer).
##
## Nothing here redraws: the shape is recorded once and only `position`, `scale`
## and `modulate` move, so a full flight costs one draw call total.
class XpMote:
	extends Node2D
	var _from := Vector2.ZERO
	var _to := Vector2.ZERO
	var _follow: Node2D
	var _span := 0.35
	var _elapsed := 0.0
	var _lift := 0.0

	func _init(from: Vector2, to: Vector2, follow: Node2D = null, seconds := -1.0) -> void:
		_from = from
		_to = to
		_follow = follow
		_span = seconds if seconds > 0.0 else float(Balance.ui().get("xp_mote_seconds", 0.35))
		# The hop height is derived from the flight so a long throw arcs more.
		_lift = clampf(from.distance_to(to) * 0.18, 12.0, 54.0)
		position = from
		z_index = 12

	func _process(delta: float) -> void:
		_elapsed += delta
		var t := clampf(_elapsed / _span, 0.0, 1.0)
		if is_instance_valid(_follow):
			_to = _follow.position
		# Ease-in: the mote hesitates, then snaps home, which reads as being
		# *collected* rather than merely travelling.
		var eased := t * t * (3.0 - 2.0 * t)
		position = _from.lerp(_to, eased) - Vector2(0, sin(t * PI) * _lift)
		scale = Vector2.ONE * (1.0 - 0.45 * t)
		modulate.a = 1.0 - smoothstep(0.7, 1.0, t)
		if t >= 1.0:
			queue_free()

	func _draw() -> void:
		var gold := Color(0.98, 0.84, 0.38)
		draw_circle(Vector2.ZERO, 9.0, Color(gold.r, gold.g, gold.b, 0.28))
		draw_colored_polygon(PackedVector2Array([
			Vector2(0, -6), Vector2(4.5, 0), Vector2(0, 6), Vector2(-4.5, 0),
		]), gold)
		draw_polyline(PackedVector2Array([
			Vector2(0, -6), Vector2(4.5, 0), Vector2(0, 6), Vector2(-4.5, 0), Vector2(0, -6),
		]), Art.INK, 1.5)


# --- Shared helpers ----------------------------------------------------------

## Accepts a hex list or a pixel list and always returns pixels. The sim speaks
## in [Vector2i] hexes and the view speaks in [Vector2] pixels; effects sit on
## the seam and refusing one of the two only ever produces silent bugs.
static func pixel_points(items: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(items.size())
	for i in items.size():
		var item: Variant = items[i]
		if typeof(item) == TYPE_VECTOR2:
			out[i] = item
		else:
			out[i] = Hex.to_pixel(item, WorldView.HEX_SIZE)
	return out


## Maps every attack id in the game onto one of the seven telegraph LOOKS.
## Ids are owned by balance.json (boss attacks, enemy ability patterns); looks
## are owned by this file, so a new attack gets a sensible warning for free and
## a designer never has to touch the view to add one.
static func telegraph_kind(id: String) -> String:
	match id:
		"beam", "ranged_line", "charge", "line1", "line2", "line3", "line4", "bolt4":
			return "beam"
		"rift", "ambush_mark", "strike", "brood":
			return "rift"
		"tether", "aura_shield":
			return "tether"
		"rotate":
			return "rotate"
		"vent":
			return "vent"
		"nova", "pulse_nova", "death_burst", "ring2":
			return "nova"
		_:
			return "slam"


## Fill and edge colours per telegraph look. The fill is always translucent
## (terrain must stay identifiable underneath a warning) and the edge is always
## near-opaque (the warning must stay findable at a glance).
static func telegraph_palette(kind: String) -> Dictionary:
	match kind:
		"beam":
			return {"fill": Color(1.0, 0.5, 0.18, 0.28), "edge": Color(1.0, 0.72, 0.34, 0.92)}
		"rift":
			return {"fill": Color(0.68, 0.26, 0.95, 0.28), "edge": Color(0.85, 0.55, 1.0, 0.92)}
		"tether":
			return {"fill": Color(0.78, 0.86, 0.98, 0.16), "edge": Color(0.92, 0.96, 1.0, 0.8)}
		"rotate":
			return {"fill": Color(0.9, 0.76, 0.4, 0.24), "edge": Color(1.0, 0.88, 0.52, 0.9)}
		"vent":
			return {"fill": Color(1.0, 0.64, 0.2, 0.26), "edge": Color(1.0, 0.84, 0.42, 0.9)}
		"nova":
			return {"fill": Color(1.0, 0.88, 0.84, 0.28), "edge": Color(1.0, 0.97, 0.92, 0.95)}
		_:
			return {"fill": Art.TELEGRAPH_FILL, "edge": Art.TELEGRAPH_EDGE}


## Debris colours per explosion fx name (`balance.json` supplies the names).
static func burst_palette(fx_name: String) -> Dictionary:
	match fx_name:
		"rot":
			return {"core": Color(0.65, 0.78, 0.28), "rim": Color(0.79, 0.95, 0.29)}
		"dust":
			return {"core": Color(0.78, 0.74, 0.64), "rim": Color(0.92, 0.89, 0.8)}
		"void":
			return {"core": Color(0.42, 0.24, 0.72), "rim": Color(0.69, 0.42, 0.96)}
		_:
			return {"core": Color(0.36, 0.33, 0.34), "rim": Color(1.0, 0.68, 0.3)}
