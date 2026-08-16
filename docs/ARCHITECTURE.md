# Architecture

XenoHeart is built as three strictly layered tiers. The core rule: **the
simulation never knows the view exists**, and **the view never mutates the
simulation** except through its public methods. That is what makes the game
headless-testable, and what makes new mechanics cheap to add.

```
┌─────────────────────────────────────────────────────────────┐
│  view / ui  (src/view, src/ui)                              │
│  WorldView · PlayerView · EnemyView · Fx · Sfx · Hud        │
│  PauseMenu · pages · TradePopup · ChestReveal               │
│            ▲ signals            │ calls (rotate, craft, …)  │
├────────────┴────────────────────▼───────────────────────────┤
│  simulation  (src/sim, src/world, src/core)   [headless]    │
│  GameSim ── PlayerState · Enemy · QuestLog · Offers         │
│     │            Crafting · Inventory · SaveCodec           │
│     └── HexWorld ── WorldGen ── (Hex, Det, Balance)         │
├─────────────────────────────────────────────────────────────┤
│  platform  (src/platform)                                   │
│  Platform autoload ── YTGameWrapper (official) ── browser   │
└─────────────────────────────────────────────────────────────┘
```

`src/main/main.gd` is the only file that touches all three tiers: it boots
the platform save flow, owns the tick timer, forwards input to the sim, and
translates sim signals into view/FX/UI reactions.

## The simulation tier

Everything under `src/sim`, `src/world`, `src/core` extends `RefCounted` —
no nodes, no scene tree, no rendering. The headless test runner instantiates
these classes directly.

- **`GameSim`** (`src/sim/game_sim.gd`) — owns the world, the player, quests
  and enemies. `step()` advances exactly one tick:
  player move/bump-interact → player auto-attack → enemy AI → spawning →
  regen → autosave counter. Every observable outcome is a signal
  (`player_moved`, `item_gained`, `chest_opened`, `trade_offered`, …) so any
  number of observers (view, tests, future analytics) can attach without
  touching game logic.
- **`PlayerState`** — position, facing, hidden HP, gear, regen timer.
- **`Enemy`** — one enemy with its per-type AI (`zombie` charges,
  `wolf` circles and only bites head-on).
- **`QuestLog` / `Offers`** — quest state vs. the *pure* deterministic
  resolution of what a villager offers (hash of seed + villager id).
- **`Crafting` / `Inventory`** — stateless recipe rules over a counted-item
  bag.
- **`SaveCodec`** — versioned JSON round trip for the whole sim.

## The world tier

- **`WorldGen`** (`src/world/world_gen.gd`) — pure, deterministic generation.
  Terrain from seeded simplex noise; discrete features (villages, dark
  areas, decorations, loot) from integer hashes (`src/core/det.gd`) of
  `(seed, coords, salt)`. Any chunk can be generated in isolation, in any
  order — same result (this is what the determinism tests assert).
  Feature *cells* (sparse grids) make "find every village near this rect"
  an O(cells) query with no global state.
- **`HexWorld`** (`src/world/world.gd`) — the runtime overlay: lazily
  generated chunk cache + player-made **deltas** (tile changes, partial
  resource yields, broken crystals). Deltas are the only world state that
  is saved; chunks regenerate from the seed. Emits `tile_changed` /
  `dark_area_removed` for renderers.
- **`Hex`** (`src/core/hex.gd`) — axial pointy-top hex math: neighbors,
  distance, pixel conversion, facing angles (facing i = exactly i·60°).
- **`Det`** (`src/core/det.gd`) — 32-bit-lane integer hashing so procedural
  decisions are identical on every platform.
- **`Balance`** (`src/core/balance.gd`) — static loader for
  `data/balance.json`; the single source of every tunable value.

## The view tier

- **`WorldView`** — one `ChunkCanvas` per loaded chunk. Each canvas draws
  its 256 tiles as **one** `RenderingServer` triangle array (fills) + one
  multiline (grid) + sparse feature glyphs, and only redraws when a tile in
  it changes. Steady-state per-frame rendering cost is a handful of cached
  canvas items regardless of world size.
- **`Art`** (`src/view/art.gd`) — the shared "ink look" drawing library:
  every tile glyph, item icon, and character is a code-drawn vector shape
  with thick silhouette outlines and thin interior detail. Both the chunk
  renderer and entity nodes call into it, so the style stays coherent.
- **`PlayerView` / `EnemyView` / `VillagerView`** — small self-drawing
  nodes; movement glides via tweens; walk-bob redraws throttled to 12 Hz
  (re-recording canvas commands every frame was the profiled fps killer).
- **`Fx` / `Sfx`** — fire-and-forget effect nodes and procedurally
  synthesized WAV blips.

## The platform tier

- **`Platform`** (autoload) — chooses the save backend
  (YouTube saveData / localStorage / `user://` file), runs the Playables
  lifecycle (`firstFrameReady` at startup, `gameReady` from Main), applies
  the audio mute policy, and re-emits YouTube pause/resume.
- **`YTGameWrapper`** (autoload) — Google's official wrapper, verbatim
  except for a documented Godot 4.7 callback-binding patch
  (see docs/PLAYABLES.md).

## Where to add things

| You want to… | Touch |
|---|---|
| Rebalance anything | `data/balance.json` only |
| Add an enemy type | `Enemy.step()` branch + `enemies`/`spawning` config + an `Art` drawing + `EnemyView` case |
| Add a tile type | `T.Tile` enum + `WorldGen.generate_chunk` + `Art.hex_feature` + (if interactable) a `GameSim._player_advance` case |
| Add a crafted item | config (`items`/`recipes`/`weapons` or `armors`) + an `Art.item_icon` case |
| Add a quest type | `Offers._pick_quest` + `QuestLog` predicate + a UI line in `QuestsScreen` |
| Add a save field | `export_state`/`import_state` pair + bump `SaveCodec.SAVE_VERSION` if incompatible |
