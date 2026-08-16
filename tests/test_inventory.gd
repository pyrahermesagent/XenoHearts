extends TestCase
## Inventory bookkeeping: add/remove, atomic multi-costs, persistence.


func test_add_and_count() -> void:
	var inventory := Inventory.new()
	eq(inventory.count("wood"), 0, "starts empty")
	inventory.add("wood", 5)
	inventory.add("wood")
	eq(inventory.count("wood"), 6, "adds accumulate")
	inventory.add("wood", 0)
	inventory.add("wood", -3)
	eq(inventory.count("wood"), 6, "non-positive adds ignored")


func test_remove() -> void:
	var inventory := Inventory.new()
	inventory.add("rare_ore", 4)
	check(not inventory.remove("rare_ore", 5), "cannot overdraw")
	eq(inventory.count("rare_ore"), 4, "failed remove leaves count intact")
	check(inventory.remove("rare_ore", 4), "exact removal succeeds")
	eq(inventory.count("rare_ore"), 0, "empty after removal")
	check(not inventory.all_items().has("rare_ore"), "zero counts drop the key")


func test_consume_all_is_atomic() -> void:
	var inventory := Inventory.new()
	inventory.add("wood", 10)
	inventory.add("rare_ore", 2)
	check(not inventory.consume_all({"wood": 5, "rare_ore": 3}), "insufficient ore blocks")
	eq(inventory.count("wood"), 10, "nothing consumed on failure")
	check(inventory.consume_all({"wood": 5, "rare_ore": 2}), "affordable cost consumed")
	eq(inventory.count("wood"), 5, "wood deducted")
	eq(inventory.count("rare_ore"), 0, "ore deducted")


func test_export_import_round_trip() -> void:
	var inventory := Inventory.new()
	inventory.add("wood", 123)
	inventory.add("darkness_crystal", 2)
	var restored := Inventory.new()
	restored.import_state(inventory.export_state())
	eq(restored.all_items(), inventory.all_items(), "round trip preserves items")
