class_name Inventory
extends RefCounted
## Unlimited-size inventory: item id -> count.
##
## Counts are 64-bit ints, so "until it UINT overflows" is a few centuries of
## dedicated wood-punching away.

signal changed()

var _items: Dictionary = {}


func count(id: String) -> int:
	return int(_items.get(id, 0))


func add(id: String, amount: int = 1) -> void:
	if amount <= 0:
		return
	_items[id] = count(id) + amount
	changed.emit()


func remove(id: String, amount: int = 1) -> bool:
	if count(id) < amount:
		return false
	var remaining := count(id) - amount
	if remaining == 0:
		_items.erase(id)
	else:
		_items[id] = remaining
	changed.emit()
	return true


## True when every id -> count in `costs` is available.
func has_all(costs: Dictionary) -> bool:
	for id in costs:
		if count(id) < int(costs[id]):
			return false
	return true


## Atomically consume a cost dictionary. Returns false (and consumes nothing)
## if anything is missing.
func consume_all(costs: Dictionary) -> bool:
	if not has_all(costs):
		return false
	for id in costs:
		remove(id, int(costs[id]))
	return true


func add_all(items: Dictionary) -> void:
	for id in items:
		add(id, int(items[id]))


func all_items() -> Dictionary:
	return _items.duplicate()


func export_state() -> Dictionary:
	return _items.duplicate()


func import_state(state: Dictionary) -> void:
	_items = {}
	for id in state:
		var n := int(state[id])
		if n > 0:
			_items[str(id)] = n
	changed.emit()
