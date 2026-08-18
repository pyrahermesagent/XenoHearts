# Save format

A XenoHeart save is one JSON object. It is **version 2**, it is a few
kilobytes after an hour of play, and `src/sim/save_codec.gd` writes it. On
the way back in it passes through `src/sim/save_migrations.gd` first, and
only then reaches a live object.

Two rules hold the whole thing together, and everything below is a
consequence of one of them:

- **World data is deltas only.** Chunks, dungeon layouts, villagers,
  creatures, loot rolls and the boss's body all regenerate from the seed, so
  a save stays small no matter how far the player has walked.
- **An unreadable save starts a fresh world; it never crashes.** GDScript has
  no `try`/`except`, so this is bought by making the migrator *total* — every
  step takes any Variant and returns a usable one — and by every importer
  reading field by field with defaults.

The split between the two files is deliberate. `SaveCodec` owns the *wiring*:
which live object writes and reads which section. `SaveMigrations` owns
*versions* and nothing else — it never touches a `GameSim`, a scene tree or
the filesystem, which is what makes it testable against a literal old save
frozen into a test file. By the time `SaveCodec.from_dict` hands a dictionary
to a live object, it is already v2-shaped and type-safe.

## Where a save lives

| Build | Backend | Payload |
|---|---|---|
| Inside YouTube Playables | `ytgame` `saveData` / `loadData` via the official wrapper | `b64:<base64>` |
| Standalone web | `localStorage['xenoheart_save_v1']` | `b64:<base64>` |
| Editor / native / tests | `user://xenoheart_save.json` | raw JSON |

The base64 wrapper exists because the official wrapper's `save_data()`
interpolates the payload into a JavaScript `eval` without escaping; base64 is
eval-safe by construction and costs nothing but a third more bytes. The
loader tolerates a raw-JSON payload too, so a hand-edited save works during
development.

**The localStorage key still says `_v1`, on purpose.** It names the *slot*,
not the format; renaming it would orphan every existing player's save on the
next deploy. The format version lives inside the payload, where a migrator
can see it.

Inside YouTube the backend refuses to write until `loadData` has answered,
because a slow cloud load must never let a fresh session overwrite a real
save. If the answer never comes, a 6-second timeout starts a fresh world, and
a late answer is cached — if the session has barely begun (30 ticks or fewer),
Main reloads the scene into that real save instead.

## When it is written

| Trigger | Why |
|---|---|
| Entering the pause menu | "Paused" must always mean "saved" |
| Leaving the pause menu | Crafting and equipping happen *inside* the pause menu, after the save on entry |
| Every `autosave_every_ticks` = 50 ticks (35 s) | Cheap enough never to hitch, short enough that a closed browser tab costs at most half a minute |
| The Playables `onPause` signal | YouTube's "save now, you may not get another chance" moment |

## The v2 dictionary

A fresh save, pretty-printed — it is written minified, and this one is 494
bytes:

```json
{
  "version": 2,
  "seed": "4242",
  "tick": 0,
  "player": {
    "pos": [0, 0], "facing": 0, "hp": 2, "grace": 1073741824,
    "inventory": {}, "weapon": "", "armor": "", "trinket": "",
    "auto_use": {}, "respawn": [0, 0],
    "progression": {
      "level": 1, "xp": 0, "points": 0, "spent": {},
      "echoes": 0, "seen_kills": [], "discoveries": []
    },
    "relics": {"granted": []}
  },
  "world": {
    "seed": "4242", "deltas": {}, "broken": [], "opened": {}, "dungeons": {}
  },
  "quests": {
    "active": {}, "completed": [], "retired": {},
    "chains": {}, "chains_done": {}, "chain_rank": 0, "tracked": ""
  },
  "bosses": {}
}
```

`JSON.stringify` sorts keys, so the file is alphabetical on disk. Nothing
reads it positionally; do not rely on the order.

| Field | Type | Meaning |
|---|---|---|
| `version` | int | The format this file was written by. Absent ⇒ 1, because the key shipped with v1 |
| `seed` | String | The world seed, in decimal. See below — this being a string is load-bearing |
| `tick` | int | Ticks elapsed since the world was created. Drives the autosave counter, effect expiry clocks and the v1 veteran-level derivation |
| `player` | Dictionary | Everything about the hero |
| `world` | Dictionary | Everything the player changed about the world |
| `quests` | Dictionary | Active, retired and archived quests plus Elder chains |
| `bosses` | Dictionary | The permanent boss ledger |

### `seed` is a string, deliberately

JSON numbers are IEEE float64. Any integer past 2⁵³ loses precision on the
way back in, so a 64-bit seed would silently round to a *different* number —
and a different number is a different world: different terrain, different
villages, different dark areas, with the player's deltas still pointing at
tile indices in it. Every position, every delta key and every feature id in
the save would name something else.

Writing the seed as a decimal string and parsing it with `to_int()` sidesteps
the whole class of bug. `tests/test_saveload.gd` asserts it with seed
2⁵³ + 1. An unparseable seed becomes `""`, which `SaveCodec` reads as "this
save has no world" and answers with a fresh one, because the seed is the one
field that has no sane default.

The copy inside `world` is written for legibility and never read back:
`SaveCodec.from_dict` builds the `GameSim` — and therefore the `HexWorld` —
from the top-level seed before any importer runs.

### `player`

| Field | Type | Notes |
|---|---|---|
| `pos` | `[int, int]` | Axial `(q, r)`. Always coerced to exactly two ints, because importers index `pos[0]` blind |
| `facing` | int | 0–5, taken `posmod 6` on the way in |
| `hp` | int | Clamped into `[1, max_hp()]` on import, which is why the world is imported before the player and gear before HP — the maximum depends on both. **Absent means full**, and the migrator never invents one: writing a 1 would hand a returning player a near-death sim |
| `grace` | int | Ticks since the last damage, clamped at 2³⁰. Persisted so save-and-reload cannot skip the regen wait. Absent, with `hp` below max, restarts the full wait |
| `inventory` | `{item_id: int}` | Counts only; zero-count keys are dropped on import |
| `weapon`, `armor`, `trinket` | String | An item id or `""`. **Validated against the loaded config on import** and silently cleared if unknown, so renaming an item unequips it instead of crashing the load |
| `auto_use` | `{item_id: bool}` | The per-supply Auto-use toggles. Policy the player set while paused, which is the only UI consumables have |
| `respawn` | `[int, int]` | The death anchor: the spawn point unless a dungeon moved it |
| `progression` | Dictionary | See below |
| `relics` | `{"granted": [String]}` | See below |

`progression`:

| Field | Type | Notes |
|---|---|---|
| `level` | int | Clamped to `leveling.max_level` (40) |
| `xp` | int | Progress into the current bar, not a lifetime total |
| `points` | int | Unspent talent points |
| `spent` | `{track_id: rank}` | Each rank clamped to that track's maximum |
| `echoes` | int | Post-40 Echoes, capped at `max_echoes` (5) |
| `seen_kills` | `[String]` | Creature types already killed once; bounded by the roster |
| `discoveries` | `[String]` | Feature keys already discovered, **bounded at `xp.discovery_memory_max` = 512**, oldest dropped first. An infinite world would otherwise grow this list forever; forgetting is safe because relevance decay makes re-discovering a distant village worth almost nothing |

`relics.granted` is the ledger of **source keys that have already paid out**,
stored as a flat array and rebuilt into a set on load. A source key names a
place, never a counter: `boss:g_3_-2`, `chest:12_-34`, `dungeon_secret:41_8`,
`chain:e_1_0:0`. That is the whole anti-duplication mechanism — a unique
trinket is granted at most once per source key, ever, however the player
reloads, and a roll that would hand over one they already own walks the pool
to the next unowned instead.

### `world`

| Field | Type | Notes |
|---|---|---|
| `seed` | String | Written, never read (see above) |
| `deltas` | `{"cx,cy": {...}}` | Every tile the player changed |
| `broken` | `[String]` | Dark-area ids whose crystal has been broken, e.g. `d2_3_-1`, `d2_tutorial` |
| `opened` | `{area_id: int}` | How many of that area's chests the player has opened |
| `dungeons` | `{dungeon_id: {...}}` | Per-dungeon state that a tile delta cannot express |

`deltas` is the only part of a save that grows with play, and the only part
whose exact shape matters:

```json
"deltas": {
  "0,0":  {"t": {"37": 0}, "y": {"52": 1}},
  "-1,2": {"t": {"5": 8, "6": 0}}
}
```

- The chunk key is `"cx,cy"` in decimal. The inner keys are local tile
  indices `0…255` (`local_y * 16 + local_x`) — strings, because JSON object
  keys are always strings.
- `t` holds the **current tile id, verbatim as a `T.Tile` int**. This is why
  that enum is a frozen contract: ids 0–29 are in use and 30–63 are reserved
  for append-only growth, and renumbering one turns every saved treasure
  chest into a wall.
- `y` holds the remaining yield of a partially harvested node, so a
  half-chopped tree is still half-chopped after a reload.

`opened` stores only a count because *which* chests are gone already lives in
`deltas` — the count is what the crystal bargain's payout subtracts from when
it censuses an area's unopened chests.

`dungeons` currently carries one key per dungeon, `{"keys": int}`: how many
warden keys have been lifted from pedestals. Gates opened and secret walls
broken are tile writes, so they live in `deltas` like everything else. The
migrator also coerces `secrets` and `gates` arrays inside each entry;
nothing writes them today, and they are reserved shape rather than dead code.

### `quests`

| Field | Type | Notes |
|---|---|---|
| `active` | `{villager_id: quest}` | The quest dictionaries exactly as `Offers` minted them |
| `completed` | `[quest]` | Display history, trimmed to `quests.completed_history_max` = 60 |
| `retired` | `{villager_id: true}` | The authoritative "this villager has no more work" set, capped at `quests.retired_max` = 2000 |
| `chains` | `{elder_id: {index, stage, len, rank}}` | Questlines in flight. `rank` is frozen at chain start so finishing another chain cannot inflate one already running |
| `chains_done` | `{elder_id: int}` | Chains each Elder has completed — Elders are promoted, never retired |
| `chain_rank` | int | The world's questline rank |
| `tracked` | String | Which quest the compass is pointing at |

`retired` is separate from `completed` because the history is bounded and the
retirement is not: with only the history, a villager the player helped 200
quests ago would offer work again. A save written before `retired` existed
reconstructs it from the history on import.

Quest dictionaries are stored as-is, so **everything inside one must be
JSON-native**. That is why a waypoint is `[q, r]` and not a `Vector2i`: a
`Vector2i` survives `duplicate(true)` and dies at `JSON.stringify`, which is
exactly the bug `test_quests_dungeon.gd` prevents by round-tripping the log
through real `JSON.stringify` / `parse_string` rather than through a
dictionary copy.

### `bosses`

```json
"bosses": {"g_3_-2": {"dead": true, "attempts": 4}}
```

Two fields per dungeon, and nothing else. `dead` is permanent; `attempts`
drives the mercy ramp, which grants a little transient max HP on the next
try so persistence converges on a win without making the first clear
trivial.

## What is deliberately not saved

| Not saved | Why |
|---|---|
| Creatures | They are ambient pressure, not state. Dark areas and dungeons repopulate on load; saves stay small, and loading mid-fight can never strand the player surrounded |
| Telegraphs, and the hexes a beam or bolt painted | They resolve a tick or two after they are painted. A restored warning is a warning the player never saw, which is precisely the unfairness the telegraph system exists to prevent |
| Timed effects (`Effects`) | A torch burns 120 ticks, a heartseed's immunity 3. Persisting them would mean versioning the effect table forever for a loss the player barely notices. Consumable cooldowns live in the same table under `cd:<item_id>`, so they reset with it — the generous direction |
| `transient_max_hp` | Shrine blessings and the boss mercy ramp are per-attempt by definition |
| The boss's in-fight state | Limb HP, phase, frozen paint, motes, adds, enrage stacks. A fight is one sitting. Only `dead` and `attempts` outlive it |
| **The arena seal** | It is a runtime flag, never a tile write. A save taken while sealed can therefore never restore a player behind a wall that only ever existed in memory — the one bug that would be unrecoverable without editing the save |
| Chunks, dungeon layouts, villagers, villager offers, loot rolls | Pure functions of `(seed, coordinates, salt)`. Regenerating them is cheaper than storing them and cannot disagree with them |
| The threat-rank memo | A cache; cleared on import |
| `sim.rng` | Its only remaining consumer is which flavour line an idle villager says |

## v1 → v2

A v1 save has exactly this: `version`, `seed`, `tick`,
`player{pos, facing, hp, grace, inventory, weapon, armor}`,
`world{seed, deltas, broken}` and `quests{active, completed}`.
`SaveMigrations._v1_to_v2` is one pure function over that.

| v1 field | In v2 | Rule |
|---|---|---|
| `seed`, `tick` | unchanged | Verbatim |
| `player.pos`, `facing`, `hp`, `grace` | unchanged | Verbatim |
| `player.inventory` | unchanged | **Verbatim, every item.** Including crystals already banked |
| `player.weapon`, `armor` | unchanged | Verbatim, then validated against the current config |
| `world.deltas` | unchanged | Verbatim. Every opened chest stays opened, every mined tree stays mined |
| `quests.active`, `completed` | unchanged | Verbatim |
| — | `player.trinket` | `""` |
| — | `player.auto_use` | `{}` — config decides |
| — | `player.respawn` | `[0, 0]` — the spawn point |
| — | `player.progression` | Derived from `tick`; see below |
| — | `player.relics.granted` | `[]` |
| — | `world.opened`, `world.dungeons` | `{}` |
| — | `quests.chains` | `{}` |
| — | `bosses` | `{}` — no v1 player ever met one |
| `world.broken` | **`[]`** | The one deliberate loss |

### The veteran level

A v1 save carries no progression at all, and dropping someone who has been
playing for two hours to level 1 reads as a punishment for having played
early. `tick` is the only honest record of play time such a save holds, so it
buys levels at `leveling.migration_ticks_per_level` = 900 (10.5 minutes each),
capped at `migration_max_level` = 20 — well under the level-40 ceiling, so the
new curve is still something to climb rather than something already spent.

The points come with the levels and are **all unspent**: the migration picks a
build for nobody. It replays `Progression`'s own award loop rather than a
closed form, so the two cannot drift apart when the grant rule changes.

### The one thing a v1 save loses

`world.broken` is reset to `[]`.

Dark-area ids are minted from the feature-cell grid, and the expansion moved
that grid from 3 chunks to 10. Cell (1, −2) used to be a 48-tile square; today
it is a 160-tile square, eleven times the area and centred somewhere else
entirely. The cells were not renumbered — they name different pieces of the
world.

So there are two options, and neither is free:

- **Keep the list.** Some areas the player has never seen are marked as
  already cleared: their crystal is gone, their monsters never spawn, their
  chests are unreachable content. That is silently deleted world, and the
  player has no way to tell it happened.
- **Drop the list.** Crystals the player already broke stand again, and their
  areas are dark again.

Dropping is strictly the better bargain, because it is a **world-content
reset and never a loss of items or progress**. The crystals already banked
are in `player.inventory` and stay there. Everything the player *did* to
those areas — every chest opened, every ore mined, every tile changed — is in
`world.deltas`, which carries over untouched. What comes back is regenerable
content, in a game whose entire premise is that content is infinite. What
would have been destroyed by keeping the list is not recoverable at all.

The `world.dark_id_prefix` (`"d2"`) is the second layer: every id this build
mints starts with `d2_`, so a stale v1 id that somehow survived would be
inert rather than aliasing a live area.

`tests/test_migration.gd` asserts both halves of this — the list is empty,
*and* the two crystals in the fixture's inventory are still there, *and*
every delta is byte-identical.

### Versions that are not v1

- **A version this build has never written** (0, negative, or a number no
  release ever used) returns `{}`, which `SaveCodec` reads as "start fresh".
- **A version newer than this build** is left at its own version and read
  best-effort rather than wiped. This is not hypothetical: a player who ran a
  newer build and then got served a cached older bundle is routine on
  Playables, and every importer already reads field by field with defaults,
  so loading what we understand beats deleting a run that is probably still
  mostly readable.
- **The migration loop is guarded** against a step that fails to advance the
  version. It is unreachable while every step advances by exactly one, but a
  chain that ever looped would hang the load screen forever, which is worse
  than losing the save.

## Size, against the Playables budget

Playables requires save data under **3 MiB** and recommends under **500 KiB**.

| Measurement | Size |
|---|---|
| A fresh save | 494 bytes |
| After 93 simulated minutes of bot play (four seeds) | 2.0 – 5.3 KB |
| Marginal cost of one changed tile | ~7.7 bytes of JSON, ~10.3 bytes stored after base64 |

`deltas` is the only term that grows without a configured bound, and it grows
with tiles *changed*, not tiles walked over. At ~10.3 stored bytes per changed
tile, the 500 KiB recommendation is roughly **50 000 modified tiles** and the
3 MiB hard cap roughly **300 000** — for scale, an entire radius-52 dark area
is 8 269 tiles, and the bot changes a few hundred in ninety minutes.

Everything else is bounded by config or by the world: `discoveries` at 512,
`completed` at 60, `retired` at 2 000, `seen_kills` by the creature roster,
`relics.granted` by the number of unique sources ever visited, and `broken` /
`opened` / `dungeons` by the features actually reached.

Those bounds are not an accident of the current numbers; they are the design.
Any new per-event list needs a cap for the same reason `discoveries` has one,
and an infinite world will find the one that is missing.

## Adding a field without breaking old saves

1. **Add it to the owner's `export_state()` / `import_state()` pair**, and
   read it with a default that means *what a save written before this field
   existed actually meant*. If no such default exists, it is not a new field —
   it is a new version.
2. **Add a coercion line to the matching `_norm_*` in
   `save_migrations.gd`.** Importers read the save into typed locals
   (`var p: Array = state.get("pos", [0, 0])`), and a `String` where an `Array`
   belongs is a hard runtime error that aborts the importer where it stands —
   loading the fields before it and silently none of the ones after. The
   shape has to be true *before* the first importer sees it. That, and
   nothing else, is what makes "an unreadable save starts a fresh world,
   never a crash" an actual guarantee.
   The live example of the gap: `world.opened` is the one v2 key
   `_normalized()` does not coerce, and `HexWorld.import_state` assigns it
   to a typed `Dictionary`, so a hand-edited save with a non-dictionary
   there loads a world with its dungeon state missing. One
   `world["opened"] = _as_count_map(world.get("opened"))` in `_norm_world`
   closes it.
3. **Default the key in `SaveCodec`'s section writer** if the section has one
   (`_player_dict`, `_world_dict`, `_quests_dict`). A codec that quietly omits
   a v2 key writes a save the next build cannot tell apart from a genuinely
   old one, and sends it through a migration it does not need.
4. **Only bump `SaveMigrations.CURRENT_VERSION`** when an old save cannot be
   read *correctly* by the new code — when the meaning of an existing field
   changed, not when a new one appeared. Bumping means adding a
   `_vN_to_vN+1` step and one `match` arm; nothing else in the codebase
   learns the number, because `SaveCodec.SAVE_VERSION` is an alias of it.
5. **Never renumber a `T.Tile` id or a `Salt` constant.** Tile ints are
   written raw into `deltas`; salts decide what the world regenerates as.
   Both are written into saves by value, and both are frozen contracts (see
   [../DESIGN_DECISIONS.md](../DESIGN_DECISIONS.md)).
6. **Extend the expectations in `tests/test_migration.gd`, never the
   fixture.** The v1 literal in that file is what a real player's save looks
   like, and a real player's save cannot be edited to make a test pass.
