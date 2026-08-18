class_name PlayerView
extends Node2D
## The hero on screen: chibi body (always upright) plus a held weapon that
## rotates to the current facing. Movement between hexes is tweened; the
## body gets a light walk bob while gliding.
##
## The hero also carries the game's only permanent XP display: a thin golden
## arc on the ground under his feet. It is diegetic and numberless on purpose —
## the same rule that hides HP behind the red vignette hides the XP bar behind a
## ring you read at a glance and never have to open a menu for.

const SIZE := 30.0

var _bob := 0.0
var _moving := false
var _weapon := WeaponNode.new()
var _arrow := FacingArrow.new()
var _xp_ring := XpRing.new()
var _flash := 0.0
var _xp_fraction := 0.0
var _xp_min_delta := 0.02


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


## Progress to the next level, drawn as a ring on the ground.
##
## It sits at hex radius rather than body radius so it reads as the hero's
## shadow picking up light, not as a UI element that wandered into the world,
## and it starts at twelve o'clock and runs clockwise so a glance gives you the
## fraction without a scale. Never per frame: see [method PlayerView.set_xp_fraction].
class XpRing:
	extends Node2D
	var fraction := 0.0
	var radius := WorldView.HEX_SIZE * 1.25
	var width := 3.0

	func _draw() -> void:
		# The empty track is what makes the filled part a fraction rather than
		# an arbitrary arc, so it is drawn even at zero progress.
		draw_arc(Vector2.ZERO, radius, 0.0, TAU, 30,
			Color(Art.INK.r, Art.INK.g, Art.INK.b, 0.28), width)
		if fraction <= 0.0:
			return
		var span := TAU * clampf(fraction, 0.0, 1.0)
		var start := -PI * 0.5
		var points := maxi(6, int(span * 8.0))
		draw_arc(Vector2.ZERO, radius, start, start + span, points,
			Color(Art.GOLD_GLOW.r, Art.GOLD_GLOW.g, Art.GOLD_GLOW.b, 0.35),
			width + 4.0)
		draw_arc(Vector2.ZERO, radius, start, start + span, points, Art.GOLD, width)


func _init() -> void:
	z_index = 5
	# Under everything the hero owns, including the facing arrow at -1.
	_xp_ring.z_index = -2
	var ui := Balance.ui()
	_xp_ring.radius = WorldView.HEX_SIZE * float(ui.get("xp_ring_radius_factor", 1.25))
	_xp_ring.width = float(ui.get("xp_ring_width", 3))
	_xp_min_delta = maxf(0.0, float(ui.get("xp_ring_min_delta", 0.02)))
	add_child(_xp_ring)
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


## Progress toward the next level, 0..1.
##
## Gated on `ui.xp_ring_min_delta`: a single zombie is well under a percent of a
## mid-level bar, and re-recording the ring for a change nobody can see is
## exactly the per-frame cost this view layer exists to avoid. The gate is
## bypassed at the ends of the bar, because "full" and "just reset" are the two
## readings the player actually acts on.
func set_xp_fraction(fraction: float) -> void:
	var f := clampf(fraction, 0.0, 1.0)
	if f == _xp_fraction:
		return
	if absf(f - _xp_fraction) < _xp_min_delta and f > 0.0 and f < 1.0:
		return
	_xp_fraction = f
	_xp_ring.fraction = f
	_xp_ring.queue_redraw()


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
