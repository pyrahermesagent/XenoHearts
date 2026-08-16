# Art pipeline

All **in-game** art is code-drawn vector work (`src/view/art.gd`) — no image
assets. This directory holds the one raster asset (the boot splash / README
hero image) and the source that generated it.

`splash.png` was generated locally on the DGX Spark with **FLUX.2 Klein 4B**
through ComfyUI, driven by the `comfy` CLI:

- `fragments/flux2_klein_t2i.json` — a reusable text-to-image fragment for
  FLUX.2 Klein (wiring derived from the official Comfy Klein template:
  UNETLoader → CFGGuider(cfg=1, ConditioningZeroOut negative) →
  SamplerCustomAdvanced with Flux2Scheduler sigmas → VAEDecode).
- `splash.yaml` — the blueprint: three 1280×720 candidate compositions
  (fixed seeds, 8 steps) rendered as one fan-out job; the strongest was
  quantized to 256 colors (flat cel art compresses losslessly) and committed.

To regenerate: create a comfy project, copy these files into its
`fragments/` and `blueprints/`, then:

```bash
comfy workflow compose blueprints/splash.yaml
comfy run --workflow blueprints/splash.compiled.json --wait | comfy download
```
