extends TestCase
## Runtime world overlay: deltas, yields, crystal breaking, villager lookup.


func test_delta_overrides_generated_tile() -> void:
	var world := HexWorld.new(10)
	var pos := Vector2i(2, 1)
	world.set_tile(pos, T.Tile.CHEST)
	eq(world.get_tile(pos), T.Tile.CHEST, "delta wins over generated tile")
	ne(world.generated_tile(pos), T.Tile.CHEST, "generated layer untouched")


func test_yield_tracking() -> void:
	var world := HexWorld.new(10)
	var pos := Vector2i(5, 5)
	eq(world.remaining_yield(pos, 3), 3, "default yield")
	world.set_remaining_yield(pos, 1)
	eq(world.remaining_yield(pos, 3), 1, "stored yield")
	world.clear_remaining_yield(pos)
	eq(world.remaining_yield(pos, 3), 3, "cleared back to default")


func _find_dark_area(world: HexWorld) -> WorldGen.DarkArea:
	for cy in range(-6, 7):
		for cx in range(-6, 7):
			var area: WorldGen.DarkArea = world.gen.dark_area_at_cell(Vector2i(cx, cy))
			if area != null:
				return area
	return null


func test_break_crystal_lifts_darkness() -> void:
	var world := HexWorld.new(2024)
	var area := _find_dark_area(world)
	check(area != null, "found a dark area to test")
	if area == null:
		return
	check(world.is_dark(area.center), "area is dark before breaking")
	var removed := world.break_crystal(area.crystal_pos)
	eq(str(removed.get("area_id", "")), area.id, "break reports the area id")
	check(int(removed.get("unopened", -1)) >= 0,
		"break reports how much unopened treasure the darkness swallowed")
	check(not world.is_dark(area.center), "area no longer dark")
	eq(world.get_tile(area.crystal_pos), T.Tile.GRASS, "crystal tile now grass")
	check(world.break_crystal(area.crystal_pos).is_empty(), "second break is a no-op")


func test_break_crystal_survives_save_state() -> void:
	var world := HexWorld.new(2024)
	var area := _find_dark_area(world)
	if area == null:
		check(false, "found a dark area to test")
		return
	world.break_crystal(area.crystal_pos)
	var restored := HexWorld.new(2024)
	restored.import_state(world.export_state())
	check(not restored.is_dark(area.center), "broken state survives export/import")
	eq(restored.get_tile(area.crystal_pos), T.Tile.GRASS, "tile delta survives too")


func test_villager_lookup() -> void:
	var world := HexWorld.new(4242)
	var found := ""
	var found_pos := Vector2i.ZERO
	for cy in range(-4, 5):
		for cx in range(-4, 5):
			var village: WorldGen.Village = world.gen.village_at_cell(Vector2i(cx, cy))
			if village != null and not village.villagers.is_empty():
				found = village.villagers[0]["id"]
				found_pos = village.villagers[0]["pos"]
				break
		if found != "":
			break
	check(found != "", "found a villager")
	if found == "":
		return
	eq(world.villager_at(found_pos), found, "villager found at their tile")
	check(not world.is_walkable(found_pos), "villager blocks their tile")
	eq(world.villager_at(found_pos + Vector2i(500, 500)), "", "empty tile has no villager")
