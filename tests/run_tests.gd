extends SceneTree
## Headless test runner. Usage:
##   godot --headless --path . -s res://tests/run_tests.gd
## (run `godot --headless --path . --import` once first so the global class
## cache exists). Exits 0 when green, 1 when any test fails.

## Ordered cheap-to-expensive so a broken foundation surfaces before the slow
## integration suites spend a minute proving the same thing.
const SUITES: Array[String] = [
	# Foundations
	"res://tests/test_hex.gd",
	"res://tests/test_det.gd",
	"res://tests/test_tiles.gd",
	"res://tests/test_balance_schema.gd",
	# Rules
	"res://tests/test_inventory.gd",
	"res://tests/test_crafting.gd",
	"res://tests/test_items.gd",
	"res://tests/test_progression.gd",
	"res://tests/test_offers.gd",
	"res://tests/test_combat.gd",
	# World
	"res://tests/test_worldgen.gd",
	"res://tests/test_dark_areas.gd",
	"res://tests/test_world.gd",
	"res://tests/test_dungeon.gd",
	# Creatures
	"res://tests/test_enemies.gd",
	"res://tests/test_boss.gd",
	# Integration
	"res://tests/test_quests_dungeon.gd",
	"res://tests/test_villagers.gd",
	"res://tests/test_sim.gd",
	"res://tests/test_determinism.gd",
	"res://tests/test_migration.gd",
	"res://tests/test_saveload.gd",
]


func _initialize() -> void:
	var total_passed := 0
	var total_checks := 0
	var all_failures: PackedStringArray = []

	print("\n=== XenoHeart test run ===")
	for path in SUITES:
		var script: GDScript = load(path)
		if script == null:
			all_failures.append("%s: failed to load" % path)
			continue
		var suite: TestCase = script.new()
		var result := suite.run()
		total_passed += result["passed"]
		total_checks += result["checks"]
		var suite_failures: PackedStringArray = result["failures"]
		var status := "OK" if suite_failures.is_empty() else "FAIL"
		print("  [%s] %s  (%d tests, %d checks)" % [
			status, path.get_file(), result["passed"] + _count_failed_tests(suite_failures),
			result["checks"]])
		for failure in suite_failures:
			all_failures.append("%s :: %s" % [path.get_file(), failure])

	print("\n%d tests passed, %d checks, %d failures" % [
		total_passed, total_checks, all_failures.size()])
	if all_failures.is_empty():
		print("ALL TESTS PASSED")
		quit(0)
	else:
		for failure in all_failures:
			printerr("FAILURE: " + failure)
		quit(1)


static func _count_failed_tests(failures: PackedStringArray) -> int:
	var names: Dictionary = {}
	for failure in failures:
		names[failure.get_slice(":", 0)] = true
	return names.size()
