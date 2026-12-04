#!/usr/bin/env node
// Vercel build for the host-launcher preview.
//
// Every commit rebuilds the bundle with `dngo build preview`. Vercel does not
// ship the DartNative SDK, so this script installs the pinned release, clones
// the sibling `native_bottomsheet` the workspace pubspec points at, compiles
// `preview/`, then copies a checked bundle to `dist/`.
//
// Usage (from pkgs/dngo_ui):
//   node scripts/build-preview.mjs
//
// Environment:
//   DN_RELEASE          DartNative release to install (default: 1.8.0)
//   PUBLIC_BASE_URL     bake absolute manifest URLs (default: relative)
//   PREVIEW_DIR         bundle directory (default: preview)
//   OUTPUT_DIR          static output (default: dist)

import { createHash } from 'node:crypto';
import {
  cpSync,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { delimiter, join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = resolve(fileURLToPath(new URL('.', import.meta.url)));
const projectDir = resolve(here, '..');
const repoRoot = resolve(projectDir, '../..');
const previewDir = resolve(projectDir, process.env.PREVIEW_DIR || 'preview');
const outDir = resolve(projectDir, process.env.OUTPUT_DIR || 'dist');
const dnRelease = process.env.DN_RELEASE || '1.8.0';
const bottomsheetRepo = 'https://github.com/crazidev/native_bottomsheet.git';
const bottomsheetRef = 'dev';

function fail(message) {
  console.error(`[dngo-ui preview] ${message}`);
  process.exit(1);
}

function log(message) {
  console.log(`[dngo-ui preview] ${message}`);
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, {
    stdio: 'inherit',
    env: process.env,
    ...options,
  });
  if (result.error) fail(`${command} failed to start: ${result.error.message}`);
  if (result.status !== 0) {
    fail(`${command} ${args.join(' ')} exited ${result.status}`);
  }
}

function commandExists(command) {
  const result = spawnSync('sh', ['-c', `command -v ${command}`], {
    stdio: 'ignore',
    env: process.env,
  });
  return result.status === 0;
}

function bottomsheetReady(dir) {
  return existsSync(join(dir, 'pubspec.yaml'));
}

// The workspace pubspecs point at a sibling checkout. Vercel's build can see
// the rest of this repo, but the directory next to the clone is not always
// writable, so the checkout itself lives under $TMPDIR and the pubspecs are
// pointed at it when the sibling path cannot be created.
function ensureBottomsheet() {
  const sibling = resolve(repoRoot, '../dartnative_bottomsheet');
  if (bottomsheetReady(sibling)) {
    log(`native_bottomsheet: ${sibling}`);
    return;
  }
  const cache = join(tmpdir(), 'dartnative_bottomsheet');
  if (!bottomsheetReady(cache)) {
    rmSync(cache, { recursive: true, force: true });
    log(`cloning native_bottomsheet (${bottomsheetRef}) into ${cache}`);
    run('git', [
      'clone',
      '--depth',
      '1',
      '--branch',
      bottomsheetRef,
      bottomsheetRepo,
      cache,
    ]);
  } else {
    log(`native_bottomsheet cache: ${cache}`);
  }
  let linked = false;
  try {
    mkdirSync(resolve(sibling, '..'), { recursive: true });
    if (existsSync(sibling)) rmSync(sibling, { recursive: true, force: true });
    symlinkSync(cache, sibling, 'dir');
    linked = bottomsheetReady(sibling);
  } catch (error) {
    log(`sibling link skipped: ${error.message}`);
  }
  if (linked) {
    log(`native_bottomsheet: ${sibling} -> ${cache}`);
    return;
  }
  const pattern = /^(\s*path:\s*)(?:\.\.\/)+dartnative_bottomsheet\s*$/;
  const pubs = [
    join(repoRoot, 'pubspec.yaml'),
    join(repoRoot, 'example/pubspec.yaml'),
    join(projectDir, 'pubspec.yaml'),
  ];
  let rewritten = 0;
  for (const file of pubs) {
    if (!existsSync(file)) continue;
    const lines = readFileSync(file, 'utf8').split('\n');
    let changed = false;
    const next = lines.map((line) => {
      const match = line.match(pattern);
      if (!match) return line;
      changed = true;
      return `${match[1]}${cache}`;
    });
    if (!changed) continue;
    writeFileSync(file, next.join('\n'));
    rewritten += 1;
    log(`pubspec path -> ${cache} (${file})`);
  }
  if (rewritten === 0) {
    fail(`native_bottomsheet is not at ${sibling} and no pubspec path could be retargeted`);
  }
}

function ensureRepoRoot() {
  const entry = join(repoRoot, 'bin/dngo.dart');
  if (existsSync(entry)) return;
  fail(
    `cannot see ${entry}. The Vercel root directory is pkgs/dngo_ui, and this ` +
      'build runs the repo CLI. Enable "Include files outside the root directory ' +
      'in the Build Step" on the project.',
  );
}

function ensureDartNative() {
  const bin = join(process.env.HOME || '', 'zero', 'bin');
  process.env.PATH = `${bin}${delimiter}${process.env.PATH || ''}`;
  if (!commandExists('dn') || !commandExists('dart')) {
    log(`installing DartNative ${dnRelease}`);
    run('bash', [
      '-c',
      'set -o pipefail; curl -fsSL --retry 3 --retry-all-errors https://cdn.dartnative.com/install.sh | sh',
    ]);
    process.env.PATH = `${bin}${delimiter}${process.env.PATH || ''}`;
  }
  if (!commandExists('dn') || !commandExists('dart')) {
    fail(`DartNative install did not put dn and dart on PATH (${bin})`);
  }
  log(`selecting DartNative ${dnRelease}`);
  run('dn', ['use', dnRelease]);
}

function buildBundle() {
  log('running dngo build preview');
  run(
    'dart',
    [
      'run',
      'bin/dngo.dart',
      'build',
      'preview',
      `--project=${projectDir}`,
      `--output=${previewDir}`,
    ],
    { cwd: repoRoot },
  );
}

function sha256Prefix(file) {
  return createHash('sha256').update(readFileSync(file)).digest('hex').slice(0, 16);
}

function* walk(dir, prefix = '') {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
    if (entry.isDirectory()) yield* walk(join(dir, entry.name), rel);
    else yield rel;
  }
}

function validate(dir) {
  const manifestPath = join(dir, 'manifest.json');
  const astPath = join(dir, 'guest.ast');
  if (!existsSync(manifestPath)) fail(`missing ${manifestPath}`);
  if (!existsSync(astPath)) fail(`missing ${astPath}`);
  const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
  if (manifest.protocol !== 'dart_go') {
    fail(`manifest.protocol is ${manifest.protocol}, expected dart_go`);
  }
  const hashes = manifest.assetHashes || manifest.assetEtags || {};
  let checked = 0;
  for (const [asset, expected] of Object.entries(hashes)) {
    const file = join(dir, asset);
    if (!existsSync(file)) fail(`manifest lists ${asset} but the file is missing`);
    const actual = sha256Prefix(file);
    if (expected && actual !== expected) {
      fail(`asset hash mismatch for ${asset}: manifest=${expected} file=${actual}`);
    }
    checked++;
  }
  const assetsRoot = join(dir, 'assets');
  if (existsSync(assetsRoot)) {
    for (const rel of walk(assetsRoot)) {
      const normalized = `assets/${rel}`;
      if (!hashes[normalized]) {
        fail(`asset ${normalized} is not listed in manifest.assetHashes`);
      }
    }
  }
  return { manifest, assetCount: checked, astBytes: statSync(astPath).size };
}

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
  log(`node ${process.version}`);
  log(`repo ${repoRoot}`);
  ensureRepoRoot();
  ensureBottomsheet();
  ensureDartNative();
  buildBundle();
  const summary = validate(previewDir);
  rmSync(outDir, { recursive: true, force: true });
  mkdirSync(outDir, { recursive: true });
  cpSync(previewDir, outDir, { recursive: true });
  const base = normalizeBase(process.env.PUBLIC_BASE_URL || '');
  const manifest = rebase(summary.manifest, base);
  writeFileSync(join(outDir, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`);
  log(`output: ${outDir}`);
  log(
    `app=${summary.manifest.appName} ast=${(summary.astBytes / 1024).toFixed(1)} KB assets=${summary.assetCount}`,
  );
  log(base ? `manifest URLs -> ${base}` : 'manifest URLs -> relative');
}

main();
