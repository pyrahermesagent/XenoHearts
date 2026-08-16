# Testing

Two layers: a headless unit suite over the pure simulation, and a browser
harness over the real exported build. Both run in CI on every push.

## 1. Unit tests (headless Godot)

```bash
godot --headless --path . --import          # once, builds the class cache
godot --headless --path . -s res://tests/run_tests.gd
```

The runner (`tests/run_tests.gd`) loads every suite, executes all `test_*`
methods, prints a per-suite report and exits non-zero on any failure. Suites
extend the tiny `TestCase` collector (`tests/test_case.gd`) which provides
`check` / `eq` / `ne` and an order-insensitive, JSON-tolerant deep compare.

| Suite | Guards |
|---|---|
| `test_hex.gd` | Neighbor/distance/rotation invariants, pixel round trips, 60°-per-facing mapping |
| `test_det.gd` | Hash stability, negative-coordinate sensitivity, uniformity, weighted picks |
| `test_worldgen.gd` | **Same seed ⇒ identical world**, chunk-order independence, different seeds differ, spawn-area safety, dark-areas-clear-of-origin, villages-never-inside-dark-areas, crystal reachability, villagers on path tiles |
| `test_world.gd` | Delta overlay, partial resource yields, crystal breaking lifts darkness, broken state survives export/import, villager collision |
| `test_inventory.gd` | Counting, atomic multi-item consumption, round trip |
| `test_crafting.gd` | Recipes reference real items, exact cost consumption, gating, ultimate gear needs crystals |
| `test_offers.gd` | Deterministic villager offers, valid payloads, all offer types occur, full quest lifecycle (start → progress → turn-in → archive) |
| `test_combat.gd` | Attack patterns (line1/line2/arc3/all6), auto-attack kills, kill quest credit, armor HP, death/respawn keeps items, regen grace period, weapon cadence, wolf head-on rule |
| `test_sim.gd` | 300-tick stability run (player always on a legal tile), autosave cadence, gathering, deterministic chest loot (no save-scumming), water blocks, spawn caps, crystal break despawns its area's enemies |
| `test_saveload.gd` | **Full JSON round trips preserve everything**, double round trip is a fixpoint, restored worlds regenerate identically, corrupt saves rejected, world deltas survive load |

GDScript footgun worth knowing when writing tests: **lambdas capture local
variables by value** — use a Dictionary/Array as a mutable capture cell when
counting signal emissions.

## 2. Browser harness (the real exported build)

```bash
tools/export_web.sh                          # export to build/web/
npm install playwright && npx playwright install chromium
node tools/browser_test.mjs build/web [--screens <dir>] [--min-fps N]
```

The harness serves the build with correct MIME types, launches headless
Chromium (preferring **real-GPU WebGL** via ANGLE/Vulkan, with a SwiftShader
fallback) and asserts:

1. **Boot** — `window.__xh_booted` within 60 s, zero console errors during
   boot and the first ticks.
2. **Input smoke** — rotate/pause keys produce no errors.
3. **Save persistence** — pausing writes `xenoheart_save_v1` (`b64:`-wrapped)
   to localStorage; reloading restores the same world seed.
4. **Performance** — `?perftest=1` grants god mode and force-spawns
   **20 enemies**; average FPS over 5 s must be ≥ 55 (default). On the
   development machine (GPU-accelerated headless Chromium) the exported
   build measures **~60 fps** with all 20 enemies active.

`--min-fps 0` disables the FPS bar for GPU-less CI runners (SwiftShader
software rendering is not representative); every other check still applies.

### Debug URL parameters (web builds)

| Param | Effect |
|---|---|
| `?seed=12345` | Force a specific world seed (ignores the saved game's seed) |
| `?goto=q,r` | Teleport the player after load |
| `?perftest=1` | God mode + 20 forced enemy spawns + `window.__xh_fps` / `window.__xh_enemies` |
| — | `window.__xh_stage` always reports the boot stage; `window.__xh_seed` the active seed |

`tools/find_features.gd` prints the nearest villages/dark areas for a seed —
useful with `?seed=…&goto=…`:

```bash
godot --headless --path . -s res://tools/find_features.gd -- 12345
```

## Performance design notes (how 60 fps @ 20 enemies is achieved)

Canvas-item draw commands re-execute every frame, so the budget is spent on
*recording*, not just rasterizing. The two measures that took the exported
build from single-digit fps to a locked 60:

1. **Terrain batching** — each 16×16 chunk renders as ONE
   `RenderingServer.canvas_item_add_triangle_array` (all hex fills,
   per-vertex colors) + ONE `draw_multiline` (grid) + a handful of sparse
   feature glyphs, and only redraws when a tile actually changes.
2. **Entity redraw throttling** — walk-bob redraws run at 12 Hz (invisible
   at one step per 0.7 s), and a fully idle player stops re-recording
   entirely.
