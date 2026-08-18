extends SceneTree
## Dev utility: prints the nearest villages, dark areas and dungeons for a seed,
## for debug teleporting (?seed=N&goto=q,r) and content inspection.
##
##   godot --headless --path . -s res://tools/find_features.gd -- 12345 [--json]
##
## With --json it emits a flat {name: "q,r"} map, which is what the screenshot
## tour feeds to the browser so the tour always lands on something real instead
## of on a guessed coordinate.


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := 12345 if args.is_empty() else int(args[0])
	var as_json := args.has("--json")
	var gen := WorldGen.new(seed_value)

	var villages: Array = []
	var darks: Array = []
	var dungeons: Array = []
	for cy in range(-6, 7):
		for cx in range(-6, 7):
			var village: WorldGen.Village = gen.village_at_cell(Vector2i(cx, cy))
			if village != null:
				villages.append(village)
			var dark: WorldGen.DarkArea = gen.dark_area_at_cell(Vector2i(cx, cy))
			if dark != null:
				darks.append(dark)
			var dungeon: DungeonSite = gen.dungeon_at_cell(Vector2i(cx, cy))
			if dungeon != null:
				dungeons.append(dungeon)

	var by_distance := func(a, b) -> bool:
		return Hex.distance(a.center, Vector2i.ZERO) < Hex.distance(b.center, Vector2i.ZERO)
	villages.sort_custom(by_distance)
	darks.sort_custom(by_distance)
	dungeons.sort_custom(by_distance)

	if as_json:
		_emit_json(gen, villages, darks, dungeons)
		quit(0)
		return

	print("seed %d" % seed_value)
	print("villages (nearest first):")
	for i in mini(villages.size(), 5):
		var v = villages[i]
		print("  %s  r%d  %d villagers  %d tiles out"
			% [str(v.center), v.radius, v.villagers.size(),
				Hex.distance(v.center, Vector2i.ZERO)])

	print("dark areas (nearest first):")
	for i in mini(darks.size(), 5):
		var d = darks[i]
		print("  %s  crystal %s  r%d  %d tiles across  %d tiles out"
			% [d.id, str(d.crystal_pos), d.radius, d.radius * 2 + 1,
				Hex.distance(d.center, Vector2i.ZERO)])

	print("dungeons (nearest first):")
	for i in mini(dungeons.size(), 5):
		var g: DungeonSite = dungeons[i]
		var layout := gen.dungeon_layout(g)
		print("  %s  %s  tier %d  entrance %s  %d tiles across  %d keys  %d secrets  %d tiles out"
			% [g.id, g.display_name, g.tier, str(g.entrance), g.tile_radius * 2 + 1,
				layout.keys_required, layout.secret_walls.size(),
				Hex.distance(g.center, Vector2i.ZERO)])

	var tutorial := gen.tutorial_area()
	if tutorial != null:
		print("starter pocket: crystal %s  r%d  rim %d tiles from spawn"
			% [str(tutorial.crystal_pos), tutorial.radius,
				Hex.distance(tutorial.center, Vector2i.ZERO) - tutorial.radius])


func _emit_json(gen: WorldGen, villages: Array, darks: Array, dungeons: Array) -> void:
	var out: Dictionary = {}
	if not villages.is_empty():
		out["10-village"] = _pos(villages[0].center)
	var tutorial := gen.tutorial_area()
	if tutorial != null:
		out["11-starter-pocket"] = _pos(tutorial.crystal_pos)
	if not darks.is_empty():
		var d = darks[0]
		out["12-dark-rim"] = _pos(d.center + Hex.DIRS[0] * (d.radius - 2))
		out["13-dark-deep"] = _pos(d.center + Hex.DIRS[0] * int(d.radius * 0.3))
		out["14-dark-crystal"] = _pos(Hex.neighbor(d.crystal_pos, 3))
	if not dungeons.is_empty():
		var g: DungeonSite = dungeons[0]
		var layout := gen.dungeon_layout(g)
		out["15-dungeon-approach"] = _pos(g.entrance + Hex.DIRS[g.gate_dir] * 8)
		out["16-dungeon-maze"] = _pos(g.entrance)
		if not layout.gate_positions.is_empty():
			out["17-dungeon-gate"] = _pos(Hex.neighbor(layout.gate_positions[0], 0))
		out["18-boss-arena"] = _pos(Hex.neighbor(layout.boss_sigil, 0))
	print(JSON.stringify(out))


static func _pos(pos: Vector2i) -> String:
	return "%d,%d" % [pos.x, pos.y]
