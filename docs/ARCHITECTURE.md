# Architecture

XenoHeart is built as three strictly layered tiers. The core rule: **the
simulation never knows the view exists**, and **the view never mutates the
simulation** except through its public methods. That is what makes the game
headless-testable, and what makes new mechanics cheap to add.

```
┌─────────────────────────────────────────────────────────────────────┐
│  view / ui  (src/view, src/ui)                    [Node subclasses] │
│  WorldView · Art · PlayerView · EnemyView · BossView · VillagerView │
│  Fx · Sfx · Hud · PauseMenu · 5 pages · TradePopup · ChestReveal    │
│              ▲ 44 signals             │ calls (rotate, craft, …)    │
├──────────────┴────────────────────────▼─────────────────────────────┤
│  simulation  (src/sim, src/world, src/core)   [headless RefCounted] │
│  GameSim ── PlayerState ── Progression · Talents · Relics · Effects │
│     │     ├ Enemy ── EnemyAbility components ── SpawnDirector       │
│     │     ├ Boss ── BossFight ── BossLog                            │
│     │     └ QuestLog · Offers · Crafting · Inventory · Loot         │
│     └── HexWorld ── WorldGen ── DungeonBuilder → DungeonLayout      │
│              DarkTier · Threat · T · Hex · Det · Salt · Balance     │
├─────────────────────────────────────────────────────────────────────┤
│  platform  (src/platform)                                           │
│  Platform autoload ── YTGameWrapper (official) ── browser           │
└─────────────────────────────────────────────────────────────────────┘
```

`src/main/main.gd` is the only file that touches all three tiers: it boots
the platform save flow, owns the tick timer, forwards input to the sim, and
translates sim signals into view/FX/UI reactions.

## The layering rule, and why it is worth the discipline

| Tier | What it is | May reference |
|---|---|---|
| `src/core`, `src/sim`, `src/world` | `RefCounted` subclasses and pure `static` classes. No `Node`, no scene tree, no rendering, no `_process`, no `get_tree()` | Each other, and `data/balance.json` |
| `src/view`, `src/ui` | `Node2D` / `CanvasLayer` subclasses | The sim tier, read-only, plus the public mutators the player's three buttons drive |
| `src/platform` | One autoload plus Google's wrapper | Nothing in the sim |
| `src/main` | The one conductor | All three |

The payoff is measurable: `godot --headless --path . -s res://tests/run_tests.gd`
runs **254 tests / 11 456 checks** against real `GameSim`, `HexWorld`,
`DungeonBuilder` and `Boss` instances with no window, no renderer and no
frame loop. A test constructs a world, force-spawns a creature and steps the
tick pipeline directly. Nothing has to be mocked, because there is nothing
in the way.

The other half of the rule is that the view observes and does not ask.
`GameSim` publishes 44 signals — `player_moved`, `enemy_attacked`,
`chest_opened`, `boss_telegraphed`, `xp_awarded`, `dark_tier_changed`, … —
and `Main._wire_sim()` is the only place any of them is connected. (One
renderer subscribes below that line: `WorldView.setup()` takes
`HexWorld.tile_changed` and `dark_area_removed` directly, because a tile edit
must invalidate exactly one chunk canvas and routing that through `Main`
would buy nothing.) Any number of observers — renderer, HUD, tests, a future
analytics sink — can attach without a line of game logic knowing about it.
The sim never calls up.

One convention inside the sim tier is worth knowing before you read it:
`Enemy.step`, `Interactions.advance_player`, `Combat.player_attack`,
`BossFight.step` and every ability component take `sim` **untyped**
(`func plan(_enemy, _sim)`). Typing it as `GameSim` would make the class
reference graph cyclic, and Godot resolves `class_name` references at parse
time. It is a load-order concession, not a layering hole — those functions
are still part of the simulation and still run headless.

## Module map

### `src/core` — the four things everything else is built from

| Module | Responsibility |
|---|---|
| `hex.gd` (`Hex`) | Axial pointy-top hex math: neighbours, distance, rings, ring areas, line direction, turn steps, pixel conversion. Facing *i* is exactly *i*·60°. `CORNER_OFFSETS` is precomputed so a chunk redraw pays no trig |
| `det.gd` (`Det`) | 32-bit-lane integer hashing: `mix`, `hash_ints`, `value`, `chance`, `range_int`, `weighted_index`. Every procedural decision in the game routes through here |
| `salts.gd` (`Salt`) | The registry of hash salts, in reserved ranges per subsystem. Every `Det` call passes one of these constants; numeric literals are banned |
| `balance.gd` (`Balance`) | Static loader for `data/balance.json` plus typed accessors, `revision()`, and `override_for_tests()`. Deliberately not an autoload, so headless tests can use it without a scene tree |

### `src/sim` — the headless game

| Module | Responsibility |
|---|---|
| `game_sim.gd` (`GameSim`) | Owns the world, player, quests, creatures and the boss fight. `step()` advances exactly one tick; every observable outcome is a signal |
| `types.gd` (`T`) | The frozen `Tile` enum (ids 0–29, append-only) and the compiled property table read from `tiles` — flat lookup arrays plus 64-bit bitmasks |
| `interactions.gd` (`Interactions`) | Everything that happens when the hero walks into something. The only writer of `player.pos` |
| `combat.gd` (`Combat`) | Attack-pattern geometry (`line1`…`spin6`), ray casting, and the player's swing resolution including backswing, Executioner and Rhythm |
| `enemy.gd` (`Enemy`) | One live creature: stats scaled once from its `Threat` rank, aggro/leash, telegraph slot, and an ordered list of ability components |
| `enemy_ability.gd` (`EnemyAbility`) | The component base class: `on_spawn` / `plan` / `modify_damage` / `on_death`, plus a deterministic `roll` helper |
| `enemy_abilities.gd` (`EnemyAbilities`) | Registry mapping a JSON `kind` string to its subclass, built lazily so script load order cannot matter. `register()` lets a test or future module add one without editing the file |
| `spawn_director.gd` (`SpawnDirector`) | What appears where: spawn context per hex, per-band and per-dungeon soft caps beneath the 20-creature ambient cap, and the despawn sweep at 24 tiles. `SplitOnDeath` is the one thing allowed past 20, up to `hard_cap_global` (24) |
| `threat.gd` (`Threat`) | The single scaling authority: distance + dark tier + dungeon tier add into one integer rank that drives HP, damage and XP |
| `loot.gd` (`Loot`) | Deterministic weighted rolls over `loot_tables` and over a creature's `drops` list |
| `consumables.gd` (`Consumables`) | Auto-triggered supplies: one trigger evaluation per tick in a fixed order, with cooldowns parked in `Effects` under `cd:<item_id>` |
| `effects.gd` (`Effects`) | Timed player buffs and debuffs counted in ticks. Deliberately not persisted |
| `inventory.gd` (`Inventory`) | Unlimited counted-item bag with atomic multi-item consumption |
| `crafting.gd` (`Crafting`) | Stateless recipe rules; accepts both the flat `{"wood": 15}` shape and the tiered `{"tier", "category", "yield", "cost"}` shape |
| `player_state.gd` (`PlayerState`) | Position, facing, hidden HP, gear, and the single place that answers "how strong am I" — armour, talents, trinkets and effects fold in here, and the mitigation cap is applied in exactly one spot |
| `progression.gd` (`Progression`) | Level, the integer XP curve, talent points, Echoes, and the first-kill / discovery memories that stop farming old content |
| `talents.gd` (`Talents`) | The four-track, seven-rank catalogue, and `aggregate()` folding owned ranks into one flat modifier dictionary |
| `relics.gd` (`Relics`) | The unique-trinket catalogue plus the persisted source-key `Ledger` that makes a source pay at most once |
| `relic_effects.gd` (`RelicEffects`) | Folds equipped trinkets into one modifier dictionary under the merge rules declared in `relic_rules.mod_merge` |
| `quest_log.gd` (`QuestLog`) | Active, retired and archived quests, plus Elder chain state |
| `offers.gd` (`Offers`) | Pure resolution of what a villager offers (quest / trade / nothing) and of each Elder questline stage |
| `boss.gd` (`Boss`) | The Dread Heart's body: a core plus six limbs indexed by body slot, with the front/flank/rear damage multipliers and socket geometry |
| `boss_fight.gd` (`BossFight`) | The encounter: arena, gear gate, seal, telegraph scheduling and freezing, phases, adds, enrage, motes, loot |
| `boss_log.gd` (`BossLog`) | The only persisted boss state — defeated flags and attempt counts, which drive the mercy ramp |
| `save_codec.gd` (`SaveCodec`) | Wiring only: which live object writes and reads which save section |
| `save_migrations.gd` (`SaveMigrations`) | Pure, total version steps (Dictionary in, Dictionary out) and the owner of `CURRENT_VERSION` |

### `src/sim/abilities` — the behaviour components

Each file holds several small `EnemyAbility` subclasses as inner classes.

| Module | Components |
|---|---|
| `locomotion.gd` (`Locomotion`) | `Approach`, `Strafe`, `Kite`, `Erratic`, `PhaseMove`, `SlowTurn` |
| `melee.gd` (`Melee`) | `MeleeBump`, `MeleeHeadOn`, `TelegraphedSlam`, `AmbushMark` |
| `ranged.gd` (`Ranged`) | `RangedLine` |
| `support.gd` (`Support`) | `ArmorArc`, `AuraShield`, `DeathBurst`, `SplitOnDeath` |

### `src/world` — generation and runtime overlay

| Module | Responsibility |
|---|---|
| `world_gen.gd` (`WorldGen`) | Deterministic infinite chunk generation. Seven layers per tile: base terrain, dungeon layout, village, dark-area shaping, spawn safety, the data-driven decoration table, hoards. Villages, dark areas and dungeons sit on sparse feature cells; priority is village > dungeon > dark area |
| `world.gd` (`HexWorld`) | The runtime overlay: lazily generated chunk cache plus player-made deltas (tile changes, partial yields, opened chests, broken crystals, dungeon keys). Also the answering service for spatial questions — depth tier, dungeon membership, past-a-gate, threat rank (memoised, bounded at 4 096 entries) |
| `dark_tier.gd` (`DarkTier`) | The four depth bands and everything that varies with depth: spawn table, soft cap, aggro bonus, chase leash, chest table, decor multiplier, veil strength. Membership is permille integer arithmetic |
| `dungeon_site.gd` (`DungeonSite`) | The cheap placement record — id, centre, tier, node and tile radii, entrance, name — that answers "is there a dungeon near here" without carving one |
| `dungeon_builder.gd` (`DungeonBuilder`) | Carves one dungeon in seven passes: reserve, prune, carve, rooms, braid, specials, raster. 2.7 ms at tier 1; 7.3 ms average and 10.1 ms worst at tier 5 |
| `dungeon_layout.gd` (`DungeonLayout`) | The carved result: a dense `PackedByteArray` raster with O(1) `index_of`, plus the named landmarks (keys, gates, secret walls, rooms, boss centre). Carries no mutable state, so it can be evicted from the LRU and rebuilt at any time |

### `src/view` — code-drawn presentation

| Module | Responsibility |
|---|---|
| `world_view.gd` (`WorldView`) | One `ChunkCanvas` per loaded chunk. Each canvas batches its 256 tiles into one `RenderingServer` triangle array (fills) + one multiline (grid) + two more multilines inside a dungeon (masonry, floor grit) + sparse feature glyphs, redrawn only when a tile changes. Chunks are built from a nearest-first queue, at most two per frame |
| `art.gd` (`Art`) | The shared ink-look drawing library: every tile glyph, item icon, creature body and UI shape. Terrain dispatch is on the tile's *glyph name*, never its id, and fills are compiled into one flat `PackedColorArray` |
| `player_view.gd` (`PlayerView`) | The hero: upright chibi body, rotating held weapon, facing arrow, and the diegetic golden XP ring on the ground |
| `enemy_view.gd` (`EnemyView`) | One node for all seven creature types, configured from a table (`orientation`, `marker`, `phase_alpha`, `swell_at`) rather than seven scenes |
| `boss_view.gd` (`BossView`) | The seven-hex body in exactly two canvas items: a rotating ring drawing all six limbs in local space, and an unrotated core |
| `villager_view.gd` (`VillagerView`) | A villager or the taller robed Elder, with the overhead quest/trade badge |
| `fx.gd` (`Fx`) | Self-freeing effect nodes: slashes, poofs, floating text, crystal and death bursts, telegraph paint, shepherd tethers, XP motes, the level-up fanfare |
| `sfx.gd` (`Sfx`) | Procedurally synthesized `AudioStreamWAV` cues, with a per-cue re-trigger floor so four wind-ups on one tick do not stack into a chord |

### `src/ui` — everything behind the pause button

| Module | Responsibility |
|---|---|
| `hud.gd` (`Hud`) | The three controls, and everything the player is told without pressing anything: red vignette, gloom veil, crystal compass, boss bar, talent dot, supply pips, toasts |
| `pause_menu.gd` (`PauseMenu`) | The radial menu — four spec'd buttons around the hero, plus the hero portrait itself as the fifth affordance |
| `character_screen.gd` (`CharacterScreen`) | Level, XP, Echoes, heart pips, derived stats in words, and the four talent cards |
| `inventory_screen.gd` (`InventoryScreen`) | Everything carried, sectioned by kind; owner of the Auto-use toggles |
| `crafting_screen.gd` (`CraftingScreen`) | Category tabs × tier headings, with locked recipes shown and named. Also owns the "what does this item do, in words" vocabulary the other pages call into |
| `equipment_screen.gd` (`EquipmentScreen`) | Weapon, armour, the one trinket socket, and a read-only tools footer |
| `quests_screen.gd` (`QuestsScreen`) | The Elder chain first, then errands, then finished work; every place-quest prints a bearing and distance |
| `trade_popup.gd` (`TradePopup`) | Modal trade offer; Accept disabled when unaffordable |
| `chest_reveal.gd` (`ChestReveal`) | The treasure moment; ticks are held by `Main` while it plays |
| `ui_kit.gd` (`UiKit`) | Shared palette, panels, buttons and the minimum touch-target rule |

### `src/platform` and `src/main`

| Module | Responsibility |
|---|---|
| `platform.gd` (`Platform`, autoload) | Picks the save backend (YouTube `saveData` / `localStorage` / `user://`), runs the Playables lifecycle, applies the mute policy, re-emits pause/resume, and latches a pause that arrives during boot |
| `ytgame/YTGameWrapper.gd` (autoload) | Google's official wrapper, verbatim except for two documented Godot 4.7 patches (see [PLAYABLES.md](PLAYABLES.md)) |
| `main.gd` (`Main`) | Scene root and conductor: boot, tick timer, input, the four game states (`BOOTING`, `RUNNING`, `PAUSED`, `DIALOG`), and the signal-to-presentation translation table |

## The tick pipeline

`GameSim.step()` is a fixed, documented order. Every entry below is one line
in that function, in this sequence:

```
 1  tick_count += 1
 2  player.effects.tick()          expire timed buffs, so a "1 tick" effect
                                   is worth exactly one full tick
 3  _restore_tiles()               retracted hazard tiles come back
 4  Interactions.advance_player()  step one hex, or bump-resolve what blocks it
 5  Combat.player_attack()         the automatic swing
 6  _enemies_act()                 every creature, in sorted id order
 7  boss_fight.step()              resolve painted attacks → move the body →
                                   phase/enrage bookkeeping → paint the next
 8  Consumables.tick()             auto-triggered supplies, after all creature
                                   action so "surrounded" means what the
                                   player just watched happen
 9  _aegis_pulse()                 the Warden capstone
10  SpawnDirector.update()         spawn + despawn (despawn only during a fight)
11  _flush_xp()                    one batched award, one level-up beat
12  player.tick_regen()
13  _resolve_pending_death()
14  _report_depth()                dark_tier_changed, only on a band crossing
15  autosave counter → save_requested
16  ticked
```

Three of those orderings are load-bearing rather than arbitrary.

**The player acts (4, 5) before creatures do (6, 7).** Every telegraph in the
game — a spitter's beam, a sentinel's slam, a stalker's mark, every boss
attack — is painted one full tick ahead and resolved on the next one. Because
the player's move and swing land first, and because rotation is instant and
unlimited between ticks, one input is always enough to answer a warning the
player has seen. Reverse this and telegraphs become announcements.

**The boss acts last (7), after ordinary creatures (6).** `GameSim` tracks
creature occupancy in `_enemy_positions`, a strict one-hex-to-one-id map that
`_enemies_act()` keeps exact as each creature moves. The Dread Heart occupies
seven hexes at once and therefore cannot live in that map; its footprint is
queried through the predicates `BossFight.blocks()` and
`blocks_for_enemies()` instead. Running the body after the map is settled for
the tick means every add has already claimed its hex, so the predicate is
answering against a stable world rather than a half-updated one.

**Death is recorded, never resolved inline (13).** `damage_player()` sets
`_pending_death` and returns; the respawn happens at a fixed point near the
end of the tick. Damage can arrive from inside a creature's ability, from a
hazard tile during the move, or from the boss's footprint loop — and
respawning mid-loop would teleport the player out from under the iteration
that is standing on them. The same fixed point is where the death XP penalty
applies, where an active boss fight is ended, and where chasers inside the
spawn-safe radius are evicted (no weapon pattern covers the player's own hex,
so a spawn camper would be unhittable).

## Extension seams

Three things a contributor will actually add. Each is deliberately shaped so
the cost is bounded and the schema tests catch a half-finished job.

### 1. A new tile

| Step | File | Note |
|---|---|---|
| Append the enum member | `src/sim/types.gd` | Next free id, plus its `NAMES` entry, plus `TILE_COUNT`. **Never renumber**: tile ints go raw into chunk byte arrays and into save deltas. Ids 30–63 are reserved, and `TILE_COUNT ≤ 63` is what keeps every boolean property one shift and one mask |
| Add the properties | `data/balance.json → tiles.<ENUM_NAME>` | `walkable`, `interactable`, `blocks_sight`, `dungeon`, `dark_only`, `gather: {item, yield}`, `hazard: {damage, retract_ticks}`, `fill`, `dark_fill`, `glyph` |
| Draw it | `src/view/art.gd → hex_feature()` | One `match` arm on the *glyph name* |
| Optionally place it | `data/balance.json → world.decor` | An ordered rule: `tile`, `chance`, `salt`, `dark_tier_min` / `dark_tier_max`, `near_tile`, `near_radius`. First matching rule wins. A new salt name also needs a `Salt` constant and an arm in `WorldGen._salt_of` |

Nothing else. `T` recompiles its lookup arrays and bitmasks from the JSON;
`Art` recompiles its fill table; `WorldView` derives the tile's render class
(`GLYPH` / `WALL` / `FLOOR` / `BARE`) from the glyph name, so a batched
dungeon tile stays batched; `Interactions` needs a `match` arm **only** if
bumping it does something other than gather (`gather_item != ""` is already
handled generically). `tests/test_tiles.gd` fails loudly if the config entry
is missing, if an interactable is also walkable, or if a gathering node
forgets its yield.

*Worked example — `GLOWCAP`:* enum id 11, one `tiles.GLOWCAP` entry
(`interactable`, `dark_only`, `gather: {item: glow_cap, yield: 2}`, two
fills, `glyph: "glowcap"`), one `hex_feature` arm, one `world.decor` rule
under `Salt.DECOR_GLOWCAP`. No branch anywhere in the simulation.

### 2. A new creature

The common case costs **zero GDScript**. A creature is a `balance.json →
enemies.<id>` entry whose `abilities` array composes already-registered
ability kinds, walked in order each tick until one returns `ACTED`:

```jsonc
"bile_spitter": {
  "hp": 4, "damage": 1, "attack_period_ticks": 3, "move_period_ticks": 1,
  "aggro_range": 10, "xp": 22, "scales_with_threat": true,
  "abilities": [
    { "kind": "kite",        "trigger_distance": 1, "chance": 0.85 },
    { "kind": "ranged_line", "min_range": 2, "max_range": 4, "damage": 1,
      "enemy_damage": 1, "reposition": true, "telegraph_ticks": 1 },
    { "kind": "melee_bump",  "damage": 1, "reach": 1 },
    { "kind": "approach",    "desired_distance": 2 }
  ],
  "drops": [ { "item": "gloom_sinew", "count": 1, "chance": 0.6 } ]
}
```

Order is the design: passive components (`armor_arc`, `aura_shield`) always
`PASS` so the movement after them still runs, and the fallback locomotion
goes last. Then add a weight in one or more `spawn_tables`, one body function
in `Art`, and one `match` arm in `EnemyView.Body._draw`. Anything unusual
about how it is drawn — `orientation: "rotated"`, `marker: "shield"`,
`phase_alpha` — is a `view` block in the same JSON entry.

A genuinely new *mechanic* is exactly two more things: one `EnemyAbility`
subclass in `src/sim/abilities/`, and one line in the table inside
`EnemyAbilities._build()`. The subclass overrides whichever of `on_spawn`,
`plan`, `modify_damage` and `on_death` it needs, reads its tuning through
`cfg_int` / `cfg_float` / `cfg_bool`, and takes its randomness from
`EnemyAbility.roll()` (a `Det` hash of the creature's hex, the tick and its
id) so its decision never depends on how many other creatures rolled first.
No edit to `Enemy`, `GameSim`, any renderer or any UI screen.

`tests/test_balance_schema.gd` asserts every declared ability kind is
registered and every spawn-table entry names a real creature;
`tests/test_enemies.gd` asserts every registered kind builds and every
creature builds with its declared abilities. An unknown kind warns and is
skipped rather than crashing — data must never take the game down.

### 3. A new item

One `data/balance.json → items.<id>` entry is the whole identity:

```jsonc
"bramble_whip": {
  "name": "Bramble Whip", "kind": "weapon", "tier": 1,
  "icon": { "shape": "whip", "tint": "#6f9a4a" },
  "flavor": "Two lashes, one to each side. Walk right past your problems."
}
```

`kind` is one of `resource`, `material`, `weapon`, `armor`, `tool`,
`consumable`, `trinket`, `key` — it decides which inventory section and which
equipment slot the item belongs to. `icon.shape` picks one of 31 hand-drawn
silhouettes in `Art._icon_shape` (`gem`, `shard`, `ingot`, `whip`, `bolt`,
`flask`, `amulet`, `key`, …) tinted by `icon.tint`, so 49 new items cost zero
new icon code. Only a handful of first-build items keep bespoke drawings.

Then it needs behaviour and a way in:

| If it is a… | Add |
|---|---|
| Weapon | a `weapons.<id>` entry naming a `patterns` entry, `damage`, `period_ticks` |
| Armour | an `armors.<id>` entry (`bonus_hp`, and optionally `thorns`, aggro, regen, dark-resist) |
| Tool | a `tools.<id>` entry (a `gather_bonus` map, or a flag like `secret_bump_override`) — tools are never equipped, the best one owned applies |
| Supply | a `consumables.<id>` entry with a `trigger` and an `effect`, plus its slot in `consumable_order` |
| Trinket | a `uniques.<id>` entry, and a merge rule in `relic_rules.mod_merge` for every mod key it uses |

And it needs a source: a `recipes.<id>` entry, or an entry in a
`loot_tables.*` table, or a creature `drops` line, or a `trades` payout.
`tests/test_balance_schema.gd` closes the recipe graph over everything the
world hands out — gather yields, loot tables, drops, trades, the dungeon key,
the boss drop, the crystal — and fails if any item or recipe is unreachable.
A dead item the player will hunt for forever is the failure that test exists
to prevent. It also checks every recipe ingredient is a real item, every
weapon pattern exists, no chest pays out a `darkness_crystal`, and every
unique mod key has a declared merge rule.

## The determinism contract

The rule: **anything that can reach persisted state must be a hash, not
engine RNG.** Persisted state is the inventory, quests, XP, world deltas,
broken crystals, the relic ledger and the boss ledger — so in practice this
covers terrain, decorations, villages, dark areas, dungeon carving, chest and
drop loot, villager offers and Elder chains, spawn positions and types, boss
attack selection, and every ability decision.

Every one of those calls `Det.value` / `Det.chance` / `Det.range_int` /
`Det.weighted_index` with a `Salt` constant. `Det` masks to 32-bit lanes
after each multiply, so a save produces the same world on wasm, on x86 and on
ARM. `Det.hash_ints` also mixes the upper 32-bit half before folding it in:
a plain XOR of the arithmetic-shift lane would make `fold(v) == fold(-v-1)`
and mirror every generation decision across the coordinate axes.

`sim.rng` (a `RandomNumberGenerator` seeded from the world seed) has exactly
**one** legitimate consumer left: which flavour line an idle villager says,
in `Main._on_villager_talked`. Nothing reads it back, nothing saves it. If a
second consumer ever appears, that is a bug — and it is a mechanically caught
one: `tests/test_determinism.gd` replays a fixed 400-tick input script under
one seed twice and demands identical position, inventory, XP and world
deltas, which finds an engine-RNG call in persisted state far more reliably
than reading the code does.

Three related disciplines hold the rest of the line:

- **Iteration order is never trusted.** `_enemies_act()` sorts creature ids
  before stepping them, so Dictionary order cannot change a tick's outcome.
- **Identity keys must survive a reload.** Creature drops are hashed from
  `(position, tick)`, never from the creature id — `_next_enemy_id` restarts
  at 1 after loading, and drops land in a persisted inventory.
- **Comparisons stay integral.** Dark-area band membership, threat scaling,
  the XP curve, talent and relic modifiers, enrage cooldowns and mitigation
  are all integer or permille arithmetic, so nothing depends on float
  rounding.

### How the salt space is partitioned

Salts exist so two unrelated systems hashing the same coordinates cannot
produce correlated decisions — otherwise every chest would sit on top of
every ore vein. `src/core/salts.gd` reserves a range per subsystem so a new
mechanic can claim constants without auditing the whole file:

| Range | Subsystem | Example constants |
|---|---|---|
| 100–199 | villages | `VILLAGE_EXIST`, `VILLAGER_SLOT`, `VILLAGE_ELDER` |
| 200–299 | dark areas | `DARK_RADIUS`, `DARK_BARRIER_GAP`, `DARK_HOARD_DIR` |
| 300–399 | decorations | one per decor rule: `DECOR_TREE`, `DECOR_VOID_VEIN`, … |
| 400–449 | villager offers | `OFFER_TYPE`, `QUEST_KIND`, `TRADE_INDEX` |
| 450–499 | elder quests / chains | `ELDER_CHAIN_KIND`, `ELDER_CHAIN_TARGET` |
| 500–549 | loot tables | `CHEST_LOOT`, `SECRET_LOOT`, `BOSS_LOOT` |
| 550–599 | uniques / trinkets | `UNIQUE_PICK`, `UNIQUE_TIER` |
| 600–649 | dungeon placement & maze | `DUNGEON_EXIST`, `DUNGEON_BRAID`, `DUNGEON_NAME_CORE` |
| 650–699 | dungeon content | `DUNGEON_KEY_SLOT`, `DUNGEON_TRAP`, `DUNGEON_SHRINE_SLOT` |
| 700–749 | boss | `BOSS_ATTACK_PICK`, `BOSS_ADD_SPOT`, `BOSS_ROTATE` |
| 750–799 | enemy AI | `AI_WANDER`, `AI_KITE`, `AI_MARK`, `AI_FREE_HEX` |
| 800–849 | spawn director | `SPAWN_ROLL`, `SPAWN_POS_Q`, `SPAWN_TYPE` |
| 850–899 | drops | `ENEMY_DROP`, `ENEMY_DROP_COUNT` |
| 900–949 | consumables & effects | `CONSUMABLE_TIE_BREAK` |

One rule on top of the ranges: **a site that rolls more than once per
`(seed, parts)` declares one named salt per roll.** Deriving the second as
`SALT + 1` is banned, because it silently aliases onto the neighbouring
constant — a mistake the first build made by accident. That is why the file
carries `VILLAGE_POS_Q` *and* `VILLAGE_POS_R`, `DUNGEON_SECRET_Q` *and*
`DUNGEON_SECRET_R`, `ENEMY_DROP` *and* `ENEMY_DROP_COUNT`.

Changing an existing salt regenerates a different world under an existing
save, so the constants are as frozen as the tile ids.

## Caching and invalidation

Every gameplay number lives in one JSON file, and several hot paths cannot
afford a Dictionary probe per tile or per hit. The pattern that resolves this
is a single monotonic counter: `Balance.revision()` increments whenever the
active config changes — first load, `override_for_tests()`, `reset()`. Each
derived table stores the revision it compiled against and rebuilds on an
integer compare.

```gdscript
static func _ensure() -> void:
    if _revision == Balance.revision():
        return
    _compile()
```

| Cache | Built from | Shape |
|---|---|---|
| `T` tile table | `tiles` | Six 64-bit bitmasks (walkable, interactable, blocks-sight, dungeon, dark-only, hazard) plus flat arrays for gather item/yield and hazard damage/retract |
| `Art` colour table | `tiles.fill` / `fill_alt` / `dark_fill` / `dark_fill_alt` / `glyph` | One `PackedColorArray` of `TILE_COUNT × 10` slots (lit + alt, then each of four depth bands lerped toward void) and a `PackedStringArray` of glyph names |
| `DarkTier` | `dark_tiers` | Band inner edges as permille of the radius |
| `Talents` | `talents` | The config section plus the resolved track order (`track_order`, or a sorted fallback if a hand-edited config lost it) |
| `Threat` | `threat` | The config section plus `distance_rank_thresholds` as a `PackedInt32Array` |
| `WorldView._tile_layer` | `Art.tile_glyph(tile)` | A `PackedByteArray` mapping tile id to render class, so the renderer never learns a tile id |
| `EnemyView._views` | `enemies.<id>.view` merged over `DEFAULT_VIEWS` | One resolved view dictionary per creature type |
| `Progression._curve_cache` | `leveling` | Per-instance `PackedInt64Array` XP table |

Two properties make this worth the ceremony. Tests can call
`Balance.override_for_tests()` mid-suite and every one of these tables
notices on its next read, with no teardown ritual and no stale-cache class of
bug. And the compare is one integer, so `T.is_walkable_tile()` — called
several times per tile per chunk redraw and again per creature per tick —
stays a bounds check, a compare, a shift and a mask.

Two caches are keyed on world state rather than config, and both are bounded
because the world is infinite: `HexWorld._threat_cache` (cleared past 4 096
entries, because the answer only changes when a dark area lifts) and
`WorldGen`'s dungeon-layout LRU (6 layouts of ~2 000 tiles each; the player
is only ever near one or two).

## Data flow

```
input: 3 buttons   tick timer (0.7 s)                   data/balance.json
        │                   │                                   │
        ▼                   ▼                                   ▼
GameSim.rotate()     GameSim.step()                    Balance.revision()
                            │                                   │
      ┌──────────┬──────────┼──────────┬──────────┐             ▼
      ▼          ▼          ▼          ▼          ▼     T · Art · DarkTier
Interactions  Combat    Enemy ▸     Spawn    BossFight  Talents · Threat
                       abilities   Director    ▸ Boss   WorldView layers
      │          │          │          │          │     EnemyView views
      └──────────┴──────────┼──────────┴──────────┘     (rebuilt on an
                            │                           integer compare)
                            ▼
                    HexWorld (deltas) ◄── WorldGen
                            │             └─► DungeonBuilder ─► DungeonLayout
                            ▼
                 44 signals from GameSim
    ┌───────────────────┬───┴─────────────┬─────────────┐
    ▼                   ▼                 ▼             ▼
WorldView    PlayerView · EnemyView      Hud        Fx · Sfx
 (chunk      BossView · VillagerView  PauseMenu    ChestReveal
canvases)                              5 pages     TradePopup

save   GameSim ──► SaveCodec.to_dict ──────────► Platform.store_save
       (deltas only, a few KB)                         │
load   SaveCodec.from_dict ◄── SaveMigrations ◄─ Platform.load_save
                              (pure, total)            │
                         ytgame saveData · localStorage · user:// file
```

The loop closes at `Platform`: `save_requested` fires every 50 ticks and on
pause/resume, `SaveCodec.to_dict()` walks the live objects, and the result is
a few KB because chunks, dungeon layouts, creatures and the boss body all
regenerate from the seed. On boot the same path runs backwards, through
`SaveMigrations` first, so `SaveCodec.from_dict()` only ever sees a
current-version, type-sanitized dictionary — and an unreadable save starts a
fresh world instead of crashing.

## Where else to add things

| You want to… | Touch |
|---|---|
| Rebalance anything | `data/balance.json` only |
| Add an attack pattern | a `patterns.<name>` entry (its `text`, plus `single_target` / `requires_rotation` if either applies) + one `match` arm in `Combat.attack_tiles` |
| Add a boss attack | a `bosses.<id>.attacks.<name>` entry + the phase's `attacks` list; a new *shape* is one arm in `BossFight._shape_hexes` |
| Add a talent rank | an entry in `talents.tracks.<id>.ranks` (`name`, `text`, then its effect keys) + `Talents.SET_KEYS` if the deepest owned rank must replace shallower ones rather than accumulate |
| Add a quest kind | an `Offers.KIND_*` constant + its generator + a `QuestLog` predicate + a line in `QuestsScreen` |
| Add a trade | a `trades` entry |
| Add a save field | the owning object's `export_state` / `import_state` pair; a shape change also needs a `_vN_to_vN+1` step and a bumped `SaveMigrations.CURRENT_VERSION` |
| Check any of the above | `godot --headless --path . -s res://tests/run_tests.gd` for the rules (see [TESTING.md](TESTING.md)), then `tools/playtest.gd` for the pacing |
