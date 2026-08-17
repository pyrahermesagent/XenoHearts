# Deployment

## Pipeline overview

`.github/workflows/deploy.yml` runs on every push to `main` (and on PRs,
minus the deploy):

1. **test** — installs Godot 4.7.1 headless + export templates (cached),
   imports the project, runs the unit test suite
   (`tests/run_tests.gd` — exit code gates the pipeline).
2. **build** — exports the web build via `tools/export_web.sh` (which also
   copies `YTGameSDK.js` next to `index.html`), then boots the real exported
   build in headless Chromium (`tools/browser_test.mjs`): zero console
   errors, input smoke, save persistence across reload. The FPS bar is
   disabled in CI (`--min-fps 0`) because GitHub runners have no GPU —
   SwiftShader numbers are meaningless; the 60 fps requirement is enforced
   when running the harness on real hardware. The build is kept as a CI
   artifact for 14 days.
3. **deploy** — only on `main`, `environment: production`: rsyncs
   `build/web/` to the Hetzner server over SSH.

## Required repository secrets

| Secret | Example | Meaning |
|---|---|---|
| `HETZNER_HOST` | `203.0.113.10` or `game.example.com` | Server address |
| `HETZNER_USER` | `deploy` | SSH user owning the web root |
| `HETZNER_SSH_KEY` | contents of an OpenSSH **private** key | Key authorized for that user |
| `HETZNER_PATH` | `/var/www/xenoheart` | Directory rsync deploys into |

Generate a dedicated deploy key and authorize it on the server:

```bash
ssh-keygen -t ed25519 -f deploy_key -N "" -C "xenoheart-deploy"
ssh-copy-id -i deploy_key.pub deploy@<host>       # or append to authorized_keys
# paste deploy_key (the private file) into the HETZNER_SSH_KEY secret
```

## Hetzner server setup (one-time)

Any static file server works; the only hard requirements are the
`application/wasm` MIME type and (strongly recommended) compression, since
the engine wasm is ~39.5 MB raw.

### nginx

```nginx
server {
    listen 80;
    listen [::]:80;
    server_name game.example.com;
    root /var/www/xenoheart;
    index index.html;

    types {
        application/wasm wasm;
    }

    # Compress the big engine binary (brotli_static if the module exists;
    # otherwise gzip on the fly is fine).
    gzip on;
    gzip_types application/wasm application/javascript text/html application/octet-stream;
    gzip_min_length 1024;

    location / {
        try_files $uri $uri/ =404;
        # Content-hash-free filenames: keep caching modest.
        add_header Cache-Control "public, max-age=3600";
    }
}
```

Then TLS via `certbot --nginx` as usual.

Notes:

- **No COOP/COEP headers are needed** — the export is single-threaded
  (`variant/thread_support=false`), precisely so it runs inside YouTube's
  embed and plain static hosting without cross-origin isolation.
- Optionally pre-compress once per deploy for zero-CPU serving:
  `brotli -q 11 index.wasm` + `brotli_static on;`.
- The deploy uses `rsync --delete`: the web root mirrors `build/web/`
  exactly. Don't keep other files there.

## GitHub Pages (secondary target)

`.github/workflows/gh-pages.yml` publishes the same build to GitHub Pages on
every push to `main` (and via *Run workflow*). It is independent of the
Hetzner pipeline and needs no secrets — only a one-time repo setting:

**Settings → Pages → Build and deployment → Source: GitHub Actions.**

The site then lives at `https://<user>.github.io/<repo>/`. It runs the unit
tests and the export, uploads `build/web/` as the Pages artifact, and deploys
it with `actions/deploy-pages`. The Playwright browser smoke test is
deliberately *not* repeated here — `deploy.yml` already runs it on the same
commit, and it is the slowest step in CI.

Why this works on Pages despite the usual Godot-on-web caveats:

- The Web preset has `variant/thread_support=false`, so the build needs no
  `SharedArrayBuffer` and therefore no `Cross-Origin-Opener-Policy` /
  `Cross-Origin-Embedder-Policy` headers — which Pages cannot set. A threaded
  export would **not** work there without the service-worker header shim.
- The exported `index.html` references `index.js` / `index.wasm` / `index.pck`
  / `YTGameSDK.js` relatively, so serving from the `/<repo>/` subpath is fine.
- `.nojekyll` is written into the artifact so Pages serves the files verbatim.
- Pages serves `.wasm` with the correct MIME type and gzips responses; the
  ~39.5 MB wasm is well under the 100 MB per-file / 1 GB per-site limits, but
  first load is heavier than the brotli-precompressed Hetzner deploy.

Note the YouTube Playables wrapper loads `https://www.youtube.com/game_api/v1`;
outside the YouTube iframe `in_playables_env()` is false, so saves go to
localStorage (`src/platform/platform.gd`) and the Pages build plays as a
normal web build.

## Manual deploy (from any machine with Godot + the templates)

```bash
tools/export_web.sh
rsync -az --delete build/web/ deploy@<host>:/var/www/xenoheart/
```

## Local serving for a quick look

```bash
tools/export_web.sh
python3 -m http.server -d build/web 8000     # http://localhost:8000
```

(For scripted verification prefer `node tools/browser_test.mjs build/web`,
which serves with correct MIME types and runs the assertions.)
