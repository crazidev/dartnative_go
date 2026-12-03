#!/usr/bin/env bash
# Build a `dngo build preview` bundle and deploy it to Vercel as a prebuilt
# static site.
#
# Why prebuilt: the Dart analyzer (`tom_ast_generator`) produces guest.ast, and
# the DartNative packages resolve from the licensed SDK/registry — neither is
# available in Vercel's build image. So the bundle is compiled here and Vercel
# only serves files.
#
# Usage:
#   tool/vercel/deploy_preview.sh [project] [output]
#
# Defaults:
#   project = example
#   output  = <project>/build/preview
#
# Environment:
#   VERCEL_TOKEN   Vercel access token (otherwise uses the CLI login)
#   VERCEL_SCOPE   Team/scope for the deploy (optional)
#   DNGO           Command that runs the CLI (default: dart run bin/dngo.dart)
#
# Examples:
#   tool/vercel/deploy_preview.sh
#   tool/vercel/deploy_preview.sh example
#   VERCEL_TOKEN=... tool/vercel/deploy_preview.sh landing landing/build/preview
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

PROJECT="${1:-example}"
OUTPUT="${2:-$PROJECT/build/preview}"

if [[ ! -d "$PROJECT" ]]; then
  echo "Project directory not found: $PROJECT" >&2
  exit 1
fi

# `dngo build preview --output` is resolved relative to the project, so make it
# absolute here to keep the CLI call unambiguous.
case "$OUTPUT" in
  /*) ;;
  *) OUTPUT="$REPO_ROOT/$OUTPUT" ;;
esac

DNGO="${DNGO:-dart run bin/dngo.dart}"

echo "==> Building preview for $PROJECT -> $OUTPUT"
# shellcheck disable=SC2086
$DNGO build preview --project="$PROJECT" --output="$OUTPUT"

if [[ ! -f "$OUTPUT/guest.ast" ]]; then
  echo "Build did not produce $OUTPUT/guest.ast" >&2
  exit 1
fi

# Use the repo's Vercel config (cache headers) instead of the generated default.
CONFIG_SOURCE="$PROJECT/vercel.json"
if [[ -f "$CONFIG_SOURCE" ]]; then
  echo "==> Applying $CONFIG_SOURCE"
  cp "$CONFIG_SOURCE" "$OUTPUT/vercel.json"
fi

# Assemble Vercel's Build Output API layout so `--prebuilt` uploads exactly the
# files we built (no remote build, no framework detection, no Dart on Vercel).
BUILD_OUT=".vercel/output"
echo "==> Assembling $BUILD_OUT"
rm -rf "$BUILD_OUT"
mkdir -p "$BUILD_OUT/static"
cp -R "$OUTPUT/." "$BUILD_OUT/static/"

python3 - "$CONFIG_SOURCE" "$BUILD_OUT/config.json" <<'PY'
import json, sys

source, target = sys.argv[1], sys.argv[2]
try:
    with open(source) as handle:
        vercel = json.load(handle)
except (OSError, ValueError):
    vercel = {}

config = {
    "version": 3,
    "cleanUrls": bool(vercel.get("cleanUrls", True)),
    "trailingSlash": bool(vercel.get("trailingSlash", False)),
}
if vercel.get("headers"):
    config["headers"] = vercel["headers"]

with open(target, "w") as handle:
    json.dump(config, handle, indent=2)
    handle.write("\n")
PY

echo "==> Deploying to Vercel (production)"
if [[ "${ASSEMBLE_ONLY:-0}" == "1" ]]; then
  echo "ASSEMBLE_ONLY=1: skipping deploy. Upload with:"
  echo "  vercel deploy --prebuilt --prod"
  exit 0
fi

VERCEL_ARGS=(deploy --prebuilt --prod --yes)
if [[ -n "${VERCEL_TOKEN:-}" ]]; then
  VERCEL_ARGS+=(--token "$VERCEL_TOKEN")
fi
if [[ -n "${VERCEL_SCOPE:-}" ]]; then
  VERCEL_ARGS+=(--scope "$VERCEL_SCOPE")
fi

if command -v vercel >/dev/null 2>&1; then
  vercel "${VERCEL_ARGS[@]}"
else
  npx --yes vercel "${VERCEL_ARGS[@]}"
fi
