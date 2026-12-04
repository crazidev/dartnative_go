#!/usr/bin/env node
// Build hook for the example app's Vercel deployment.
//
// Vercel cannot compile `guest.ast`: it needs the Dart analyzer and the
// DartNative packages (which are not on pub.dev). So the compiled preview
// bundle is versioned under `preview/`, and this script turns it into the
// static output Vercel serves:
//
//   preview/  ->  dist/   (+ absolute URL rebasing when requested)
//
// It also verifies every asset against `manifest.assetHashes`, so a corrupted
// or partially committed bundle fails the build instead of shipping silently.
//
// Usage:
//   node scripts/build-preview.mjs
//   REBUILD=1 node scripts/build-preview.mjs     # rebuild with dngo if present
//   PUBLIC_BASE_URL=https://x.vercel.app node scripts/build-preview.mjs
//
// Environment:
//   PREVIEW_DIR       source bundle (default: preview)
//   OUTPUT_DIR        output directory (default: dist)
//   REBUILD           "1" to run `dngo build preview` first
//   DNGO              CLI command (default: dngo, else `dart run bin/dngo.dart`)
//   PUBLIC_BASE_URL   bake absolute manifest URLs (default: relative)

import { createHash } from 'node:crypto';
import {
  cpSync,
  existsSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  writeFileSync,
  mkdirSync,
} from 'node:fs';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = resolve(fileURLToPath(new URL('.', import.meta.url)));
const projectDir = resolve(here, '..');
const repoRoot = resolve(projectDir, '..');

const previewDir = resolve(projectDir, process.env.PREVIEW_DIR || 'preview');
const outDir = resolve(projectDir, process.env.OUTPUT_DIR || 'dist');

function fail(message) {
  console.error(`[preview] ${message}`);
  process.exit(1);
}

function log(message) {
  console.log(`[preview] ${message}`);
}

// ---------------------------------------------------------------------------
// 1. Optional rebuild (only when the DartNative toolchain is available).
// ---------------------------------------------------------------------------

function commandExists(command) {
  const result = spawnSync('sh', ['-c', `command -v ${command}`], {
    stdio: 'ignore',
  });
  return result.status === 0;
}

function rebuildIfRequested() {
  if (process.env.REBUILD !== '1') return;
  let command;
  if (process.env.DNGO) {
    command = process.env.DNGO;
  } else if (commandExists('dngo')) {
    command = 'dngo';
  } else if (
    commandExists('dart') &&
    existsSync(join(repoRoot, 'bin', 'dngo.dart'))
  ) {
    command = `dart run ${join(repoRoot, 'bin', 'dngo.dart')}`;
  } else {
    fail(
      'REBUILD=1 but neither `dngo` nor `dart` is available. ' +
        'Remove REBUILD or install the DartNative CLI.',
    );
  }

  log(`rebuilding bundle: ${command} build preview`);
  const result = spawnSync(
    'sh',
    ['-c', `${command} build preview --project="${projectDir}" --output="${previewDir}"`],
    { stdio: 'inherit', cwd: repoRoot },
  );
  if (result.status !== 0) fail('dngo build preview failed');
}

// ---------------------------------------------------------------------------
// 2. Validate the committed bundle.
// ---------------------------------------------------------------------------

function sha256Prefix(file) {
  return createHash('sha256')
    .update(readFileSync(file))
    .digest('hex')
    .slice(0, 16);
}

function validate(dir) {
  const manifestPath = join(dir, 'manifest.json');
  const astPath = join(dir, 'guest.ast');
  if (!existsSync(manifestPath)) fail(`missing ${manifestPath}`);
  if (!existsSync(astPath)) fail(`missing ${astPath}`);

  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
  if (manifest.protocol !== 'dart_go') {
    fail(`manifest.protocol is ${manifest.protocol}, expected "dart_go"`);
  }

  const hashes = manifest.assetHashes || manifest.assetEtags || {};
  let checked = 0;
  for (const [asset, expected] of Object.entries(hashes)) {
    const file = join(dir, asset);
    if (!existsSync(file)) fail(`manifest lists ${asset} but the file is missing`);
    const actual = sha256Prefix(file);
    if (expected && actual !== expected) {
      fail(
        `asset hash mismatch for ${asset}: manifest=${expected} file=${actual}`,
      );
    }
    checked++;
  }

  // Reject stray asset files that the manifest does not list: they would ship
  // without a cache-busting hash and could go stale.
  const assetsRoot = join(dir, 'assets');
  if (existsSync(assetsRoot)) {
    for (const rel of walk(assetsRoot)) {
      const normalized = `assets/${rel}`;
      if (!hashes[normalized]) {
        fail(`asset ${normalized} is not listed in manifest.assetHashes`);
      }
    }
  }

  return {
    manifest,
    assetCount: checked,
    moduleCount: manifest.build?.moduleCount ?? null,
    astBytes: statSync(astPath).size,
  };
}

function* walk(dir, prefix = '') {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
    if (entry.isDirectory()) yield* walk(join(dir, entry.name), rel);
    else yield rel;
  }
}

// ---------------------------------------------------------------------------
// 3. Copy and optionally rebase manifest URLs.
// ---------------------------------------------------------------------------

function normalizeBase(value) {
  if (!value) return '';
  let base = value.trim();
  if (!/^https?:\/\//i.test(base)) base = `https://${base}`;
  return base.replace(/\/+$/, '');
}

function resolveUrl(base, value) {
  if (typeof value !== 'string' || value.length === 0) return value;
  if (/^[a-z][a-z0-9+.-]*:/i.test(value)) return value;
  return new URL(value, `${base}/`).toString();
}

function rebase(manifest, base) {
  if (!base) return manifest;
  const copy = structuredClone(manifest);
  copy.serverUrl = base;
  for (const key of ['astUrl', 'splashUrl', 'iconUrl', 'serverComponentsUrl']) {
    if (copy[key]) copy[key] = resolveUrl(base, copy[key]);
  }
  for (const list of ['iconFonts', 'fonts']) {
    for (const entry of copy[list] || []) {
      if (entry && entry.url) entry.url = resolveUrl(base, entry.url);
    }
  }
  for (const entry of Object.values(copy.serverComponents || {})) {
    if (entry && entry.url) entry.url = resolveUrl(base, entry.url);
  }
  return copy;
}

function main() {
  rebuildIfRequested();

  log(`source: ${previewDir}`);
  if (!existsSync(previewDir)) {
    fail(
      `no preview bundle at ${previewDir}. Build it first:\n` +
        `  dngo build preview --project=example --output=${previewDir}`,
    );
  }

  const summary = validate(previewDir);

  rmSync(outDir, { recursive: true, force: true });
  mkdirSync(outDir, { recursive: true });
  cpSync(previewDir, outDir, { recursive: true });

  // Keep the logs page + store in sync with example/logs/ (source of truth).
  const logsSrc = join(projectDir, 'logs');
  if (existsSync(join(logsSrc, 'page.html'))) {
    mkdirSync(join(outDir, 'logs'), { recursive: true });
    writeFileSync(
      join(outDir, 'logs', 'index.html'),
      readFileSync(join(logsSrc, 'page.html')),
    );
  }
  if (existsSync(join(logsSrc, 'store.mjs'))) {
    writeFileSync(
      join(outDir, 'logs-store.mjs'),
      readFileSync(join(logsSrc, 'store.mjs')),
    );
  }

  const base = normalizeBase(process.env.PUBLIC_BASE_URL || '');
  const manifest = rebase(summary.manifest, base);
  writeFileSync(
    join(outDir, 'manifest.json'),
    `${JSON.stringify(manifest, null, 2)}\n`,
  );

  log(`output: ${outDir}`);
  log(
    `app=${summary.manifest.appName} modules=${summary.moduleCount ?? '?'} ` +
      `ast=${(summary.astBytes / 1024).toFixed(1)} KB assets=${summary.assetCount}`,
  );
  log(base ? `manifest URLs -> ${base}` : 'manifest URLs -> relative');
  log('device logs -> /logs?pin=… (default 2468, override DNGO_LOGS_PIN)');
}

main();