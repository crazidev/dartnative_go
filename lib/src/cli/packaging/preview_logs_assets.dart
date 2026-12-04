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

/// Logs viewer (`logs/index.html`).
const String kPreviewLogsHtml = r'''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Logs — DartNative Go preview</title>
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
      --fg: CanvasText;
      --muted: color-mix(in srgb, CanvasText 58%, transparent);
      --line: color-mix(in srgb, CanvasText 14%, transparent);
      --panel: color-mix(in srgb, CanvasText 5%, Canvas);
      --danger: #e15b5b;
      --warn: #d3923a;
      --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
      --sans: ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif;
    }
    * { box-sizing: border-box; }
    [hidden] { display: none !important; }
    body {
      margin: 0;
      min-height: 100vh;
      font-family: var(--sans);
      background: Canvas;
      color: var(--fg);
    }
    .shell {
      width: min(920px, calc(100vw - 28px));
      margin: 0 auto;
      padding: 18px 0 36px;
      display: grid;
      gap: 14px;
    }
    a.back {
      color: inherit;
      opacity: .55;
      font-size: 13px;
      text-decoration: none;
    }
    a.back:hover { opacity: 1; }
    .head {
      display: flex;
      align-items: flex-start;
      justify-content: space-between;
      gap: 16px;
    }
    h1 {
      font-size: 28px;
      font-weight: 600;
      letter-spacing: -.035em;
      line-height: 1;
      margin: 0 0 6px;
    }
    .lead {
      margin: 0;
      color: var(--muted);
      font-size: 14px;
      line-height: 1.4;
    }
    .protect {
      margin: 8px 0 0;
      font-size: 13px;
      color: var(--muted);
    }
    ui-button { display: contents; }
    button {
      appearance: none;
      border: 1px solid var(--line);
      background: transparent;
      color: inherit;
      font: inherit;
      font-size: 13px;
      padding: 8px 12px;
      border-radius: 999px;
      cursor: pointer;
    }
    button.solid {
      background: CanvasText;
      color: Canvas;
      border-color: CanvasText;
    }
    button.danger { color: var(--danger); border-color: color-mix(in srgb, var(--danger) 45%, transparent); }
    .lock-btn {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      white-space: nowrap;
    }
    .setup {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
      align-items: center;
      margin-top: 10px;
    }
    input.code {
      width: 7.2rem;
      font: inherit;
      font-family: var(--mono);
      letter-spacing: .28em;
      text-align: center;
      padding: 10px 12px;
      border-radius: 12px;
      border: 1px solid var(--line);
      background: var(--panel);
      color: inherit;
    }
    .surface {
      border: 1px solid var(--line);
      border-radius: 16px;
      background: var(--panel);
      overflow: hidden;
      min-height: 58vh;
      display: flex;
      flex-direction: column;
    }
    .toolbar {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
      align-items: center;
      justify-content: space-between;
      padding: 10px 12px;
      border-bottom: 1px solid var(--line);
    }
    .meta {
      display: flex;
      gap: 10px;
      align-items: center;
      font-size: 12px;
      color: var(--muted);
      font-family: var(--mono);
    }
    .dot {
      width: 7px;
      height: 7px;
      border-radius: 99px;
      background: #3dbe7a;
      box-shadow: 0 0 0 3px color-mix(in srgb, #3dbe7a 25%, transparent);
    }
    .actions { display: flex; flex-wrap: wrap; gap: 6px; }
    .log-view {
      flex: 1;
      overflow: auto;
      max-height: calc(100vh - 220px);
    }
    .log-view pre {
      margin: 0;
      padding: 14px 16px 20px;
      font-family: var(--mono);
      font-size: 12.5px;
      line-height: 1.55;
      white-space: pre-wrap;
      word-break: break-word;
    }
    .empty {
      padding: 36px 16px;
      color: var(--muted);
      font-size: 14px;
    }
    .lvl-ERROR { color: var(--danger); }
    .lvl-WARN { color: var(--warn); }
    .error {
      color: var(--danger);
      font-size: 13px;
      margin: 0;
      min-height: 1.1em;
    }
    .lock {
      min-height: 62vh;
      display: grid;
      place-items: center;
      text-align: center;
    }
    .lock-card {
      width: min(320px, 100%);
      display: grid;
      justify-items: center;
      gap: 10px;
    }
    .glyph {
      width: 64px;
      height: 64px;
      border-radius: 20px;
      display: grid;
      place-items: center;
      border: 1px solid var(--line);
      background: var(--panel);
      margin-bottom: 4px;
    }
    .lock h2 {
      margin: 0;
      font-size: 22px;
      letter-spacing: -.03em;
    }
    .lock p { margin: 0; color: var(--muted); font-size: 14px; }
    .lock form { display: grid; gap: 10px; justify-items: center; margin-top: 6px; }
  </style>
</head>
<body>
  <div class="shell">
    <a class="back" href="../">← Preview</a>

    <header class="head" id="open-head">
      <div>
        <h1>Logs</h1>
        <p class="lead">Live output from this preview.</p>
        <p class="protect">Lock this page to hide logs until you open it again.</p>
      </div>
      <ui-button id="btn-lock">
        <button type="button" class="lock-btn" aria-label="Lock logs">
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" aria-hidden="true">
            <rect x="5" y="11" width="14" height="9" rx="2" stroke="currentColor" stroke-width="1.8"/>
            <path d="M8 11V8a4 4 0 0 1 8 0v3" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/>
          </svg>
          Lock
        </button>
      </ui-button>
    </header>

    <section id="viewer">
      <div class="surface">
        <div class="toolbar">
          <div class="meta">
            <span class="dot" aria-hidden="true"></span>
            <span id="status">Live</span>
            <span id="count">0 lines</span>
          </div>
          <div class="actions">
            <ui-button id="btn-refresh"><button type="button">Refresh</button></ui-button>
            <ui-button id="btn-copy"><button type="button">Copy</button></ui-button>
            <ui-button id="btn-export"><button type="button">Export</button></ui-button>
            <ui-button id="btn-clear"><button type="button" class="danger">Clear</button></ui-button>
          </div>
        </div>
        <div class="log-view" id="log-view">
          <div class="empty" id="empty">No logs yet.</div>
          <pre id="log-pre" hidden></pre>
        </div>
      </div>
      <p class="error" id="viewer-error"></p>
    </section>

    <section class="lock" id="lock-screen" hidden>
      <div class="lock-card">
        <div class="glyph" aria-hidden="true">
          <svg width="28" height="28" viewBox="0 0 24 24" fill="none">
            <rect x="5" y="11" width="14" height="9" rx="2" stroke="currentColor" stroke-width="1.6"/>
            <path d="M8 11V8a4 4 0 0 1 8 0v3" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>
          </svg>
        </div>
        <h2 id="lock-title">Locked</h2>
        <p id="lock-copy">Logs stay hidden until you unlock.</p>
        <form id="unlock-form">
          <input class="code" id="unlock-code" inputmode="numeric" maxlength="4" pattern="\d{4}" placeholder="••••" aria-label="Code" autocomplete="off" />
          <ui-button>
            <button type="submit" class="solid" id="lock-submit">Unlock</button>
          </ui-button>
        </form>
        <p class="error" id="lock-error"></p>
      </div>
    </section>
  </div>

  <script type="module">
    const ACCESS = '2468';
    const params = new URLSearchParams(location.search);
    const fromQuery = (params.get('pin') || '').trim();
    let access = /^\d{4}$/.test(fromQuery) ? fromQuery : ACCESS;
    if (fromQuery) {
      const clean = new URL(location.href);
      clean.searchParams.delete('pin');
      history.replaceState(null, '', clean);
    }

    const openHead = document.getElementById('open-head');
    const viewer = document.getElementById('viewer');
    const lockScreen = document.getElementById('lock-screen');
    const unlockCode = document.getElementById('unlock-code');
    const lockTitle = document.getElementById('lock-title');
    const lockCopy = document.getElementById('lock-copy');
    const lockSubmit = document.getElementById('lock-submit');
    const lockError = document.getElementById('lock-error');
    const viewerError = document.getElementById('viewer-error');
    const statusEl = document.getElementById('status');
    const countEl = document.getElementById('count');
    const emptyEl = document.getElementById('empty');
    const preEl = document.getElementById('log-pre');
    const logView = document.getElementById('log-view');

    let sinceId = 0;
    let entries = [];
    let timer = null;
    let stickToBottom = true;

    logView.addEventListener('scroll', () => {
      const gap = logView.scrollHeight - logView.scrollTop - logView.clientHeight;
      stickToBottom = gap < 48;
    });

    function apiUrl(extra = {}) {
      const url = new URL('../api/logs', location.href);
      url.searchParams.set('pin', access);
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
        headers: { 'X-Dngo-Logs-Pin': access },
        cache: 'no-store',
      });
      if (!res.ok) throw new Error(`Couldn’t load logs (${res.status})`);
      const data = await res.json();
      const incoming = Array.isArray(data.entries) ? data.entries : [];
      if (full) entries = incoming;
      else if (incoming.length) entries = entries.concat(incoming);
      if (entries.length) {
        sinceId = Math.max(sinceId, ...entries.map((e) => Number(e.id) || 0));
      }
      statusEl.textContent = 'Live';
      render();
    }

    function startPolling() {
      clearInterval(timer);
      timer = setInterval(() => {
        fetchLogs().catch((err) => {
          viewerError.textContent = String(err.message || err);
        });
      }, 2000);
    }

    function paintLock() {
      const arming = !sessionStorage.getItem('dngoLogsCode');
      lockTitle.textContent = arming ? 'Lock logs' : 'Locked';
      lockCopy.textContent = arming
        ? 'Choose a code. Logs stay hidden until you enter it.'
        : 'Logs stay hidden until you unlock.';
      lockSubmit.textContent = arming ? 'Lock' : 'Unlock';
    }

    function showOpen() {
      lockScreen.hidden = true;
      openHead.hidden = false;
      viewer.hidden = false;
      fetchLogs({ full: true }).then(startPolling).catch((err) => {
        viewerError.textContent = String(err.message || err);
      });
    }

    function showLocked() {
      clearInterval(timer);
      timer = null;
      openHead.hidden = true;
      viewer.hidden = true;
      lockScreen.hidden = false;
      lockError.textContent = '';
      unlockCode.value = '';
      paintLock();
      unlockCode.focus();
    }

    document.getElementById('btn-lock').addEventListener('action', () => {
      sessionStorage.removeItem('dngoLogsCode');
      sessionStorage.setItem('dngoLogsLocked', '1');
      showLocked();
    });

    document.getElementById('unlock-form').addEventListener('submit', (event) => {
      event.preventDefault();
      const code = unlockCode.value.trim();
      if (!/^\d{4}$/.test(code)) {
        lockError.textContent = 'Use a 4-digit code.';
        return;
      }
      const expected = sessionStorage.getItem('dngoLogsCode');
      if (!expected) {
        sessionStorage.setItem('dngoLogsCode', code);
        sessionStorage.setItem('dngoLogsLocked', '1');
        unlockCode.value = '';
        paintLock();
        return;
      }
      if (code !== expected) {
        lockError.textContent = 'That code doesn’t match.';
        return;
      }
      sessionStorage.removeItem('dngoLogsLocked');
      sessionStorage.removeItem('dngoLogsCode');
      showOpen();
    });

    document.getElementById('btn-refresh').addEventListener('action', (event) => {
      event.detail.waitUntil(fetchLogs({ full: true }));
    });

    document.getElementById('btn-copy').addEventListener('action', (event) => {
      const done = (async () => {
        await navigator.clipboard.writeText(plainText());
        statusEl.textContent = 'Copied';
        setTimeout(() => { statusEl.textContent = 'Live'; }, 1200);
      })();
      event.detail.waitUntil(done);
      done.catch((err) => { viewerError.textContent = String(err.message || err); });
    });

    document.getElementById('btn-export').addEventListener('action', (event) => {
      const done = (async () => {
        const res = await fetch(apiUrl({ format: 'txt' }), {
          headers: { 'X-Dngo-Logs-Pin': access },
        });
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
        if (!confirm('Clear logs for this preview?')) return;
        const res = await fetch(apiUrl(), {
          method: 'DELETE',
          headers: { 'X-Dngo-Logs-Pin': access },
        });
        if (!res.ok) throw new Error(`Clear failed (${res.status})`);
        entries = [];
        sinceId = 0;
        render();
        statusEl.textContent = 'Cleared';
        setTimeout(() => { statusEl.textContent = 'Live'; }, 1200);
      })();
      event.detail.waitUntil(done);
      done.catch((err) => { viewerError.textContent = String(err.message || err); });
    });

    if (sessionStorage.getItem('dngoLogsLocked') === '1') showLocked();
    else showOpen();
  </script>
</body>
</html>
''';
