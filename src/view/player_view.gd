class_name PlayerView
extends Node2D
## The hero on screen: chibi body (always upright) plus a held weapon that
## rotates to the current facing. Movement between hexes is tweened; the
## body gets a light walk bob while gliding.

const SIZE := 30.0

var _bob := 0.0
var _moving := false
var _weapon := WeaponNode.new()
var _arrow := FacingArrow.new()
var _flash := 0.0


class WeaponNode:
	extends Node2D
	var weapon_id := ""

	func _draw() -> void:
		Art.held_weapon(self, weapon_id, PlayerView.SIZE)


class FacingArrow:
	extends Node2D

	func _draw() -> void:
		var s := PlayerView.SIZE
		draw_colored_polygon(PackedVector2Array([
			Vector2(s * 1.05, 0), Vector2(s * 0.78, -s * 0.18), Vector2(s * 0.78, s * 0.18),
		]), Color(1, 1, 1, 0.5))


func _init() -> void:
	z_index = 5
	_arrow.z_index = -1
	add_child(_arrow)
	_weapon.position = Vector2(SIZE * 0.28, SIZE * 0.3)
	add_child(_weapon)


const REDRAW_INTERVAL := 1.0 / 12.0
var _redraw_accum := 0.0
var _settled := false


func _process(delta: float) -> void:
	if _moving:
		_bob = fmod(_bob + delta * 2.6, 1.0)
		_settled = false
	else:
		_bob = lerpf(_bob, 0.0, minf(delta * 10.0, 1.0))
	if _flash > 0.0:
		_flash = maxf(_flash - delta * 3.0, 0.0)
		modulate = Color(1, 1 - _flash, 1 - _flash)
		_settled = false
	# Once fully idle there is nothing new to draw — stop re-recording.
	if _settled:
		return
	_redraw_accum += delta
	if _redraw_accum >= REDRAW_INTERVAL:
		_redraw_accum = 0.0
		queue_redraw()
		if not _moving and _bob < 0.005 and _flash <= 0.0:
			_settled = true


func _draw() -> void:
	Art.hero(self, SIZE, _bob)


func set_facing(dir: int) -> void:
	var angle := Hex.dir_angle(dir)
	_weapon.rotation = angle
	_arrow.rotation = angle


func set_weapon(weapon_id: String) -> void:
	_weapon.weapon_id = weapon_id
	_weapon.queue_redraw()


func glide_to(target: Vector2, duration: float) -> void:
	_moving = true
	var tween := create_tween()
	tween.tween_property(self, "position", target, duration) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_callback(func() -> void: _moving = false)


## Short bump animation toward a blocked/interacted tile.
func bump_toward(target: Vector2, duration: float) -> void:
	var start := position
	var tween := create_tween()
	tween.tween_property(self, "position", start.lerp(target, 0.22), duration * 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "position", start, duration * 0.6) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


func swing() -> void:
	var base := _weapon.rotation
	var tween := create_tween()
	tween.tween_property(_weapon, "rotation", base - 0.7, 0.06)
	tween.tween_property(_weapon, "rotation", base + 0.5, 0.12)
	tween.tween_property(_weapon, "rotation", base, 0.1)


func hurt_flash() -> void:
	_flash = 1.0
