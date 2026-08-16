extends TestCase
## Villager offers: deterministic, valid payloads, sensible distribution.


func test_offers_are_deterministic() -> void:
	for i in 20:
		var vid := "v_%d_%d_0" % [i, -i]
		eq(Offers.resolve(42, vid), Offers.resolve(42, vid), "same offer for %s" % vid)


func test_offer_payloads_are_valid() -> void:
	for i in 60:
		var offer := Offers.resolve(7, "v_%d_3_1" % i)
		match offer["type"]:
			Offers.OFFER_QUEST:
				var quest: Dictionary = offer["quest"]
				check(quest.get("kind", "") in ["fetch", "kill"], "quest kind valid")
				check(int(quest.get("count", 0)) > 0, "quest count positive")
				check(not quest.get("reward", {}).is_empty(), "quest has a reward")
			Offers.OFFER_TRADE:
				var trade: Dictionary = offer["trade"]
				check(not trade.get("give", {}).is_empty(), "trade wants something")
				check(not trade.get("get", {}).is_empty(), "trade gives something")
			Offers.OFFER_NONE:
				pass
			_:
				check(false, "unknown offer type %s" % offer["type"])


func test_all_offer_types_occur() -> void:
	var seen: Dictionary = {}
	for i in 200:
		seen[Offers.resolve(1234, "v_0_%d_2" % i)["type"]] = true
	check(seen.has(Offers.OFFER_QUEST), "some villagers offer quests")
	check(seen.has(Offers.OFFER_TRADE), "some villagers offer trades")
	check(seen.has(Offers.OFFER_NONE), "some villagers offer nothing")


func test_quest_log_flow() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	var quest := {"villager_id": "v_1_1_0", "kind": "kill", "enemy": "zombie",
		"count": 2, "progress": 0, "reward": {"wood": 5}}
	log.start(quest)
	check(log.is_active("v_1_1_0"), "quest active after start")
	check(not log.is_ready("v_1_1_0", inventory), "not ready at 0 kills")
	log.record_kill("wolf")
	eq(int(log.active["v_1_1_0"]["progress"]), 0, "wrong enemy type ignored")
	log.record_kill("zombie")
	log.record_kill("zombie")
	log.record_kill("zombie")
	eq(int(log.active["v_1_1_0"]["progress"]), 2, "progress capped at target")
	check(log.is_ready("v_1_1_0", inventory), "ready after kills")
	var reward := log.turn_in("v_1_1_0", inventory)
	eq(reward, {"wood": 5}, "reward returned")
	eq(inventory.count("wood"), 5, "reward paid")
	check(not log.is_active("v_1_1_0"), "quest archived")
	check(log.is_completed("v_1_1_0"), "quest listed as completed")


func test_fetch_quest_consumes_items() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	inventory.add("wood", 25)
	log.start({"villager_id": "v_2_2_0", "kind": "fetch", "item": "wood",
		"count": 20, "progress": 0, "reward": {"rare_ore": 6}})
	check(log.is_ready("v_2_2_0", inventory), "fetch ready with enough wood")
	log.turn_in("v_2_2_0", inventory)
	eq(inventory.count("wood"), 5, "fetch items handed over")
	eq(inventory.count("rare_ore"), 6, "reward received")


func test_quest_log_round_trip() -> void:
	var log := QuestLog.new()
	log.start({"villager_id": "v_3_3_0", "kind": "kill", "enemy": "wolf",
		"count": 3, "progress": 1, "reward": {"wood": 10}})
	var restored := QuestLog.new()
	restored.import_state(log.export_state())
	check(restored.is_active("v_3_3_0"), "active quest survives round trip")
	eq(int(restored.active["v_3_3_0"]["progress"]), 1, "progress preserved")
