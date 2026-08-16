extends SceneTree
## Dev utility: prints the nearest villages and dark areas for a seed, for
## debug teleporting (?seed=N&goto=q,r) and content inspection.
## Usage: godot --headless --path . -s res://tools/find_features.gd -- 12345


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := 12345 if args.is_empty() else int(args[0])
	var gen := WorldGen.new(seed_value)

	print("seed %d" % seed_value)
	var villages: Array = []
	var darks: Array = []
	for cy in range(-6, 7):
		for cx in range(-6, 7):
			var village: WorldGen.Village = gen.village_at_cell(Vector2i(cx, cy))
			if village != null:
				villages.append(village)
			var dark: WorldGen.DarkArea = gen.dark_area_at_cell(Vector2i(cx, cy))
			if dark != null:
				darks.append(dark)

	villages.sort_custom(func(a, b) -> bool:
		return Hex.distance(a.center, Vector2i.ZERO) < Hex.distance(b.center, Vector2i.ZERO))
	darks.sort_custom(func(a, b) -> bool:
		return Hex.distance(a.center, Vector2i.ZERO) < Hex.distance(b.center, Vector2i.ZERO))

	print("villages (nearest first):")
	for i in mini(villages.size(), 5):
		var v: WorldGen.Village = villages[i]
		print("  center %s  dist %d  villagers %d" % [
			v.center, Hex.distance(v.center, Vector2i.ZERO), v.villagers.size()])
	print("dark areas (nearest first):")
	for i in mini(darks.size(), 5):
		var d: WorldGen.DarkArea = darks[i]
		print("  %s center %s radius %d  dist %d" % [
			d.id, d.center, d.radius, Hex.distance(d.center, Vector2i.ZERO)])
	quit(0)
