# Design Decisions

Every value and rule the specification left open, what we chose, and why.
All numbers live in [`data/balance.json`](data/balance.json) — nothing gameplay-related
is hardcoded. Change the JSON, restart, done.

## Coordinate system & movement

| Decision | Choice | Why |
|---|---|---|
| Hex orientation | Pointy-top, axial coordinates `(q, r)` | Six movement directions map to exact 60° screen angles, so "rotate left/right" is a clean ±1 on a direction index 0–5 (0 = East, clockwise). |
| Tick length | **0.7 s** (spec) | Fixed by the spec. All other timings are expressed in ticks or seconds and derived from config. |
| Rotation | Instant, unlimited between ticks (spec) | Input handlers rotate the sim immediately; only forward movement waits for the tick. |
| Blocked movement | Bumping consumes the tick, player stays put | Keeps the "auto-runner" cadence honest; a bump animation + interaction gives blocked ticks meaning. |

## Player & health

| Decision | Choice | Why |
|---|---|---|
| Base HP | **2** (spec) | Spec: "Without armor, it has only 2 health points." |
| HP display | Hidden; red vignette from 60 % HP downward, plus a flash on hit | Spec requires hidden HP + red screen when low. The vignette intensity is continuous so the player can *feel* how close death is. |
| Regen | Full restore after **20 s** (spec) without damage, evaluated in ticks with a strict `>` (the damage tick itself never counts toward the grace) | Tick-based evaluation keeps the sim deterministic and unit-testable; "automatically replenished" is read as a full restore, not a trickle. The grace timer is **persisted in saves**, so save-and-reload cannot skip the wait. |
| Death | Respawn at (0, 0), inventory intact (spec), full HP, facing reset; enemies inside the spawn-safe radius are evicted | A short "The darkness takes you…" fade masks the teleport (ticks are held during it). Eviction matters because no weapon pattern covers the player's own hex — a spawn-camping chaser would be unhittable. No other penalty — the game is meant to be playable forever. |
| Unarmed combat | 1 damage, 1-hex reach, every tick | "Your facing is your sword" must work before the player crafts anything, or the first dark area would be unwinnable. |

## World generation

Infinite, chunked (16×16 tiles), fully derived from one integer seed.
Terrain comes from 3-octave simplex noise sampled in *hex-plane* space (so the
noise isn't sheared by axial coordinates); every discrete decision (villages,
dark areas, trees, ores, chests, loot) is a pure integer hash of
`(seed, coordinates, purpose-salt)` — see `src/core/det.gd`. This makes any
chunk generatable in isolation, in any order, with identical results
(covered by tests).

| Decision | Choice | Why |
|---|---|---|
| Water / hill thresholds | elevation < −0.34 → water, > 0.42 → hill | Tuned so land dominates with lakes/seas and hill ridges that form natural walls but rarely trap the player. |
| Spawn safety | Radius 3 around (0, 0) forced to bare grass; villages & dark areas keep extra distance | The player must never spawn walled-in or inside darkness. |
| Villages | Sparse grid: one candidate per 4×4-chunk cell, 55 % chance, placed ≥ 10 tiles inside the cell | Guarantees villages can never overlap and appear at a pleasant "discover one every few screens" rate. |
| Village layout | Path plaza (center + ring), buildings on the distance-2 ring corners (72 % per direction, 50 % extension), path spokes leading out (45 % per direction), 2–4 villagers on the plaza — all chances in config | Readable at a glance, always walkable, generated from ~6 hash decisions. Village footprint (radius 5 + 1) carves water/hills to grass so villages are always intact and reachable. |
| Dark areas | Sparse grid: one candidate per 3×3-chunk cell, 60 % chance, radius 7–11, crystal at the exact center | "Large" per spec but with clear edges the player can see. Radius varies for variety. |
| Village vs dark conflict | Dark area yields (cancelled) if its circle comes within 4 tiles of any possible village footprint | Spec: "Village can never be inside of the dark area." Villages win because they're rarer and more load-bearing. |
| Crystal reachability | Crystal tile + its 6 neighbors carved to grass | The crystal must always be bumpable even if noise put it on water/hill. |
| Trees | 9 % of grass tiles (outside villages) | Wood is the bulk resource; it should never feel scarce. |
| Rare ores | 1.2 % of grass normally, **5 % inside dark areas** | Makes dark areas the efficient (risky) mining ground, per the spec's intent. |
| Treasure chests | **Only** in dark areas, 1.2 % of grass tiles | Spec: "small chance to find treasures" in dark areas. |
| Resource yields | Trees and ores both give 3 units, one per bump | Multiple bumps make gathering a deliberate act; partial progress is saved via per-tile yield deltas. |

## Interactions

| Decision | Choice | Why |
|---|---|---|
| Chest contents | Exactly 1 item stack (spec), from a weighted table; the roll is hashed from **seed + chest position** | Deterministic loot kills save-scumming: reloading can't reroll a chest. |
| Chest reveal | Full-screen ray-burst animation (~1.8 s); ticks held while it plays | Spec: "display the item … with a cool animation." Holding ticks means the player can't get bitten while admiring loot. |
| Crystal break | 1 bump: crystal joins inventory, area lifts permanently, **that area's enemies vanish in a puff** | Spec says the area is removed and spawning stops; we also remove its live enemies because "the darkness collapses" reads better than orphaned zombies wandering a sunny field. |
| Villager offers | Deterministic per villager (hash of seed + villager id): 35 % quest, 40 % trade, 25 % nothing | Spec: trades OR sidequests OR nothing. Deterministic means a villager keeps the same role forever (and after reload). |
| Quest lifecycle | One quest per villager; auto-accepted on first bump; turn-in by bumping again; villager then retires to small talk | With bump-driven interaction, an accept dialog would just be friction. Retiring quest-givers keeps the world finite-per-village but infinite overall. |
| Kill quest counting | Only kills made while the quest is active count | Prevents pre-farming trivializing every kill quest. |
| Trades | Repeatable, from a fixed pool in config; Accept disabled when unaffordable | Trades act as resource conversion shops; repeatability gives villages long-term value. |

## Combat

| Decision | Choice | Why |
|---|---|---|
| Player attack | Automatic, every `period_ticks`, hits the weapon's pattern; all enemies in the pattern are hit | Spec: auto-attack what you face; area weapons are only meaningful if they multi-hit. |
| Weapon patterns | sword `line1`, spear `line2`, axe `arc3`, hammer `all6` @ every 2nd tick (all from spec) | Damage/speed tuned so each tier is a real upgrade but positioning still matters. |
| Zombie | 3 HP, 1 dmg, attacks adjacent every 2nd tick, walks straight at the player; idle wander 25 %/tick (config) | The tutorial enemy: slow head-on pressure, killable with fists (3 ticks). `move_period_ticks` in config lets either enemy be slowed without code changes. |
| Wolf | 2 HP, 1 dmg, attacks **only head-on** every tick, strafes/circles (60 % bias), must spend a tick turning before it can bite | Spec: "walks sideways or head on and can attack only head on." The turn-tax is the player's window to rotate and intercept — combat becomes the intended "rotate to intercept" dogfight. |
| Enemy pathing | Greedy step toward player with ±1-direction side-step fallback | Cheap, deterministic-ish, good enough around scattered obstacles; enemies aren't supposed to be maze-solvers. |
| Spawning | Only in active dark areas, ≤ 8 per area, ≤ **20 global** (performance requirement), 35 %/tick when the player is nearby, spawn ring 3–8 tiles from player, despawn beyond 24 | Caps guarantee the 60 fps @ 20 enemies target is also the worst case that can occur organically. |
| Enemy persistence | Not saved; dark areas repopulate on load | Enemies are ambient pressure, not state. Saves stay small (Playables cap) and loading mid-fight can't strand you. |
| Enemy drops | None | Rewards flow from quests, chests, ores and crystals; drops would inflate the (unlimited) inventory with noise. Easy to add later via config. |

## Crafting & gear

Costs are meant to be *medium difficulty* (spec): a wooden sword ≈ 5 trees of
punching; ore gear requires either dark-area mining or trading; ultimate gear
requires clearing dark areas (1 crystal for armor, 2 for the sword — spec).

| Item | Cost | Stats |
|---|---|---|
| Wooden sword | 15 wood | 2 dmg, line1 |
| Wooden armor | 25 wood | +2 HP |
| Ore sword | 10 wood + 8 ore | 3 dmg, line1 |
| Ore armor | 15 wood + 12 ore | +4 HP |
| Spear | 20 wood + 4 ore | 2 dmg, line2 |
| Battle axe | 12 wood + 10 ore | 2 dmg, arc3 |
| War hammer | 8 wood + 16 ore | 3 dmg, all6, every 2nd tick |
| Xeno Blade | 20 wood + 25 ore + **2 crystals** | 6 dmg, arc3 |
| Xeno Plate | 30 wood + 20 ore + **1 crystal** | +8 HP |

Equipping references the item (nothing is consumed). Armor changes never
modify current HP beyond clamping it into the new maximum — out of combat the
regen system tops the player up within a tick anyway, and mid-combat
armor-juggling therefore can never manufacture healing.

## Saving

| Decision | Choice | Why |
|---|---|---|
| Format | Versioned JSON: seed (as a **string** — JSON numbers are float64 and corrupt 64-bit seeds past 2^53) + tick + player (incl. regen grace timer) + world deltas + broken crystals + quests | Deltas-only world state stays tiny (well under the Playables 3 MiB hard cap / 500 KiB recommendation) no matter how long the run. |
| Triggers | On pause **and on resume**, every 50 ticks (spec), and on the Playables `onPause` signal | `onPause` is YouTube's "save now, you may not get another chance" moment; saving again on resume captures crafting/equipping done inside the pause menu. |
| Backend inside YouTube | `ytgame` saveData/loadData via the official wrapper — never localStorage | Playables certification *forbids* alternative persistence there. |
| Backend standalone web | `localStorage` (spec) | Base64-wrapped (`b64:` prefix) so the payload is JS-eval-safe and survives the official wrapper's unescaped string interpolation. |
| Backend native/editor/tests | `user://xenoheart_save.json` | Lets desktop builds and headless tests exercise the same codec. |
| Load failure | Any unreadable/corrupt save ⇒ fresh world | An infinite procedural game should never brick on bad data. |

## Rendering & performance

| Decision | Choice | Why |
|---|---|---|
| All art code-drawn | Bold-outline "ink" vector shapes via `_draw()`/`RenderingServer` (spec) | Zero image assets → tiny pck (~180 KB), crisp at every zoom, and exactly the requested look: thick silhouette strokes, thin interior detail, sharp geometric hex grid vs organic features. |
| Terrain batching | Per chunk: ONE triangle-array command (fills) + ONE multiline (grid) + sparse feature glyphs; redrawn only when a tile changes | Canvas draw commands re-execute every frame, so per-tile draw calls were the fps killer. Batched, steady-state cost is a handful of cached canvas items. |
| Entity animation | Walk-bob redraws throttled to 12 Hz; the idle player stops redrawing entirely | Re-recording ~30 canvas items per frame in single-threaded wasm was the second fps killer. 12 Hz is visually identical for a 0.7 s-per-step game. |
| Enemy cap | 20 (matches the tested performance requirement) | Verified ≥ 55 fps average with 20 live enemies in the exported build (see docs/TESTING.md). |

## Platform / YouTube Playables

See [docs/PLAYABLES.md](docs/PLAYABLES.md) for the full integration notes,
including the two documented compatibility patches to the official wrapper
and the engine-wasm size caveat.

## Sound

Procedurally synthesized chiptune blips (pickup, chop, hit, chest fanfare,
crystal shatter, quest chime, death sting) generated into `AudioStreamWAV` at
startup — zero shipped audio assets, and the YouTube mute toggle is honored
globally by muting the Master bus. No background music in v1: it's the
biggest asset-budget item for the least mechanical value; the config-driven
Sfx module is where a generated ambient loop would slot in later.

## Explicitly deferred

- **Interstitial ads** — the wrapper supports `request_interstitial_ad()`;
  no natural break exists yet (endless game, no game-overs with menus).
- **`sendScore`** — no scalar score in the design; could report crystals broken.
- **Language API** — the official wrapper doesn't expose `getLanguage`; all
  strings are English and centralized, ready for a future strings table.
- **Enemy variety / bosses, mounts, farming** — the sim is modular
  (`src/sim/*` has no scene-tree dependencies) specifically so systems like
  these bolt on without touching rendering or UI.

---

# The Deep Dark expansion

Everything below documents the second build: twenty-times-larger dark areas,
maze dungeons with a multi-hex boss, five new creatures, forty-nine new items,
and a talent-driven levelling system. As before, every number lives in
[`data/balance.json`](data/balance.json) and every invented value is justified
here.

## Frozen contracts

Two things in this codebase can never be renumbered, because they are written
raw into saves:

| Contract | Where | Why frozen |
|---|---|---|
| `T.Tile` values 0–29 | `src/sim/types.gd` | Tile ints are packed into per-chunk `PackedByteArray`s and stored verbatim in save deltas. Renumbering turns a saved treasure chest into a wall. Ids 30–63 are reserved. |
| `Salt.*` constants | `src/core/salts.gd` | Every procedural decision is a hash of `(seed, coords, salt)`. Changing a salt regenerates a different world under an existing save. |

`src/core/salts.gd` also bans one specific mistake the first build made by
accident: deriving a second roll as `SALT + 1`, which silently aliases onto the
neighbouring constant. Every multi-roll site now declares two named salts.

## Tiles became data

`T.Tile` grew from 9 members to 30, so the hardcoded `WALKABLE` /
`INTERACTABLE` arrays and the `if`-chain in world generation were replaced by a
table in `balance.json → tiles`, compiled once into flat lookup arrays plus
64-bit bitmasks (`TILE_COUNT ≤ 63`, so every boolean property is one shift and
one mask in the hottest loops in the game). Adding a resource node is now a JSON
entry and an `Art` glyph — no branch anywhere in the simulation.

| Decision | Choice | Why |
|---|---|---|
| Property source | `balance.json → tiles.<ENUM_NAME>` | Keeps the "nothing gameplay is hardcoded" rule intact at 30 tiles, where an if-chain would not have survived. |
| Missing entry | `push_error` + fail closed (solid, inert) | Data must never crash the game; `tests/test_tiles.gd` makes the omission loud instead. |
| Cache invalidation | `Balance.revision()` integer compare | Tests can swap the config; every derived cache (tiles, art colours, talents, threat) notices with one compare. |

## Dark areas, twenty times over

| Decision | Choice | Why |
|---|---|---|
| Size | radius **32–52** (was 7–11) | A hex disc holds `3R² + 3R + 1` tiles. The old range averaged 277 tiles; the new one averages **5 529 = 19.96×**. Scaling the *radius* 20× would have been 400× the area. |
| Feature cell | 10 chunks = 160 tiles, margin 56, gap 8 | Proof of non-overlap: two areas in different cells differ by at least `160 − 47 = 113` tiles on one axis, and hex distance ≥ `|Δq|`, so `113 ≥ 52 + 52 + 1 + 8`. Asserted at construction — a merged area with two crystals is unfixable at runtime. |
| Existence chance | 0.70 (was 0.60) | Purely to cut the empty-run tail: the worst-case walk to *any* darkness drops from ~340 tiles to ~200. |
| Village conflict | **Villages now yield to dark areas** | The old rule (dark yields to village) cancelled ~75 % of dark-area candidates at the new radii — darkness would have effectively vanished. The inequality is identical, so the player-facing promise ("a village is never inside darkness") is unchanged; only which side backs off changed. Cost: ~23 % of village candidates. |
| Spawn clearance | rim ≥ 14 tiles from the origin | Far enough that the first steps are unambiguously safe, near enough that darkness is a visible goal rather than a rumour. |

### Depth bands

A 5 500-tile area is not one place, so it is four:

| Tier | Band (fraction of radius, from the rim) | Spawn table | Soft cap | Veil |
|---|---|---|---|---|
| 0 · the rim | 1.00 → 0.72 | `dark_rim` | 4 | 0.18 |
| 1 · the gloom | 0.72 → 0.46 | `dark_gloom` | 7 | 0.34 |
| 2 · the deep | 0.46 → 0.22 | `dark_deep` | 10 | 0.52 |
| 3 · the heart | 0.22 → 0 | `dark_heart` | 12 | 0.70 |

Band membership is computed in permille integer arithmetic
(`dist × 1000 > band_to_permille × radius`) so generation is bit-identical on
every platform. Tiers change *what grows* as well as how much: void veins only
appear in the deep, trees thin out, ore and chests get denser inward.

The rim is deliberately **balance-identical to the old flat darkness** — a new
player's first encounter with monsters is exactly the game they were taught.

Crucially, depth feeds the threat rank; it is **not** a second stat multiplier.
Three independent multipliers (depth × dungeon tier × distance) would have taken
a 3 HP zombie to 160 HP. See *One scaling authority* below.

### Making 5 500 tiles fun instead of long

Walking from the rim to the crystal is ~42 ticks. Without intervention the
optimal input is "rotate once, then press nothing for thirty seconds", which is
not a game. Four changes, all data-driven:

| Decision | Choice | Why |
|---|---|---|
| Barrier rings | The three band boundaries become `HILL` except three evenly spaced, **aligned** gaps | Turns one long straight walk into three navigation problems. Aligned gaps mean finding the first one teaches the route through the other two — a discovery, not a tax. Reuses an existing non-walkable tile, so it costs three integer compares per tile in a loop that already runs. |
| Off-axis hoards | 4 clusters at 35 %, 55 %, 75 % and 90 % of the radius, on hashed bearings | The compass points at the crystal, so the treasure has to sit *off* that line or following it exactly would be optimal. Two of the four sit near the rim, deliberately paying the return leg of a failed dive. |
| Chase leash | 8/10/12/14 ticks by tier | Fleeing a same-speed chaser across a huge area was ~20 seconds of holding one direction with nothing to decide. Creatures that lose contact for N ticks walk home instead. |
| Regen wait | 20 s → **14 s** | With areas this big, the post-fight dead time was longer than the fight. Vigor talents and `hide_jerkin` take a geared player well below this. |
| Penumbra | 6-tile presentational halo | Darkness becomes visible from ~17 tiles (12 s) instead of 11 (8 s), so entering one is a decision instead of an accident. |
| Crystal compass | Screen-edge chevron; works from outside an area once the player has broken one crystal | The only navigation UI a three-button game can have. Its pulse quickens as you close. |

### The crystal bargain

Breaking the crystal destroys every unopened chest in the area — but now **pays
for them**: 1 `rare_ore` per unopened chest and 1 `darkness_crystal` per 40. A
virgin radius-52 break yields roughly 90 ore and 2 crystals.

Without the payout, "strip the area over thirty dives, *then* break it" strictly
dominated, and the advertised strategic choice did not exist — it just took
about fifty minutes. With it, farming still wins on absolute loot but costs that
fifty minutes, and a bold player can buy their way straight to ultimate gear in
one dive. That also breaks a circular gate the first build had: you needed the
gear to survive the heart where the crystals that made the gear lived.

`darkness_crystal` was removed from every chest table for the same reason —
letting a chest drop one lets the player farm past the game's only "go finish
what you started" incentive.

### The starter pocket

The measured first sixty seconds of a fresh save contained zero threat, zero
creatures and zero visible goal: monsters only spawn in darkness, and the
nearest darkness was half a minute away. `world.dark_tutorial_area` guarantees a
small crystal-bearing pocket ~14 tiles from the spawn, so a new player meets a
monster, a chest and their first crystal inside the opening seconds and learns
the entire core loop before they have decided whether to keep playing.

## Maze dungeons

### The node lattice

The whole layout rests on one observation: take the sublattice of tiles where
both `q` and `r` are even, relative to the dungeon centre.

```
node(a, b)  ->  tile  center + Vector2i(2a, 2b)
```

`Hex.distance(node(a,b), node(0,0)) == 2 × Hex.distance((a,b), (0,0))` — **lattice
space *is* axial space at half scale**, so `Hex.DIRS`, `Hex.distance`,
`Hex.ring_area` and `Hex.neighbor` all apply to `(a, b)` unchanged, and the maze
uses all six hex directions rather than a reduced set.

The tile between node `n` and `n + DIRS[d]` is `node_tile(n) + DIRS[d]`, and it
is unique to that pair. So every non-node tile is exactly one carvable wall:
there are no leftover pillar tiles (the classic 2×2 waste of square-grid mazes
does not exist here), floor density lands near 50 %, and the tile ring at
distance `2R + 1` is entirely edge tiles whose outer endpoints lie outside the
node disc — a guaranteed solid shell, for free.

### Seven passes

| Pass | What it does | Why |
|---|---|---|
| A · reserve | Carve-out discs for the boss room and each secret chamber | Reserving *before* the maze is what makes them sealed by construction. Surgery on a finished spanning tree disconnects subtrees. |
| B · prune | BFS from the entrance; every unreachable free node becomes solid rock | Rather than *proving* "hex disc minus k interior discs is connected" (true but fragile once jitter and tiers are added), we **make** it true. This is why connectivity is a two-line argument. |
| C · carve | Randomized DFS (recursive backtracker) over reachable nodes | Chosen over Prim/Kruskal because it produces long winding corridors with a low branching factor — "I have been walking this passage for twenty seconds and it keeps turning". Prim's reads as noise at this scale. |
| D · rooms | Stamp open rooms by carving only | Carve-only can never disconnect. |
| E · braid | Give some dead ends a second exit | A pure tree is a pure backtrack; loops make routing a choice. |
| F · specials | Gates, keys, sigil, secret walls, chests, ore, bone piles, traps | |
| G · raster | Fill a dense `PackedByteArray` | O(1) sampling per chunk afterwards. |

Direction permutations come from a **Lehmer code decoded from one 32-bit hash
per node**, not from sorting six hashed floats — 469 hashes at tier 5 instead of
2 800. (`2³² mod 720 = 256`, so 256 of the 720 permutations are over-represented
by one part in six million. Irrelevant.)

| Decision | Choice | Why |
|---|---|---|
| Node radius per tier | 8, 9, 10, 11, 12 → 919…1 951 tiles | The first sizing (R up to 20) produced a tier-5 maze needing ~45 minutes to walk exhaustively, in a game with no map. A spanning tree must traverse each dead-end corridor twice, which the original estimate missed. |
| Boss room radius | **4 nodes = 8 tiles**, every tier | The boss body reaches 1 from its core and its attacks paint out to distance 2; a smaller arena would produce genuinely unavoidable damage, which the fight's fairness contract forbids. |
| Secret walls | 3 bumps, 1 with a `resonance_chime`, hint FX after 2 | A secret you cannot find is not content. The hint is what turns "wall" into "wall?". |
| Keys | Placed at the deepest dead ends, always reachable **without** crossing a gate | Structurally guaranteed, not hoped for — `tests/test_dungeon.gd` proves it by BFS. |
| Layout cache | LRU of 6 | ~2 000 tiles each; the player is only ever near one or two. |
| Priority | village > dungeon > dark area | Villages are the rarest, most load-bearing feature. Darkness may overlay a dungeon — the dungeon's own tiles win the tile, and a dark dungeon is a better dungeon. |

## The Dread Heart

A seven-hex creature: a core plus six limbs indexed by **body slot**, so
rotating the body carries each limb's damage around with it.

| Segment | Multiplier | Why |
|---|---|---|
| Slot 0 · front plate | ×0.5 | The hex the boss faces is also the hex its sweep covers: dangerous *and* weak. The wrong place is punished twice. |
| Slots 1, 2, 4, 5 · flanks | ×1 | Baseline. |
| Slot 3 · rear | ×2 | Rear is visibly 4× the front. That is how positioning gets taught with two buttons and no tutorial. |
| Core, from inside a socket | full, minus flat armour | The reward for diving. |
| Core, from outside | ×0.25 | Legal but never competitive — and never zero, because zero reads as broken. |

Destroying a limb opens a **socket**: a walkable hex at distance 1 where the
core becomes reachable at full weight, and where a heal mote drops. The body
keeps rotating, so a socket is a *moving door*, and mastery is breaking the rear
limb **and its upstream neighbour** so the door stays open for two rotations.
Phase 2 reverses the spin, which mirrors everything the player just learned —
an escalation beat that costs one JSON field.

| Decision | Choice | Why |
|---|---|---|
| Telegraphs | Every damage source paints its exact hexes **one full tick** ahead | The player advances before the boss resolves, and rotation is instant and unlimited, so one input always suffices. |
| Frozen paint | The painted set is computed at telegraph time and never recomputed | Fair (the marker you saw is the marker that hits), thematically right ("the sweep was already committed"), and removes a whole class of desync bugs. |
| Fairness valve | Damage lands only if an escape hex existed when the warning went up | Closes the one hole in "never unavoidable": being boxed in. Walking *into* a painted hex afterwards still hurts — that is a choice worth making for two more damage ticks. |
| Anti-power-creep | `core_armor = 2 + ⌊level/8⌋`, `limb_hp = 40 + 4⌊level/5⌋` | Multiplied out, a level-40 damage build finished the designed 116-second fight in 19 seconds. The Dread Heart hardens against what the player has become. |
| Gear gate | The arena seals only when the player's damage exceeds the core armour by 3 **and** their pattern covers ≥2 hexes | An under-geared player used to be sealed into an arithmetically unwinnable fight at the bottom of a maze. Now they are warned twice and left free to walk out. |
| Mercy ramp | +1 transient max HP per failed attempt, capped at +5 | Persistence converges on a win without making the first clear trivial. |
| Enrage | After 400 ticks, cooldowns tighten 10 % per stack (integer math), damage +1 per stack | Guarantees termination. A stalemate is the one outcome an auto-runner must never produce. |
| Adds | Excluded from the distance-≤2 aura | They can never body-block a dive; they become pure zone denial against retreating, which is the behaviour the fight wants. |
| Persistence | Only "dead" and "attempts" are saved; the seal is a runtime flag, never a tile write | A mid-fight autosave can never strand a player behind a wall that only existed in memory. |

## Five new creatures, and an ability pipeline

A monster is no longer a branch in a `match`; it is an **ordered list of
[EnemyAbility] components** declared in JSON. Each tick the creature walks its
list until one returns `ACTED`; passive components (armour, auras, death
effects) always pass, so the movement after them still runs. Adding a mechanic
is a new subclass plus one registry line — nothing in the sim, renderer or UI
needs to know.

| Creature | Where | Mechanic | Counter |
|---|---|---|---|
| **Bile Spitter** | dark areas, dungeons | Charges a beam along one of the six exact hex axes, painted a tick early, then fires. Kites when you close. | Rotate off the axis; walking *at* it does not dodge — that is the trap that teaches the rule. Or kill it during the 3-tick reload. |
| **Rot Bloat** | deep dark, dungeons | Detonates on death for 2 to everything within a hex — including other monsters — then splits into two fast, erratic bloatlings. | `line2` kills it from two hexes for zero burst damage; the spear's first real reason to exist. Pop one inside a pack and its corpse is a grenade. |
| **Stone Sentinel** | deep dark (rare), dungeons | **Total frontal immunity** (`front_multiplier: 0.0`, not a fraction), double damage from behind, turns one step every two ticks and cannot be re-aimed by walking. Telegraphed slam. | Orbit it. `arc3` lets you hit the pivot *while* orbiting. `line2` from directly behind is the safe, slow kill. |
| **Void Stalker** | dungeon only, rare | Phases through walls (zero tile lookups — the cheapest AI in the game), marks the hex *behind* you, becomes solid and hittable for that one tick, then strikes. | Fight with your back to a wall and the mark is forced somewhere you can see. The mark is simultaneously the warning and the only kill window. |
| **Pale Shepherd** | dungeon deep only, very rare | Never attacks. Flat-reduces damage on its four nearest allies and kites at your exact closing speed. Its death burst detonates its own escort. | Corner it — dead ends are its counter, which ties it to the maze. Follow the drawn tethers upstream to find it. |

Total frontal immunity rather than a percentage is deliberate: with three
inputs the player needs an unambiguous signal, and "my hits do literally
nothing from here" is learned in one tick.

Two numbers were corrected before shipping: the Shepherd originally kited at the
player's exact speed with probability 1, making it *literally uncatchable* in a
braided maze; and the Spitter repositioned at half the player's speed, so its
beam fired once every 4–8 seconds and never got taught. Both now move at rates
that let the encounter actually happen.

## One scaling authority

Three subsystems each wanted to scale enemy stats — darkness depth, dungeon
tier, distance from spawn — and they *multiplied*: a 3 HP zombie reached 88 HP
in a dark heart and 199 HP in a deep dungeon.

They now **add into one integer threat rank**, and exactly one multiplication
happens, once, when a creature is constructed:

```
TR        = distance_rank + dark_depth_rank + dungeon_rank      (capped at 24)
stat_rank = max(0, TR − 1)
max_hp    = ceil(base_hp × (1000 + 800 × stat_rank) / 1000)
damage    = base_damage + ⌊stat_rank / 3⌋
```

The same rank multiplies XP, which is what stops the classic infinite-world
degenerate strategy: farming the safe ring around spawn forever pays almost
nothing, while pushing outward pays more for the same kill. A `relevance`
curve on top of that decays awards for content far below the player's level, so
grinding old content is never optimal.

## Levelling

| Decision | Choice | Why |
|---|---|---|
| Curve | `xp_to_next(L) = (9L³ + 295L² + 1300L) / 10`, **integer division**, max level 40 | Pure integers are bit-identical on every platform and can be asserted in a test. Level 2 costs 160, level 40 costs ~103 000 — early levels arrive every couple of minutes, late ones every quarter hour, and nothing ever stalls. |
| Past 40 | "Echoes" (120 000 XP each, max 5), one talent point apiece | A very long run always has somewhere to go without inflating the level number forever. |
| Max HP | +1 every 4 levels, plus talents, armour and trinkets | Still never shown as a number: the Character sheet shows a row of heart pips, which is the one place the player may see how much tougher they have become. |
| Talents | 4 tracks × 7 ranks; costs 1/1/1/2/3/3/4, gated at levels 1/3/6/10/15/22/30 | The full tree costs **60** points; a level-40 player with every Echo has earned **52**. **The tree is deliberately un-completable** — that is what makes the choice a choice, and it leaves room to max about three and a half tracks. |
| Play-changing ranks | Backswing, Rhythm, Executioner, Divining, Braced, Riposte, Bulwark, Second Wind, Aegis Pulse | At least two per track change *how* you play rather than a number: Backswing gives the hex behind you meaning, Aegis Pulse makes standing still viable, Divining turns Harvest into an exploration build. |
| Death penalty | 20 % of the current level's bar, never a level, waived below level 5 | 20 % of a bar exceeds a crystal payout, so suicide-rushing a crystal is net-negative. Losing a level would be punishing in a game with no other punishment. |
| Global mitigation cap | 4 | Armour + talents + trinkets could otherwise reach −7, which floors almost every creature in the game to 1 damage. At the cap an endgame Warden build is meaningfully tanky without being immune. |
| Where it lives | The hero portrait at the centre of the radial pause menu | The spec fixes four buttons around the hero. Tapping the hero himself is a fifth affordance that does not add a fifth button. |

## Forty-nine new items

Five gathering nodes, eight drop materials, four crafted intermediates, one key,
six weapons, four armours, five passive tools, five auto-triggered supplies and
ten unique trinkets.

The ladder: **fists → wood → stone/fibre → ore → deep-dark (void shard,
ironwood) → dungeon (sentinel core, warden key) → boss (hollow heart)**.
Intermediates exist to make the tree readable — five leaf materials feeding
three chokepoints — and to give `wood` a permanent sink (charcoal) so the first
resource never becomes worthless.

### Three new attack patterns

| Pattern | Weapon | Why it is interesting with only rotation |
|---|---|---|
| `flank2` | Bramble Whip | Hits the two hexes *beside* you and deliberately **not** the one ahead. Every other weapon says "point at the thing"; this one says "walk past it". It is the only pattern where standing still and rotating does not help. |
| `bolt4` | Shard Bolter | Range and line-of-sight in a game that had neither. It stops *inside* the first blocker, so it still hits a creature standing in front of a wall — and terrain becomes cover. |
| `spin6` | Whirlfang | Hits all six neighbours, but **only on a tick where you rotated since your last landed swing**. It literally pays you for pressing your only buttons; the price is that spinning destroys your steering. The swing is *held*, not wasted, so one rotation always buys one hit. |

### Consumables without a fourth button

Supplies are never "used" — each declares a **trigger** evaluated once per tick,
after all creature action so "surrounded" means what the player just saw. The
only UI is an Auto-use toggle per item in the inventory, so the player sets
*policy* while paused and never has to react in the moment.

Cooldowns live in the timed-effects table under a `cd:<item>` key, so they
expire on the same tick-accurate clock as everything else and cost no extra
bookkeeping.

### Tools and trinkets

Tools are never equipped: the best one you own simply applies. Trinkets occupy
**one** slot — twenty uniques competing for one socket is a decision; six
sockets is a checklist. Each unique is tied to a deterministic **source key**
("boss:g_3_-2", "secret:g_3_-2:0"), and the ledger of spent source keys is
persisted, so a source can never pay twice however the player reloads. A roll
that would hand over a trinket you already own walks the pool to the next
unowned one instead.

## Save format v2

```
version 2
seed    (string — JSON numbers are float64 and corrupt 64-bit seeds past 2^53)
player  { …v1…, trinket, auto_use, respawn, progression{…}, relics{granted[]} }
world   { …v1…, opened{}, dungeons{} }
quests  { …v1…, chains }
bosses  { dungeon_id: {dead, attempts} }
```

Migration lives in `src/sim/save_migrations.gd` — pure, total and
engine-independent, so it is unit-tested against a frozen literal v1 save.

A v1 save keeps its seed, tick, position, gear, **entire inventory**, quests and
every world delta. It loses exactly one thing: the list of crystals already
broken, because the dark-area feature grid changed from 3-chunk to 10-chunk
cells and the old ids now name different areas. That is a world-content reset,
never a loss of items or progress, and it is the honest choice — silently
re-lighting a random unrelated area would be worse. Play time is converted into
a starting level (capped at 20) so a long-running v1 player is not dropped to
level 1.

## Performance

The 60 fps @ 20 creatures budget survived, but three things had to change.

| Risk | Mitigation |
|---|---|
| **Chunk build burst** — a 20× larger dark area means far more chunk-boundary crossings, and building five chunk canvases in one frame was measured as the single biggest risk | A build queue: at most two canvases per frame, nearest-first. Backfill happens 1.5 screens away where nobody can look. |
| **Dungeon chunks** — ~45 % wall, and one glyph per wall would be ~1 500 canvas commands re-executed every frame | Walls and floors are batched into two extra multilines for the whole chunk. A chunk full of dungeon costs the same as a chunk full of grass. |
| **Per-tile darkness** — resolving a depth tier per tile instead of a bool | One hex distance per candidate area per tile, with the candidate list resolved once per chunk redraw. Feature cells keep that list at zero or one almost everywhere. |

Two smaller wins came free: `Hex.corners` now reads precomputed unit offsets
instead of twelve trig calls per hex (~3 000 per chunk redraw), and the chest
census that pays out the crystal bargain re-runs the *pure* decoration
arithmetic instead of materialising ~35 chunks.

## Two things the plan called for that the build deliberately does not have

**A projectile module.** The integration plan had ranged attacks as objects in
flight, advanced at their own step in the tick pipeline. They are not: a beam
charges on one tick, painting the exact hexes it will cover, and resolves on the
next. That is one ability class instead of a module plus a lifetime plus a
serialisation question, it is strictly fairer (the painted set is frozen, so the
warning cannot lie), and at one hex per tick a projectile that took two ticks to
cross four hexes would be indistinguishable from one that took none.

**A separate "enemy AI" module.** The plan moved every behaviour out of `Enemy`
into a static `EnemyAI` dispatcher. The ability pipeline made that pointless:
behaviour already lives outside `Enemy`, in composable components, and a
dispatcher would only add a layer between the enemy and its own parts.

## Determinism, re-audited

Anything that reaches persisted state — inventory, quests, XP, world deltas —
must be a hash, not engine RNG. The expansion moved two things that were not:

- **Spawn positions** now come from `Det.range_int(seed, [tick, attempt], …)`.
  Spawns drive kills, which drive quest progress and XP, all of which are saved.
- **Creature drops** are hashed from `(position, tick)`, never from the creature
  id — that counter restarts at 1 after a reload, so a drop keyed on it would
  change across a save/load.

After this, `sim.rng` has exactly one legitimate consumer left: which flavour
line an idle villager says.
