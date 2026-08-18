class_name Salt
## Central registry of deterministic-hash salts.
##
## Every [Det] call in the codebase must pass one of these constants — never a
## numeric literal. Salts partition the hash space so two unrelated systems that
## hash the same coordinates can never produce correlated decisions (which would
## show up as, say, every chest sitting on top of every ore vein).
##
## Ranges are reserved per subsystem so new mechanics can be added without
## auditing the whole file:
##
##   100-199  villages          500-549  loot tables
##   200-299  dark areas        550-599  uniques / trinkets
##   300-399  decorations       600-649  dungeon placement & maze
##   400-449  villager offers   650-699  dungeon content
##   450-499  elder quests      700-749  boss
##                              750-799  enemy AI
##                              800-849  spawn director
##                              850-899  drops
##                              900-949  consumables & effects
##
## Rule: a site that rolls more than once per (seed, parts) declares one named
## salt per roll. Deriving a second salt as `SALT + 1` is banned — it silently
## aliases onto the neighbouring constant.

# --- 100-199 villages --------------------------------------------------------
const VILLAGE_EXIST := 101
const VILLAGE_POS_Q := 102
const VILLAGE_POS_R := 103
const VILLAGE_BUILDING := 104
const VILLAGE_BUILDING_EXT := 105
const VILLAGE_SPOKE := 106
const VILLAGE_SPOKE_LEN := 107
const VILLAGER_COUNT := 108
const VILLAGER_SLOT := 109
const VILLAGE_ELDER := 110

# --- 200-299 dark areas ------------------------------------------------------
const DARK_EXIST := 201
const DARK_POS_Q := 202
const DARK_POS_R := 203
const DARK_RADIUS := 204
const DARK_BARRIER_GAP := 205
const DARK_HOARD_DIR := 206
const DARK_HOARD_SPREAD := 207

# --- 300-399 decorations -----------------------------------------------------
const DECOR_CHEST := 301
const DECOR_ORE := 302
const DECOR_TREE := 303
const DECOR_BOULDER := 304
const DECOR_REED := 305
const DECOR_GLOWCAP := 306
const DECOR_IRONWOOD := 307
const DECOR_VOID_VEIN := 308
const DECOR_BONE_PILE := 309

# --- 400-449 villager offers -------------------------------------------------
const OFFER_TYPE := 401
const QUEST_KIND := 402
const QUEST_INDEX := 403
const TRADE_INDEX := 404

# --- 450-499 elder quests / chains -------------------------------------------
const ELDER_CHAIN_KIND := 451
const ELDER_CHAIN_INDEX := 452
const ELDER_CHAIN_TARGET := 453
const ELDER_CHAIN_REWARD := 454

# --- 500-549 loot tables -----------------------------------------------------
const CHEST_LOOT := 501
const DUNGEON_CHEST_LOOT := 502
const SECRET_LOOT := 503
const BOSS_LOOT := 504
const LOOT_COUNT := 505

# --- 550-599 uniques / trinkets ----------------------------------------------
const UNIQUE_PICK := 551
const UNIQUE_TIER := 552

# --- 600-649 dungeon placement & maze ----------------------------------------
const DUNGEON_EXIST := 601
const DUNGEON_POS_Q := 602
const DUNGEON_POS_R := 603
const DUNGEON_GATE_DIR := 604
const DUNGEON_ORDER := 605
const DUNGEON_BOSS_JITTER_DIR := 606
const DUNGEON_BOSS_JITTER_LEN := 607
const DUNGEON_SECRET_Q := 608
const DUNGEON_SECRET_R := 609
const DUNGEON_BRAID := 610
const DUNGEON_BRAID_DIR := 611
const DUNGEON_NAME_PREFIX := 612
const DUNGEON_NAME_CORE := 613

# --- 650-699 dungeon content -------------------------------------------------
const DUNGEON_ROOM_Q := 651
const DUNGEON_ROOM_R := 652
const DUNGEON_ROOM_KIND := 653
const DUNGEON_ROOM_RADIUS := 654
const DUNGEON_KEY_SLOT := 655
const DUNGEON_CHEST_SLOT := 656
const DUNGEON_ORE_SLOT := 657
const DUNGEON_TRAP := 658
const DUNGEON_BONE_SLOT := 659
const DUNGEON_PILLAR_SLOT := 660
const DUNGEON_SHRINE_SLOT := 661

# --- 700-749 boss ------------------------------------------------------------
const BOSS_ATTACK_PICK := 701
const BOSS_TARGET_SLOT := 702
const BOSS_ADD_SPOT := 703
const BOSS_ROTATE := 704

# --- 750-799 enemy AI --------------------------------------------------------
const AI_WANDER := 751
const AI_WANDER_DIR := 752
const AI_STRAFE := 753
const AI_STRAFE_PICK := 754
const AI_KITE := 755
const AI_ERRATIC := 756
const AI_ERRATIC_SIDE := 757
const AI_MARK := 758
const AI_FREE_HEX := 759

# --- 800-849 spawn director --------------------------------------------------
const SPAWN_ROLL := 801
const SPAWN_POS_Q := 802
const SPAWN_POS_R := 803
const SPAWN_TYPE := 804

# --- 850-899 drops -----------------------------------------------------------
const ENEMY_DROP := 851
const ENEMY_DROP_COUNT := 852

# --- 900-949 consumables & effects -------------------------------------------
const CONSUMABLE_TIE_BREAK := 901
