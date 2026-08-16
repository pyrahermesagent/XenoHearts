class_name Hud
extends CanvasLayer
## In-game HUD: the game's only three controls (rotate left, rotate right,
## pause), the low-HP vignette, and transient toast messages.
##
## HP is never shown as a number or bar — the red vignette closing in IS the
## health display.

signal rotate_left_pressed
signal rotate_right_pressed
signal pause_pressed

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

var _vignette: ColorRect
var _vignette_material: ShaderMaterial
var _toast_box: VBoxContainer
var _flash := 0.0


class RoundButton:
	extends Button
	## "left" | "right" | "pause"
	var icon_kind := "left"

	func _init(kind: String) -> void:
		icon_kind = kind
		custom_minimum_size = Vector2(84, 84)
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


func _ready() -> void:
	layer = 10
	_build_vignette()
	_build_buttons()
	_build_toasts()


func _build_vignette() -> void:
	_vignette = ColorRect.new()
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := Shader.new()
	shader.code = VIGNETTE_SHADER
	_vignette_material = ShaderMaterial.new()
	_vignette_material.shader = shader
	_vignette.material = _vignette_material
	add_child(_vignette)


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


func _build_toasts() -> void:
	_toast_box = VBoxContainer.new()
	_toast_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast_box.position = Vector2(-260, 18)
	_toast_box.custom_minimum_size = Vector2(520, 0)
	_toast_box.add_theme_constant_override("separation", 6)
	_toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toast_box)


func _process(delta: float) -> void:
	if _flash > 0.0:
		_flash = maxf(_flash - delta * 2.4, 0.0)
		_vignette_material.set_shader_parameter("flash", _flash)


## hp_fraction 1.0 = healthy (no vignette), approaching 0 = screen closes in.
func set_health_fraction(hp_fraction: float) -> void:
	var start := float(Balance.ui().get("low_hp_vignette_start_fraction", 0.6))
	var intensity := 0.0
	if hp_fraction < start:
		intensity = 1.0 - (hp_fraction / start)
	_vignette_material.set_shader_parameter("intensity", intensity)


func damage_flash() -> void:
	_flash = 1.0


func toast(text: String, color := Color.WHITE) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",
		UiKit.panel_style(Color(0.08, 0.08, 0.12, 0.82), 10, 2))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := UiKit.body_label(text, 18, color)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)
	_toast_box.add_child(panel)
	# Keep at most 4 toasts on screen. queue_free alone doesn't detach until
	# end of frame, so remove_child first or this loop would never terminate.
	while _toast_box.get_child_count() > 4:
		var oldest := _toast_box.get_child(0)
		_toast_box.remove_child(oldest)
		oldest.queue_free()
	var tween := panel.create_tween()
	tween.tween_interval(float(Balance.ui().get("toast_seconds", 2.6)))
	tween.tween_property(panel, "modulate:a", 0.0, 0.4)
	tween.tween_callback(panel.queue_free)
