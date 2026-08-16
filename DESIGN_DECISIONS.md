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
