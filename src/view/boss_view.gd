class_name BossView
extends Node2D
## The Dread Heart's seven-hex body, drawn in exactly TWO canvas items.
##
## Canvas commands are re-executed by the renderer every frame, so the cost that
## matters is "how many canvas items, re-recorded how often" — not how much
## geometry each one holds (DESIGN_DECISIONS.md, world_view.gd, enemy_view.gd all
## turn on the same fact). A seven-hex creature could easily have been seven
## nodes that reposition every rotation; instead it is:
##
##   BossView (positioned on the core hex)
##   |-- _ring   rotation = Hex.dir_angle(facing), tweened over ROTATE_SECONDS
##   |             one _draw() emitting all six limbs / sockets in LOCAL space
##   `-- _core   rotation always 0, one _draw() for the heart
##
## The trick that makes it work: on a pointy-top grid `Hex.to_pixel(DIRS[i])` has
## the same magnitude for every i and sits at exactly 60 degrees times i. So
## drawing limb `slot` at `to_pixel(DIRS[slot])` and rotating the whole ring by
## `dir_angle(facing)` lands every limb precisely on its world hex — no per-limb
## repositioning, and the 60-degree tween IS the grind animation. The core is a
## separate unrotated node because a face should not spin.
##
## This view READS [Boss] and nothing else: no tick loop, no sim mutation. The
## encounter tells it what changed through the four setters below, which is why
## it can be created, destroyed and recreated on a whim (a fight reset) without
## the sim noticing.

## Redraw cadence for the heartbeat, matching EnemyView so entity redraws stay
## on one budget. The ring redraws only when the body actually changes.
const REDRAW_INTERVAL := 1.0 / 12.0
## Seconds one 60-degree rotation takes. Long enough to read as a telegraph,
## short enough to finish inside the tick that announced it.
const ROTATE_SECONDS := 0.35
## Heartbeats per second. Slow: the boss breathing should feel like weight, not
## like an idle animation.
const PULSE_HZ := 0.55
## Hit flashes fade in ~0.3 s — one flash per hit, never a strobe.
const FLASH_DECAY := 3.4

var boss: Boss

var _ring := Ring.new()
var _core := Core.new()
var _phase := 1
var _pulse := 0.0
var _redraw_accum := 0.0
var _facing := -1
var _rotate_tween: Tween = null
## Flash strength per body slot, with the core last: [0..5] limbs, [6] core.
var _flash := PackedFloat32Array()


## The six limbs, in body-slot space. Rotating this node aims all of them.
class Ring:
	extends Node2D
	var view: BossView

	func _draw() -> void:
		var boss := view.boss
		if boss == null:
			return
		var size := WorldView.HEX_SIZE
		var limb_max := maxi(1, boss.limb_hp_max)
		for slot in Boss.SLOT_COUNT:
			# Local hex centre of this slot; the node's rotation carries it to
			# the world hex the sim thinks the limb occupies.
			draw_set_transform(Hex.to_pixel(Hex.DIRS[slot], size), Hex.dir_angle(slot),
				Vector2.ONE)
			if boss.limb_hp[slot] > 0:
				Art.boss_limb(self, size, float(boss.limb_hp[slot]) / float(limb_max), slot)
			else:
				# A socket is a door, and it has to look like one from across
				# the arena: this is the only hex where the core can be hurt.
				Art.boss_socket(self, size)
			var flash := view.flash_of(slot)
			if flash > 0.0:
				draw_circle(Vector2.ZERO, size * 0.5, Color(1, 1, 1, 0.5 * flash))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## The heart, upright at the core hex.
class Core:
	extends Node2D
	var view: BossView

	func _draw() -> void:
		if view.boss == null:
			return
		var size := WorldView.HEX_SIZE
		Art.boss_core(self, size, view._phase, view._pulse)
		var flash := view.flash_of(Boss.SLOT_CORE)
		if flash > 0.0:
			draw_circle(Vector2.ZERO, size * 0.86, Color(1, 1, 1, 0.5 * flash))


func _init() -> void:
	# Above enemies (4) so the body is never buried under an add it summoned.
	z_index = 5
	_flash.resize(Boss.SLOT_COUNT + 1)
	_ring.view = self
	_core.view = self
	add_child(_ring)
	add_child(_core)


## Binds the view to a boss and snaps to its current pose. Called before the
## node is in the tree, so the facing is set outright rather than tweened.
func setup(boss_: Boss) -> void:
	boss = boss_
	_phase = boss_.phase
	_facing = boss_.facing
	_ring.rotation = Hex.dir_angle(boss_.facing)
	refresh_body()


## Limb HP changed, a limb died or regrew, or a phase reset restored all six.
func refresh_body() -> void:
	_ring.queue_redraw()
	_core.queue_redraw()


## Turns the body. Idempotent: the encounter re-asserts the facing every tick,
## and re-tweening an unchanged angle would stall the rotation forever.
func set_facing(facing: int) -> void:
	if facing == _facing:
		return
	_facing = facing
	var delta := wrapf(Hex.dir_angle(facing) - _ring.rotation, -PI, PI)
	if not is_inside_tree():
		_ring.rotation += delta
		return
	if _rotate_tween != null and _rotate_tween.is_valid():
		_rotate_tween.kill()
	# Always the short way round: a body that spins 300 degrees to turn 60 reads
	# as a glitch, and the turn is a telegraph the player has to trust.
	_rotate_tween = create_tween()
	_rotate_tween.tween_property(_ring, "rotation", _ring.rotation + delta, ROTATE_SECONDS) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## Phase 1..3. Each phase opens another eye on the core, which is the only
## progress readout the fight gives that the player can check without looking
## away from their own hex.
func set_phase(phase: int) -> void:
	if phase == _phase:
		return
	_phase = phase
	_core.queue_redraw()


## Flashes one body slot white; [constant Boss.SLOT_CORE] flashes the heart.
func hit_flash(slot: int) -> void:
	_flash[_flash_index(slot)] = 1.0
	if slot == Boss.SLOT_CORE:
		_core.queue_redraw()
	else:
		_ring.queue_redraw()


## Current flash strength of a slot, 0 when it is not lit. Read by both child
## canvases; they cannot reach each other, only their view.
func flash_of(slot: int) -> float:
	return _flash[_flash_index(slot)]


static func _flash_index(slot: int) -> int:
	# The core rides in the last cell, so one array covers all seven segments.
	return Boss.SLOT_COUNT if slot < 0 or slot >= Boss.SLOT_COUNT else slot


func _process(delta: float) -> void:
	_pulse = fmod(_pulse + delta * PULSE_HZ, 1.0)
	var flashing := false
	for i in _flash.size():
		if _flash[i] > 0.0:
			_flash[i] = maxf(_flash[i] - delta * FLASH_DECAY, 0.0)
			flashing = true
	_redraw_accum += delta
	if _redraw_accum < REDRAW_INTERVAL:
		return
	_redraw_accum = 0.0
	# The heartbeat animates on its own; the ring is re-recorded only while a
	# flash is fading or when the body actually changed. Six limbs of geometry
	# re-recorded every frame would cost more than the rest of the fight.
	_core.queue_redraw()
	if flashing:
		_ring.queue_redraw()
