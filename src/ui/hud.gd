class_name Hud
extends CanvasLayer
## In-game HUD: the game's only three controls (rotate left, rotate right,
## pause) and everything the player is TOLD without being asked to press
## anything.
##
## The expansion adds a lot to this screen and not one input. The gloom veil,
## the crystal compass, the boss bar, the talent dot and the supply pips are all
## read, never touched — the fourth button this game will never have. Anything
## that needs a decision lives inside the pause menu, where the clock is stopped.
##
## HP is never shown as a number or a bar. The red vignette closing in IS the
## health display, and that rule holds for the whole expansion. It is a rule
## about the PLAYER: the boss gets a bar, because a seven-hex creature with
## three phases and six independently destructible limbs is simply unreadable
## without one, and "learn it by dying" is not a difficulty, it is a bug.
##
## Redraw discipline matches the view layer: nothing here repaints per frame.
## The two things that must look continuous — the veil crossfade and the two
## pulses — ride a shader uniform and `modulate`, which the renderer applies
## without re-recording a single draw command.

signal rotate_left_pressed
signal rotate_right_pressed
signal pause_pressed

## Tier value meaning "just outside the rim": the purely visual penumbra halo,
## which wears the rim's veil at `ui.veil.penumbra_alpha_scale`. Any other
## negative tier is daylight and lifts the veil completely.
const TIER_PENUMBRA := -2

const BUTTON_SIZE := 84.0
## Toast stack top edge, and where it moves to while a boss bar is on screen.
const TOAST_TOP_Y := 18.0
const TOAST_BOSS_Y := 96.0

const VIGNETTE_SHADER := "
shader_type canvas_item;
uniform float intensity : hint_range(0.0, 1.0) = 0.0;
uniform float flash : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float d = distance(UV, vec2(0.5));
	float edge = smoothstep(0.30, 0.85, d);
	float a = clamp(edge * intensity * 1.4 + flash * 0.55, 0.0, 0.9);
	COLOR = vec4(0.72, 0.04, 0.06, a);
}
"

## The gloom veil. Same shape as the vignette but cold instead of red, and
## driven by depth rather than by damage: the world does not get darker in the
## dark, the PLAYER'S REACH does, and a radial falloff is how that is felt.
## `strength` is eased in GDScript (see [method set_dark_tier]) so a band
## crossing is a swell, not a cut.
const VEIL_SHADER := "
shader_type canvas_item;
uniform float strength : hint_range(0.0, 1.0) = 0.0;
uniform float inner : hint_range(0.0, 1.0) = 0.18;
uniform float outer : hint_range(0.0, 1.0) = 0.62;
uniform float max_alpha : hint_range(0.0, 1.0) = 0.94;
void fragment() {
	float d = distance(UV, vec2(0.5)) * 1.4142136;
	float g = smoothstep(inner, outer, d);
	// A floor of 0.22 keeps the centre tinted: standing in the heart of a dark
	// area must not look like standing in a spotlight.
	float a = strength * max_alpha * (0.22 + 0.78 * g);
	COLOR = vec4(0.055, 0.043, 0.086, clamp(a, 0.0, 1.0));
}
"

var _vignette: ColorRect
var _vignette_material: ShaderMaterial
var _veil: ColorRect
var _veil_material: ShaderMaterial
var _compass: Compass
var _boss_bar: BossBar
var _talent_dot: TalentDot
var _supplies: SupplyPips
var _banner: Banner
var _toast_box: VBoxContainer

var _flash := 0.0
var _health := 0.0
var _veil_now := 0.0
var _veil_target := 0.0
var _veil_fade := 0.8


class RoundButton:
	extends Button
	## "left" | "right" | "pause"
	var icon_kind := "left"

	func _init(kind: String) -> void:
		icon_kind = kind
		custom_minimum_size = Vector2(Hud.BUTTON_SIZE, Hud.BUTTON_SIZE)
		focus_mode = Control.FOCUS_NONE
		var bg := UiKit.panel_style(Color(0.96, 0.93, 0.86, 0.92), 42, 3)
		add_theme_stylebox_override("normal", bg)
		var hover := UiKit.panel_style(Color(1, 0.98, 0.92, 0.97), 42, 3)
		add_theme_stylebox_override("hover", hover)
		var pressed := UiKit.panel_style(Color(0.86, 0.82, 0.72, 0.97), 42, 4)
		add_theme_stylebox_override("pressed", pressed)

	func _draw() -> void:
		var c := size / 2.0
		var ink := Art.INK
		match icon_kind:
			"pause":
				draw_rect(Rect2(c.x - 13, c.y - 15, 9, 30), ink)
				draw_rect(Rect2(c.x + 4, c.y - 15, 9, 30), ink)
			_:
				var flip := -1.0 if icon_kind == "left" else 1.0
				draw_arc(c, 17.0, PI * 0.75, PI * (0.75 + 1.2 * flip), 12, ink, 6.0)
				var tip_angle := PI * (0.75 + 1.2 * flip)
				var tip := c + Vector2(cos(tip_angle), sin(tip_angle)) * 17.0
				var tangent := Vector2(-sin(tip_angle), cos(tip_angle)) * flip
				draw_colored_polygon(PackedVector2Array([
					tip + tangent * 12.0,
					tip + tangent.orthogonal() * 7.0,
					tip - tangent.orthogonal() * 7.0,
				]), ink)


## Screen-edge chevrons pointing at things worth walking to.
##
## A dark area is now ~5 500 tiles and its crystal is one hex of that; a dungeon
## key is one room of forty. Without a compass the honest description of both is
## "search until bored", which is exactly the tedium the expansion has to buy
## its way out of. So: ONE affordance, at the screen edge, shared by every kind
## of target, and it hides the moment the target is on screen so it never
## competes with the thing it points at.
##
## The pulse is the payload. Rate rises from `pulse_min_hz` to `pulse_max_hz` as
## the target gets closer, so "getting warmer" is felt in the periphery rather
## than read — which is what lets the player keep looking at the monsters.
class Compass:
	extends Control
	## Draw order, and therefore who yields when two chevrons collide.
	const KINDS: PackedStringArray = ["crystal", "quest", "key", "exit"]
	## Radians of nudge per de-collision step (about 9°).
	const NUDGE := 0.16

	## kind -> {"angle": float, "dist": int, "hidden": bool}
	var targets: Dictionary = {}

	var _phase: Dictionary = {}
	var _cfg: Dictionary = {}
	var _far := 60.0
	var _accum := 0.0
	var _interval := 0.05

	func _init() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_cfg = Balance.ui().get("compass", {})
		_interval = 1.0 / maxf(1.0, float(_cfg.get("redraw_hz", 20)))
		# The compass engages exactly as far out as the sim will offer a target.
		_far = maxf(1.0, float(Balance.world().get("dark_compass_outside_range", 60)))

	func point_at(kind: String, target: Vector2i, player_pos: Vector2i) -> void:
		var delta := Hex.to_pixel(target, WorldView.HEX_SIZE) \
			- Hex.to_pixel(player_pos, WorldView.HEX_SIZE)
		var half := (size if size.x > 1.0 else Vector2(1280, 720)) / 2.0
		var margin := float(_cfg.get("edge_margin_px", 62))
		var hidden := bool(_cfg.get("hide_when_target_on_screen", true)) \
			and absf(delta.x) < half.x - margin and absf(delta.y) < half.y - margin
		targets[kind] = {
			"angle": delta.angle(),
			"dist": Hex.distance(target, player_pos),
			"hidden": hidden,
		}
		if not _phase.has(kind):
			_phase[kind] = 0.0

	func clear(kind: String) -> void:
		if not targets.has(kind):
			return
		targets.erase(kind)
		_phase.erase(kind)
		queue_redraw()

	func _process(delta: float) -> void:
		if targets.is_empty():
			return
		var min_hz := float(_cfg.get("pulse_min_hz", 0.55))
		var max_hz := float(_cfg.get("pulse_max_hz", 2.4))
		for kind: String in targets:
			var near := 1.0 - clampf(float(targets[kind]["dist"]) / _far, 0.0, 1.0)
			var hz: float = lerpf(min_hz, max_hz, near * near)
			_phase[kind] = fmod(float(_phase.get(kind, 0.0)) + delta * hz, 1.0)
		_accum += delta
		if _accum < _interval:
			return
		_accum = 0.0
		queue_redraw()

	func _draw() -> void:
		var placed: Array = []
		for kind: String in _ordered():
			var target: Dictionary = targets[kind]
			if bool(target["hidden"]):
				continue
			var angle := float(target["angle"])
			var at := _edge_point(angle)
			# Two objectives in the same direction must never stack into one
			# unreadable blob, so the later chevron slides along the edge.
			var tries := 0
			while tries < 16 and _crowded(at, placed):
				angle += NUDGE
				at = _edge_point(angle)
				tries += 1
			placed.append(at)
			_chevron(at, angle, _tint(kind), float(_phase.get(kind, 0.0)))

	## Declared kinds first (so `crystal` owns its spot), then anything else.
	func _ordered() -> Array:
		var out: Array = []
		for kind in KINDS:
			if targets.has(kind):
				out.append(kind)
		for kind: String in targets:
			if not out.has(kind):
				out.append(kind)
		return out

	## Where a ray from screen centre leaves the inset edge rectangle.
	func _edge_point(angle: float) -> Vector2:
		var half := (size if size.x > 1.0 else Vector2(1280, 720)) / 2.0
		var margin := float(_cfg.get("edge_margin_px", 62))
		var inset := Vector2(maxf(half.x - margin, 8.0), maxf(half.y - margin, 8.0))
		var dir := Vector2(cos(angle), sin(angle))
		var reach := INF
		if absf(dir.x) > 0.0001:
			reach = inset.x / absf(dir.x)
		if absf(dir.y) > 0.0001:
			reach = minf(reach, inset.y / absf(dir.y))
		if is_inf(reach):
			reach = inset.x
		return half + dir * reach

	func _crowded(at: Vector2, placed: Array) -> bool:
		var span := float(_cfg.get("size_px", 46)) * 1.15
		for other: Vector2 in placed:
			if at.distance_to(other) < span:
				return true
		return false

	func _chevron(at: Vector2, angle: float, tint: Color, pulse: float) -> void:
		var s := float(_cfg.get("size_px", 46)) * 0.5
		var dir := Vector2(cos(angle), sin(angle))
		var side := dir.orthogonal()
		# The heartbeat: a ring thrown outward, fading as it goes.
		draw_arc(at, s * (0.55 + pulse * 0.9), 0.0, TAU, 16,
			Color(tint, (1.0 - pulse) * 0.5), 3.0)
		# A tail behind a convex head. The obvious arrow shape (a notched quad)
		# is CONCAVE, and Art.poly's triangulator drops those silently.
		draw_line(at - dir * s * 0.5, at - dir * s * 1.2, Color(tint, 0.8), 6.0)
		Art.poly(self, PackedVector2Array([
			at + dir * s,
			at - dir * s * 0.55 + side * s * 0.7,
			at - dir * s * 0.55 - side * s * 0.7,
		]), tint, 3.0)

	## Colour is the whole legend: violet is a crystal, gold is a quest, bone is
	## a dungeon key, green is the way out.
	func _tint(kind: String) -> Color:
		match kind:
			"quest":
				return UiKit.ACCENT_WARM
			"key":
				return Art.GATE_BAR
			"exit":
				return Art.GATEWAY_GREEN
			_:
				return Art.CRYSTAL_COL.lightened(0.25)


## The boss's health, phase and body, top-centre, only during an encounter.
##
## The rosette is the important half. Seven pips — the core plus six limb slots
## drawn in the body's CURRENT orientation — turn the fight's one real secret
## ("the back takes double, and a dead limb is a door") into something you can
## see in a glance instead of something you have to be told. The gold ring never
## moves off the rear slot, so the player learns "gold means go there" in the
## first phase and owns the fight by the third.
class BossBar:
	extends Control
	## Below this fraction a limb is drawn cracked — enough damage that another
	## swing or two opens it, which is the moment worth signalling.
	const CRACK_FRACTION := 0.6
	const NAME_HEIGHT := 30.0

	var boss_name := ""
	var hp_fraction := 1.0
	var phase := 1
	var facing := 0
	var limbs := PackedFloat32Array()

	var _cfg: Dictionary = {}
	var _bar := Rect2()
	var _rosette := Vector2.ZERO
	var _label: Label
	var _signature := ""

	func _init() -> void:
		_cfg = Balance.ui().get("boss_bar", {})
		limbs.resize(Boss.SLOT_COUNT)
		for slot in Boss.SLOT_COUNT:
			limbs[slot] = 1.0
		var w := float(_cfg.get("width_px", 420))
		var h := float(_cfg.get("height_px", 22))
		var ring := float(_cfg.get("rosette_ring_radius_px", 22))
		var pip := float(_cfg.get("rosette_pip_radius_px", 7))
		var gap := float(_cfg.get("rosette_offset_px", 20))
		var total := Vector2(w + gap + (ring + pip) * 2.0, NAME_HEIGHT + h)
		_bar = Rect2(0.0, NAME_HEIGHT, w, h)
		_rosette = Vector2(w + gap + ring + pip, NAME_HEIGHT + h * 0.5)

		custom_minimum_size = total
		size = total
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_CENTER_TOP)
		position = Vector2(-total.x / 2.0, float(_cfg.get("top_margin_px", 26)))
		visible = false
		modulate.a = 0.0

		_label = UiKit.title_label("", 22)
		_label.position = Vector2.ZERO
		_label.size = Vector2(w, NAME_HEIGHT)
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_label)

	## Pulls the whole readout off a [Boss]. Returns true when anything the
	## player can see actually moved — this runs every tick and a boss bar that
	## repaints while nothing changed is a repaint for nothing.
	func adopt(boss: Boss) -> bool:
		var next := "%s|%d|%d|%d" % [boss.display_name(), boss.phase, boss.facing,
			int(boss.hp_fraction() * 1000.0)]
		for slot in Boss.SLOT_COUNT:
			next += "|%d" % boss.limb_hp[slot]
		if next == _signature:
			return false
		_signature = next
		boss_name = boss.display_name()
		hp_fraction = boss.hp_fraction()
		phase = boss.phase
		facing = boss.facing
		var limb_max := maxi(1, boss.limb_hp_max)
		for slot in Boss.SLOT_COUNT:
			limbs[slot] = clampf(float(boss.limb_hp[slot]) / float(limb_max), 0.0, 1.0)
		if _label.text != boss_name:
			_label.text = boss_name
		queue_redraw()
		return true

	func _draw() -> void:
		var outline := float(_cfg.get("outline_px", 3))
		draw_rect(_bar.grow(outline), Art.INK)
		draw_rect(_bar, Color(0.10, 0.07, 0.10, 0.9))
		if hp_fraction > 0.0:
			var fill := Rect2(_bar.position, Vector2(_bar.size.x * hp_fraction, _bar.size.y))
			draw_rect(fill, _phase_color())
			# One bright course along the top so the fill reads as a solid slab
			# rather than a flat rectangle, matching the game's linework.
			draw_rect(Rect2(fill.position + Vector2(0, 3), Vector2(fill.size.x, 3)),
				Color(1, 1, 1, 0.22))
		# Phase pips: where the fight changes. A presentational copy of the
		# boss's own thresholds; the sim remains the source of truth.
		for value: float in _cfg.get("phase_pip_fractions", [0.6, 0.3]):
			var x := _bar.position.x + _bar.size.x * float(value)
			draw_rect(Rect2(x - 2.0, _bar.position.y - 4.0, 4.0, _bar.size.y + 8.0),
				Art.BOSS_BONE)
		_draw_rosette()

	func _draw_rosette() -> void:
		var ring := float(_cfg.get("rosette_ring_radius_px", 22))
		var pip := float(_cfg.get("rosette_pip_radius_px", 7))
		# The core, brightening toward its own eye colour as it fails.
		Art.circle(self, _rosette, pip * 1.15,
			Art.BOSS_FLESH_DARK.lerp(Art.BOSS_EYE, 1.0 - hp_fraction), 2.0)
		for slot in Boss.SLOT_COUNT:
			# Slot 0 is whatever the body faces, so the rosette rotates with it
			# and the gold ring is always where the player must actually stand.
			var angle := Hex.dir_angle(posmod(facing + slot, 6))
			var at := _rosette + Vector2(cos(angle), sin(angle)) * ring
			var health := limbs[slot]
			if health <= 0.0:
				draw_circle(at, pip + 2.0, Art.INK)
				draw_circle(at, pip, Art.BOSS_SOCKET)
				draw_arc(at, pip * 0.5, 0.0, TAU, 10, Art.BOSS_BONE, 2.0)
			elif health < CRACK_FRACTION:
				Art.circle(self, at, pip, Art.BOSS_FLESH_DARK, 2.0)
				draw_line(at + Vector2(-pip * 0.7, -pip * 0.35),
					at + Vector2(pip * 0.55, pip * 0.7), Art.BOSS_BONE, 2.0)
			else:
				Art.circle(self, at, pip, Art.BOSS_FLESH, 2.0)
			if slot == 3:
				draw_arc(at, pip + 4.0, 0.0, TAU, 18, Art.GOLD,
					float(_cfg.get("rosette_rear_ring_px", 2.5)))

	func _phase_color() -> Color:
		match phase:
			2:
				return Art.BOSS_FLESH.lerp(Art.RUST, 0.35)
			3:
				return Art.BOSS_EYE.lerp(Art.BOSS_FLESH, 0.35)
			_:
				return Art.BOSS_FLESH


## The unspent-talent-point dot, riding the pause button.
##
## It sits on exactly the button that leads to the tree, which is the whole
## design: no explanation, no arrow, no tutorial line. It is the only animated
## element on the HUD, so it is unmissable without competing with anything —
## and it animates through `modulate`, so it costs one draw command, once.
class TalentDot:
	extends Control
	var _cfg: Dictionary = {}
	var _radius := 9.0
	var _pulse := 0.0
	var _hz := 0.8
	var _alpha_min := 0.65

	func _init() -> void:
		_cfg = Balance.ui().get("talent_dot", {})
		_radius = float(_cfg.get("radius_px", 9))
		_hz = float(_cfg.get("pulse_hz", 0.8))
		_alpha_min = float(_cfg.get("pulse_alpha_min", 0.65))
		var offset: Array = _cfg.get("offset_px", [22, -22])
		var span := (_radius + float(_cfg.get("outline_px", 2))) * 2.0 + 2.0
		custom_minimum_size = Vector2(span, span)
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_TOP_RIGHT)
		# Anchored to the pause button's centre, then pushed out past its ink
		# border so the dot never sits on top of the pause glyph itself.
		var button_center := Vector2(-108.0 + Hud.BUTTON_SIZE * 0.5,
			24.0 + Hud.BUTTON_SIZE * 0.5)
		position = button_center + Vector2(float(offset[0]), float(offset[1])) \
			- size * 0.5
		visible = false

	func _process(delta: float) -> void:
		_pulse = fmod(_pulse + delta * _hz, 1.0)
		modulate.a = lerpf(_alpha_min, 1.0, 0.5 + 0.5 * sin(_pulse * TAU))

	func _draw() -> void:
		Art.circle(self, size * 0.5, _radius, UiKit.ACCENT_WARM,
			float(_cfg.get("outline_px", 2)))


## A tiny row showing which auto-use supplies are armed and ready.
##
## Consumables fire themselves (there is no button to press), which is exactly
## why they need a readout: without one, "the salve did not save me" and "I had
## no salve" and "the salve was on cooldown" all look identical, and the player
## learns nothing from any of them. Ready pips are lit and ringed; a pip on
## cooldown goes flat and grey. Counts are shown because a consumable count is
## inventory, not health.
class SupplyPips:
	extends Control
	const PIP := 34.0
	const GAP := 10.0
	const BOTTOM_MARGIN := 78.0

	var entries: Array = []
	var _font: Font
	var _signature := ""

	func _init() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_font = ThemeDB.fallback_font

	## Returns true when the row actually changed; this is fed every tick.
	func adopt(new_entries: Array) -> bool:
		var next := ""
		for entry: Dictionary in new_entries:
			next += "%s:%d:%d|" % [str(entry.get("id", "")), int(entry.get("count", 0)),
				1 if bool(entry.get("ready", false)) else 0]
		if next == _signature:
			return false
		_signature = next
		entries = new_entries
		visible = not entries.is_empty()
		queue_redraw()
		return true

	func _draw() -> void:
		if entries.is_empty():
			return
		var step := PIP + GAP
		var origin := Vector2(size.x * 0.5 - (entries.size() * step - GAP) * 0.5,
			size.y - BOTTOM_MARGIN)
		for i in entries.size():
			var entry: Dictionary = entries[i]
			var center := origin + Vector2(i * step + PIP * 0.5, PIP * 0.5)
			var ready := bool(entry.get("ready", false))
			draw_circle(center, PIP * 0.5 + 2.0, Art.INK)
			draw_circle(center, PIP * 0.5,
				Color(0.96, 0.93, 0.86, 0.9) if ready else Color(0.45, 0.44, 0.48, 0.85))
			Art.item_icon(self, str(entry.get("id", "")), center, PIP * 0.72)
			if ready:
				draw_arc(center, PIP * 0.5 + 3.0, 0.0, TAU, 20, UiKit.ACCENT_WARM, 2.5)
			else:
				# Flat and unringed: "armed, but not yet".
				draw_circle(center, PIP * 0.5, Color(0.1, 0.1, 0.14, 0.45))
			var count := int(entry.get("count", 0))
			if count > 1:
				var at := center + Vector2(PIP * 0.22, PIP * 0.52)
				draw_string(_font, at + Vector2(1, 1), str(count),
					HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Art.INK)
				draw_string(_font, at, str(count), HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
					Color(1, 1, 1, 0.95))


## The big beats: entering a dungeon, crossing into a new band, levelling up,
## waking something that has a name.
##
## Deliberately NOT a toast. A toast is a log line and the stack is allowed to
## be busy; a banner is punctuation, and there is only ever one — a second
## banner replaces the first rather than queueing behind it, because by the time
## a queued banner appears the moment it belonged to is over.
class Banner:
	extends Control
	var _title: Label
	var _subtitle: Label
	var _tween: Tween

	func _init() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		modulate.a = 0.0
		visible = false

		_title = UiKit.title_label("", 40)
		_title.set_anchors_preset(Control.PRESET_CENTER_TOP)
		_title.position = Vector2(-360, 168)
		_title.size = Vector2(720, 48)
		_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_title)

		_subtitle = UiKit.title_label("", 19)
		_subtitle.set_anchors_preset(Control.PRESET_CENTER_TOP)
		_subtitle.position = Vector2(-360, 216)
		_subtitle.size = Vector2(720, 28)
		_subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_subtitle)

	func show_beat(title: String, subtitle: String, seconds: float) -> void:
		_title.text = title
		_subtitle.text = subtitle
		_subtitle.visible = subtitle != ""
		if _tween != null and _tween.is_valid():
			_tween.kill()
		if not is_inside_tree():
			return
		visible = true
		modulate.a = 0.0
		# Rises as it arrives: the beat lands, it does not just appear.
		position.y = 26.0
		_tween = create_tween()
		_tween.set_parallel(true)
		_tween.tween_property(self, "modulate:a", 1.0, 0.22)
		_tween.tween_property(self, "position:y", 0.0, 0.32) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_tween.set_parallel(false)
		_tween.tween_interval(maxf(seconds, 0.4))
		_tween.tween_property(self, "modulate:a", 0.0, 0.45)
		_tween.tween_callback(func() -> void: visible = false)


## Everything is built in _init rather than _ready. A HUD that only becomes
## usable a frame after construction is a trap: the boot sequence sets health,
## depth and compass state the moment the sim exists, and half of those calls
## would land on null. Controls can be built and parented outside the tree
## perfectly well, so there is no reason to wait.
func _init() -> void:
	layer = 10
	_build_veil()
	_build_vignette()
	_build_compass()
	_build_boss_bar()
	_build_buttons()
	_build_talent_dot()
	_build_supplies()
	_build_toasts()
	_build_banner()


## Under the vignette: darkness is the world, red is the wound, and a wound is
## always read over its surroundings.
func _build_veil() -> void:
	var cfg: Dictionary = Balance.ui().get("veil", {})
	_veil_fade = maxf(0.05, float(cfg.get("fade_seconds", 0.8)))
	_veil = ColorRect.new()
	_veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil.visible = false
	var shader := Shader.new()
	shader.code = VEIL_SHADER
	_veil_material = ShaderMaterial.new()
	_veil_material.shader = shader
	_veil_material.set_shader_parameter("inner", float(cfg.get("inner_fraction", 0.18)))
	_veil_material.set_shader_parameter("outer", float(cfg.get("outer_fraction", 0.62)))
	_veil_material.set_shader_parameter("max_alpha", float(cfg.get("max_alpha", 0.94)))
	_veil.material = _veil_material
	add_child(_veil)


func _build_vignette() -> void:
	_vignette = ColorRect.new()
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.visible = false
	var shader := Shader.new()
	shader.code = VIGNETTE_SHADER
	_vignette_material = ShaderMaterial.new()
	_vignette_material.shader = shader
	_vignette.material = _vignette_material
	add_child(_vignette)


func _build_compass() -> void:
	_compass = Compass.new()
	add_child(_compass)


func _build_boss_bar() -> void:
	_boss_bar = BossBar.new()
	add_child(_boss_bar)


func _build_buttons() -> void:
	var left := RoundButton.new("left")
	left.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	left.position = Vector2(24, -108)
	left.pressed.connect(func() -> void: rotate_left_pressed.emit())
	add_child(left)

	var right := RoundButton.new("right")
	right.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	right.position = Vector2(-108, -108)
	right.pressed.connect(func() -> void: rotate_right_pressed.emit())
	add_child(right)

	var pause := RoundButton.new("pause")
	pause.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	pause.position = Vector2(-108, 24)
	pause.pressed.connect(func() -> void: pause_pressed.emit())
	add_child(pause)


func _build_talent_dot() -> void:
	_talent_dot = TalentDot.new()
	add_child(_talent_dot)


func _build_supplies() -> void:
	_supplies = SupplyPips.new()
	add_child(_supplies)


func _build_toasts() -> void:
	_toast_box = VBoxContainer.new()
	_toast_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast_box.position = Vector2(-260, TOAST_TOP_Y)
	_toast_box.custom_minimum_size = Vector2(520, 0)
	_toast_box.add_theme_constant_override("separation", 6)
	_toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toast_box)


func _build_banner() -> void:
	_banner = Banner.new()
	add_child(_banner)


func _process(delta: float) -> void:
	if _flash > 0.0:
		_flash = maxf(_flash - delta * 2.4, 0.0)
		_vignette_material.set_shader_parameter("flash", _flash)
		_vignette.visible = _flash > 0.0 or _health > 0.0
	if absf(_veil_now - _veil_target) > 0.001:
		# Eased in code rather than tweened: the target can change mid-crossfade
		# (a player walking a band boundary), and a tween would fight itself.
		_veil_now = move_toward(_veil_now, _veil_target, delta / _veil_fade)
		_veil_material.set_shader_parameter("strength", _veil_now)
		_veil.visible = _veil_now > 0.002


## hp_fraction 1.0 = healthy (no vignette), approaching 0 = screen closes in.
func set_health_fraction(hp_fraction: float) -> void:
	var start := float(Balance.ui().get("low_hp_vignette_start_fraction", 0.6))
	var intensity := 0.0
	if hp_fraction < start:
		intensity = 1.0 - (hp_fraction / start)
	_health = intensity
	_vignette_material.set_shader_parameter("intensity", intensity)
	# A full-screen fragment shader that outputs nothing is still a full-screen
	# fragment shader; in wasm that is worth switching off.
	_vignette.visible = intensity > 0.0 or _flash > 0.0


func damage_flash() -> void:
	_flash = 1.0
	_vignette.visible = true


# --- Gloom veil --------------------------------------------------------------

## Sets the darkness depth band the player is standing in: -1 (or anything else
## negative) is daylight, 0..3 are the rim/gloom/deep/heart bands, and
## [constant TIER_PENUMBRA] is the visual halo just outside the rim.
##
## The sim tells us the band changed; the crossfade is ours. Snapping would
## strobe every time a player walks a boundary, and the boundaries are exactly
## where the barrier rings force players to loiter.
func set_dark_tier(tier: int) -> void:
	var strength := 0.0
	if tier == TIER_PENUMBRA:
		strength = DarkTier.veil_strength(DarkTier.RIM) \
			* float(Balance.ui().get("veil", {}).get("penumbra_alpha_scale", 0.45))
	elif tier >= 0:
		strength = DarkTier.veil_strength(tier)
	if absf(strength - _veil_target) < 0.001:
		return
	_veil_target = clampf(strength, 0.0, 1.0)
	if _veil_target > 0.0:
		_veil.visible = true


# --- Compass -----------------------------------------------------------------

## Points the `kind` chevron at `target`. Cheap enough to call every tick.
## Kinds are drawn side by side, never on top of each other; "crystal" and
## "quest" are the two that are live at the same time most often.
func set_compass(target: Vector2i, player_pos: Vector2i, kind: String) -> void:
	_compass.point_at(kind, target, player_pos)


func clear_compass(kind: String) -> void:
	_compass.clear(kind)


# --- Boss --------------------------------------------------------------------

## Reveals the boss bar. The HUD only ever READS a [Boss]; it never touches the
## fight's tick loop, so a presentation change can never alter an encounter.
func show_boss(boss: Boss) -> void:
	_boss_bar.adopt(boss)
	_boss_bar.visible = true
	_toast_box.position.y = TOAST_BOSS_Y
	if not is_inside_tree():
		_boss_bar.modulate.a = 1.0
		return
	var fade := float(Balance.ui().get("boss_bar", {}).get("fade_seconds", 0.35))
	var tween := _boss_bar.create_tween()
	tween.tween_property(_boss_bar, "modulate:a", 1.0, fade)


func update_boss(boss: Boss) -> void:
	if not _boss_bar.visible:
		show_boss(boss)
		return
	_boss_bar.adopt(boss)


func hide_boss() -> void:
	if not _boss_bar.visible:
		return
	_toast_box.position.y = TOAST_TOP_Y
	if not is_inside_tree():
		_boss_bar.visible = false
		_boss_bar.modulate.a = 0.0
		return
	var fade := float(Balance.ui().get("boss_bar", {}).get("fade_seconds", 0.35))
	var tween := _boss_bar.create_tween()
	tween.tween_property(_boss_bar, "modulate:a", 0.0, fade)
	tween.tween_callback(func() -> void: _boss_bar.visible = false)


# --- Progression & supplies --------------------------------------------------

## Lights the golden dot on the pause button while talent points are unspent.
func set_unspent_points(n: int) -> void:
	var wanted := n > 0
	if _talent_dot.visible == wanted:
		return
	_talent_dot.visible = wanted


## `entries` is [{"id": String, "ready": bool, "count": int}], already filtered
## to the supplies that are actually armed. Unchanged rows cost nothing.
func set_supplies(entries: Array) -> void:
	_supplies.adopt(entries)


# --- Messages ----------------------------------------------------------------

## Log-line feedback. `event_class` picks a duration from
## `ui.toast_seconds_by_class` so the things that fire constantly stay terse and
## the things that carry a sentence get long enough to read.
func toast(text: String, color := Color.WHITE, event_class := "") -> void:
	var ui := Balance.ui()
	var seconds := float(ui.get("toast_seconds", 2.6))
	if event_class != "":
		seconds = float(ui.get("toast_seconds_by_class", {}).get(event_class, seconds))

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",
		UiKit.panel_style(Color(0.08, 0.08, 0.12, 0.82), 10, 2))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := UiKit.body_label(text, 18, color)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)
	_toast_box.add_child(panel)
	# Cap the stack. queue_free alone doesn't detach until end of frame, so
	# remove_child first or this loop would never terminate.
	var cap := maxi(1, int(ui.get("toast_max_visible", 3)))
	while _toast_box.get_child_count() > cap:
		var oldest := _toast_box.get_child(0)
		_toast_box.remove_child(oldest)
		oldest.queue_free()
	if not is_inside_tree():
		return
	var tween := panel.create_tween()
	tween.tween_interval(seconds)
	tween.tween_property(panel, "modulate:a", 0.0, 0.4)
	tween.tween_callback(panel.queue_free)


## The big beats. One at a time, and it never touches the toast stack.
func banner(title: String, subtitle := "") -> void:
	_banner.show_beat(title, subtitle,
		float(Balance.ui().get("banner_seconds", 2.2)))
