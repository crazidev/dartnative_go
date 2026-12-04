# Static web preview

`dngo build preview` turns a guest project into a self-contained directory that a
device can load through the normal DartNative Go protocol — without running
`dngo start` on the workstation.

## Why not Next.js?

The expensive part of bundling is not HTTP: it is the Dart analyzer and
`tom_ast_generator`, which produce `guest.ast`. Those run in Dart. Next.js /
Vercel / Netlify serverless functions cannot run a Dart toolchain without
shipping a Linux Dart binary or a custom runtime.

The preview itself is also native: the device fetches `manifest.json`,
`guest.ast`, and assets over HTTP. It does not need React, server rendering,
or API routes. So the smallest useful server is a static directory plus a
tiny origin-rebasing manifest handler.

## Build

```sh
dngo build preview
# → build/preview/
```

The command:

1. Compiles `.dart_tool/bundles/guest.ast` with the same builder the dev
   server uses.
2. Copies `assets/` and the detected app icon/splash.
3. Copies on-demand icon/custom font files to `fonts/`.
4. Copies `@ServerComponent` delta bundles when present.
5. Writes `manifest.json`, `index.html`, `server.mjs`, `package.json`, and a
   README.
6. Writes a `.dngo-preview` marker so later clean builds only delete their own
   output.

## Run

```sh
node build/preview/server.mjs
# or
dngo build preview --serve
```

Both print a `dartnativego://open?url=…` deep link. The server rewrites
`manifest.json` URLs to the request origin, so localhost, a LAN IP, and a
tunnel all work without rebuilding.

## Deploy

The output is a plain static site:

```sh
cd build/preview
vercel deploy --prod
# or
netlify deploy --dir=. --prod
```

For a fixed subpath, bake the public address in:

```sh
dngo build preview --base-url=https://preview.example.com/my-app
```

Relative manifest URLs are understood by the device (`BundleLoader` resolves
them against the server URL), so a static host that never runs server code
still works.

### Publish the example app on Vercel

Vercel cannot run the Dart build: `guest.ast` needs the Dart analyzer, and the
DartNative packages are not on pub.dev (`https://dartpub.dev/api/packages/dartnative`
returns 404), so dependency resolution fails in Vercel's build image.

The example app therefore ships its compiled bundle at `example/preview/`, and
Vercel only assembles and serves it.

**Vercel project settings** (the same values live in `example/vercel.json`).
`vercel.json` deliberately omits `framework`: its schema only accepts known
framework ids, and a static site needs none — pick **Other** in the dashboard.

| Setting | Value |
| :--- | :--- |
| Framework Preset | Other (dashboard only — not set in `vercel.json`) |
| Root Directory | `example` |
| Install Command | `npm install --no-audit --no-fund` |
| Build Command | `node scripts/build-preview.mjs` |
| Output Directory | `dist` |

`example/scripts/build-preview.mjs`:

1. optionally rebuilds the bundle when `REBUILD=1` and the DartNative CLI is
   available;
2. validates `manifest.json` and `guest.ast` exist and that every asset
   matches its `assetHashes` entry (a corrupt or unlisted file fails the
   build);
3. copies `preview/` to `dist/`;
4. rebases manifest URLs when `PUBLIC_BASE_URL` is set (relative otherwise).

Refresh the committed bundle after changing the app:

```sh
dngo build preview --project=example --output=example/preview
cd example && node scripts/build-preview.mjs
```

Or deploy from a machine with the CLI and a Vercel login:

```sh
tool/vercel/deploy_preview.sh            # dist + deploy
tool/vercel/deploy_preview.sh --refresh  # rebuild bundle first
tool/vercel/deploy_preview.sh --temporary  # unauthenticated deploy to claim
ASSEMBLE_ONLY=1 tool/vercel/deploy_preview.sh  # inspect dist only
```

`example/vercel.json` mirrors the cache policy of `server.mjs` on Vercel's CDN:

| Path | Cache-Control |
| :--- | :--- |
| `/guest.ast`, `/guest.ast.patch`, `/manifest.json`, `/assets.json`, `/client-module-index.json`, `/server-components/*` | `no-store, must-revalidate` |
| `/assets/*`, `/fonts/*` (with `?v=`) | `public, max-age=31536000, immutable` |
| `/assets/*`, `/fonts/*` (no version) | `public, no-cache` |

The AST is never cached anywhere in the chain, so a redeploy is picked up on
the next launch.

### Device logs on Vercel

Static previews have no WebSocket, so device `print` / `DartGoLogger` output
never reaches a CLI. The host instead POSTs batches to `/api/logs`, which
appends JSONL under `.dngo-logs/` locally (or `/tmp` on Vercel serverless).

| Surface | URL |
| :--- | :--- |
| Viewer | `/logs?pin=2468` |
| API (agents) | `GET/DELETE /api/logs?pin=2468` · `POST /api/logs` |
| Header | `X-Dngo-Logs-Pin: 2468` |

Override the PIN with `DNGO_LOGS_PIN` (exactly four digits). The viewer
supports copy, export (`.txt`), and clear. Ingest POSTs do not require the
PIN so the device can ship logs without embedding secrets in the AST bundle.

The example app wires this through `example/api/logs.js` (Vercel) and
`example/preview/server.mjs` (local). Open the landing page’s **Device logs**
link or:

```sh
curl -sS 'https://my-preview.vercel.app/api/logs?pin=2468' | jq .
```

### Verify a deployment

```sh
tool/vercel/verify_preview.sh https://my-preview.vercel.app
```

It checks `/manifest.json` is JSON, `/guest.ast` starts with the ZIP magic
`50 4b 03 04`, and the icon resolves, then prints the `dartnativego://` link.

If the app reports `Invalid bundle bytes: Invalid GZip Signature`, the device
received something that is not a bundle. The client now logs the actual
payload instead of failing opaquely:

```
[AST] ! [BundleLoader] /guest.ast is not a bundle (content-type: text/html,
64 bytes). AST bundle response is an HTML page ... check Vercel Deployment
Protection ...
```

The usual cause is **Vercel Deployment Protection**: preview URLs answer every
request with an HTML login page and `200 OK`. Use the production domain
(`https://<project>.vercel.app`) or disable
*Settings → Deployment Protection → Vercel Authentication*.

## Asset cache

`dngo build preview` content-addresses every asset:

- `manifest.json` carries `assetHashes` (`path → sha256[:16]`) and
  `assetEtags` with the same value for older clients.
- The device appends `?v=<hash>` to asset and font requests.
- A versioned request is served with
  `Cache-Control: public, max-age=31536000, immutable` — the URL changes when
  the bytes change, so it is safe to cache forever.
- An unversioned request is served with `Cache-Control: public, no-cache` and
  a strong `ETag`, so an old client still revalidates (`304`).
- Lottie `.json` assets under `assets/` are treated as assets, not metadata.

On the device, `AppCache` + `AssetCacheController` layer on top of that:

- a cached copy is reused only when its stored content hash matches;
- a changed hash forces a fresh download (the stale `ETag` is **not** sent);
- a missing hash (dev server) revalidates with `If-None-Match` and keeps the
  file on `304`;
- every write stores a SHA-256 checksum; a corrupt file is detected and
  re-downloaded;
- concurrent requests for the same path share one in-flight download;
- the cache is trimmed to a 256 MB LRU budget.

### ASTs are never cached

`guest.ast` is always `Cache-Control: no-store` with no ETag. The device also
no longer persists AST bytes in `AppCache` — a cached bundle could shadow a
rebuild. Only sources/fonts/assets are cached for offline use.

## Notes

- `manifest.json` advertises only the AST payload (`depMode: false`); source
  mode is a development convenience and is not included in the static bundle.
- Hot reload / WebSocket is not part of a static deployment. Rebuild and
  redeploy, or use `dngo start` for the live development loop.
- `.dngo-preview` is a marker file, not runtime data; static hosts may ignore it.
