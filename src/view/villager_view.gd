class_name VillagerView
extends Node2D
## A villager standing on their plaza tile, with an overhead badge showing
## whether they currently offer a quest or a trade.

const SIZE := 27.0

var villager_id := ""
## Callable(villager_id) -> "quest" | "trade" | "" (empty hides the badge).
var badge_resolver: Callable = Callable()

var _bob_time := 0.0


func _init() -> void:
	z_index = 3


func _ready() -> void:
	# Idle sway is slow; a few redraws per second are plenty.
	var timer := Timer.new()
	timer.wait_time = 0.2
	timer.autostart = true
	timer.timeout.connect(func() -> void:
		_bob_time += 0.2
		queue_redraw())
	add_child(timer)


func _draw() -> void:
	var variant := villager_id.hash()
	Art.villager(self, SIZE, variant, sin(_bob_time * 1.4) * 0.14)
	if badge_resolver.is_valid():
		var kind: String = badge_resolver.call(villager_id)
		if kind != "":
			var lift := sin(_bob_time * 2.2) * 2.0
			Art.offer_badge(self, Vector2(0, -SIZE * 1.05 + lift), SIZE, kind)
