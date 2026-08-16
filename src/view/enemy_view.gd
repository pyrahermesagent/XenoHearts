class_name EnemyView
extends Node2D
## Visual for one enemy. Zombies stay upright (chibi front view); wolves are
## side-view silhouettes rotated to their heading (mirrored on the western
## half so they never walk upside-down).

const SIZE := 28.0

## Redraw cadence for the walk-bob. Re-recording canvas commands is the main
## per-entity cost (single-threaded wasm), and a 12 Hz bob reads identically.
const REDRAW_INTERVAL := 1.0 / 12.0

var enemy_type := "zombie"
var _bob := 0.0
var _flash := 0.0
var _redraw_accum := 0.0
var _body := Body.new()


class Body:
	extends Node2D
	var view: EnemyView

	func _draw() -> void:
		match view.enemy_type:
			"wolf":
				Art.wolf(self, EnemyView.SIZE, view._bob)
			_:
				Art.zombie(self, EnemyView.SIZE, view._bob)


func _init(type := "zombie") -> void:
	enemy_type = type
	z_index = 4
	_body.view = self
	add_child(_body)


func _process(delta: float) -> void:
	_bob = fmod(_bob + delta * 2.2, 1.0)
	if _flash > 0.0:
		_flash = maxf(_flash - delta * 4.0, 0.0)
		_body.modulate = Color(1, 1 - _flash * 0.8, 1 - _flash * 0.8)
	_redraw_accum += delta
	if _redraw_accum >= REDRAW_INTERVAL:
		_redraw_accum = 0.0
		_body.queue_redraw()


func set_facing(dir: int) -> void:
	if enemy_type != "wolf":
		return
	_body.rotation = Hex.dir_angle(dir)
	# Mirror when heading left-ish so the wolf keeps its feet down.
	_body.scale.y = -1.0 if dir in [2, 3, 4] else 1.0


func glide_to(target: Vector2, duration: float) -> void:
	var tween := create_tween()
	tween.tween_property(self, "position", target, duration) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func hit_flash() -> void:
	_flash = 1.0
