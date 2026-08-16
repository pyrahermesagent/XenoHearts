class_name ChestReveal
extends CanvasLayer
## The treasure moment: dimmed screen, rotating sun-rays, the item popping in
## with a bounce, and its name in lights. Auto-dismisses; ticks are held by
## Main while it plays.

signal finished

var item_id := ""
var count := 1

var _rays: Rays
var _icon: BigIcon
var _time := 0.0
var _duration := 1.8


class Rays:
	extends Node2D

	func _draw() -> void:
		for i in 12:
			var angle := TAU * i / 12.0
			var next_angle := angle + TAU / 24.0
			draw_colored_polygon(PackedVector2Array([
				Vector2.ZERO,
				Vector2(cos(angle), sin(angle)) * 640.0,
				Vector2(cos(next_angle), sin(next_angle)) * 640.0,
			]), Color(1.0, 0.9, 0.55, 0.16))


class BigIcon:
	extends Control
	var item_id := ""

	func _draw() -> void:
		Art.item_icon(self, item_id, Vector2.ZERO, 110.0)


func _ready() -> void:
	layer = 16
	_duration = float(Balance.ui().get("chest_reveal_seconds", 1.8))

	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.1, 0.66)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var anchor := Control.new()
	anchor.set_anchors_preset(Control.PRESET_CENTER)
	add_child(anchor)

	_rays = Rays.new()
	anchor.add_child(_rays)

	_icon = BigIcon.new()
	_icon.item_id = item_id
	_icon.scale = Vector2.ZERO
	anchor.add_child(_icon)

	var title := UiKit.title_label("Treasure!", 34)
	title.set_anchors_preset(Control.PRESET_CENTER)
	title.position = Vector2(-200, -180)
	title.custom_minimum_size = Vector2(400, 0)
	add_child(title)

	var what := UiKit.title_label(
		("%d × " % count if count > 1 else "") + Balance.item_name(item_id), 26)
	what.set_anchors_preset(Control.PRESET_CENTER)
	what.position = Vector2(-200, 120)
	what.custom_minimum_size = Vector2(400, 0)
	what.modulate = UiKit.ACCENT_WARM
	add_child(what)

	# Bounce the item in.
	var tween := create_tween()
	tween.tween_property(_icon, "scale", Vector2(1.15, 1.15), 0.28) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(_icon, "scale", Vector2.ONE, 0.12)


func _process(delta: float) -> void:
	_time += delta
	_rays.rotation += delta * 0.8
	if _time >= _duration:
		set_process(false)
		finished.emit()
		queue_free()
