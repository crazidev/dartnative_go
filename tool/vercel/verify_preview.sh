#!/usr/bin/env bash
# Verify a deployed preview bundle is actually being served.
#
# Checks the manifest, the AST magic bytes and an asset, and explains the
# common failure modes (Vercel Deployment Protection, wrong output directory).
#
# Usage:
#   tool/vercel/verify_preview.sh https://my-preview.vercel.app
set -euo pipefail

BASE="${1:-}"
if [[ -z "$BASE" ]]; then
  echo "usage: $0 <base-url>" >&2
  exit 2
fi
BASE="${BASE%/}"

fail=0

check() {
  local label="$1" path="$2" expect="$3"
  local out status type size magic location
  out="$(mktemp)"
  status="$(curl -sS -o "$out" -D /tmp/dngo_headers -w '%{http_code}' -m 30 "$BASE$path" || echo 000)"
  location="$(awk -F': ' 'tolower($1)=="location"{print $2}' /tmp/dngo_headers 2>/dev/null | tr -d '\r' | tail -1)"
  type="$(awk -F': ' 'tolower($1)=="content-type"{print $2}' /tmp/dngo_headers 2>/dev/null | tr -d '\r' | tail -1)"
  size="$(wc -c < "$out" | tr -d ' ')"
  magic="$(xxd -p -l 4 "$out" 2>/dev/null || echo '')"

  printf '%-22s status=%s type=%s size=%s magic=%s\n' \
    "$label" "$status" "${type:-?}" "$size" "${magic:-?}"

  if [[ "$status" == "301" || "$status" == "302" || "$status" == "307" || "$status" == "308" ]]; then
    echo "  ✖ redirected instead of serving the file"
    if [[ "$location" == *"sso-api"* || "$location" == *"vercel.com/sso"* ]]; then
      echo "    → Vercel Deployment Protection is ON (Vercel Authentication)."
      echo "      Disable Settings → Deployment Protection → Vercel Authentication,"
      echo "      or use a domain that is not protected."
    else
      echo "    → location: $location"
    fi
    fail=1
  elif [[ "$status" != "200" ]]; then
    echo "  ✖ expected HTTP 200"
    echo "    body: $(head -c 120 "$out" | tr '\n' ' ')"
    fail=1
  elif [[ "$expect" == "zip" && "$magic" != "504b0304" ]]; then
    echo "  ✖ not a ZIP bundle (expected magic 504b0304)"
    if [[ "$magic" == "3c21"* || "$magic" == "3c68"* ]]; then
      echo "    → the host returned HTML. If Deployment Protection is on, the"
      echo "      app follows the login redirect and receives the HTML page."
    fi
    echo "    body: $(head -c 120 "$out" | tr '\n' ' ')"
    fail=1
  elif [[ "$expect" == "json" && "$magic" != "7b"* ]]; then
    echo "  ✖ not JSON"
    echo "    body: $(head -c 120 "$out" | tr '\n' ' ')"
    fail=1
  else
    echo "  ✔ ok"
  fi
  rm -f "$out" /tmp/dngo_headers
}

PIN="${DNGO_LOGS_PIN:-2468}"

echo "Verifying $BASE"
echo
check "manifest.json" "/manifest.json" json
check "guest.ast" "/guest.ast" zip
check "logs page" "/logs?pin=$PIN" bin

if command -v python3 >/dev/null 2>&1; then
  icon="$(curl -sS -m 30 "$BASE/manifest.json" 2>/dev/null \
    | python3 -c 'import json,sys;print(json.load(sys.stdin).get("iconUrl") or "")' 2>/dev/null || true)"
  if [[ -n "$icon" && "$icon" == http* ]]; then
    check "icon" "${icon#"$BASE"}" bin
  fi
fi

# Soft-check the logs API: POST should work without a PIN; GET needs one.
logs_post="$(curl -sS -o /tmp/dngo_logs_post -w '%{http_code}' -m 30 \
  -H 'content-type: application/json' \
  -d '{"entries":[{"level":"INFO","message":"verify_preview ping"}]}' \
  "$BASE/api/logs" || echo 000)"
logs_get="$(curl -sS -o /tmp/dngo_logs_get -w '%{http_code}' -m 30 \
  "$BASE/api/logs?pin=$PIN" || echo 000)"
printf '%-22s status=%s\n' "api/logs POST" "$logs_post"
printf '%-22s status=%s\n' "api/logs GET" "$logs_get"
if [[ "$logs_post" != "200" || "$logs_get" != "200" ]]; then
  echo "  ✖ /api/logs is required for device log capture on static previews"
  fail=1
else
  echo "  ✔ logs API ok (viewer: $BASE/logs?pin=$PIN)"
fi
rm -f /tmp/dngo_logs_post /tmp/dngo_logs_get

echo
if [[ "$fail" == "0" ]]; then
  echo "All checks passed. Open this URL in DartNative Go:"
  echo "  dartnativego://open?url=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$BASE" 2>/dev/null || echo "$BASE")"
  echo "Device logs: $BASE/logs?pin=$PIN"
else
  echo "One or more checks failed (see above)."
  exit 1
fi
