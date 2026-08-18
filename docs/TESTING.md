# Testing

Four layers, in the order you should reach for them:

1. a headless unit suite over the pure simulation — 22 files, seconds to run;
2. a browser harness over the **real exported build**, which is the only
   thing that can prove the game boots in a browser and holds its frame rate;
3. a screenshot tour, because "no console errors" says nothing about whether
   a dungeon looks like a dungeon;
4. a headless balance bot, which answers the questions a spreadsheet cannot.

Layers 1 and 2 run in CI on every push (see [DEPLOYMENT.md](DEPLOYMENT.md)).
Layers 3 and 4 are run by hand, and layer 4 is the one to run after touching
`data/balance.json` — see the checklist at the end.

## 1. Unit tests (headless Godot)

```bash
godot --headless --path . --import          # once, builds the class cache
godot --headless --path . -s res://tests/run_tests.gd
```

The runner (`tests/run_tests.gd`) loads every suite in `SUITES`, executes all
`test_*` methods, prints a per-suite line and exits non-zero on any failure.
The list is ordered cheap-to-expensive — foundations, rules, world, creatures,
integration — so a broken hash function surfaces before the world suites even
start, instead of after they have spent most of the run failing for the same
reason. The current run is **254 tests / 11 456 checks in about 8
seconds**; well over half of those checks come from the two suites that walk
real generated worlds (`test_dungeon.gd`, `test_dark_areas.gd`).

Suites extend `TestCase` (`tests/test_case.gd`), a 60-line collector giving
`check` / `eq` / `ne` plus an order-insensitive deep compare with numeric
tolerance — the tolerance exists because a JSON round trip turns every `int`
into a `float`, and a save test that could not compare across that would be
testing nothing.

Nothing is mocked. The sim tier is plain `RefCounted`, so a test constructs a
`GameSim`, force-spawns a creature and steps the tick pipeline directly.

| Suite | Guards |
|---|---|
| `test_hex.gd` | Six distinct neighbours, direction vectors cancelling, rotation wrap, distance symmetry and the triangle inequality, pixel round trips, the exact 60°-per-facing mapping, ring-area counts |
| `test_det.gd` | Hash stability and sensitivity to order, length and sign; the absence of the axis-mirror bug an earlier fold had (`hash(-q-1) == hash(q)` mirrored the whole world); `value` inside [0, 1); rough uniformity; `range_int` bounds; weighted picks never choosing a zero weight |
| `test_tiles.gd` | The frozen tile contract: ids spot-checked at every block boundary, `TILE_COUNT == 30`, an entry in `balance.json → tiles` for every tile, walkability sanity, gathering nodes yielding real items, interactables never walkable, hazards declaring damage *and* retraction, the 64-bit masks agreeing with the per-tile predicates, out-of-range ids failing closed |
| `test_balance_schema.gd` | `data/balance.json` itself — the compiler that file never had. Every gear/tool/unique id is a declared item of the right kind, every weapon pattern resolves to real geometry, every recipe ingredient exists, **the whole crafting tree closes over what the world produces**, loot tables pay declared items, no chest contains a `darkness_crystal`, every unique is reachable and described and every mod key has a merge rule, spawn tables name declared creatures, every creature ability kind is registered, all five dungeon tiers are complete, consumables declare a trigger and an effect, and the gear ladder climbs tier over tier by damage × hexes ÷ period |
| `test_inventory.gd` | Counting, non-positive adds ignored, no overdraw, atomic multi-item consumption, round trip |
| `test_crafting.gd` | Recipe outputs exist and carry the stats their kind implies, batch recipes hand over the full yield, categories partition the tree in tier order, exact cost consumption, gating, ultimate gear needing 2 and 1 crystals |
| `test_items.gd` | The expansion's items doing something in a live sim: a pickaxe deepening a vein, tools passive with the best one superseding rather than stacking, the chime shortening secret walls, supplies firing on their own triggers and respecting cooldowns and the Auto-use toggle, a heartseed turning a killing blow into a scratch, an ash bomb firing only when actually surrounded, a trinket's modifier reaching the number it modifies, one trinket slot, the source-key ledger surviving a save, the mitigation cap, and `flank2` / `bolt4` / `spin6` behaving differently from each other in a real fight |
| `test_progression.gd` | **The XP curve strictly increasing** and reproducible, a level consuming exactly its bar, one award crossing several levels, the talent-point schedule, Echoes capped, the death penalty never costing a level and waived while learning, first-kill and discovery memories firing once and staying bounded, four talent tracks, **a tree that a fully levelled player still cannot complete**, rank gating on level and points, `aggregate` accumulating some keys and overriding others, respec refunding exactly what was spent, threat rank monotone in distance and clamped, and enemy stats scaling from exactly one source |
| `test_offers.gd` | Deterministic villager offers, a valid payload for every offer type, all three types occurring, the quest lifecycle start → progress → turn-in → archive, fetch quests consuming their items, quest-log round trip |
| `test_combat.gd` | Pattern geometry, auto-attack killing an adjacent creature, kill credit reaching the quest, armour raising max HP without ever granting HP (including that an armour-swap round trip cannot heal), death and respawn keeping every item, the regen grace period's strict `>`, weapon cadence, the wolf's head-on rule |
| `test_worldgen.gd` | **Same seed ⇒ identical world**, chunk-order independence, different seeds differing, spawn-area safety, dark areas clearing the origin, villages never inside darkness, the crystal tile present with its approach carved, villagers standing on path tiles |
| `test_dark_areas.gd` | The 20× areas: mean tile count 18–22× the legacy range, **non-overlap derived from the cell geometry** and then observed across 6 seeds × 25 cells, darkness never reaching the spawn, villages never inside, depth tiers a monotonic gradient with platform-stable integer boundaries, every tier declaring a spawn table, soft cap, chase leash and chest table, soft caps staying under the global 20, deeper bands richer and darker, the starter pocket close and small, **the crystal reachable from the rim through the barrier rings**, and every barrier ring having openings |
| `test_world.gd` | Deltas overriding the generated tile without touching the generated layer, partial resource yields, crystal breaking lifting the darkness and reporting the unopened-chest census, broken state surviving export/import, villagers blocking their own tile |
| `test_dungeon.gd` | Byte-identical layouts per seed, different seeds building different mazes, build-order independence, **every floor tile reachable from the gateway**, **every warden key reachable without crossing a gate**, the arena sealed behind its gates, each secret chamber sealed by exactly one wall, the outer shell solid but for one gateway, the footprint scaling as 3r² + 3r + 1, content matching the tier table exactly, spike traps keeping their distance from the door and from each other, placement rules, O(1) raster indexing with every hex mapping to one slot, and the build staying inside its 40 ms budget — the measured cost is 2.7 ms at tier 1 and 7.3 ms average / 10.1 ms worst case at tier 5, paid once per dungeon while the player is still chunks away |
| `test_enemies.gd` | The ability pipeline: every registered kind builds, an unknown kind warns instead of crashing, every declared creature builds. Shared behaviour: closing on the player, going home when leashed, holding still on spawn grace or stun, and threat scaling applied exactly once. Then each new creature's defining mechanic — the beam frozen when painted, the bloat bursting and its children not splitting again, the sentinel immune from the front and soft from behind, the stalker phasing and solid only while it marks, the shepherd shielding and never attacking. Plus dungeon-only creatures absent from every dark table, and a rim that is still as gentle as it was |
| `test_boss.gd` | Seven-hex geometry with slot round trips, limb damage rotating with the slot, the rear worth four times the front, a socket as the only good way to the core, regrowth naming the hexes that closed, every phase declaring a complete and telegraphed attack set, hardening against player level and dungeon tier, the gear gate as a real threshold, provable termination through enrage, an arena sized for the body plus its paint plus an escape hex, pillars and vents disjoint, adds excluded from the aura, and **an end-to-end kill in a real generated dungeon** whose result survives a save |
| `test_quests_dungeon.gd` | Elders and questlines: deterministic across independently built worlds, elder identity and anchors, a chain that opens on a delve and closes on the boss, targets walking outward in tier, rewards escalating with stage and rank while gate items never inflate, the capstone paying its relic once, chain bookkeeping promoting rather than retiring the Elder, the four dungeon quest kinds, waypoints switching from the door to the deep, graceful degradation in a world with no dungeons at all, and a full round trip through real `JSON.stringify` |
| `test_villagers.gd` | The same systems driven the way the game drives them — by walking the hero into somebody: bumping resolving an offer, a fetch quest turning in and paying, a kill quest counting only kills made while it is active, an Elder's questline advancing and coming back identical after a reload, a trade that consumes and pays atomically, and a villager's role never changing |
| `test_sim.gd` | A 300-tick run where the player is on a legal tile every single tick, the autosave cadence, gathering, deterministic chest loot, water blocking, hazards that hurt but can never trap, the global creature cap, and a crystal break despawning its own area's creatures and nobody else's |
| `test_determinism.gd` | The contract the whole game rests on: the same seed and input script producing identical end state, different seeds diverging, **a mid-run save and reload continuing identically**, chest loot that cannot be re-rolled, drops hashed from position and tick rather than from a creature id that restarts at 1, generation ignoring visit order, and burning 500 engine-RNG calls changing nothing that is persisted |
| `test_migration.gd` | **A frozen literal v1 save** becoming a v2 save with seed, tick, position, gear, the entire inventory, the quest log and every world delta intact; the one deliberate loss; the derived veteran level and its cap; empty expansion sections; idempotence; a v2 save passing through untouched; an unknown older version refusing; a newer version read best-effort rather than wiped; and hand-edited garbage repaired field by field instead of crashing |
| `test_saveload.gd` | Full JSON round trips preserving everything, a double round trip as a fixpoint, restored worlds regenerating identical terrain, the regen grace surviving a reload, a 2⁵³+1 seed surviving JSON, corrupt saves rejected, a gathered tree still gone after load |

### The properties worth naming

Most of the table is bookkeeping. Seven checks are load-bearing — they are
the reason a whole feature is safe rather than probably safe.

**Dungeon connectivity is proved, not argued.** `test_dungeon.gd` runs a BFS
from the single gateway tile across all five tiers × three seeds, treating a
tile as passable if it is walkable *or* a gathering node (a bone pile is a
two-bump toll, exactly like a tree outdoors), and demands that the set of
walkable tiles it did not reach is empty — except tiles past a gate or inside
a secret chamber, which are supposed to be unreachable. This works because
the builder's prune pass *makes* the node graph connected instead of relying
on "hex disc minus k discs is connected", which stops being true the moment
jitter or a new tier arrives.

**Keys come before gates, structurally.** The same BFS is reused: every key
pedestal must have at least one neighbour in the unlocked reachable set, and
there must be exactly one pedestal per `BOSS_GATE`. The complement is checked
too — no tile of the boss arena may be in that set. A maze where the key sits
behind the door it opens is unwinnable at the bottom of a twenty-minute walk,
and no amount of playtesting finds the one seed where it happens.

**Dark areas cannot overlap, by arithmetic.**
`test_geometry_config_guarantees_separation` re-derives the proof from the
config rather than trusting the comment: with a 10-chunk cell (160 tiles) and
a 56-tile margin the placement window is 48 tiles, so two centres in adjacent
cells are at least `160 − 47 = 113` tiles apart on one axis, and hex distance
is at least `|Δq|`. That must cover `52 + 52 + 1 + 8`, which is 113 — the
inequality is *exactly* tight, so any change to a radius, margin or gap
breaks this test immediately, which is the entire point. A merged area with
two crystals cannot be repaired at runtime.

**The crystal is reachable from the rim.** The barrier rings are three walls
of `HILL` stamped across the band boundaries; if one ever closed completely
the area's crystal would be unreachable and the game's central loop would be
dead content. `test_the_crystal_is_always_reachable_through_the_barrier_rings`
floods inward from *every* walkable rim hex (starting from one bearing would
only prove that one approach works, and that hex is as likely as any other to
be a lake) and requires the flood to arrive at the crystal.
`test_every_barrier_ring_has_gaps` states the same invariant as geometry
rather than as a search, so a failure tells you which of the two broke.

**The level curve is strictly monotonic.** `xp_to_next` is integer
arithmetic — `(9L³ + 295L² + 1300L) / 10` with integer division — precisely so
it is bit-identical between the browser and the editor and can be asserted
rather than eyeballed. The test walks every level and demands each bar cost
more than the last. A non-monotonic curve reads to a player as "the game
broke", and integer division on a hand-tuned override table is exactly where
one would sneak in.

**Every recipe ingredient is obtainable.**
`test_the_whole_crafting_tree_is_reachable_from_the_world` seeds a set with
everything the world hands out for free — gather yields, loot tables,
creature drops, trade payouts, the warden key, the guaranteed boss drop, the
crystal — and then closes over the recipe graph until it stops growing. Every
craftable id, and every non-trinket item id, must end up in the set. The
failure this catches is silent and brutal: a recipe whose ingredient nothing
in the world produces is dead content a player will hunt for.

**A `SECRET_WALL` is indistinguishable from a `DUNGEON_WALL`.** Same fill
colour, same dark fill, same walkability. The entire secret-room mechanic is
this one assertion: a secret wall that rendered or behaved even slightly
differently would not be a secret, it would be a marker.

And one more, because it is the only thing standing between a shipped build
and a player losing hours: **a v1 save migrates with its items intact**.
`tests/test_migration.gd` holds a byte-for-byte literal of what the
pre-expansion codec wrote — a deliberately veteran save, hours on the clock,
full inventory, gear equipped, a quest in flight, deltas in two chunks. It is
never regenerated from today's code, because a fixture produced by today's
build stops testing migration the moment today's build changes.

GDScript footgun worth knowing when writing tests: **lambdas capture local
variables by value** — use a Dictionary or Array as a mutable capture cell
when counting signal emissions.

## 2. Browser harness (the real exported build)

```bash
tools/export_web.sh                          # export to build/web/
npm install playwright && npx playwright install chromium
node tools/browser_test.mjs build/web [--screens <dir>] [--min-fps N]
```

The harness serves `build/web` over HTTP with the right MIME types — the
engine must arrive as `application/wasm` or the browser will not
stream-compile it — launches headless Chromium, and asserts:

1. **Boot** — `window.__xh_booted` within 60 s, and zero console errors
   during boot and the first four seconds of ticks. `window.__xh_stage`
   reports the boot stage, so a hang is diagnosable rather than mysterious.
2. **Input smoke** — rotate and pause keys produce no errors.
3. **Save persistence** — pausing writes a `b64:`-prefixed payload to
   `localStorage['xenoheart_save_v1']`, and reloading comes back with the
   same `window.__xh_seed`, i.e. the same world.
4. **Performance** — `?perftest=1` grants god mode and force-spawns **20
   creatures** of five different types in the rings around the hero; the
   harness samples `window.__xh_fps` ten times over five seconds after a
   three-second warm-up and requires the average to clear `--min-fps`
   (default 55).

Measured on this machine, the exported build boots with zero console errors
and holds **60.0 fps average with 20 active creatures**, saves to
localStorage and reloads into the same world. The export is `index.pck`
1.6 MB (the game) plus `index.wasm` 39.5 MB (the stock Godot engine — see
[PLAYABLES.md](PLAYABLES.md) for the size caveat).

### The GPU flags matter

```
--use-angle=vulkan --enable-features=Vulkan --ignore-gpu-blocklist
--enable-unsafe-swiftshader
```

The first three are what get headless Chromium onto the real GPU on this
machine; the last keeps a software fallback working on machines without one.
**Under SwiftShader the FPS number is meaningless** — software rasterization
of a full-screen canvas lands in the single digits no matter how well the
game is written. That is not a regression, and treating it as one would
either block every CI run or force the threshold so low it stops meaning
anything. CI therefore passes `--min-fps 0`, which disables that one bar and
leaves boot, console-error, input and persistence checks at full strength;
the frame-rate requirement is enforced by running the same harness on real
hardware.

### Debug URL parameters (web builds)

| Param | Effect |
|---|---|
| `?seed=12345` | Force a world seed. If a save exists with a different seed it is discarded for this session; a matching one still loads |
| `?goto=q,r` | Teleport the hero after load — the only way to reach a tier-5 dungeon without walking 1 600 tiles |
| `?perftest=1` | God mode + 20 forced creature spawns + `window.__xh_fps` / `window.__xh_enemies` |
| — | `window.__xh_stage` always reports the boot stage; `window.__xh_booted` and `window.__xh_seed` appear once the sim is live |

`tools/find_features.gd` turns a seed into real coordinates to teleport to,
which is what keeps `?goto=` from being a guess:

```bash
godot --headless --path . -s res://tools/find_features.gd -- 12345
godot --headless --path . -s res://tools/find_features.gd -- 12345 --json
```

It prints the nearest villages, dark areas (with crystal positions) and
dungeons (with tier, entrance, key and secret counts), plus the starter
pocket. `--json` emits a flat `{name: "q,r"}` map for the screenshot tour.

## 3. Screenshot tour

```bash
XH_PLACES="$(godot --headless --path . -s res://tools/find_features.gd \
              -- 20260818 --json | tail -1)" \
  node tools/screenshot_tour.mjs build/web out/screens 20260818
```

`tools/screenshot_tour.mjs` is the counterpart to the smoke test: it opens
every pause page (character, inventory, crafting, equipment, quests) and then
teleports the hero to each set piece the feature finder resolved — a village,
the starter pocket, a dark rim, a dark deep, a crystal chamber, a dungeon
approach, a maze corridor, a boss gate, an arena — saving a numbered PNG of
each. It exits non-zero if any console error appeared along the way.

It exists because the assertions above cannot see a layout problem. A
crafting screen whose costs overflow their column, a dungeon that renders as
undifferentiated grey, a HUD element behind the compass chevron: all of those
pass every check in layers 1 and 2. Someone has to look.

The tour closes each page with the pause key rather than by clicking Close —
the button's position depends on how tall the page's content is, so a fixed
click silently misses and the next screenshot quietly shows the previous
page.

## 4. The balance bot (`tools/playtest.gd`)

```bash
godot --headless --path . -s res://tools/playtest.gd -- [seed] [ticks] [debug]
godot --headless --path . -s res://tools/playtest.gd -- 4242 8000
```

The unit suite proves the rules are *correct*. This proves the pacing is. It
plays the actual game with a simple bot — face whatever is attacking you,
otherwise bump whatever is worth bumping, otherwise commit to an expedition
goal (nearest dungeon door, then unbroken crystal, then a hashed outward
wander) — equipping the best gear it owns, crafting the most valuable thing
it can afford, and spending talent points round-robin as they arrive.

It prints a progress line every 500 ticks and a summary at the end:

| Line | What it tells you |
|---|---|
| `level N (M level-ups)` | Whether XP keeps flowing. A curve that stalls shows up as a flat progress column |
| `weapon · armor · trinket` | Whether the crafting ladder is actually climbable from world drops alone |
| `kills · chests · crystals · quests` | Whether the content the player is *supposed* to meet is reachable |
| `dungeons entered · secrets · gates · bosses` | Whether the headline content is findable by someone not reading the source |
| `deaths · damage taken · travelled N tiles` | Difficulty, and whether the bot is exploring or stuck |
| `first weapon / darkness / kill / dungeon` | The onboarding clock: how long before a new player has anything to do |
| `inventory (N kinds)` / `talents` | Whether resources accumulate at a rate that makes the tree feel spendable |

**Its results are a floor, not a ceiling.** The bot is unclever on purpose:
it walks a greedy path with a one-hex memory, it cannot route around a lake
except by giving up after 400 ticks, it never trades, and it fights by
turning toward the nearest thing. A person plays better than this in their
first ten minutes. So a bad bot run needs a second look before it is a
balance problem, but a *good* bot run is real evidence — if the bot has fun,
a person will have more.

The current build, run for 8 000 ticks (93 simulated minutes) on seeds 1,
4242, 90210 and 20260818, reaches **level 6 to 9**, and its first weapon
arrives anywhere between 43 s and about 15 minutes. That last spread is four
times wider than the levelling one, which is the floor-not-ceiling point in a
number: it measures where the bot happened to wander, not what the economy
costs. The third argument switches on a dump of the bot's raw decision state,
which is how you tell "the balance is wrong" apart from "the bot is stuck
against a lake".

## When you change `data/balance.json`, run these

```bash
godot --headless --path . -s res://tests/run_tests.gd
godot --headless --path . -s res://tools/playtest.gd -- 4242 8000
godot --headless --path . -s res://tools/playtest.gd -- 90210 8000
```

1. **The suite, always.** `test_balance_schema.gd` is the only thing standing
   between a typo and a recipe nobody can ever craft. It runs in the
   foundations block, before any suite has generated a chunk, so most balance
   mistakes fail in the first moments of the run.
2. **Touched `tiles`?** `test_tiles.gd` also fails closed on a missing entry,
   which is what turns "this tile is silently unwalkable everywhere" into a
   red line in the report.
3. **Touched `world.dark_*` or `dungeons.*`?** The geometry proofs in
   `test_dark_areas.gd` and `test_dungeon.gd` are the ones to read the
   failure message of rather than to fix by adjusting the test. The dark
   separation inequality is exactly tight, so raising `dark_max_radius` or
   `dark_area_gap_tiles` means raising `dark_margin_tiles` with it — and
   twice the margin must still fit inside `dark_cell_chunks × chunk_size`.
4. **Touched anything pacing-related** — `xp`, `leveling`, `recipes`,
   `spawning`, `dark_tiers`, `dungeons.per_tier` — run the bot on at least
   two seeds and compare the summary against the numbers above. The suite
   cannot tell you that levelling now takes twice as long; only this can.
5. **Touched a creature cap, a spawn rate or anything the renderer draws per
   tile?** Re-export and run the browser harness on real hardware. The
   60 fps @ 20 creatures budget is a measurement, not a belief.
6. **Touched a frozen contract** — a `T.Tile` id, a `Salt` constant, or the
   shape of a dark-area or dungeon id — **stop**. That is a save-format
   change, not a balance change: see [SAVE_FORMAT.md](SAVE_FORMAT.md).
