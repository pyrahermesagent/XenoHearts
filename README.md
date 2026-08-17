# XenoHeart

An infinite hex-world auto-runner built with **Godot 4.7.1**, playable on the
web and ready for **YouTube Playables**. You never stop walking — you only
choose *where to face*.

![XenoHeart](art/splash.png)

## The game

A cute chubby hero marches across an endless, procedurally generated hexagon
world — one step every 0.7 seconds, forever. With only **three buttons**
(rotate left, rotate right, pause) you steer him into trees to chop wood,
into rare ores to mine, into villagers to trade and take side quests, and
into the **dark areas** where monsters spawn, treasure chests hide, and a
darkness crystal pulses at the center. Break the crystal and the darkness
lifts for good — and the crystal itself is the key ingredient of the ultimate
sword and armor.

- **Combat is your facing.** You auto-attack the hex you face. Zombies charge
  head-on; wolves circle and only bite head-on — so fights become rapid
  rotation duels. Spears reach 2 hexes, axes sweep a 3-hex arc, hammers slam
  all 6 neighbors.
- **No health bar.** The screen bleeds red as you get hurt; survive 20 quiet
  seconds and you fully recover. Death sends you home — with all your stuff.
- **No ending.** The world is infinite, seeded, and chunked; your changes
  (mined tiles, opened chests, broken crystals) are saved as deltas.

Everything you see and hear is generated in code — bold-ink vector art and
synthesized chiptune SFX; the entire game data pack is ~180 KB.

## Controls

| Action | Keys | Touch |
|---|---|---|
| Rotate left | `A`, `←`, `Q` | round button, bottom-left |
| Rotate right | `D`, `→`, `E` | round button, bottom-right |
| Pause / resume | `Space`, `Esc`, `P` | round button, top-right |

Pausing surrounds the hero with the four pages: **Inventory · Crafting ·
Equipment · Quests**, and saves the game (it also autosaves every 50 ticks).

## Repository layout

```
data/balance.json      every tunable value (single data-driven config)
src/core/              hex math, deterministic hashing, config access
src/world/             chunked procedural generation + runtime delta overlay
src/sim/               the complete headless game simulation (no rendering deps)
src/view/              code-drawn "ink" art, chunk renderer, entities, FX, SFX
src/ui/                HUD, radial pause menu, pages, popups
src/platform/          save backends + official YouTube Playables wrapper
src/main/              scene root wiring sim ↔ view ↔ platform
tests/                 headless unit tests (worldgen determinism, crafting, save/load…)
tools/                 export script, browser test harness, feature finder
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

# Headless unit tests
godot --headless --path . -s res://tests/run_tests.gd

# Web export (single-threaded, Playables-compatible) → build/web/
tools/export_web.sh

# Serve + verify the exported build in a real browser
npm install playwright && npx playwright install chromium
node tools/browser_test.mjs build/web
```

`tools/browser_test.mjs` boots the exported game in headless Chromium and
asserts: zero console errors, input works, saves persist across reloads, and
**≥ 55 fps average with 20 live enemies** (on real GPU hardware).

Handy debug URL parameters on web builds: `?seed=12345` (fixed world),
`?goto=21,-66` (teleport), `?perftest=1` (spawn 20 enemies + expose
`window.__xh_fps`). `window.__xh_stage` reports the boot stage.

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
back to `localStorage`; native builds to a `user://` file. Integration notes,
the two documented wrapper compatibility patches for Godot 4.7, and the
engine-size caveat live in [docs/PLAYABLES.md](docs/PLAYABLES.md).

## Documentation

- [DESIGN_DECISIONS.md](DESIGN_DECISIONS.md) — every invented value and rule, with rationale
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — module map and data flow
- [docs/PLAYABLES.md](docs/PLAYABLES.md) — YouTube Playables integration
- [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) — CI/CD and Hetzner server setup
- [docs/TESTING.md](docs/TESTING.md) — unit tests and the browser harness
