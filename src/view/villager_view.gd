class_name VillagerView
extends Node2D
## A villager standing on their plaza tile, with an overhead badge showing
## whether they currently offer a quest or a trade.
##
## Villages now hold two kinds of person and the difference has to be legible
## from across the plaza: a plain villager trades and hands out one-off errands,
## while an ELDER is the entry point to the multi-step quest chains. So an elder
## is a different silhouette rather than the same body with a different label —
## taller, dark robe with a gold hem, an ember-topped staff (all of that lives in
## [method Art.elder]) — and their badge uses the inverted elder family instead
## of the plain one. Walking across a plaza to the wrong person is the kind of
## small tax that a game played for hours cannot afford.

const SIZE := 27.0
## Elders stand visibly taller than everyone else in the plaza. Art draws the
## robe and the staff; the height is the view's half of the same read.
const ELDER_SCALE := 1.14

## Plain badge kind -> its elder counterpart. Applied only when the resolver
## answers with the plain vocabulary; a resolver that already knows about elders
## (main.gd, once quest chains are wired) passes an `elder_*` kind straight
## through untouched.
const ELDER_BADGE := {
	"quest": "elder",
	"quest_ready": "elder_ready",
}

var villager_id := ""
## "villager" or "elder"; see [method HexWorld.villager_role].
var role: String = "villager"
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


func is_elder() -> bool:
	return role == "elder"


func _draw() -> void:
	var variant := villager_id.hash()
	var size := (SIZE * ELDER_SCALE) if is_elder() else SIZE
	# One call for both archetypes: Art owns which body an archetype draws, so
	# a third village role never needs a branch here.
	Art.villager(self, size, variant, sin(_bob_time * 1.4) * 0.14, role)
	if not badge_resolver.is_valid():
		return
	var kind: String = badge_resolver.call(villager_id)
	if kind == "":
		return
	if is_elder():
		kind = str(ELDER_BADGE.get(kind, kind))
	var lift := sin(_bob_time * 2.2) * 2.0
	Art.offer_badge(self, Vector2(0, -size * 1.05 + lift), size, kind)
