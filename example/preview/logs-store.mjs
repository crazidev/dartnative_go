// Shared device-log store for local `server.mjs` and Vercel `/api/logs`.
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
