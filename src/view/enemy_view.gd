class_name EnemyView
extends Node2D
## Visual for one creature.
##
## Seven creature types share one node instead of seven scenes, because what
## differs between them is a TABLE, not a structure: which [Art] body to draw,
## whether that body stays upright or rotates to its heading, whether it needs a
## separate facing marker, and how far it swells as it dies. The table is read
## from `balance.json -> enemies.<id>.view`, with [constant DEFAULT_VIEWS]
## filling in for every creature that does not care — so a new monster is a JSON
## entry plus one Art body function, exactly like a new tile is a JSON entry
## plus one glyph.
##
## Facing is owned entirely by this node, never by the body function. A
## `rotated` body (the wolf) is a side view that turns with its heading, mirrored
## on the western half so it keeps its feet down; an `upright` body is a front
## view that never turns, and the one whose facing changes what happens to you —
## the sentinel, whose shield arc is nearly immune — gets that arc as a separate
## child node that rotates on its own. That is why `state` below never carries
## "facing".
##
## The three transient sim states worth showing are all shown WITHOUT
## re-recording draw commands: a phased creature rides `modulate.a`, a shielded
## one rides a pre-drawn ring's rotation, a swelling one rides `scale`. Node
## properties are applied by the renderer for free; re-recording is not.
## Geometry still redraws at 12 Hz for the walk bob and nothing faster — in
## single-threaded wasm, re-recording twenty bodies every frame is the cost that
## actually shows up in a profile.

const SIZE := 28.0

## Redraw cadence for the walk-bob. Re-recording canvas commands is the main
## per-entity cost (single-threaded wasm), and a 12 Hz bob reads identically.
const REDRAW_INTERVAL := 1.0 / 12.0

## Alpha a phased creature holds: high enough to track it across a dark room,
## low enough that "you cannot hit this right now" is never ambiguous.
const INTANGIBLE_ALPHA := 0.35
const INTANGIBLE_SHIMMER := 0.09
## How much further the view inflates a creature that is past its swell
## fraction. It compounds with the strain the body itself draws, so the two
## together read as one creature about to come apart.
const DEFAULT_SWELL_SCALE := 1.14

## Per-type view defaults, used for every key `enemies.<id>.view` omits.
##
## `phase_alpha` is a multiplier, not a target: [method Art.void_stalker] already
## draws itself at 35 % while phased, so the view must not dim it a second time.
## Anything else that ever learns to phase gets the dimming here instead.
const DEFAULT_VIEWS := {
	"wolf": {"orientation": "rotated"},
	"stone_sentinel": {"marker": "shield"},
	"void_stalker": {"phase_alpha": 1.0},
}

## Telegraph FX shape (what the sim publishes) -> ability kind (what the Art
## bodies key their wind-up poses on). The two vocabularies are deliberately
## different: the sim names the SHAPE it wants painted on the floor, the art
## names the ABILITY the creature is winding up. This is the only place that
## has to know both.
const TELEGRAPH_ART_KIND := {
	"beam": "ranged_line",
	"slam": "telegraphed_slam",
	"rift": "phase_move",
	"tether": "aura_shield",
}

static var _view_revision := -1
static var _views: Dictionary = {}

var enemy_type := "zombie"
## What the body functions read: {"hp", "tele", "intangible"}. Never "facing" —
## see the class doc.
var _state: Dictionary = {"hp": 1.0, "tele": "", "intangible": false}
var _rotated := false
var _swell_at := 0.0
var _swell_scale := DEFAULT_SWELL_SCALE
var _phase_alpha := INTANGIBLE_ALPHA
var _bob := 0.0
var _flash := 0.0
var _redraw_accum := 0.0
var _shimmer := 0.0
var _intangible := false
var _shielded := false
var _mirror := 1.0
var _swell := 1.0
var _body := Body.new()
var _marker: Marker = null
var _shield: ShieldRing = null


class Body:
	extends Node2D
	var view: EnemyView

	func _draw() -> void:
		match view.enemy_type:
			"wolf":
				Art.wolf(self, EnemyView.SIZE, view._bob, view._state)
			"bile_spitter":
				Art.bile_spitter(self, EnemyView.SIZE, view._bob, view._state)
			"rot_bloat":
				Art.rot_bloat(self, EnemyView.SIZE, view._bob, view._state)
			"stone_sentinel":
				Art.stone_sentinel(self, EnemyView.SIZE, view._bob, view._state)
			"void_stalker":
				Art.void_stalker(self, EnemyView.SIZE, view._bob, view._state)
			"pale_shepherd":
				Art.pale_shepherd(self, EnemyView.SIZE, view._bob, view._state)
			_:
				Art.zombie(self, EnemyView.SIZE, view._bob, view._state)


## The facing cue for an upright body: its own node, so turning the creature is
## a rotation rather than a redraw of the whole silhouette.
class Marker:
	extends Node2D
	var view: EnemyView
	var kind := ""

	func _draw() -> void:
		match kind:
			"shield":
				Art.sentinel_shield(self, EnemyView.SIZE, view._state)


## Ally-shield glimmer. One pre-drawn ring; the glimmer is this node turning.
class ShieldRing:
	extends Node2D

	func _draw() -> void:
		var s := EnemyView.SIZE
		draw_arc(Vector2.ZERO, s * 1.05, 0.0, TAU, 22,
			Color(Art.SHEPHERD_ROBE, 0.5), 3.0)
		for i in 6:
			var angle := TAU * float(i) / 6.0
			draw_circle(Vector2(cos(angle), sin(angle)) * s * 1.05, 3.0,
				Color(Art.SHEPHERD_ROBE, 0.85))


static func _ensure_views() -> void:
	if _view_revision == Balance.revision():
		return
	_view_revision = Balance.revision()
	_views = {}
	for type: String in Balance.enemies():
		if type.begins_with("_"):
			continue
		var cfg: Dictionary = Balance.enemy(type)
		var merged: Dictionary = DEFAULT_VIEWS.get(type, {}).duplicate()
		# The swell threshold lives outside `view` because the sim reads it too;
		# folding it in here beats duplicating a balance number in two places.
		merged["swell_at"] = float(cfg.get("swell_hp_fraction", 0.0))
		var declared: Variant = cfg.get("view", null)
		if typeof(declared) == TYPE_DICTIONARY:
			for key: String in declared:
				merged[key] = declared[key]
		_views[type] = merged


## The resolved view table for one creature type. Public so a test can assert
## that every enemy id in the config draws with a body this view knows.
static func view_config(type: String) -> Dictionary:
	_ensure_views()
	if _views.has(type):
		return _views[type]
	return DEFAULT_VIEWS.get(type, {})


func _init(type := "zombie") -> void:
	enemy_type = type
	z_index = 4
	var cfg := view_config(type)
	_rotated = str(cfg.get("orientation", "upright")) == "rotated"
	_swell_at = float(cfg.get("swell_at", 0.0))
	_swell_scale = float(cfg.get("swell_scale", DEFAULT_SWELL_SCALE))
	_phase_alpha = float(cfg.get("phase_alpha", INTANGIBLE_ALPHA))

	_body.view = self
	var marker_kind := str(cfg.get("marker", ""))
	if marker_kind != "" and not _rotated:
		_marker = Marker.new()
		_marker.view = self
		_marker.kind = marker_kind
		# Behind the body: a cue frames the creature, it never hides it.
		_marker.z_index = -1
		add_child(_marker)
	add_child(_body)


func _process(delta: float) -> void:
	_bob = fmod(_bob + delta * 2.2, 1.0)
	if _flash > 0.0:
		_flash = maxf(_flash - delta * 4.0, 0.0)
		_body.modulate = Color(1, 1 - _flash * 0.8, 1 - _flash * 0.8)
	if _intangible or _shielded:
		_shimmer = fmod(_shimmer + delta * 3.4, TAU)
	if _intangible:
		modulate.a = _phase_alpha - INTANGIBLE_SHIMMER * (1.0 + sin(_shimmer)) * 0.5
	if _shielded and _shield != null:
		_shield.rotation += delta * 1.1
		_shield.modulate.a = 0.65 + sin(_shimmer * 0.7) * 0.25
	_redraw_accum += delta
	if _redraw_accum >= REDRAW_INTERVAL:
		_redraw_accum = 0.0
		_body.queue_redraw()


## Pull every per-tick visual state off the creature in one call. `now` is
## `sim.tick_count`, which is the clock the ally shield's expiry is measured in.
func sync(enemy: Enemy, now: int) -> void:
	set_facing(enemy.facing)
	# Bloatlings override their parent's swell threshold to 0, so the resolved
	# per-generation config is the authority, not the type's base entry.
	_swell_at = float(enemy.config().get("swell_hp_fraction", _swell_at))
	set_hp_fraction(enemy.hp_fraction())
	set_telegraph(str(enemy.telegraph.get("kind", "")))
	set_intangible(enemy.intangible)
	set_shielded(enemy.shield_flat > 0 and now <= enemy.shield_until_tick)


func set_facing(dir: int) -> void:
	var angle := Hex.dir_angle(dir)
	if _marker != null:
		_marker.rotation = angle
	if not _rotated:
		return
	_body.rotation = angle
	# Mirror when heading left-ish so a side-view body keeps its feet down.
	_mirror = -1.0 if dir in [2, 3, 4] else 1.0
	_apply_body_scale()


## Drives the swell: past its swell fraction a rot_bloat inflates toward
## bursting, which is the only warning its death burst ever gives.
func set_hp_fraction(fraction: float) -> void:
	if not is_equal_approx(fraction, float(_state["hp"])):
		_state["hp"] = fraction
	var swell := 1.0
	if _swell_at > 0.0 and fraction <= _swell_at:
		var t := 1.0 - clampf(fraction / _swell_at, 0.0, 1.0)
		swell = lerpf(1.0, _swell_scale, t)
	if is_equal_approx(swell, _swell):
		return
	_swell = swell
	_apply_body_scale()


## The wind-up pose, if any. Takes the sim's telegraph shape and hands the body
## the ability name it poses for (see [constant TELEGRAPH_ART_KIND]).
func set_telegraph(fx_kind: String) -> void:
	var art_kind := str(TELEGRAPH_ART_KIND.get(fx_kind, ""))
	if art_kind == str(_state["tele"]):
		return
	_state["tele"] = art_kind
	# A wind-up lasts exactly one tick, so it may not wait for the bob timer.
	_body.queue_redraw()
	if _marker != null:
		_marker.queue_redraw()


func set_intangible(on: bool) -> void:
	if on == _intangible:
		return
	_intangible = on
	_state["intangible"] = on
	_body.queue_redraw()
	if not on:
		modulate.a = 1.0


func set_shielded(on: bool) -> void:
	if on == _shielded:
		return
	_shielded = on
	if on and _shield == null:
		_shield = ShieldRing.new()
		_shield.z_index = -2
		add_child(_shield)
	if _shield != null:
		_shield.visible = on


func _apply_body_scale() -> void:
	_body.scale = Vector2(_swell, _swell * _mirror)


func glide_to(target: Vector2, duration: float) -> void:
	var tween := create_tween()
	tween.tween_property(self, "position", target, duration) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func hit_flash() -> void:
	_flash = 1.0
