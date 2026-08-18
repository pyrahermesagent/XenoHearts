extends TestCase
## Elders, dungeon quest kinds and questline chains.
##
## The world subsystem is stubbed rather than generated: these tests are about
## the *derivation* being pure and the bookkeeping being lossless, and a stub
## also proves the degradation contract — an Elder handed a world with no
## dungeons at all must still have work to give.


class FakeSite:
	extends RefCounted
	var id := ""
	var cell := Vector2i.ZERO
	var center := Vector2i.ZERO
	var entrance := Vector2i.ZERO
	var tier := 1
	var display_name := ""


class FakeArea:
	extends RefCounted
	var id := ""
	var center := Vector2i.ZERO
	var radius := 20


## Mimics only the two WorldGen methods the Elder consults.
class FakeGen:
	extends RefCounted
	var sites: Array = []
	var areas: Array = []

	func dungeons_near_rect(q0: int, r0: int, w: int, h: int) -> Array:
		var out: Array = []
		for site in sites:
			var pos: Vector2i = site.entrance
			if pos.x >= q0 and pos.x < q0 + w and pos.y >= r0 and pos.y < r0 + h:
				out.append(site)
		return out

	func dark_areas_near(pos: Vector2i, extra: int = 0) -> Array:
		var out: Array = []
		for area in areas:
			if Hex.distance(area.center, pos) <= extra + int(area.radius):
				out.append(area)
		return out


const ELDER := "e_1_0"
const SEED := 90210


static func _site(id: String, entrance: Vector2i, tier: int, name_: String) -> FakeSite:
	var site := FakeSite.new()
	site.id = id
	site.entrance = entrance
	site.center = entrance + Vector2i(6, -6)
	site.tier = tier
	site.display_name = name_
	return site


## Three dungeons at increasing distance from the "e_1_0" anchor (96, 32).
static func _full_gen() -> FakeGen:
	var gen := FakeGen.new()
	gen.sites = [
		_site("g_2_0", Vector2i(150, 60), 1, "the Ashen Warrens"),
		_site("g_3_1", Vector2i(300, 120), 2, "the Sunken Vaults"),
		_site("g_4_2", Vector2i(460, 190), 3, "the Weeping Crypt"),
	]
	return gen


static func _ctx(gen: Variant, stage: int, rank: int, chain_index: int = 0) -> Dictionary:
	return {"gen": gen, "chain_index": chain_index, "stage": stage, "rank": rank}


static func _chain_quests(gen: Variant, rank: int) -> Array:
	var length := Offers.chain_length(SEED, ELDER, 0)
	var quests: Array = []
	for stage in length:
		quests.append(Offers.elder_offer(SEED, ELDER, _ctx(gen, stage, rank))["quest"])
	return quests


# --- Determinism -------------------------------------------------------------

func test_offers_are_deterministic_across_instances() -> void:
	for i in 24:
		var vid := "v_%d_%d_1" % [i, -i]
		eq(Offers.resolve(SEED, vid), Offers.resolve(SEED, vid), "stable offer for %s" % vid)
	# Two independently built worlds must derive the same questline.
	for stage in 3:
		eq(Offers.elder_offer(SEED, ELDER, _ctx(_full_gen(), stage, 0)),
			Offers.elder_offer(SEED, ELDER, _ctx(_full_gen(), stage, 0)),
			"stage %d identical across gen instances" % stage)


func test_elder_identity_is_deterministic() -> void:
	check(Offers.is_elder(ELDER), "e_ prefix reads as an Elder")
	check(not Offers.is_elder("v_1_0_2"), "villagers are not Elders")
	eq(Offers.elder_cell("e_-3_4"), Vector2i(-3, 4), "negative cells parse")
	eq(Offers.elder_id_for_cell(Vector2i(-3, 4)), "e_-3_4", "id round trips")
	eq(Offers.elder_anchor(ELDER), Vector2i(96, 32), "anchor is the cell centre")
	check(Offers.village_has_elder(SEED, Vector2i.ZERO), "the spawn ring is forced")
	for i in 40:
		var cell := Vector2i(i - 20, 7)
		eq(Offers.village_has_elder(SEED, cell), Offers.village_has_elder(SEED, cell),
			"elder existence stable for %s" % cell)
	var elders := 0
	for i in 200:
		if Offers.village_has_elder(SEED, Vector2i(i, 31)):
			elders += 1
	check(elders > 0 and elders < 200, "elders are neither absent nor everywhere (%d)" % elders)
	# An Elder always has work, and answering that never touches the world.
	var offer := Offers.resolve(SEED, ELDER)
	eq(str(offer["type"]), Offers.OFFER_QUEST, "elders always offer a quest")
	check(bool(offer.get("elder", false)), "the offer is flagged as an Elder's")


# --- Chains ------------------------------------------------------------------

func test_chain_arc_and_stage_exposure() -> void:
	var gen := _full_gen()
	var length := Offers.chain_length(SEED, ELDER, 0)
	check(length >= 3 and length <= 5, "chain length inside its configured band (%d)" % length)
	var quests := _chain_quests(gen, 0)
	eq(quests.size(), length, "one quest per stage")
	eq(str(quests[0]["kind"]), Offers.KIND_DELVE, "a chain opens by naming the place")
	eq(str(quests[length - 1]["kind"]), Offers.KIND_SLAY_BOSS, "and closes on the boss")
	var retrieves := 0
	for stage in length:
		var quest: Dictionary = quests[stage]
		eq(int(quest["stage"]), stage, "stage index carried on the quest")
		eq(int(quest["stage_count"]), length, "stage total carried on the quest")
		check(bool(quest.get("chain", false)), "stage %d marked as a chain quest" % stage)
		check(int(quest["count"]) >= 1, "stage %d has a positive target" % stage)
		check(not (quest["reward"] as Dictionary).is_empty(), "stage %d pays something" % stage)
		check(int(quest["xp"]) > 0, "stage %d pays xp" % stage)
		eq(str(quest["target_kind"]), Offers.TARGET_DUNGEON, "stage %d names a dungeon" % stage)
		check(str(quest["dungeon_id"]) != "", "stage %d carries a dungeon id" % stage)
		check(str(quest["target_name"]) != "", "stage %d names its place" % stage)
		eq((quest["target_pos"] as Array).size(), 2, "stage %d has a waypoint" % stage)
		if str(quest["kind"]) == Offers.KIND_RETRIEVE:
			retrieves += 1
	check(retrieves <= 1, "at most one retrieve per chain")
	# The offer exposes where in the chain the player is without opening a quest.
	var offer := Offers.elder_offer(SEED, ELDER, _ctx(gen, 2, 0))
	eq(int(offer["stage"]), 2, "offer exposes the stage index")
	eq(int(offer["stage_count"]), length, "offer exposes the stage total")
	eq(offer["quest"], quests[2], "offer exposes the current stage's quest")
	check(not bool(offer["complete"]), "mid-chain is not complete")


func test_chain_targets_walk_outward() -> void:
	var gen := _full_gen()
	var quests := _chain_quests(gen, 0)
	var last_tier := 0
	for quest in quests:
		var tier := int((quest as Dictionary)["dungeon_tier"])
		check(tier >= last_tier, "stage tiers never step back (%d after %d)" % [tier, last_tier])
		last_tier = tier
	eq(str(quests[0]["dungeon_id"]), "g_2_0", "the first stage targets the nearest dungeon")
	eq(str(quests[quests.size() - 1]["dungeon_id"]), "g_4_2", "the last targets the farthest")


func test_rewards_escalate_with_stage_and_rank() -> void:
	var cap := float(Balance.quests().get("chain_reward_scale_cap", 8.0))
	var previous := 0.0
	for stage in 6:
		var scale := Offers.reward_scale(stage, 0)
		check(scale >= previous, "reward scale never shrinks with the stage")
		check(scale <= cap + 0.001, "reward scale respects its cap")
		previous = scale
	check(Offers.reward_scale(1, 6) > Offers.reward_scale(1, 0), "rank raises the same stage")
	check(Offers.xp_scale(4, 20) > cap, "xp keeps growing after items stop")
	# Crystals are the crafting tree's gate item and must never inflate.
	var scaled := Offers.scaled_reward({"rare_ore": 30, "darkness_crystal": 2}, 4.0)
	eq(int(scaled["rare_ore"]), 120, "bulk resources scale")
	eq(int(scaled["darkness_crystal"]), 2, "gate items do not scale")
	# And the same errand run later in the world pays more.
	var early: Dictionary = _chain_quests(_full_gen(), 0)[0]["reward"]
	var late: Dictionary = _chain_quests(_full_gen(), 8)[0]["reward"]
	check(int(late.get("rare_ore", 0)) > int(early.get("rare_ore", 0)),
		"a later chain pays better for the same stage")


func test_capstone_pays_once_then_falls_back() -> void:
	var pool: Array = Balance.quests().get("chain_capstone", {}).get("pool", [])
	var first := Offers.chain_capstone(ELDER, 0, 5, 0, [])
	eq(str(first["unique"]), str(pool[0]), "a long chain pays the capstone relic")
	eq(str(first["source_key"]), "chain:%s:0" % ELDER, "source key identifies the chain")
	var again := Offers.chain_capstone(ELDER, 1, 5, 3, pool)
	eq(str(again["unique"]), "", "an exhausted pool pays no second copy")
	check(not (again["reward"] as Dictionary).is_empty(), "it pays goods instead")
	check(int(again["xp"]) > 0, "and xp")
	var short_chain := Offers.chain_capstone(ELDER, 0, 3, 0, [])
	eq(str(short_chain["unique"]), "", "a short chain does not earn the relic")


func test_chain_bookkeeping_promotes_the_elder() -> void:
	var log := QuestLog.new()
	eq(log.chain_state(ELDER), {}, "no chain before one starts")
	eq(int(log.chain_context(ELDER)["chain_index"]), 0, "first chain is index 0")
	log.begin_chain(ELDER, 4)
	eq(int(log.chain_stage(ELDER)), 0, "a chain starts at stage 0")
	eq(int(log.chain_stage_count(ELDER)), 4, "and remembers its length")
	log.advance_chain(ELDER)
	log.advance_chain(ELDER)
	eq(int(log.chain_stage(ELDER)), 2, "stages advance one at a time")
	check(not log.chain_complete(ELDER), "not complete mid-chain")
	log.advance_chain(ELDER)
	log.advance_chain(ELDER)
	check(log.chain_complete(ELDER), "complete once every stage is turned in")
	log.finish_chain(ELDER)
	eq(int(log.chain_rank), 1, "finishing a chain raises the world's rank")
	eq(int(log.chains_completed(ELDER)), 1, "and the Elder's own count")
	check(not log.is_completed(ELDER), "an Elder is promoted, never retired")
	eq(int(log.chain_context(ELDER)["chain_index"]), 1, "his next chain is index 1")
	# The frozen rank must not move under a chain already in progress.
	log.begin_chain(ELDER, 3)
	log.chain_rank = 9
	eq(int(log.chain_context(ELDER)["rank"]), 1, "rank is frozen at chain start")


# --- The new quest kinds -----------------------------------------------------

func test_delve_progress_and_turn_in() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	var quest: Dictionary = _chain_quests(_full_gen(), 0)[0]
	log.start(quest)
	check(not log.is_ready(ELDER, inventory), "a delve starts unfulfilled")
	log.record_dungeon_entered("g_9_9")
	eq(int(log.active[ELDER]["progress"]), 0, "the wrong dungeon does not count")
	check(Offers.progress_text(quest).contains("the Ashen Warrens"),
		"an unfinished delve names the place it wants")
	log.record_dungeon_entered(str(quest["dungeon_id"]))
	check(log.is_ready(ELDER, inventory), "arriving completes the delve")
	log.record_dungeon_entered(str(quest["dungeon_id"]))
	eq(int(log.active[ELDER]["progress"]), int(quest["count"]), "progress never overshoots")
	var reward := log.turn_in(ELDER, inventory)
	check(not reward.is_empty(), "the delve pays out")
	check(not log.is_active(ELDER), "and closes")
	check(not log.is_completed(ELDER), "a chain stage does not retire its giver")


func test_slay_boss_progress_and_turn_in() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	log.start({"villager_id": ELDER, "kind": Offers.KIND_SLAY_BOSS, "count": 1,
		"progress": 0, "reward": {"rare_ore": 30}, "chain": true,
		"dungeon_id": "g_4_2", "boss": "dread_heart"})
	log.record_boss_killed("g_2_0", "dread_heart")
	eq(int(log.active[ELDER]["progress"]), 0, "another dungeon's boss does not count")
	log.record_boss_killed("g_4_2", "dread_heart")
	check(log.is_ready(ELDER, inventory), "the named boss counts")
	eq(log.turn_in(ELDER, inventory), {"rare_ore": 30}, "reward returned")
	eq(inventory.count("rare_ore"), 30, "reward paid")


func test_retrieve_is_inventory_gated_and_never_confiscates() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	var item := Offers.retrieve_item_for_tier(2)
	check(item != "", "a tier names a retrievable unique")
	log.start({"villager_id": ELDER, "kind": Offers.KIND_RETRIEVE, "item": item,
		"count": 1, "progress": 0, "reward": {"rare_ore": 24}, "chain": true,
		"consume": false, "dungeon_id": "g_3_1"})
	check(not log.is_ready(ELDER, inventory), "not ready empty-handed")
	inventory.add(item, 1)
	log.record_item_gained(item, 1)
	eq(int(log.active[ELDER]["progress"]), 1, "carrying it shows as progress")
	check(log.is_ready(ELDER, inventory), "ready once carried")
	log.turn_in(ELDER, inventory)
	eq(inventory.count(item), 1, "the relic is shown, not surrendered")
	eq(inventory.count("rare_ore"), 24, "reward paid")


func test_dungeon_scoped_kills_cannot_be_farmed_elsewhere() -> void:
	var log := QuestLog.new()
	log.start({"villager_id": ELDER, "kind": Offers.KIND_KILL, "enemy": "",
		"count": 2, "progress": 0, "reward": {"rare_ore": 18}, "chain": true,
		"dungeon_id": "g_2_0"})
	log.record_kill("zombie")
	log.record_kill("wolf", "g_4_2")
	eq(int(log.active[ELDER]["progress"]), 0, "kills outside the target do not count")
	log.record_kill("wolf", "g_2_0")
	log.record_kill("rot_bloat", "g_2_0")
	eq(int(log.active[ELDER]["progress"]), 2, "any dweller of the target counts")
	check(Offers.progress_text(log.active[ELDER]).contains("2 of 2"),
		"the progress line counts what is done")
	# The legacy shape — a species, no place — must behave exactly as it did.
	var legacy := QuestLog.new()
	legacy.start({"villager_id": "v_1_1_0", "kind": "kill", "enemy": "zombie",
		"count": 2, "progress": 0, "reward": {"wood": 5}})
	legacy.record_kill("wolf")
	eq(int(legacy.active["v_1_1_0"]["progress"]), 0, "wrong species still ignored")
	legacy.record_kill("zombie")
	eq(int(legacy.active["v_1_1_0"]["progress"]), 1, "right species still counts anywhere")


func test_waypoints_switch_from_the_door_to_the_deep() -> void:
	var quest: Dictionary = _chain_quests(_full_gen(), 0)[0]
	eq(Offers.target_of(quest), Vector2i(150, 60), "outside, the compass shows the way in")
	eq(Offers.target_of(quest, "g_2_0"), Vector2i(156, 54), "inside, it shows the deep")
	eq(Offers.target_of({}), Vector2i.MAX, "a quest with no place points nowhere")
	var log := QuestLog.new()
	log.start(quest)
	eq(log.tracked_quest(Vector2i.ZERO), quest, "the only targeted quest is tracked")
	eq(log.tracked_id, ELDER, "and remembered")


# --- Degradation -------------------------------------------------------------

func test_elders_survive_a_dungeonless_world() -> void:
	var bare := FakeGen.new()
	var area := FakeArea.new()
	area.id = "d2_1_0"
	area.center = Vector2i(120, 40)
	area.radius = 40
	bare.areas = [area]
	for stage in 5:
		var quest: Dictionary = Offers.elder_offer(SEED, ELDER, _ctx(bare, stage, 1))["quest"]
		check(not quest.is_empty(), "stage %d still produces work" % stage)
		check(str(quest["kind"]) in [Offers.KIND_KILL, Offers.KIND_FETCH],
			"stage %d degrades to a kind that needs no dungeon" % stage)
		eq(str(quest["dungeon_id"]), "", "stage %d is unscoped" % stage)
		eq(str(quest["target_kind"]), Offers.TARGET_DARK, "stage %d points at the dark" % stage)
		eq(quest["target_pos"], [120, 40], "stage %d aims at the darkness" % stage)
		check(int(quest["count"]) >= 1, "stage %d is completable" % stage)
		check(not (quest["reward"] as Dictionary).is_empty(), "stage %d pays" % stage)
	# Nothing out there at all: still a quest, still no crash.
	for gen: Variant in [FakeGen.new(), null]:
		var quest: Dictionary = Offers.elder_offer(SEED, ELDER, _ctx(gen, 2, 0))["quest"]
		eq(str(quest["kind"]), Offers.KIND_FETCH, "an empty world asks for materials")
		check(str(quest["item"]) != "", "and names one")
		eq(str(quest["target_kind"]), Offers.TARGET_NONE, "with nowhere to point")
		eq(quest["target_pos"], [], "and no waypoint")
		check(int(quest["xp"]) > 0, "and still pays xp")


func test_dark_fallback_pays_less_than_the_dungeon() -> void:
	var bare := FakeGen.new()
	var area := FakeArea.new()
	area.id = "d2_1_0"
	area.center = Vector2i(120, 40)
	area.radius = 40
	bare.areas = [area]
	var dark: Dictionary = Offers.elder_offer(SEED, ELDER, _ctx(bare, 1, 0))["quest"]
	var deep: Dictionary = Offers.elder_offer(SEED, ELDER, _ctx(_full_gen(), 1, 0))["quest"]
	if str(dark["kind"]) == str(deep["kind"]):
		check(int(dark["xp"]) < int(deep["xp"]), "an easier errand pays less xp")


# --- Persistence -------------------------------------------------------------

func test_quest_log_round_trip_including_chains() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	log.start(_chain_quests(_full_gen(), 0)[0])
	log.record_dungeon_entered("g_2_0")
	log.begin_chain(ELDER, 4)
	log.advance_chain(ELDER)
	log.chains_done["e_9_9"] = 2
	log.chain_rank = 3
	log.tracked_id = ELDER
	log.start({"villager_id": "v_5_5_0", "kind": "fetch", "item": "wood",
		"count": 1, "progress": 0, "reward": {"rare_ore": 6}})
	inventory.add("wood", 4)
	log.turn_in("v_5_5_0", inventory)

	# Through real JSON, because that is what the save file does: a Vector2i
	# smuggled into a quest would survive duplicate(true) and die here.
	var encoded: Variant = JSON.parse_string(JSON.stringify(log.export_state()))
	check(typeof(encoded) == TYPE_DICTIONARY, "state survives JSON")
	var restored := QuestLog.new()
	restored.import_state(encoded)
	eq(int(restored.active[ELDER]["progress"]), 1, "quest progress preserved")
	eq(restored.active[ELDER]["target_pos"], [150, 60], "waypoint preserved")
	eq(int(restored.chain_stage(ELDER)), 1, "chain stage preserved")
	eq(int(restored.chain_stage_count(ELDER)), 4, "chain length preserved")
	eq(int(restored.chain_rank), 3, "chain rank preserved")
	eq(int(restored.chains_completed("e_9_9")), 2, "finished chains preserved")
	eq(restored.tracked_id, ELDER, "tracked quest preserved")
	check(restored.is_completed("v_5_5_0"), "retirement preserved")
	check(not restored.is_completed(ELDER), "the Elder is still open for business")


func test_legacy_state_still_loads() -> void:
	var log := QuestLog.new()
	log.import_state({
		"active": {"v_1_2_0": {"villager_id": "v_1_2_0", "kind": "kill",
			"enemy": "zombie", "count": 3, "progress": 1, "reward": {"wood": 15}}},
		"completed": [{"villager_id": "v_0_0_1", "kind": "fetch", "item": "wood",
			"count": 20, "progress": 0, "reward": {"rare_ore": 6}}],
	})
	check(log.is_active("v_1_2_0"), "v1 active quests load")
	eq(int(log.active["v_1_2_0"]["progress"]), 1, "v1 progress loads")
	check(log.is_completed("v_0_0_1"), "v1 history seeds the retirement set")
	eq(int(log.chain_rank), 0, "chains default to empty")
	eq(log.chains, {}, "no chains in a v1 save")


func test_retirement_survives_a_capped_history() -> void:
	var log := QuestLog.new()
	var inventory := Inventory.new()
	var cap := int(Balance.quests().get("completed_history_max", 60))
	var total := cap + 10
	for i in total:
		var vid := "v_9_%d_0" % i
		log.start({"villager_id": vid, "kind": "kill", "enemy": "zombie",
			"count": 1, "progress": 1, "reward": {"wood": 1}})
		log.turn_in(vid, inventory)
	eq(log.completed.size(), cap, "the display history is bounded")
	for i in total:
		check(log.is_completed("v_9_%d_0" % i), "villager %d stays retired" % i)
	check(not log.is_completed("v_9_%d_0" % total), "an untouched villager still has work")
