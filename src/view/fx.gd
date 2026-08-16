class_name Fx
## Small, self-freeing effect nodes: attack slashes, death poofs, floating
## pickup text. All fire-and-forget: add to the scene and they clean up.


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
