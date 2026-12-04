/// Logs page + JSONL store emitted by `dngo build preview`.
///
/// Kept next to [preview_bundle_templates.dart] so the CLI can ship the
/// `/logs` UI and shared store without reading files from the checkout.
library;

/// Default device-log PIN (override with `DNGO_LOGS_PIN`).
const String kPreviewLogsDefaultPin = '2468';

/// Shared Node store + `/api/logs` handler (`logs-store.mjs`).
const String kPreviewLogsStoreMjs = r'''// Shared device-log store for local `server.mjs` and Vercel `/api/logs`.
// Appends JSONL under `.dngo-logs/device-logs.jsonl` (or `/tmp` on serverless).

import {
  appendFileSync,
  existsSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
} from 'node:fs';
import { dirname, join } from 'node:path';
import { tmpdir } from 'node:os';

export const DEFAULT_LOGS_PIN = '2468';
export const MAX_LOG_ENTRIES = 5000;

function normalizePin(value) {
  const raw = String(value ?? '').trim();
  return /^\d{4}$/.test(raw) ? raw : DEFAULT_LOGS_PIN;
}

function defaultRoot() {
  if (process.env.DNGO_LOGS_DIR) return process.env.DNGO_LOGS_DIR;
  // Vercel serverless filesystem is read-only except /tmp.
  if (process.env.VERCEL || process.env.AWS_LAMBDA_FUNCTION_NAME) {
    return join(tmpdir(), 'dngo-logs');
  }
  return join(process.cwd(), '.dngo-logs');
}

export function createLogsStore(options = {}) {
  const root = options.root || defaultRoot();
  const file = join(root, 'device-logs.jsonl');
  const pin = normalizePin(options.pin ?? process.env.DNGO_LOGS_PIN);
  const maxEntries = options.maxEntries || MAX_LOG_ENTRIES;
  let entries = null;
  let nextId = 1;

  function ensureLoaded() {
    if (entries) return;
    entries = [];
    if (!existsSync(file)) return;
    try {
      const text = readFileSync(file, 'utf8');
      for (const line of text.split('\n')) {
        const trimmed = line.trim();
        if (!trimmed) continue;
        const row = JSON.parse(trimmed);
        if (!row || typeof row !== 'object') continue;
        const entry = {
          id: Number(row.id) || nextId,
          level: String(row.level || 'INFO'),
          message: String(row.message || ''),
          timestamp: Number(row.timestamp) || Date.now(),
        };
        if (!entry.message) continue;
        entries.push(entry);
        if (entry.id >= nextId) nextId = entry.id + 1;
      }
      trim();
    } catch {
      entries = [];
    }
  }

  function trim() {
    if (entries.length <= maxEntries) return;
    entries = entries.slice(entries.length - maxEntries);
  }

  function rewrite() {
    mkdirSync(dirname(file), { recursive: true });
    const body = entries.map((e) => JSON.stringify(e)).join('\n');
    writeFileSync(file, body ? `${body}\n` : '', 'utf8');
  }

  return {
    pin,
    checkPin(candidate) {
      return String(candidate ?? '').trim() === pin;
    },
    append(incoming) {
      ensureLoaded();
      const accepted = [];
      for (const raw of incoming) {
        const message = String(raw.message || raw.msg || '').trimEnd();
        if (!message) continue;
        const entry = {
          id: nextId++,
          level: String(raw.level || 'INFO'),
          message,
          timestamp: Number(raw.timestamp) || Date.now(),
        };
        entries.push(entry);
        accepted.push(entry);
      }
      trim();
      if (accepted.length) {
        mkdirSync(dirname(file), { recursive: true });
        appendFileSync(
          file,
          `${accepted.map((e) => JSON.stringify(e)).join('\n')}\n`,
          'utf8',
        );
        if (entries.length >= maxEntries) rewrite();
      }
      return accepted;
    },
    list(sinceId) {
      ensureLoaded();
      if (sinceId == null || Number.isNaN(Number(sinceId))) return [...entries];
      const floor = Number(sinceId);
      return entries.filter((e) => e.id > floor);
    },
    clear() {
      ensureLoaded();
      entries = [];
      mkdirSync(dirname(file), { recursive: true });
      writeFileSync(file, '', 'utf8');
    },
  };
}

export function parseLogPayload(decoded) {
  const now = Date.now();
  const toEntry = (item) => {
    if (!item || typeof item !== 'object') return null;
    const message = String(item.message || item.msg || '');
    if (!message) return null;
    return {
      level: String(item.level || 'INFO'),
      message,
      timestamp: Number(item.timestamp) || now,
    };
  };

  if (Array.isArray(decoded)) {
    return decoded.map(toEntry).filter(Boolean);
  }
  if (!decoded || typeof decoded !== 'object') return [];
  if (Array.isArray(decoded.entries)) {
    return decoded.entries.map(toEntry).filter(Boolean);
  }
  const single = toEntry(decoded);
  return single ? [single] : [];
}

export function readPin(req, url) {
  const header = req.headers['x-dngo-logs-pin'];
  if (typeof header === 'string' && header.trim()) return header.trim();
  if (Array.isArray(header) && header[0]) return String(header[0]).trim();
  const query = url.searchParams.get('pin');
  return query && query.trim() ? query.trim() : null;
}

function send(res, status, body, headers = {}) {
  const payload =
    typeof body === 'string' || Buffer.isBuffer(body)
      ? body
      : JSON.stringify(body);
  const out = Buffer.isBuffer(payload) ? payload : Buffer.from(payload);
  res.writeHead(status, {
    'access-control-allow-origin': '*',
    'cache-control': 'no-store',
    ...headers,
    'content-length': out.length,
  });
  res.end(out);
}

async function readBody(req) {
  // Vercel/Express-style handlers may already expose a parsed body.
  if (typeof req.body === 'string') return req.body;
  if (req.body && typeof req.body === 'object') {
    return JSON.stringify(req.body);
  }
  if (typeof req.text === 'function') {
    return await req.text();
  }
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  return Buffer.concat(chunks).toString('utf8');
}

/**
 * Node http / Vercel-compatible handler for `/api/logs`.
 * Returns true when the request was handled.
 */
export async function handleLogsRequest(req, res, store, { url } = {}) {
  const resolved =
    url ||
    new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  const path = resolved.pathname.replace(/\/+$/, '') || '/';
  if (path !== '/api/logs') return false;

  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'access-control-allow-origin': '*',
      'access-control-allow-methods': 'GET, POST, DELETE, OPTIONS',
      'access-control-allow-headers': 'Content-Type, X-Dngo-Logs-Pin',
      'access-control-max-age': '86400',
    });
    res.end();
    return true;
  }

  if (req.method === 'POST') {
    let decoded = {};
    try {
      const raw = await readBody(req);
      decoded = raw ? JSON.parse(raw) : {};
    } catch (error) {
      send(res, 400, `Invalid JSON: ${error}`, {
        'content-type': 'text/plain; charset=utf-8',
      });
      return true;
    }
    const accepted = store.append(parseLogPayload(decoded));
    send(
      res,
      200,
      { ok: true, accepted: accepted.length, entries: accepted },
      { 'content-type': 'application/json; charset=utf-8' },
    );
    return true;
  }

  if (!store.checkPin(readPin(req, resolved))) {
    send(res, 401, 'Invalid or missing PIN', {
      'content-type': 'text/plain; charset=utf-8',
    });
    return true;
  }

  if (req.method === 'DELETE') {
    store.clear();
    send(
      res,
      200,
      { ok: true, cleared: true },
      { 'content-type': 'application/json; charset=utf-8' },
    );
    return true;
  }

  if (req.method === 'GET' || req.method === 'HEAD') {
    const since = resolved.searchParams.get('since');
    const entries = store.list(since == null ? null : Number(since));
    const format = (resolved.searchParams.get('format') || 'json').toLowerCase();
    if (format === 'txt' || format === 'text') {
      const text = entries
        .map((e) => {
          const time = new Date(e.timestamp).toISOString();
          return `[${time}] [${e.level}] ${e.message}`;
        })
        .join('\n');
      const body = text ? `${text}\n` : '';
      send(res, 200, req.method === 'HEAD' ? '' : body, {
        'content-type': 'text/plain; charset=utf-8',
        'content-disposition': 'attachment; filename="dngo-device-logs.txt"',
      });
      return true;
    }
    send(
      res,
      200,
      { ok: true, count: entries.length, entries },
      { 'content-type': 'application/json; charset=utf-8' },
    );
    return true;
  }

  send(res, 405, 'Method not allowed', {
    'content-type': 'text/plain; charset=utf-8',
  });
  return true;
}
''';

/// Password-gated logs viewer (`logs/index.html`).
const String kPreviewLogsHtml = r'''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Device logs — DartNative Go preview</title>
  <link
    rel="stylesheet"
    href="https://cdn.jsdelivr.net/npm/@ui-sdk/web@0.1.0-beta.23/browser/web.css"
  />
  <script
    type="module"
    src="https://cdn.jsdelivr.net/npm/@ui-sdk/web@0.1.0-beta.23/browser/web.js"
  ></script>
  <style>
    :root {
      color-scheme: light dark;
      --bg: Canvas;
      --fg: CanvasText;
      --muted: color-mix(in srgb, CanvasText 55%, transparent);
      --line: color-mix(in srgb, CanvasText 18%, transparent);
      --panel: color-mix(in srgb, CanvasText 4%, Canvas);
      --danger: #c43c3c;
      --ok: #1f7a4d;
      --warn: #a15c00;
      --info: color-mix(in srgb, CanvasText 70%, transparent);
      --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
      --sans: ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      min-height: 100vh;
      font-family: var(--sans);
      background:
        radial-gradient(1200px 600px at 10% -10%, color-mix(in srgb, CanvasText 8%, transparent), transparent 60%),
        radial-gradient(900px 500px at 100% 0%, color-mix(in srgb, CanvasText 6%, transparent), transparent 55%),
        var(--bg);
      color: var(--fg);
    }
    .shell {
      width: min(1100px, calc(100vw - 32px));
      margin: 0 auto;
      padding: 28px 0 48px;
      display: grid;
      gap: 18px;
    }
    .tag {
      display: inline-block;
      font-size: 11px;
      letter-spacing: .18em;
      text-transform: uppercase;
      opacity: .55;
      margin-bottom: 10px;
    }
    h1 {
      font-size: clamp(28px, 5vw, 44px);
      line-height: .95;
      margin: 0 0 8px;
      letter-spacing: -.04em;
    }
    .lead { margin: 0; opacity: .72; line-height: 1.5; max-width: 60ch; }
    .panel {
      border: 1px solid var(--line);
      background: var(--panel);
      padding: 16px;
    }
    .toolbar {
      display: flex;
      flex-wrap: wrap;
      gap: 10px;
      align-items: end;
      justify-content: space-between;
    }
    .actions { display: flex; flex-wrap: wrap; gap: 8px; }
    ui-button { display: contents; }
    ui-field { display: grid; gap: 6px; min-width: min(220px, 100%); }
    ui-field-label { font-size: 12px; opacity: .7; }
    ui-input { display: block; }
    ui-input input,
    .pin-fallback {
      width: 100%;
      font: inherit;
      font-family: var(--mono);
      letter-spacing: .2em;
      padding: 10px 12px;
      border: 1px solid var(--line);
      background: Canvas;
      color: CanvasText;
    }
    button, .btn {
      appearance: none;
      border: 1px solid CanvasText;
      background: CanvasText;
      color: Canvas;
      font: inherit;
      font-size: 14px;
      padding: 10px 14px;
      cursor: pointer;
    }
    button.secondary, .btn.secondary {
      background: transparent;
      color: CanvasText;
    }
    button.danger {
      border-color: var(--danger);
      background: transparent;
      color: var(--danger);
    }
    .meta {
      display: flex;
      flex-wrap: wrap;
      gap: 12px 18px;
      font-size: 12px;
      opacity: .65;
      font-family: var(--mono);
    }
    .gate {
      width: min(420px, 100%);
      margin: 48px auto 0;
      display: grid;
      gap: 14px;
    }
    .gate .hint { font-size: 13px; opacity: .65; margin: 0; line-height: 1.45; }
    .error {
      color: var(--danger);
      font-size: 13px;
      margin: 0;
      min-height: 1.2em;
    }
    .log-view {
      border: 1px solid var(--line);
      background: color-mix(in srgb, Canvas 92%, CanvasText);
      min-height: 52vh;
      max-height: calc(100vh - 240px);
      overflow: auto;
      padding: 0;
    }
    .log-view pre {
      margin: 0;
      padding: 14px 16px;
      font-family: var(--mono);
      font-size: 12.5px;
      line-height: 1.45;
      white-space: pre-wrap;
      word-break: break-word;
    }
    .empty {
      padding: 28px 16px;
      opacity: .55;
      font-size: 14px;
    }
    .lvl-ERROR { color: var(--danger); }
    .lvl-WARN { color: var(--warn); }
    .lvl-INFO { color: var(--info); }
    .lvl-DEBUG, .lvl-BENCH { opacity: .75; }
    a.back {
      color: inherit;
      opacity: .65;
      font-size: 13px;
      text-decoration: none;
    }
    a.back:hover { opacity: 1; }
    footer { font-size: 12px; opacity: .5; }
    code { font-family: var(--mono); font-size: .92em; }
  </style>
</head>
<body>
  <div class="shell">
    <div>
      <a class="back" href="../">← Preview</a>
      <div class="tag">DartNative Go · device logs</div>
      <h1>Device logs</h1>
      <p class="lead">
        Static Vercel previews have no WebSocket, so the app posts logs here.
        Agents can poll <code>/api/logs?pin=XXXX</code> the same way.
      </p>
    </div>

    <section id="gate" class="panel gate" hidden>
      <form id="pin-form">
        <ui-field>
          <ui-field-label>4-digit PIN</ui-field-label>
          <ui-input>
            <input
              id="pin-input"
              name="pin"
              inputmode="numeric"
              pattern="\d{4}"
              maxlength="4"
              autocomplete="one-time-code"
              placeholder="••••"
              required
            />
          </ui-input>
          <ui-field-description>Default for local/demo hosts is 2468. Override with DNGO_LOGS_PIN.</ui-field-description>
          <ui-field-error match="valueMissing">Enter the 4-digit PIN.</ui-field-error>
          <ui-field-error match="patternMismatch">PIN must be exactly 4 digits.</ui-field-error>
        </ui-field>
        <div style="height:12px"></div>
        <ui-button>
          <button type="submit">Unlock logs</button>
        </ui-button>
      </form>
      <p class="error" id="gate-error"></p>
      <p class="hint">Tip: open <code>/logs?pin=2468</code> to skip this screen.</p>
    </section>

    <section id="viewer" hidden>
      <div class="panel toolbar">
        <div class="meta">
          <span id="status">Connecting…</span>
          <span id="count">0 lines</span>
        </div>
        <div class="actions">
          <ui-button id="btn-refresh">
            <button type="button" class="secondary">Refresh</button>
          </ui-button>
          <ui-button id="btn-copy">
            <button type="button" class="secondary">Copy</button>
          </ui-button>
          <ui-button id="btn-export">
            <button type="button" class="secondary">Export</button>
          </ui-button>
          <ui-button id="btn-clear">
            <button type="button" class="danger">Clear</button>
          </ui-button>
        </div>
      </div>
      <div class="log-view" id="log-view">
        <div class="empty" id="empty">No logs yet. Launch the preview on a device to stream output here.</div>
        <pre id="log-pre" hidden></pre>
      </div>
      <footer>
        Autorefreshes every 2s. Clear wipes the shared store for this deployment.
      </footer>
      <p class="error" id="viewer-error"></p>
    </section>
  </div>

  <script type="module">
    const params = new URLSearchParams(location.search);
    const gate = document.getElementById('gate');
    const viewer = document.getElementById('viewer');
    const pinInput = document.getElementById('pin-input');
    const gateError = document.getElementById('gate-error');
    const viewerError = document.getElementById('viewer-error');
    const statusEl = document.getElementById('status');
    const countEl = document.getElementById('count');
    const emptyEl = document.getElementById('empty');
    const preEl = document.getElementById('log-pre');

    let pin = (params.get('pin') || '').trim();
    let sinceId = 0;
    let entries = [];
    let timer = null;
    let stickToBottom = true;

    const logView = document.getElementById('log-view');
    logView.addEventListener('scroll', () => {
      const gap = logView.scrollHeight - logView.scrollTop - logView.clientHeight;
      stickToBottom = gap < 48;
    });

    function apiUrl(extra = {}) {
      const url = new URL('../api/logs', location.href);
      url.searchParams.set('pin', pin);
      for (const [k, v] of Object.entries(extra)) {
        if (v != null) url.searchParams.set(k, String(v));
      }
      return url;
    }

    function formatLine(entry) {
      const time = new Date(entry.timestamp).toISOString().replace('T', ' ').replace('Z', ' UTC');
      return { level: entry.level || 'INFO', text: `[${time}] [${entry.level}] ${entry.message}` };
    }

    function render() {
      countEl.textContent = `${entries.length} line${entries.length === 1 ? '' : 's'}`;
      if (!entries.length) {
        emptyEl.hidden = false;
        preEl.hidden = true;
        preEl.textContent = '';
        return;
      }
      emptyEl.hidden = true;
      preEl.hidden = false;
      preEl.replaceChildren(
        ...entries.map((entry) => {
          const line = formatLine(entry);
          const span = document.createElement('span');
          span.className = `lvl-${line.level}`;
          span.textContent = `${line.text}\n`;
          return span;
        }),
      );
      if (stickToBottom) logView.scrollTop = logView.scrollHeight;
    }

    function plainText() {
      return entries.map((e) => formatLine(e).text).join('\n');
    }

    async function fetchLogs({ full = false } = {}) {
      viewerError.textContent = '';
      const url = apiUrl(full ? {} : { since: sinceId || undefined });
      if (full) url.searchParams.delete('since');
      const res = await fetch(url, {
        headers: { 'X-Dngo-Logs-Pin': pin },
        cache: 'no-store',
      });
      if (res.status === 401) {
        throw new Error('Invalid PIN');
      }
      if (!res.ok) {
        throw new Error(`HTTP ${res.status}`);
      }
      const data = await res.json();
      const incoming = Array.isArray(data.entries) ? data.entries : [];
      if (full) {
        entries = incoming;
      } else if (incoming.length) {
        entries = entries.concat(incoming);
      }
      if (entries.length) {
        sinceId = Math.max(sinceId, ...entries.map((e) => Number(e.id) || 0));
      }
      statusEl.textContent = `Live · pin ${pin}`;
      render();
    }

    function showGate(message = '') {
      clearInterval(timer);
      timer = null;
      viewer.hidden = true;
      gate.hidden = false;
      gateError.textContent = message;
      pinInput.value = pin && /^\d{4}$/.test(pin) ? pin : '';
      pinInput.focus();
    }

    async function unlock(nextPin) {
      pin = String(nextPin || '').trim();
      if (!/^\d{4}$/.test(pin)) {
        showGate('PIN must be exactly 4 digits.');
        return;
      }
      const url = new URL(location.href);
      url.searchParams.set('pin', pin);
      history.replaceState(null, '', url);
      gate.hidden = true;
      viewer.hidden = false;
      sinceId = 0;
      entries = [];
      render();
      try {
        await fetchLogs({ full: true });
        clearInterval(timer);
        timer = setInterval(() => {
          fetchLogs().catch((err) => {
            viewerError.textContent = String(err.message || err);
            if (String(err.message).includes('PIN')) showGate('Invalid PIN');
          });
        }, 2000);
      } catch (err) {
        showGate(String(err.message || err));
      }
    }

    document.getElementById('pin-form').addEventListener('submit', (event) => {
      event.preventDefault();
      unlock(pinInput.value);
    });

    document.getElementById('btn-refresh').addEventListener('action', (event) => {
      event.detail.waitUntil(fetchLogs({ full: true }));
    });

    document.getElementById('btn-copy').addEventListener('action', async (event) => {
      const done = (async () => {
        const text = plainText();
        await navigator.clipboard.writeText(text || '');
        statusEl.textContent = 'Copied';
        setTimeout(() => { statusEl.textContent = `Live · pin ${pin}`; }, 1200);
      })();
      event.detail.waitUntil(done);
      await done.catch((err) => { viewerError.textContent = String(err.message || err); });
    });

    document.getElementById('btn-export').addEventListener('action', (event) => {
      const done = (async () => {
        const url = apiUrl({ format: 'txt' });
        const res = await fetch(url, { headers: { 'X-Dngo-Logs-Pin': pin } });
        if (!res.ok) throw new Error(`Export failed (${res.status})`);
        const blob = await res.blob();
        const href = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = href;
        a.download = 'dngo-device-logs.txt';
        a.click();
        URL.revokeObjectURL(href);
      })();
      event.detail.waitUntil(done);
      done.catch((err) => { viewerError.textContent = String(err.message || err); });
    });

    document.getElementById('btn-clear').addEventListener('action', (event) => {
      const done = (async () => {
        if (!confirm('Clear all device logs for this preview?')) return;
        const res = await fetch(apiUrl(), {
          method: 'DELETE',
          headers: { 'X-Dngo-Logs-Pin': pin },
        });
        if (!res.ok) throw new Error(`Clear failed (${res.status})`);
        entries = [];
        sinceId = 0;
        render();
        statusEl.textContent = 'Cleared';
        setTimeout(() => { statusEl.textContent = `Live · pin ${pin}`; }, 1200);
      })();
      event.detail.waitUntil(done);
      done.catch((err) => { viewerError.textContent = String(err.message || err); });
    });

    if (/^\d{4}$/.test(pin)) {
      unlock(pin);
    } else {
      showGate();
    }
  </script>
</body>
</html>
''';
