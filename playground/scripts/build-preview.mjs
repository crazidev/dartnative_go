#!/usr/bin/env node
// Build hook for the playground app's Vercel deployment.
//
// Vercel cannot compile `guest.ast` (it needs the Dart analyzer and the
// DartNative packages, which are not on pub.dev), so the compiled bundle is
// committed under `preview/`. To avoid duplicating the playground's ~41 MB of
// media already tracked in `assets/`, the bundle omits them: this script
// materializes every asset listed in the manifest from `assets/` at build
// time, then verifies each one against `manifest.assetHashes`.
//
//   preview/  +  assets/   ->   dist/
//
// Usage:
//   node scripts/build-preview.mjs
//   REBUILD=1 node scripts/build-preview.mjs
//   PUBLIC_BASE_URL=https://x.vercel.app node scripts/build-preview.mjs
//
// Environment:
//   PREVIEW_DIR       committed bundle (default: preview)
//   ASSETS_DIR        project asset root (default: assets)
//   OUTPUT_DIR        output directory (default: dist)
//   REBUILD           "1" to run `dngo build preview` first
//   DNGO              CLI command for REBUILD
//   PUBLIC_BASE_URL   bake absolute manifest URLs (default: relative)

import { createHash } from 'node:crypto';
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = resolve(fileURLToPath(new URL('.', import.meta.url)));
const projectDir = resolve(here, '..');
const repoRoot = resolve(projectDir, '..');

const previewDir = resolve(projectDir, process.env.PREVIEW_DIR || 'preview');
const assetsDir = resolve(projectDir, process.env.ASSETS_DIR || 'assets');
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
  return spawnSync('sh', ['-c', `command -v ${command}`], { stdio: 'ignore' })
    .status === 0;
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
    [
      '-c',
      `${command} build preview --project="${projectDir}" --output="${previewDir}"`,
    ],
    { stdio: 'inherit', cwd: repoRoot },
  );
  if (result.status !== 0) fail('dngo build preview failed');

  // The rebuild writes every asset into preview/assets; drop them so the
  // committed bundle stays lean (they are materialized from assets/ again).
  const rebuiltAssets = join(previewDir, 'assets');
  if (existsSync(rebuiltAssets)) {
    for (const rel of walk(rebuiltAssets)) {
      const target = join(assetsDir, rel);
      if (!existsSync(target)) continue;
      const a = sha256(join(rebuiltAssets, rel));
      const b = sha256(target);
      if (a === b) rmSync(join(rebuiltAssets, rel));
    }
  }
}

// ---------------------------------------------------------------------------
// 2. Materialize + validate.
// ---------------------------------------------------------------------------

function sha256(file) {
  return createHash('sha256').update(readFileSync(file)).digest('hex');
}

function sha256Prefix(file) {
  return sha256(file).slice(0, 16);
}

function* walk(dir, prefix = '') {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
    if (entry.isDirectory()) yield* walk(join(dir, entry.name), rel);
    else yield rel;
  }
}

function materializeAssets(manifest, out) {
  let copied = 0;
  for (const rel of manifest.assets || []) {
    const dest = join(out, rel);
    if (existsSync(dest)) continue;
    const source = join(projectDir, rel);
    if (!existsSync(source)) {
      fail(
        `asset ${rel} is listed in the manifest but missing from both the ` +
          `bundle and ${assetsDir}`,
      );
    }
    mkdirSync(dirname(dest), { recursive: true });
    cpSync(source, dest);
    copied++;
  }
  return copied;
}

function validateSchema(manifest) {
  if (manifest.protocol !== 'dart_go') {
    fail(`manifest.protocol is ${manifest.protocol}, expected "dart_go"`);
  }
  if (!Array.isArray(manifest.assets)) fail('manifest.assets is not an array');
  if (!manifest.assetHashes && !manifest.assetEtags) {
    fail('manifest has neither assetHashes nor assetEtags');
  }
}

function verifyAssets(manifest, out) {
  const hashes = manifest.assetHashes || manifest.assetEtags || {};
  let checked = 0;
  for (const rel of manifest.assets) {
    const file = join(out, rel);
    if (!existsSync(file)) fail(`missing asset after assembly: ${rel}`);
    const expected = hashes[rel];
    const actual = sha256Prefix(file);
    if (expected && actual !== expected) {
      fail(`asset hash mismatch for ${rel}: manifest=${expected} file=${actual}`);
    }
    checked++;
  }
  return checked;
}

function verifyNoStrays(manifest, out) {
  const assetsRoot = join(out, 'assets');
  if (!existsSync(assetsRoot)) return;
  const listed = new Set(manifest.assets || []);
  for (const rel of walk(assetsRoot)) {
    const path = `assets/${rel}`;
    if (!listed.has(path)) {
      fail(`asset ${path} is present but not listed in the manifest`);
    }
  }
}

// ---------------------------------------------------------------------------
// 3. Copy + rebase.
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

  log(`source:  ${previewDir}`);
  log(`assets:  ${assetsDir}`);
  if (!existsSync(join(previewDir, 'manifest.json'))) {
    fail(
      `no preview bundle at ${previewDir}. Build it first:\n` +
        `  dngo build preview --project=playground --output=${previewDir}`,
    );
  }
  if (!existsSync(join(previewDir, 'guest.ast'))) {
    fail(`missing ${join(previewDir, 'guest.ast')}`);
  }

  const manifest = JSON.parse(
    readFileSync(join(previewDir, 'manifest.json'), 'utf8'),
  );
  validateSchema(manifest);

  rmSync(outDir, { recursive: true, force: true });
  mkdirSync(outDir, { recursive: true });
  cpSync(previewDir, outDir, { recursive: true });

  const copied = materializeAssets(manifest, outDir);
  const checked = verifyAssets(manifest, outDir);
  verifyNoStrays(manifest, outDir);

  const base = normalizeBase(process.env.PUBLIC_BASE_URL || '');
  writeFileSync(
    join(outDir, 'manifest.json'),
    `${JSON.stringify(rebase(manifest, base), null, 2)}\n`,
  );

  const astBytes = statSync(join(outDir, 'guest.ast')).size;
  log(`output:  ${outDir}`);
  log(
    `app=${manifest.appName} modules=${manifest.build?.moduleCount ?? '?'} ` +
      `ast=${(astBytes / 1024).toFixed(1)} KB assets=${checked} ` +
      `(materialized ${copied})`,
  );
  log(base ? `manifest URLs -> ${base}` : 'manifest URLs -> relative');
}

main();