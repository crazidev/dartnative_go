/// Static assets emitted by `dngo build preview`.
///
/// Kept as Dart string constants (instead of files under `tool/`) so the
/// command works from an installed/AOT-compiled `dngo` binary that has no
/// checkout next to it.
library;

/// Landing page for a built preview bundle.
///
/// Placeholders: `{{APP_NAME}}`, `{{APP_VERSION}}`, `{{BUILD_TIME}}`.
const String kPreviewIndexHtml = r'''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{{APP_NAME}} — DartNative Go preview</title>
  <style>
    :root { color-scheme: light dark; }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      min-height: 100vh;
      display: grid;
      place-items: center;
      font-family: ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif;
      background: Canvas;
      color: CanvasText;
    }
    main { width: min(680px, calc(100vw - 48px)); }
    .tag {
      display: inline-block;
      font-size: 11px;
      letter-spacing: .18em;
      text-transform: uppercase;
      opacity: .55;
      margin-bottom: 18px;
    }
    h1 { font-size: clamp(32px, 6vw, 56px); line-height: .95; margin: 0 0 12px; letter-spacing: -.04em; }
    p { line-height: 1.55; opacity: .72; margin: 0 0 28px; }
    .panel { border: 1px solid color-mix(in srgb, CanvasText 18%, transparent); padding: 20px; }
    .url {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 13px;
      word-break: break-all;
      padding: 12px;
      margin-bottom: 16px;
      border: 1px dashed color-mix(in srgb, CanvasText 25%, transparent);
      opacity: .8;
    }
    .row { display: flex; flex-wrap: wrap; gap: 10px; }
    a.button, button {
      appearance: none;
      border: 1px solid CanvasText;
      background: CanvasText;
      color: Canvas;
      font: inherit;
      font-size: 14px;
      padding: 10px 16px;
      text-decoration: none;
      cursor: pointer;
    }
    button.secondary, a.secondary { background: transparent; color: CanvasText; }
    footer { margin-top: 22px; font-size: 12px; opacity: .5; }
  </style>
</head>
<body data-app-name="{{APP_NAME}}">
  <main>
    <div class="tag">DartNative Go · static preview</div>
    <h1>{{APP_NAME}}</h1>
    <p>
      This bundle is ready to serve to the DartNative Go app. Open the link
      below on a device with DartNative Go installed, or copy the address and
      paste it into the app.
    </p>
    <div class="panel">
      <div class="url" id="url">Resolving this preview’s address…</div>
      <div class="row">
        <a class="button" id="open-link" href="#">Open in DartNative Go</a>
        <button class="secondary" id="copy-link" type="button">Copy link</button>
        <a class="secondary button" href="manifest.json">Manifest</a>
        <a class="secondary button" href="logs?pin=2468">Device logs</a>
      </div>
    </div>
    <footer>Built {{BUILD_TIME}}{{APP_VERSION_SUFFIX}}</footer>
  </main>
  <script>
    (() => {
      const cleanPath = location.pathname.replace(/index\.html$/, '').replace(/\/$/, '');
      const base = location.origin + cleanPath;
      const deepLink = 'dartnativego://open?url=' + encodeURIComponent(base);
      const link = document.getElementById('open-link');
      const url = document.getElementById('url');
      const copy = document.getElementById('copy-link');
      link.href = deepLink;
      url.textContent = base;
      copy.addEventListener('click', async () => {
        try {
          await navigator.clipboard.writeText(deepLink);
          copy.textContent = 'Copied';
          setTimeout(() => { copy.textContent = 'Copy link'; }, 1600);
        } catch (_) {
          url.textContent = deepLink;
        }
      });
    })();
  </script>
</body>
</html>
''';

/// Zero-dependency Node server for a built preview directory.
///
/// Serves the bundle exactly like the hosted static build, but rewrites
/// `manifest.json` URLs to the request origin so devices can load the preview
/// from `localhost`, a LAN IP, or a tunnel without rebuilding.
const String kPreviewServerMjs = r'''#!/usr/bin/env node
// Static preview server for `dngo build preview` (+ device log API).
import { createServer } from 'node:http';
import { existsSync, readFileSync, statSync } from 'node:fs';
import { createReadStream } from 'node:fs';
import { extname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createLogsStore, handleLogsRequest } from './logs-store.mjs';

const root = resolve(fileURLToPath(new URL('.', import.meta.url)));
const port = Number(process.env.PORT || 4173);
const host = process.env.HOST || '0.0.0.0';
const logs = createLogsStore({ root: join(root, '.dngo-logs') });

const types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.ast': 'application/octet-stream',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
  '.ogg': 'audio/ogg',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
  '.txt': 'text/plain; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.pdf': 'application/pdf',
};

function origin(req) {
  const proto = req.headers['x-forwarded-proto'] || (req.socket.encrypted ? 'https' : 'http');
  const host = req.headers.host || `localhost:${port}`;
  return `${proto}://${host}`;
}

function abs(value, base) {
  if (typeof value !== 'string' || value.length === 0) return value;
  if (/^[a-z][a-z0-9+.-]*:/i.test(value)) return value;
  return new URL(value, base + '/').toString();
}

function manifestFor(req) {
  const raw = JSON.parse(readFileSync(join(root, 'manifest.json'), 'utf8'));
  const base = origin(req);
  raw.serverUrl = base;
  for (const key of ['astUrl', 'splashUrl', 'iconUrl', 'serverComponentsUrl']) {
    if (raw[key]) raw[key] = abs(raw[key], base);
  }
  for (const list of ['iconFonts', 'fonts']) {
    for (const entry of raw[list] || []) {
      if (entry && entry.url) entry.url = abs(entry.url, base);
    }
  }
  for (const entry of Object.values(raw.serverComponents || {})) {
    if (entry && entry.url) entry.url = abs(entry.url, base);
  }
  return JSON.stringify(raw);
}

function sendJson(req, res, body) {
  const payload = Buffer.from(body);
  res.writeHead(200, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': payload.length,
    'cache-control': 'no-cache, no-store, must-revalidate',
    'access-control-allow-origin': '*',
  });
  res.end(req.method === 'HEAD' ? undefined : payload);
}

const IMMUTABLE_MAX_AGE = 31536000;

function isAstArtifact(pathname) {
  const lower = pathname.toLowerCase();
  return (
    lower.endsWith('.ast') ||
    lower.endsWith('.ast.patch') ||
    lower.endsWith('/manifest.json') ||
    lower.endsWith('/assets.json') ||
    lower.endsWith('client-module-index.json')
  );
}

function isCacheableAsset(pathname) {
  const lower = pathname.toLowerCase();
  return lower.startsWith('/assets/') || lower.startsWith('/fonts/');
}

function sendUncached(req, res, file) {
  const body = readFileSync(file);
  res.writeHead(200, {
    'content-type': types[extname(file).toLowerCase()] || 'application/octet-stream',
    'content-length': body.length,
    'cache-control': 'no-cache, no-store, must-revalidate',
    pragma: 'no-cache',
    expires: '0',
    'access-control-allow-origin': '*',
  });
  res.end(req.method === 'HEAD' ? undefined : body);
}

function resolveRequestPath(pathname) {
  let clean = decodeURIComponent(pathname);
  if (clean.includes('..')) return null;
  clean = clean.replace(/^\/+/, '');
  let file = resolve(join(root, clean));
  if (file !== root && !file.startsWith(root + sep)) return null;
  if (!existsSync(file) && clean.startsWith('server-components/')) {
    file = resolve(join(root, clean.replace('server-components/', 'server_components/')));
  }
  return file;
}

function sendFile(req, res, file, { immutable = false, revalidate = false } = {}) {
  const stat = statSync(file);
  if (stat.isDirectory()) {
    file = join(file, 'index.html');
    if (!existsSync(file)) return sendNotFound(res);
    return sendFile(req, res, file, { immutable, revalidate });
  }
  const etag = `"${stat.mtimeMs.toString(16)}-${stat.size.toString(16)}"`;
  if (revalidate && req.headers['if-none-match'] === etag) {
    res.writeHead(304, { etag, 'access-control-allow-origin': '*', 'cache-control': 'public, no-cache' });
    return res.end();
  }
  res.writeHead(200, {
    'content-type': types[extname(file).toLowerCase()] || 'application/octet-stream',
    'content-length': stat.size,
    etag,
    'cache-control': immutable
      ? `public, max-age=${IMMUTABLE_MAX_AGE}, immutable`
      : 'public, no-cache',
    'access-control-allow-origin': '*',
    'access-control-expose-headers': 'ETag',
  });
  if (req.method === 'HEAD') return res.end();
  createReadStream(file).pipe(res);
}

function sendNotFound(res) {
  res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8', 'access-control-allow-origin': '*' });
  res.end('404 Not Found');
}

createServer(async (req, res) => {
  try {
    const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
    const pathname = url.pathname;
    if (pathname === '/health') return sendJson(req, res, JSON.stringify({ status: 'ok' }));
    if (await handleLogsRequest(req, res, logs, { url })) return;
    if (pathname === '/manifest.json') return sendJson(req, res, manifestFor(req));
    if (pathname === '/' || pathname === '/index.html') {
      return sendUncached(req, res, join(root, 'index.html'));
    }
    if (pathname === '/logs' || pathname === '/logs/') {
      const logsIndex = join(root, 'logs', 'index.html');
      if (existsSync(logsIndex)) return sendUncached(req, res, logsIndex);
    }
    const file = resolveRequestPath(pathname);
    if (file && existsSync(file)) {
      const asset = isCacheableAsset(pathname);
      if (!asset && isAstArtifact(pathname)) return sendUncached(req, res, file);
      const versioned = url.searchParams.get('v');
      return sendFile(req, res, file, {
        immutable: asset && Boolean(versioned),
        revalidate: asset && !versioned,
      });
    }
    sendNotFound(res);
  } catch (error) {
    res.writeHead(500, { 'content-type': 'text/plain; charset=utf-8' });
    res.end(`500 ${error}`);
  }
}).listen(port, host, () => {
  console.log(`DartNative Go preview: http://localhost:${port}`);
  console.log(`Logs UI: http://localhost:${port}/logs?pin=${logs.pin}`);
  console.log(`Serving ${root}`);
});
''';

/// Vercel serverless entry for `/api/logs` (written next to the static bundle
/// when the host expects an `api/` directory beside `dist/`).
const String kPreviewLogsApiJs = r'''// Vercel serverless endpoint: POST/GET/DELETE /api/logs
import { createLogsStore, handleLogsRequest } from '../logs-store.mjs';

const store = createLogsStore();

export default async function handler(req, res) {
  const host = req.headers.host || 'localhost';
  const proto = req.headers['x-forwarded-proto'] || 'https';
  const url = new URL(req.url || '/api/logs', `${proto}://${host}`);
  if (!url.pathname.endsWith('/api/logs')) {
    url.pathname = '/api/logs';
  }
  await handleLogsRequest(req, res, store, { url });
}
''';

/// Instructions copied next to the bundle.
///
/// Placeholders: `{{APP_NAME}}`, `{{OUTPUT_DIR}}`.
const String kPreviewReadme = r'''# {{APP_NAME}} — DartNative Go web preview

This directory was produced by `dngo build preview`. It is self-contained: the
compiled AST bundle, project assets, fonts, and a static manifest live here.

## Run locally

```sh
node server.mjs
# or
dngo build preview --serve
```

Then open the printed `dartnativego://` deep link on a device with the
DartNative Go app installed, or paste the printed `http://…` address into the
app.

## Deploy to Vercel / Netlify

The directory is a static site plus optional `/api/logs` for device log capture.

```sh
# Vercel
vercel deploy --prod

# Netlify
netlify deploy --dir=. --prod
```

If the site is not deployed at the domain root, pass the public address when
building so manifest URLs are absolute:

```sh
dngo build preview --base-url=https://preview.example.com/my-app
```

When the bundle is served by `server.mjs` or `dngo build preview --serve`, the
manifest is rebased to the request origin automatically, so the same directory
works on localhost, a LAN IP, or a tunnel.

## Device logs

Static hosts have no WebSocket, so the DartNative Go app POSTs logs to
`/api/logs`. Open `/logs?pin=2468` (override with `DNGO_LOGS_PIN`) to view,
copy, export, or clear them. Agents can poll the same API:

```sh
curl -sS 'https://your-preview.vercel.app/api/logs?pin=2468'
```

## Files

| File | Purpose |
| :--- | :--- |
| `manifest.json` | Project metadata and bundle URLs consumed by the app. |
| `guest.ast` | Pre-compiled AST bundle (ZIP). |
| `assets/` | Guest `assets/` directory, plus the app icon/splash. |
| `fonts/` | Icon/custom font files fetched on demand. |
| `server-components/` | Optional `@ServerComponent` delta bundles. |
| `index.html` | This landing page and deep-link helper. |
| `logs/index.html` | PIN-gated device log viewer. |
| `logs-store.mjs` | Shared JSONL store + `/api/logs` handler. |
| `server.mjs` | Static server + log API. |
| `vercel.json`, `netlify.toml` | Static-hosting hints (no build step). |
''';
