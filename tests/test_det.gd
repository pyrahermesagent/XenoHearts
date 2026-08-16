extends TestCase
## Deterministic hash utilities: stability, range, and distribution sanity.


func test_hash_is_stable() -> void:
	eq(Det.hash_ints([1, 2, 3]), Det.hash_ints([1, 2, 3]), "same input, same hash")
	ne(Det.hash_ints([1, 2, 3]), Det.hash_ints([3, 2, 1]), "order matters")
	ne(Det.hash_ints([5]), Det.hash_ints([5, 0]), "length matters")


func test_negative_coordinates_hash_distinctly() -> void:
	ne(Det.hash_ints([7, -3, 4]), Det.hash_ints([7, 3, 4]), "sign matters")
	ne(Det.hash_ints([-1, -1]), Det.hash_ints([1, 1]), "negatives distinct")


func test_no_mirror_symmetry_across_axes() -> void:
	# Regression: a naive fold made fold(v) == fold(-v-1), mirroring the
	# whole world across both axes (hash([-1]) == hash([0]) etc.).
	ne(Det.hash_ints([-1]), Det.hash_ints([0]), "-1 vs 0 distinct")
	ne(Det.hash_ints([-6]), Det.hash_ints([5]), "-6 vs 5 distinct")
	var mirrored := 0
	for q in range(-50, 50):
		for r in [3, -7]:
			if Det.hash_ints([q, r]) == Det.hash_ints([-q - 1, r]):
				mirrored += 1
	eq(mirrored, 0, "no coordinate mirroring survives")


func test_value_in_unit_range() -> void:
	for i in 200:
		var v := Det.value(12345, [i, -i * 3], i)
		check(v >= 0.0 and v < 1.0, "value %f in [0,1)" % v)


func test_value_distribution_roughly_uniform() -> void:
	var below := 0
	for i in 2000:
		if Det.value(999, [i], 7) < 0.5:
			below += 1
	check(below > 800 and below < 1200, "roughly half below 0.5 (got %d/2000)" % below)


func test_range_int_bounds() -> void:
	for i in 300:
		var v := Det.range_int(42, [i], 1, -3, 5)
		check(v >= -3 and v <= 5, "range value %d within [-3, 5]" % v)
	eq(Det.range_int(42, [1], 1, 4, 4), 4, "degenerate range returns lo")


func test_weighted_index() -> void:
	var counts := [0, 0, 0]
	for i in 3000:
		counts[Det.weighted_index(7, [i], 2, [10, 0, 90])] += 1
	eq(counts[1], 0, "zero-weight entry never picked")
	check(counts[2] > counts[0], "heavier weight picked more often")
	check(counts[0] > 100, "light weight still picked sometimes")
