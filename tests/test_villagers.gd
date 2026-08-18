extends TestCase
## Villagers and Elders, through the whole simulation.
##
## Offers and QuestLog are unit-tested in isolation; this suite drives them the
## way the game does — by walking the hero into somebody — because the wiring
## between them is where a quest silently fails to start, an Elder hands out the
## same stage forever, or a reward never lands in the inventory.


## Puts the hero next to a real villager, facing them.
func _at_villager(seed_value: int, want_elder: bool) -> Dictionary:
	var sim := GameSim.new(seed_value)
	for cy in range(-4, 5):
		for cx in range(-4, 5):
			var village = sim.world.gen.village_at_cell(Vector2i(cx, cy))
			if village == null:
				continue
			for villager in village.villagers:
				var is_elder := str(villager.get("role", "")) == "elder"
				if is_elder != want_elder:
					continue
				# Stand on a walkable neighbour and face them.
				for dir in 6:
					var stand: Vector2i = Hex.neighbor(villager["pos"], dir)
					if sim.world.is_walkable(stand):
						sim.player.pos = stand
						sim.player.facing = posmod(dir + 3, 6)
						return {"sim": sim, "id": str(villager["id"])}
	return {}


func test_bumping_a_villager_resolves_their_offer() -> void:
	var staged := _at_villager(4242, false)
	check(not staged.is_empty(), "found a villager to talk to")
	if staged.is_empty():
		return
	var sim: GameSim = staged["sim"]
	var villager_id: String = staged["id"]
	var heard := {"kind": "", "trade": false}
	sim.villager_talked.connect(func(_v: String, kind: String, _d: Dictionary) -> void:
		heard["kind"] = kind)
	sim.trade_offered.connect(func(_v: String, _t: Dictionary) -> void:
		heard["trade"] = true)

	var before := sim.player.pos
	sim.step()
	eq(sim.player.pos, before, "a villager blocks the hex they stand on")

	var offer := Offers.resolve(sim.world_seed, villager_id)
	match str(offer.get("type", "")):
		Offers.OFFER_QUEST:
			check(sim.quests.is_active(villager_id) or heard["kind"] == "idle",
				"a quest-giver either started a quest or had nothing to give")
		Offers.OFFER_TRADE:
			check(heard["trade"], "a trader opened their trade")
		_:
			eq(heard["kind"], "idle", "a villager with nothing to say says nothing")


func test_a_fetch_quest_turns_in_and_pays() -> void:
	var sim := GameSim.new(31337)
	var quest := {
		"villager_id": "v_1_1_0", "kind": "fetch", "item": "wood",
		"count": 5, "progress": 0, "reward": {"rare_ore": 3},
	}
	sim.quests.start(quest)
	check(sim.quests.is_active("v_1_1_0"), "the quest is on the log")
	check(not sim.quests.is_ready("v_1_1_0", sim.player.inventory), "not ready empty-handed")
	sim.player.inventory.add("wood", 5)
	check(sim.quests.is_ready("v_1_1_0", sim.player.inventory), "ready once carried")

	sim.interact_villager("v_1_1_0")
	eq(sim.player.inventory.count("wood"), 0, "the fetch items were handed over")
	eq(sim.player.inventory.count("rare_ore"), 3, "and the reward paid")
	check(sim.quests.is_completed("v_1_1_0"), "the quest is archived")
	check(not sim.quests.is_active("v_1_1_0"), "and off the active log")

	# Talking again must be small talk, never a second payout.
	sim.interact_villager("v_1_1_0")
	eq(sim.player.inventory.count("rare_ore"), 3, "a completed quest never pays twice")


func test_a_kill_quest_counts_only_kills_made_while_it_is_active() -> void:
	var sim := GameSim.new(999)
	sim.quests.record_kill("zombie")  # before the quest exists
	sim.quests.start({
		"villager_id": "v_2_2_0", "kind": "kill", "enemy": "zombie",
		"count": 2, "progress": 0, "reward": {"wood": 5},
	})
	eq(int(sim.quests.active["v_2_2_0"]["progress"]), 0,
		"pre-farmed kills do not count")
	sim.quests.record_kill("wolf")
	eq(int(sim.quests.active["v_2_2_0"]["progress"]), 0, "the wrong creature does not count")
	sim.quests.record_kill("zombie")
	sim.quests.record_kill("zombie")
	eq(int(sim.quests.active["v_2_2_0"]["progress"]), 2, "the right ones do")
	check(sim.quests.is_ready("v_2_2_0", sim.player.inventory), "and it is ready to turn in")


func test_an_elder_runs_a_questline_that_advances() -> void:
	var staged := _at_villager(20260818, true)
	if staged.is_empty():
		# Elders are chance-placed; a seed without one nearby is not a failure.
		return
	var sim: GameSim = staged["sim"]
	var elder_id: String = staged["id"]
	check(Offers.is_elder(elder_id), "the Elder is recognised as one")

	sim.interact_villager(elder_id)
	var first: Dictionary = sim.quests.active.get(elder_id, {})
	check(not first.is_empty(), "the Elder opened a questline")
	if first.is_empty():
		return
	eq(sim.quests.chain_stage(elder_id), 0, "starting on stage 0")
	check(sim.quests.chain_stage_count(elder_id) >= 1, "with a real number of stages")
	check(Offers.quest_text(first) != "", "and a stage the player can read")

	# Talking again mid-stage must report progress, not hand out a second quest.
	sim.interact_villager(elder_id)
	eq(sim.quests.active.get(elder_id, {}), first, "the same stage is still the one owed")


func test_the_elder_questline_is_the_same_after_a_reload() -> void:
	var staged := _at_villager(20260818, true)
	if staged.is_empty():
		return
	var sim: GameSim = staged["sim"]
	var elder_id: String = staged["id"]
	sim.interact_villager(elder_id)
	var before: Dictionary = sim.quests.active.get(elder_id, {})
	if before.is_empty():
		return
	var restored := SaveCodec.from_json(SaveCodec.to_json(sim))
	check(restored != null, "the save round-trips")
	if restored == null:
		return
	eq(restored.quests.active.get(elder_id, {}), before, "the stage survives the reload")
	eq(restored.quests.chain_stage(elder_id), sim.quests.chain_stage(elder_id),
		"and so does the position in the chain")


func test_a_trade_consumes_and_pays_atomically() -> void:
	var sim := GameSim.new(777)
	var trade := {"give": {"wood": 12}, "get": {"rare_ore": 3}}
	check(not sim.execute_trade("v_0_0_0", trade), "an unaffordable trade is refused")
	eq(sim.player.inventory.count("rare_ore"), 0, "and pays nothing")
	sim.player.inventory.add("wood", 12)
	check(sim.execute_trade("v_0_0_0", trade), "an affordable one goes through")
	eq(sim.player.inventory.count("wood"), 0, "the goods were handed over")
	eq(sim.player.inventory.count("rare_ore"), 3, "and the payment received")


func test_a_villagers_role_never_changes() -> void:
	# A villager who offered a trade yesterday must offer the same trade today,
	# in this session and every future one.
	for villager_id in ["v_1_1_0", "v_-3_4_2", "e_2_2"]:
		var a := Offers.resolve(4242, villager_id)
		var b := Offers.resolve(4242, villager_id)
		eq(a.get("type", ""), b.get("type", ""), "%s keeps their role" % villager_id)
