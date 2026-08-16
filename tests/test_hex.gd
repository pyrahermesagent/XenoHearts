extends TestCase
## Hex math invariants: neighbors, distances, pixel round trips, rotation.


func test_six_distinct_neighbors() -> void:
	var seen: Dictionary = {}
	for dir in 6:
		var n := Hex.neighbor(Vector2i(3, -2), dir)
		seen[n] = true
		eq(Hex.distance(Vector2i(3, -2), n), 1, "neighbor %d at distance 1" % dir)
	eq(seen.size(), 6, "all six neighbors distinct")


func test_direction_vectors_sum_to_zero() -> void:
	var total := Vector2i.ZERO
	for dir in Hex.DIRS:
		total += dir
	eq(total, Vector2i.ZERO, "opposite directions cancel")


func test_rotation_wraps() -> void:
	eq(Hex.rotated(5, 1), 0, "rotate right wraps")
	eq(Hex.rotated(0, -1), 5, "rotate left wraps")
	eq(Hex.rotated(2, 6), 2, "full circle is identity")
	eq(Hex.rotated(2, -13), 1, "large negative steps")


func test_distance_symmetry_and_triangle() -> void:
	var a := Vector2i(-4, 7)
	var b := Vector2i(10, -3)
	var c := Vector2i(0, 0)
	eq(Hex.distance(a, b), Hex.distance(b, a), "distance is symmetric")
	eq(Hex.distance(a, a), 0, "distance to self is 0")
	check(Hex.distance(a, b) <= Hex.distance(a, c) + Hex.distance(c, b),
		"triangle inequality holds")


func test_pixel_round_trip() -> void:
	for pos in [Vector2i(0, 0), Vector2i(5, -3), Vector2i(-17, 40), Vector2i(1000, -1000)]:
		var pixel := Hex.to_pixel(pos, 34.0)
		eq(Hex.from_pixel(pixel, 34.0), pos, "round trip for %s" % str(pos))


func test_neighbor_centers_at_60_degree_steps() -> void:
	var center := Hex.to_pixel(Vector2i.ZERO, 10.0)
	for dir in 6:
		var neighbor_px := Hex.to_pixel(Hex.neighbor(Vector2i.ZERO, dir), 10.0)
		var angle := (neighbor_px - center).angle()
		var expected := Hex.dir_angle(dir)
		var diff := absf(angle_difference(angle, expected))
		check(diff < 0.001, "direction %d maps to %d degrees" % [dir, int(rad_to_deg(expected))])


func test_step_dir_toward_moves_closer() -> void:
	var from := Vector2i(0, 0)
	var to := Vector2i(6, -9)
	var dir := Hex.step_dir_toward(from, to)
	check(Hex.distance(Hex.neighbor(from, dir), to) < Hex.distance(from, to),
		"stepping toward target reduces distance")
	eq(Hex.step_dir_toward(to, to), -1, "no step when already there")


func test_ring_area_count() -> void:
	# Hexagonal number: 1 + 3r(r+1)
	eq(Hex.ring_area(Vector2i.ZERO, 2).size(), 19, "radius-2 area has 19 hexes")
	eq(Hex.ring_area(Vector2i(9, 9), 0).size(), 1, "radius-0 is just the center")
