# YouTube Playables integration

XenoHeart integrates the **official Google Godot wrapper** for YouTube
Playables (source: the `google/web-game-samples` repository, linked from
https://developers.google.com/youtube/gaming/playables/samples/godot_wrapper).
The wrapper is two files:

| File | Where it lives here | Role |
|---|---|---|
| `YTGameWrapper.gd` | `src/platform/ytgame/YTGameWrapper.gd`, autoloaded as **`YTGameWrapper`** (the name is required — sample code addresses the singleton by it) | GDScript bridge: calls into `window.YTGameSDK_Godot` via `JavaScriptBridge`, re-emits SDK events as Godot signals |
| `YTGameSDK.js` | `web/static/YTGameSDK.js`, copied **next to `index.html`** by `tools/export_web.sh` (Godot does not export non-resource files) | JS connector wrapping the real `ytgame` SDK; no-ops outside YouTube |

The Web export preset injects the required head include (SDK **before**
game code):

```html
<script src="https://www.youtube.com/game_api/v1">// Load YT Game API code</script>
<script src="YTGameSDK.js"></script>
```

## Lifecycle implementation

| Requirement | Where it happens |
|---|---|
| `firstFrameReady()` as early as possible (mandatory — game is never shown without it) | `Platform._ready()` (autoload, before the main scene) |
| await `loadData` before `gameReady()` and before any `saveData` | `Main._boot()` awaits `Platform.load_save()` before starting the tick loop |
| `gameReady()` only when fully interactive | `Main._boot()` calls `Platform.notify_game_ready()` after the world is rendered and input is live |
| pause on `onPause` (limited time window → save now), resume only after `onResume` | `Platform.yt_paused` → `Main._on_youtube_paused()`: enter the pause menu + save. Resume is deliberately manual (the player taps Resume) — compliant, since gameplay never runs before `onResume` allowed it |
| audio: respect `isAudioEnabled` + `onAudioEnabledChange`, never override the mute | `Platform` mutes the Master bus; all SFX route through it |
| save data < 3 MiB (should < 500 KiB); no localStorage inside YouTube | Delta-only saves are a few KB; the YouTube backend uses only `saveData`/`loadData` |
| save-version compatibility | `SaveCodec.SAVE_VERSION` + tolerant field-by-field import |
| no external network calls | The game makes none. The SDK script tag itself is YouTube's own origin; when it fails to load (offline/standalone), `YTGameSDK.js` no-ops |
| touch + mouse mandatory | All three controls and every menu are plain Godot buttons (touch, mouse, and keyboard all work) |
| responsive aspect ratios, no orientation lock | `canvas_resize_policy=2` (adaptive) + `stretch mode canvas_items / aspect expand`; UI is anchor-based |

Standalone (non-YouTube) web builds keep the same code path but persist to
`localStorage`; native/editor builds persist to `user://xenoheart_save.json`.

## Documented deviations from the shipped wrapper

The wrapper is officially labeled *experimental* and targets Godot 4.4. Two
issues had to be addressed for Godot 4.7 — both are marked with comments in
the code:

1. **Callback binding (patched in `YTGameWrapper.gd`).** Upstream assigned
   raw `Callable`s via `godot_callbacks.set("onX", …)`. On Godot 4.7,
   `JavaScriptObject` forwards `.set(...)` as a *JS method call* (`set` is
   not a function on the plain `GodotYTCallbacks` object → a console
   `TypeError` on every boot), and a raw `Callable` is not callable from JS
   in any case. The patch binds through `JavaScriptBridge.create_callback`
   (the documented bridge API) with argument-unpacking shims, keeping
   references alive so callbacks aren't garbage collected. Everything else
   in the file is upstream-verbatim.
2. **Save payload escaping (worked around in `platform.gd`).** Upstream's
   `save_data()` interpolates the string into a single-quoted JS `eval`
   without escaping (the file itself carries a comment admitting this).
   Rather than modify the function, `Platform` base64-wraps every payload
   (`b64:<base64>`), which is eval-safe by construction. `load_data()`'s
   missing rejection handler (a failed cloud load never fires any signal)
   is guarded by a 6-second timeout that falls back to a fresh game.

## Known certification caveat: engine wasm size

Playables' stability requirements state an initial bundle **must** be
< 30 MiB and any individual file < 30 MiB. Godot 4.7.1's single-threaded
web export template is **39.5 MB raw** (`index.wasm`) — before transfer
compression (≈ 10 MB gzip / ≈ 8 MB brotli). This is a property of the
stock engine template, not of this project (the game's own data, `index.pck`,
is ~180 KB); Google's own Godot Playables sample ships the same-sized
engine. Options if certification pushes back:

- serve with brotli/gzip (the Hetzner nginx config in docs/DEPLOYMENT.md
  does this) and request a waiver, referencing the official Godot sample;
- build a size-optimized custom export template (disable unused modules —
  3D, physics, navigation, csg, gridmap, … — realistic reduction to roughly
  half);
- wait for engine-side wasm slimming.

We deliberately ship the **official stable template** (spec: "strictly use
latest stable versions") and document the trade-off here.

## Not implemented (and why)

- **Interstitial ads** (`request_interstitial_ad`) — supported by the
  wrapper; the endless-runner design has no natural break yet.
- **`sendScore`** — no scalar score exists in the design.
- **`getLanguage`** — not exposed by the official wrapper; adding it would
  mean extending `YTGameSDK.js`, which we keep upstream-verbatim.
