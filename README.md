# XenoHeart

An infinite hex-world auto-runner built with **Godot 4.7.1**, playable on the
web and ready for **YouTube Playables**. You never stop walking — you only
choose *where to face*.

![XenoHeart](art/splash.png)

## The game

A cute chubby hero marches across an endless, procedurally generated hexagon
world — one step every 0.7 seconds, forever. With only **three buttons**
(rotate left, rotate right, pause) you steer him into trees to chop wood,
into rare ores to mine, into villagers to trade and take side quests, into the
**dark areas** where monsters spawn and a darkness crystal pulses at the
centre, and down the old causeways into the **maze dungeons**, where the Dread
Heart sits behind a locked gate.

- **Combat is your facing.** You auto-attack the hex you face. Zombies charge
  head-on; wolves circle and only bite head-on; a Stone Sentinel shrugs off
  whatever hits its front plate. Spears reach 2 hexes, axes sweep a 3-hex arc,
  hammers slam all 6 neighbours, and three new patterns (`flank2`, `bolt4`,
  `spin6`) rewrite what "point at it" means.
- **No health bar.** The screen bleeds red as you get hurt; survive 14 quiet
  seconds and you fully recover. Death sends you home with all your stuff and
  costs 20 % of the current level's XP bar (nothing at all below level 5).
- **You get stronger.** Gathering, kills, chests, quests and discoveries pay
  XP to level 40 and then to Echoes; the points buy ranks in four talent
  tracks.
- **No ending.** The world is infinite, seeded, and chunked; your changes
  (mined tiles, opened chests, broken crystals, looted dungeons) are saved as
  deltas.

Everything you see and hear is generated in code — bold-ink vector art and
synthesized chiptune SFX. The exported data pack is 1.6 MB; the Godot engine
wasm shipped beside it is 39.5 MB.

## Controls

| Action | Keys | Touch |
|---|---|---|
| Rotate left | `A`, `←`, `Q` | round button, bottom-left |
| Rotate right | `D`, `→`, `E` | round button, bottom-right |
| Pause / resume | `Space`, `Esc`, `P` | round button, top-right |

Pausing surrounds the hero with the four pages: **Inventory · Crafting ·
Equipment · Quests**, and saves the game (it also autosaves every 50 ticks).
The hero portrait in the middle is a fifth affordance and not a fifth button:
it wears the XP ring and the unspent-talent badge, and tapping it opens the
Character sheet.

## Into the dark

A dark area is now **about twenty times larger** — radius 32–52 tiles instead
of 7–11, roughly 5,500 of them — so it is four places rather than one: the
**rim**, the **gloom**, the **deep** and the **heart**. Depth decides what
spawns, how much of it, how dense the ore and chests are, and how far the veil
closes in, but never enemy stats twice over: depth, dungeon tier and distance
from spawn add into one threat rank. The rim is deliberately no harder than
the flat darkness of the first build.

Forty tiles of walking in a straight line is not a game, so:

- **Barrier rings.** The three band boundaries are walls of hill with three
  evenly spaced gaps, aligned across all three rings, so finding the first
  opening teaches the route through the other two.
- **Off-axis hoards.** Four clusters of chests and ore at 35 %, 55 %, 75 % and
  90 % of the radius, on hashed bearings, placed off the straight line to the
  crystal so that walking that line is never the whole plan.
- **The crystal compass.** A screen-edge chevron whose pulse quickens as you
  close. Once you have broken your first crystal it also works from up to 60
  tiles outside an area.

**The crystal bargain.** Breaking the crystal still lifts the darkness for
good and still destroys every unopened chest in the area — but it now pays for
them: 1 rare ore per unopened chest and 1 darkness crystal per 40. A virgin
large area is worth roughly 90 ore and 2 crystals the moment you break it.
Stripping it chest by chest still yields more, and costs the better part of an
hour; that is the trade.

## Maze dungeons

Dungeons start 96 tiles from spawn and gain a tier every 400 tiles after that,
up to tier 5. You find one by its **causeway**: the footprint's outer wall has
exactly one opening, and a 12-tile bright road plus a small plaza runs out of
it, pointing back toward the world origin wherever the terrain allows.

Inside, the maze is carved on the even-coordinate sublattice, which makes
corridors exactly one tile wide, lets them use all six hex directions, and
leaves no wasted pillar tiles:

- **3 to 7 rooms** — vaults with pillars, open halls, void-shard mines, and at
  most one sanctum holding a healing shrine.
- **2 to 4 secret rooms** behind walls that take three bumps to break (one
  with a `resonance_chime`), with a hint after the second bump.
- **1 to 3 warden keys** on pedestals at the deepest dead ends, always
  reachable without crossing a gate.
- **A sealed boss gate**, drawn with one notch per key it wants.

### The Dread Heart

The boss is **seven hexes**: a core plus six limbs held in body slots, so
rotating the body carries each limb's damage around with it. The front plate
takes half damage, the flanks take full, and the **rear takes double** — and
the front hex is also the hex the sweep covers, so the wrong place is punished
twice. Destroying a limb opens a **socket**: a walkable hex where the core is
finally reachable at full weight and a heal mote drops. Limbs regrow after 20
ticks and the body keeps turning, so a socket is a moving door, and holding
one open through a rotation means breaking two limbs, not one.

Every damage source paints its exact hexes one full tick ahead and never
recomputes them. The arena seals behind you only if your weapon clears the
core's armour and covers more than one hex; under-geared, you are warned and
the gate stays open so you can walk back out.

## Five new creatures

| Creature | Where | The problem it sets |
|---|---|---|
| **Bile Spitter** | dark areas, dungeons | Charges a beam down one of the six hex axes, painted a tick early, and backs off when you close. Walking at it does not dodge; rotating off the axis does. |
| **Rot Bloat** | deep dark, dungeons | Detonates on death for 2 damage to everything within a hex, other monsters included, then splits into two fast bloatlings. Kill it from two hexes with a spear, or pop it inside a pack on purpose. |
| **Stone Sentinel** | deep dark (rare), dungeons | Hits on its front plate barely scratch it, hits from behind land double, and it turns one step every two ticks. You orbit it. |
| **Void Stalker** | dungeons only, rare | Phases through walls and marks the hex behind you, becoming solid and hittable for that one tick. Fight with your back to a wall and the mark has to appear where you can see it. |
| **Pale Shepherd** | dungeon deep, very rare | Never attacks: it flat-reduces damage on its four nearest escorts and kites you at your own speed. Corner it — and its death burst detonates its own escort. |

A creature is an ordered list of ability components declared in JSON, not a
branch in a `match`, so a new mechanic is one subclass and one registry line.

## Gear, supplies and talents

**Forty-nine new items**: five gathering nodes, eight drop materials, four
crafted intermediates, one key, six weapons, four armours, five tools, five
supplies and ten trinkets. The ladder runs fists → wood → stone/fibre → ore →
deep dark (void shard, ironwood) → dungeon (sentinel core, warden key) → boss
(hollow heart).

| Pattern | Weapon | Why it is interesting with only rotation |
|---|---|---|
| `flank2` | Bramble Whip | Hits the two hexes *beside* you and deliberately not the one ahead. The one pattern where standing still and rotating does not help. |
| `bolt4` | Shard Bolter | Range 4 and line of sight in a game that had neither. The bolt stops inside the first blocker, so terrain becomes cover. |
| `spin6` | Whirlfang | All six neighbours, but only on a tick where you rotated since your last landed swing. It pays you for pressing your only buttons, and charges you your steering. |

None of it adds an input:

- **Tools** are never equipped — the best axe, pickaxe or chime you own simply
  applies.
- **Supplies** are never used by hand. Each declares a trigger evaluated once
  per tick (a salve below 40 % HP, an ash bomb at three adjacent enemies, a
  torch in darkness, a heartseed on a lethal blow); the only control is an
  Auto-use toggle per item in the inventory, so you set policy while paused.
- **Trinkets** occupy **one** slot. Ten uniques compete for it, each tied to a
  deterministic source (one boss, one secret chamber) that can never pay out
  twice, however you reload.

Levelling runs to **40** and then to five **Echoes** of 120,000 XP each. Every
level grants a talent point and every fifth grants a second; points buy ranks
in **Vigor, Edge, Harvest and Warden** — seven ranks each, gated at levels
1/3/6/10/15/22/30, and deliberately more ranks than any player can ever
afford. Max HP is still never printed as a number: it is a row of heart pips
on the Character sheet, which is where the whole system lives, behind the hero
portrait at the centre of the pause menu, so the four spec'd buttons stay four.

## Repository layout

```
data/balance.json      every tunable value (single data-driven config, 219 KB)
src/core/              hex math, deterministic hashing, config cache, salt registry
src/world/             chunked worldgen + delta overlay, dark depth tiers,
                       dungeon site → builder → layout
src/sim/               the complete headless game simulation (no rendering deps):
                       game_sim, combat, threat, spawn_director, loot, interactions,
                       progression, talents, relics, consumables, effects, boss,
                       boss_fight, save_codec + save_migrations
src/sim/abilities/     enemy ability components (melee, ranged, locomotion, support)
src/view/              code-drawn "ink" art, chunk renderer, entities, boss, FX, SFX
src/ui/                HUD, radial pause menu, five pages, popups
src/platform/          save backends + official YouTube Playables wrapper
src/main/              scene root wiring sim ↔ view ↔ platform
tests/                 headless unit suites (worldgen determinism, tiles, dark areas,
                       dungeons, enemies, boss, progression, crafting, save migration…)
tools/                 export script, browser test, screenshot tour, balance bot,
                       feature finder
art/                   comfy project that generated the splash art (FLUX.2 Klein)
.github/workflows/     CI: test → export → browser smoke test → deploy
                       (Hetzner via rsync + GitHub Pages)
docs/                  architecture, Playables integration, deployment, testing
```

## Quick start (development)

Requires Godot **4.7.1** (with web export templates for exporting).

```bash
godot --path . --import          # first time: build the import cache
godot --path .                   # run the game (desktop)

# Headless unit tests — 254 tests, 11,456 checks
godot --headless --path . -s res://tests/run_tests.gd

# Headless balance bot: 8,000 ticks (~93 minutes of play) reported as pacing —
# first weapon, deaths, level curve, whether the bot ever reaches a dungeon
godot --headless --path . -s res://tools/playtest.gd -- 20260818 8000

# Web export (single-threaded, Playables-compatible) → build/web/
tools/export_web.sh

# Serve + verify the exported build in a real browser
npm install playwright && npx playwright install chromium
node tools/browser_test.mjs build/web

# Visual tour: screenshots every pause page and every set piece of a seed
XH_PLACES="$(godot --headless --path . -s res://tools/find_features.gd -- 20260818 --json | tail -1)" \
  node tools/screenshot_tour.mjs build/web build/screens 20260818
```

`tools/browser_test.mjs` boots the exported game in headless Chromium and
asserts zero console errors, working input, saves that survive a reload, and
**≥ 55 fps average with 20 live creatures** (on real GPU hardware it measures
60.0). `tools/playtest.gd` answers what unit tests cannot — whether the pacing
is right: a run currently reaches level 6–9 in ~90 simulated minutes, with the
first weapon between 36 and 350 seconds. `tools/screenshot_tour.mjs` produces
the pictures a human still has to look at: a dark rim, a dungeon corridor, a
boss arena, every pause page.

Debug URL parameters on web builds:

| Parameter | Effect |
|---|---|
| `?seed=12345` | Force a world seed (ignores the saved game's seed) |
| `?goto=q,r` | Teleport the player after load — pair it with `find_features.gd` |
| `?perftest=1` | God mode plus 20 forced spawns (zombies, wolves, spitters, bloats, sentinels) and `window.__xh_fps` / `window.__xh_enemies` |

`window.__xh_stage` reports the boot stage throughout; `window.__xh_booted`
and `window.__xh_seed` appear once the world is live.

## Deployment

Pushing to `main` runs the full pipeline (unit tests → web export → browser
smoke test) and deploys `build/web/` to a Hetzner server over rsync/SSH.
Configure the repository secrets `HETZNER_HOST`, `HETZNER_USER`,
`HETZNER_SSH_KEY`, `HETZNER_PATH` — details and server config (wasm MIME,
compression) in [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

A second workflow (`.github/workflows/gh-pages.yml`) publishes the same build
to **GitHub Pages** — no secrets needed, just set *Settings → Pages → Source*
to **GitHub Actions**.

## YouTube Playables

The game integrates the official Google **YTGameWrapper** (autoload +
`YTGameSDK.js` beside `index.html`): `firstFrameReady`/`gameReady` lifecycle,
cloud saves via `saveData`/`loadData` (never localStorage inside YouTube),
pause/resume signals, and the audio mute toggle. Standalone web builds fall
back to `localStorage`; native builds to a `user://` file. Saves are versioned
and migrate forward: a save from the first build keeps its seed, position,
gear, inventory, quests and world deltas, and loses only the list of crystals
it had already broken, because the dark-area grid was renumbered. Integration
notes, the two documented wrapper compatibility patches for Godot 4.7, and the
engine-size caveat live in [docs/PLAYABLES.md](docs/PLAYABLES.md).

## Documentation

- [DESIGN_DECISIONS.md](DESIGN_DECISIONS.md) — every invented value and rule, with rationale
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — module map and data flow
- [docs/PLAYABLES.md](docs/PLAYABLES.md) — YouTube Playables integration
- [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) — CI/CD and Hetzner server setup
- [docs/TESTING.md](docs/TESTING.md) — unit tests, the browser harness and the debug tools
