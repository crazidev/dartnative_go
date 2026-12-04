#!/usr/bin/env bash
# Build the example app's preview bundle and deploy it to Vercel.
#
# The committed `example/preview/` bundle is the deployment input (Vercel
# cannot compile guest.ast), so the default path is a plain static deploy of
# `example/dist` assembled by `example/scripts/build-preview.mjs`.
#
# Usage:
#   tool/vercel/deploy_preview.sh                 # build dist + deploy
#   tool/vercel/deploy_preview.sh --refresh       # rebuild bundle with dngo first
#   tool/vercel/deploy_preview.sh --temporary     # unauthenticated deploy to claim
#   ASSEMBLE_ONLY=1 tool/vercel/deploy_preview.sh # build dist, skip upload
#
# Environment:
#   VERCEL_TOKEN      Vercel access token (otherwise uses the CLI login)
#   VERCEL_SCOPE      Team/scope for the deploy (optional)
#   DNGO              CLI command for --refresh (default: dngo, else dart run)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT_DIR="$REPO_ROOT/example"

REFRESH=0
TEMPORARY=0
for arg in "$@"; do
  case "$arg" in
    --refresh) REFRESH=1 ;;
    --temporary) TEMPORARY=1 ;;
    -h|--help)
      sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ "$REFRESH" == "1" ]]; then
  DNGO="${DNGO:-}"
  if [[ -z "$DNGO" ]]; then
    if command -v dngo >/dev/null 2>&1; then
      DNGO="dngo"
    else
      DNGO="dart run $REPO_ROOT/bin/dngo.dart"
    fi
  fi
  echo "==> Rebuilding example/preview with: $DNGO"
  # shellcheck disable=SC2086
  (cd "$REPO_ROOT" && $DNGO build preview --project=example --output="$PROJECT_DIR/preview")
fi

echo "==> Building example/dist"
(cd "$PROJECT_DIR" && node scripts/build-preview.mjs)

echo "==> Assembling Vercel Build Output API layout"
rm -rf "$PROJECT_DIR/.vercel/output"
mkdir -p "$PROJECT_DIR/.vercel/output/static"
cp -R "$PROJECT_DIR/dist/." "$PROJECT_DIR/.vercel/output/static/"

python3 - "$PROJECT_DIR/vercel.json" "$PROJECT_DIR/.vercel/output/config.json" <<'PY'
import json, sys

source, target = sys.argv[1], sys.argv[2]
with open(source) as handle:
    vercel = json.load(handle)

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

if [[ "${ASSEMBLE_ONLY:-0}" == "1" ]]; then
  echo "ASSEMBLE_ONLY=1: skipping deploy."
  echo "Upload with: cd example && npx vercel deploy --prebuilt --prod"
  exit 0
fi

VERCEL_ARGS=(deploy --prebuilt --yes)
if [[ "$TEMPORARY" == "1" ]]; then
  # Unauthenticated deployment: Vercel prints a claim URL.
  VERCEL_ARGS=(deploy --yes)
else
  VERCEL_ARGS+=(--prod)
fi
if [[ -n "${VERCEL_TOKEN:-}" ]]; then
  VERCEL_ARGS+=(--token "$VERCEL_TOKEN")
fi
if [[ -n "${VERCEL_SCOPE:-}" ]]; then
  VERCEL_ARGS+=(--scope "$VERCEL_SCOPE")
fi

echo "==> Deploying to Vercel"
cd "$PROJECT_DIR"
if command -v vercel >/dev/null 2>&1; then
  vercel "${VERCEL_ARGS[@]}"
else
  npx --yes vercel "${VERCEL_ARGS[@]}"
fi
