extends TestCase
## The determinism contract.
##
## The whole game is a pure function of (seed, save state, input sequence). That
## is what makes the world regenerable from 20 bytes, what stops a chest being
## re-rolled by reloading, and what lets a save move between machines. These
## tests are the mechanical enforcement of it — they replay identical sessions
## and demand identical results, which catches an engine-RNG call reaching
## persisted state far more reliably than reading the code does.

const TICKS := 400
## A fixed input script: rotate this many steps on these ticks, forever.
const INPUTS: Array[int] = [1, 0, 0, -1, 0, 1, 1, 0, 0, -1, 0, 0, 1, 0, -1]


func _run(seed_value: int) -> Dictionary:
	var sim := GameSim.new(seed_value)
	for tick in TICKS:
		var steps := INPUTS[tick % INPUTS.size()]
		if steps != 0:
			sim.rotate(steps)
		sim.step()
	return {
		"pos": [sim.player.pos.x, sim.player.pos.y],
		"facing": sim.player.facing,
		"hp": sim.player.hp,
		"inventory": sim.player.inventory.all_items(),
		"level": sim.player.progression.level,
		"xp": sim.player.progression.xp,
		"deltas": sim.world.deltas,
		"broken": sim.world.broken_crystals.keys(),
		"enemies": sim.enemies.size(),
	}


func test_the_same_seed_and_inputs_produce_the_same_session() -> void:
	var a := _run(31337)
	var b := _run(31337)
	eq(a, b, "two identical sessions end in identical state")


func test_different_seeds_diverge() -> void:
	var a := _run(1)
	var b := _run(2)
	ne(a, b, "different seeds produce different sessions")


func test_a_reloaded_session_continues_identically() -> void:
	# Saving and reloading mid-run must not perturb anything: the world is
	# regenerated from the seed, and everything else round-trips.
	var straight := GameSim.new(90210)
	var split := GameSim.new(90210)
	for tick in TICKS:
		var steps := INPUTS[tick % INPUTS.size()]
		if steps != 0:
			straight.rotate(steps)
			split.rotate(steps)
		straight.step()
		split.step()
		if tick == TICKS / 2:
			split = SaveCodec.from_json(SaveCodec.to_json(split))
			check(split != null, "the mid-run save reloaded")
			if split == null:
				return
	eq(split.player.pos, straight.player.pos, "same position after the reload")
	eq(split.player.inventory.all_items(), straight.player.inventory.all_items(),
		"same inventory")
	eq(split.world.deltas, straight.world.deltas, "same world changes")
	eq(split.player.progression.level, straight.player.progression.level, "same level")


func test_chest_loot_cannot_be_re_rolled() -> void:
	# Save-scumming a chest is the classic exploit a deterministic loot roll
	# exists to prevent.
	var pos := Vector2i(4, 4)
	var first := ""
	for attempt in 5:
		var sim := GameSim.new(555)
		var roll := Loot.roll("chest_deep", sim.world_seed, [pos.x, pos.y], Salt.CHEST_LOOT)
		if attempt == 0:
			first = str(roll["item"])
		eq(str(roll["item"]), first, "attempt %d rolls the same item" % attempt)


func test_enemy_drops_do_not_depend_on_the_creature_id() -> void:
	# Creature ids restart at 1 after a reload, so hashing a drop on one would
	# silently change what a corpse pays out across a save.
	var drops: Array = [{"item": "beast_hide", "count": 1, "chance": 0.5}]
	var a := Loot.roll_drops(drops, 777, [3, -2, 40])
	var b := Loot.roll_drops(drops, 777, [3, -2, 40])
	eq(a, b, "same position and tick, same drop")
	var elsewhere := Loot.roll_drops(drops, 777, [9, 9, 40])
	check(a != elsewhere or a.is_empty(), "a different hex can roll differently")


func test_world_generation_ignores_visit_order() -> void:
	# A chunk generated after its neighbours must be byte-identical to the same
	# chunk generated first, or the world would change as the player walks.
	var probe: Array[Vector2i] = [Vector2i(3, -2), Vector2i(-5, 7), Vector2i(12, 12)]
	var forward := WorldGen.new(4242)
	var backward := WorldGen.new(4242)
	var a: Array = []
	for chunk in probe:
		a.append(forward.generate_chunk(chunk)["tiles"])
	var reversed := probe.duplicate()
	reversed.reverse()
	var b: Array = []
	for chunk in reversed:
		b.append(backward.generate_chunk(chunk)["tiles"])
	b.reverse()
	eq(a, b, "chunk contents are independent of generation order")


func test_spawning_is_hashed_not_engine_random() -> void:
	# sim.rng exists only for flavour text now. If a spawn decision ever reads
	# it again, two sims that consumed different amounts of rng would diverge.
	var a := GameSim.new(8080)
	var b := GameSim.new(8080)
	# Burn engine RNG on one of them; nothing persisted may notice.
	for _i in 500:
		b.rng.randf()
	for _tick in 200:
		a.step()
		b.step()
	eq(a.player.pos, b.player.pos, "position unaffected by engine RNG")
	eq(a.player.inventory.all_items(), b.player.inventory.all_items(),
		"inventory unaffected by engine RNG")
	eq(a.world.deltas, b.world.deltas, "world unaffected by engine RNG")
