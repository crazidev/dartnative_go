#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MANIFEST_PATH="$REPO_ROOT/tool/ci_env.manifest.json"
DRY_RUN="${DRY_RUN:-false}"
CI_SEC_DIR=""
CI_KEYCHAIN=""

detect_platform() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "github"
  elif [ -n "${CM_BUILD_ID:-}" ] || [ -n "${CM_BUILD_DIR:-}" ]; then echo "codemagic"
  elif [ -n "${EAS_BUILD:-}" ] || [ -n "${EAS_BUILD_ID:-}" ] || [ -n "${EAS_WORKFLOW_RUN_ID:-}" ]; then echo "eas"
  else echo "local"
  fi
}

CI_PLATFORM="$(detect_platform)"

ci_info() { printf '[ci:%s] %s\n' "$CI_PLATFORM" "$*"; }
ci_warn() {
  if [ "$CI_PLATFORM" = "github" ]; then printf '::warning::%s\n' "$*" >&2
  else printf '[ci:%s] WARN: %s\n' "$CI_PLATFORM" "$*" >&2
  fi
}
ci_err() {
  if [ "$CI_PLATFORM" = "github" ]; then printf '::error::%s\n' "$*" >&2
  else printf '[ci:%s] ERROR: %s\n' "$CI_PLATFORM" "$*" >&2
  fi
}

ci_mask() {
  set +x
  local val="${1:-}" line
  [ -n "$val" ] || return 0
  if [ "$CI_PLATFORM" = "github" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] && printf '::add-mask::%s\n' "$line"
    done <<< "$val"
  fi
}

ci_output() {
  local key="$1" val="$2"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$key" "$val" >> "$GITHUB_OUTPUT"
  fi
}

ci_env() {
  local key="$1" val="$2"
  export "$key=$val"
  if [ -n "${GITHUB_ENV:-}" ]; then
    if [[ "$val" == *$'\n'* ]]; then
      local delim="DNGO_EOF_$$"
      { printf '%s<<%s\n' "$key" "$delim"; printf '%s\n' "$val"; printf '%s\n' "$delim"; } >> "$GITHUB_ENV"
    else
      printf '%s=%s\n' "$key" "$val" >> "$GITHUB_ENV"
    fi
  fi
}

ci_summary() {
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"
  fi
}

ci_cleanup() {
  set +e
  if [ -n "${CI_KEYCHAIN:-}" ] && command -v security >/dev/null 2>&1; then
    security delete-keychain "$CI_KEYCHAIN" >/dev/null 2>&1 || true
  fi
  if [ -n "${CI_SEC_DIR:-}" ] && [ -d "$CI_SEC_DIR" ]; then
    rm -rf "$CI_SEC_DIR"
  fi
  rm -f "$REPO_ROOT/android/key.properties" 2>/dev/null || true
}
trap ci_cleanup EXIT INT TERM

ensure_sec_dir() {
  if [ -z "${CI_SEC_DIR:-}" ]; then
    local base="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
    umask 077
    CI_SEC_DIR="$(mktemp -d "${base%/}/dngo-sec-XXXXXX")"
    chmod 700 "$CI_SEC_DIR"
  fi
}

b64_decode_to_file() {
  set +x
  local val="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  python3 - "$dest" <<'PY' <<< "$val"
import base64, sys
raw = sys.stdin.read()
if raw.startswith("{") or raw.startswith("<") or raw.startswith("-----BEGIN"):
    data = raw.encode("utf-8")
else:
    data = base64.b64decode("".join(raw.split()))
with open(sys.argv[1], "wb") as f:
    f.write(data)
PY
  chmod 600 "$dest"
}

run_cmd() {
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] $*"
    return 0
  fi
  "$@"
}

load_local_env() {
  set +x
  if [ "$CI_PLATFORM" = "local" ] && [ -f "$REPO_ROOT/.env.ci" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      case "$line" in ""|"#"*) continue ;; esac
      if [[ "$line" == *=* ]]; then
        local k="${line%%=*}" v="${line#*=}"
        v="${v%\"}"; v="${v#\"}"
        v="${v%\'}"; v="${v#\'}"
        if [ -z "${!k:-}" ] && [ -n "$v" ]; then
          export "$k=$v"
        fi
      fi
    done < "$REPO_ROOT/.env.ci"
  fi
}

resolve_dn_release() {
  if [ -n "${DN_RELEASE:-}" ]; then
    echo "$DN_RELEASE"
    return 0
  fi
  local pin
  pin="$(sed -n 's/^# Built with DartNative \([0-9][0-9.]*\)\..*/\1/p' "$REPO_ROOT/dn_plugins.lock" 2>/dev/null | head -n1 || true)"
  echo "${pin:-1.17.0}"
}

resolve_secret() {
  set +x
  local var
  for var in "$@"; do
    if [ -n "${!var:-}" ]; then
      printf '%s' "${!var}"
      return 0
    fi
  done
  return 1
}

norm_semver() {
  local v="$1"
  while [ "$(printf '%s' "$v" | tr -cd '.' | wc -c)" -lt 2 ]; do
    v="${v}.0"
  done
  printf '%s' "$v"
}

cmd_pull_env() {
  set +x
  local scope="" mode="" export_env="true"
  while [ $# -gt 0 ]; do
    case "$1" in
      --scope) scope="$2"; shift 2 ;;
      --mode) mode="$2"; shift 2 ;;
      --no-export) export_env="false"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  if [ -z "${CI_VAULT_URL:-}" ] || [ -z "${CI_VAULT_TOKEN:-}" ]; then
    ci_info "CI_VAULT_URL or CI_VAULT_TOKEN not set; using platform-injected env."
    return 0
  fi
  [ -n "$scope" ] || { ci_err "pull-env requires --scope <scope>"; exit 2; }
  ci_mask "$CI_VAULT_TOKEN"

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] POST ${CI_VAULT_URL%/}/api/v1/secrets/pull (scope=$scope mode=${mode:-default})"
    return 0
  fi

  ensure_sec_dir
  local cfg="$CI_SEC_DIR/curl.cfg" resp="$CI_SEC_DIR/pull.json"
  local payload
  payload="$(python3 -c 'import json,os,sys; print(json.dumps({"scope":sys.argv[1],"mode":sys.argv[2],"platform":sys.argv[3],"ref":os.environ.get("GITHUB_REF_NAME",os.environ.get("CM_BRANCH","local")),"runId":os.environ.get("GITHUB_RUN_ID",os.environ.get("CM_BUILD_ID",os.environ.get("EAS_WORKFLOW_RUN_ID","local")))}))' "$scope" "$mode" "$CI_PLATFORM")"

  umask 077
  printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "$CI_VAULT_TOKEN" > "$cfg"
  chmod 600 "$cfg"

  if ! curl -fsSL --retry 3 --retry-all-errors --config "$cfg" -X POST -d "$payload" "${CI_VAULT_URL%/}/api/v1/secrets/pull" -o "$resp"; then
    rm -f "$cfg" "$resp"
    ci_err "Failed to pull secrets for scope '$scope' from CI_VAULT_URL."
    exit 1
  fi
  rm -f "$cfg"

  local env_file="$CI_SEC_DIR/pulled.sh"
  python3 - "$resp" "$env_file" "$CI_PLATFORM" "$export_env" <<'PY'
import json, os, shlex, sys
resp_path, out_path, platform, do_export = sys.argv[1:5]
data = json.load(open(resp_path, "r", encoding="utf-8"))
secrets = data.get("secrets") or {}
gh_env = os.environ.get("GITHUB_ENV", "")
lines = []
for k, v in secrets.items():
    if v is None or v == "":
        continue
    s = str(v)
    if platform == "github":
        for part in s.splitlines():
            if part:
                print(f"::add-mask::{part}", flush=True)
        if k == "APPDROP_UPDATE_LINK" and "#" in s:
            frag = s.split("#", 1)[1]
            if frag:
                print(f"::add-mask::{frag}", flush=True)
    lines.append(f"export {k}={shlex.quote(s)}")
    if do_export == "true" and gh_env:
        with open(gh_env, "a", encoding="utf-8") as f:
            if "\n" in s:
                delim = f"DNGO_PULL_{os.getpid()}"
                f.write(f"{k}<<{delim}\n{s}\n{delim}\n")
            else:
                f.write(f"{k}={s}\n")
with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
print(f"[ci:{platform}] Pulled {len(secrets)} scoped secret(s) for scope '{data.get('scope', '')}'.")
PY
  chmod 600 "$env_file"
  # shellcheck disable=SC1090
  source "$env_file"
  rm -f "$resp" "$env_file"
}

cmd_doctor() {
  local scope=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --for|--scope) scope="$2"; shift 2 ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  local dn_rel
  dn_rel="$(resolve_dn_release)"
  ci_info "Platform:   $CI_PLATFORM"
  ci_info "Repo root:  $REPO_ROOT"
  ci_info "DN_RELEASE: $dn_rel"
  for tool in bash git curl python3 jq dart; do
    if command -v "$tool" >/dev/null 2>&1; then
      ci_info "Tool $tool: OK ($(command -v "$tool"))"
    else
      ci_warn "Tool $tool: MISSING"
    fi
  done
  if [ -n "$scope" ]; then
    python3 - "$MANIFEST_PATH" "$scope" <<'PY'
import json, os, sys
m = json.load(open(sys.argv[1]))
scope = sys.argv[2]
keys = m["scopes"].get(scope)
if not keys:
    sys.exit(f"Unknown scope '{scope}'. Available: {', '.join(sorted(m['scopes']))}")
entries = {e["key"]: e for e in m["entries"]}
missing = []
for k in keys:
    e = entries.get(k, {})
    candidates = [k] + e.get("aliases", [])
    if e.get("fileEnv"):
        candidates.append(e["fileEnv"])
    present = any(os.environ.get(c) for c in candidates)
    status = "SET" if present else "MISSING"
    print(f"  {k:40s} {status}")
    if not present:
        missing.append(k)
if missing and not (os.environ.get("CI_VAULT_URL") and os.environ.get("CI_VAULT_TOKEN")):
    sys.exit(f"Missing {len(missing)} credential(s) for scope '{scope}': {', '.join(missing)}")
PY
  fi
}

cmd_setup_dn() {
  local platform="linux" require_license="false" skip_precache="false"
  while [ $# -gt 0 ]; do
    case "$1" in
      --platform) platform="$2"; shift 2 ;;
      --require-license) require_license="true"; shift ;;
      --skip-precache) skip_precache="true"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  local dn_rel
  dn_rel="$(resolve_dn_release)"
  export PATH="$HOME/zero/bin:$PATH"
  if [ -n "${GITHUB_PATH:-}" ]; then
    printf '%s\n' "$HOME/zero/bin" >> "$GITHUB_PATH"
  fi

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Install/pin dn $dn_rel, configure license, pub get, precache --$platform"
    return 0
  fi

  if [ ! -x "$HOME/zero/bin/dn" ] || [ ! -d "$HOME/zero/.git" ]; then
    curl -fsSL --retry 3 --retry-all-errors https://cdn.dartnative.com/install.sh | sh
  fi
  git config --global --add safe.directory "$HOME/zero" 2>/dev/null || true

  dn use "$dn_rel"
  local row
  row="$(dn releases | grep -E "^${dn_rel}[[:space:]]" || true)"
  case "$row" in
    *"in use"*) ci_info "dn is pinned on $dn_rel" ;;
    *) ci_err "dn is not on $dn_rel after 'dn use $dn_rel'"; dn releases >&2; exit 1 ;;
  esac
  dn --version

  set +x
  if [ -n "${DN_LICENSE_KEY:-}" ]; then
    ci_mask "$DN_LICENSE_KEY"
    dn config --license-key "$DN_LICENSE_KEY"
  elif [ "$require_license" = "true" ]; then
    ci_err "DN_LICENSE_KEY is required."
    exit 1
  else
    ci_warn "DN_LICENSE_KEY is not set; using free demo token."
  fi

  if [ "$platform" = "ios" ] && [ -f "$REPO_ROOT/ios/Podfile.lock" ]; then
    touch -r "$REPO_ROOT/ios/Podfile" "$REPO_ROOT/ios/Podfile.lock"
  fi

  (cd "$REPO_ROOT" && dn pub get)

  if [ "$skip_precache" != "true" ]; then
    case "$platform" in
      ios)
        dn config --no-enable-android --no-enable-web --no-enable-macos-desktop --no-enable-linux-desktop --no-enable-windows-desktop 2>/dev/null || true
        dn precache --ios --no-android --no-web --no-macos --no-linux --no-windows --no-fuchsia
        rm -rf "$HOME/zero/bin/cache/artifacts/engine"/android*
        ;;
      android)
        dn precache --android
        ;;
      linux)
        dn precache --linux
        ;;
      none) ;;
      *) ci_err "Unknown platform '$platform'"; exit 2 ;;
    esac
  fi
}

cmd_setup_android_sdk() {
  local compile_sdk="${ANDROID_COMPILE_SDK:-36}" ndk="${ANDROID_NDK_VERSION:-28.2.13676358}"
  local sdk_root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
  ci_env ANDROID_HOME "$sdk_root"
  ci_env ANDROID_SDK_ROOT "$sdk_root"
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Ensure Android platform $compile_sdk and NDK $ndk in $sdk_root"
    return 0
  fi
  local sdkmanager="$sdk_root/cmdline-tools/latest/bin/sdkmanager"
  [ -x "$sdkmanager" ] || sdkmanager="$(command -v sdkmanager)"
  yes | "$sdkmanager" --licenses >/dev/null || true
  local pkgs=()
  [ -d "$sdk_root/platforms/android-$compile_sdk" ] || pkgs+=("platforms;android-$compile_sdk")
  [ -d "$sdk_root/ndk/$ndk" ] || pkgs+=("ndk;$ndk")
  if [ "${#pkgs[@]}" -gt 0 ]; then
    ci_info "Installing Android SDK packages: ${pkgs[*]}"
    "$sdkmanager" "${pkgs[@]}"
  else
    ci_info "Android platform $compile_sdk and NDK $ndk already installed."
  fi
}

cmd_write_firebase() {
  set +x
  local platform="all" inject_podfile="false"
  while [ $# -gt 0 ]; do
    case "$1" in
      --platform) platform="$2"; shift 2 ;;
      --inject-podfile) inject_podfile="true"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  if [ "$platform" = "ios" ] || [ "$platform" = "all" ]; then
    local val="${GOOGLE_SERVICE_INFO_PLIST:-}"
    if [ -z "$val" ] && [ -n "${GOOGLE_SERVICE_INFO_PLIST_FILE:-}" ] && [ -f "$GOOGLE_SERVICE_INFO_PLIST_FILE" ]; then
      val="$(cat "$GOOGLE_SERVICE_INFO_PLIST_FILE")"
    fi
    if [ -n "$val" ]; then
      if [ "$DRY_RUN" = "true" ]; then
        ci_info "[dry-run] Write ios/Runner/GoogleService-Info.plist"
      else
        b64_decode_to_file "$val" "$REPO_ROOT/ios/Runner/GoogleService-Info.plist"
        ci_info "Wrote ios/Runner/GoogleService-Info.plist"
        if [ "$inject_podfile" = "true" ]; then
          python3 - "$REPO_ROOT/ios/Podfile" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
marker = "Bundle GoogleService-Info.plist"
if marker not in text:
    snippet = (
        "  script_phase :name => 'Bundle GoogleService-Info.plist',\n"
        "    :script => 'if [ -f \"${SRCROOT}/Runner/GoogleService-Info.plist\" ]; then "
        "cp \"${SRCROOT}/Runner/GoogleService-Info.plist\" "
        "\"${BUILT_PRODUCTS_DIR}/${PRODUCT_NAME}.app/GoogleService-Info.plist\"; fi',\n"
        "    :execution_position => :after_compile\n\n"
    )
    target = "  dartnative_install_all_ios_pods"
    if target not in text:
        raise SystemExit("Could not locate dartnative_install_all_ios_pods in ios/Podfile")
    p.write_text(text.replace(target, snippet + target, 1), encoding="utf-8")
PY
        fi
      fi
    else
      ci_warn "GOOGLE_SERVICE_INFO_PLIST not set; iOS push notifications disabled."
    fi
  fi

  if [ "$platform" = "android" ] || [ "$platform" = "all" ]; then
    local val="${GOOGLE_SERVICES_JSON:-}"
    if [ -z "$val" ] && [ -n "${GOOGLE_SERVICES_JSON_FILE:-}" ] && [ -f "$GOOGLE_SERVICES_JSON_FILE" ]; then
      val="$(cat "$GOOGLE_SERVICES_JSON_FILE")"
    fi
    if [ -n "$val" ]; then
      if [ "$DRY_RUN" = "true" ]; then
        ci_info "[dry-run] Write android/app/google-services.json"
      else
        b64_decode_to_file "$val" "$REPO_ROOT/android/app/google-services.json"
        ci_info "Wrote android/app/google-services.json"
      fi
    else
      ci_warn "GOOGLE_SERVICES_JSON not set; Android push notifications disabled."
    fi
  fi
}

cmd_stamp_version() {
  local version="" build=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) version="$2"; shift 2 ;;
      --build) build="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Stamp pubspec.yaml version=${version:-keep} build=${build:-keep}"
    return 0
  fi
  python3 - "$REPO_ROOT/pubspec.yaml" "$version" "$build" <<'PY'
import datetime, pathlib, re, sys
p, ver_in, build_in = pathlib.Path(sys.argv[1]), sys.argv[2].strip(), sys.argv[3].strip()
if build_in == "auto":
    build_in = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d%H%M")
if not ver_in and not build_in:
    print("Keeping pubspec.yaml version unchanged.")
    sys.exit(0)
text = p.read_text(encoding="utf-8")
m = re.search(r"^version:\s*([^\s+#]+)(?:\+([^\s#]+))?", text, flags=re.MULTILINE)
if not m:
    raise SystemExit("Could not find version: line in pubspec.yaml")
ver = ver_in or m.group(1)
build = build_in or (m.group(2) or "1")
updated, n = re.subn(r"^version:\s*.*$", f"version: {ver}+{build}", text, count=1, flags=re.MULTILINE)
if n != 1:
    raise SystemExit("Failed to update pubspec.yaml version")
p.write_text(updated, encoding="utf-8")
print(f"Stamped pubspec.yaml version: {ver}+{build}")
PY
}

cmd_strip_app_groups() {
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Strip App Group entitlements for EAS build"
    return 0
  fi
  python3 - "$REPO_ROOT" <<'PY'
import pathlib, plistlib, re, sys
root = pathlib.Path(sys.argv[1])
for rel in ("ios/Runner/Runner.entitlements", "ios/DartNativeWidgets/DartNativeWidgets.entitlements"):
    p = root / rel
    if not p.is_file(): continue
    data = plistlib.loads(p.read_bytes())
    if data.pop("com.apple.security.application-groups", None) is not None:
        p.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML))
for rel in ("ios/Runner/Info.plist", "ios/DartNativeWidgets/Info.plist"):
    p = root / rel
    if not p.is_file(): continue
    data = plistlib.loads(p.read_bytes())
    if data.pop("DartNativeAppGroup", None) is not None:
        p.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_XML))
pbx = root / "ios/Runner.xcodeproj/project.pbxproj"
if pbx.is_file():
    text = pbx.read_text(encoding="utf-8")
    updated, n = re.subn(r"^[ \t]*CODE_SIGN_ENTITLEMENTS = DartNativeWidgets/DartNativeWidgets\.entitlements;\n", "", text, flags=re.MULTILINE)
    if n: pbx.write_text(updated, encoding="utf-8")
podfile = root / "ios/Podfile"
if podfile.is_file():
    text = podfile.read_text(encoding="utf-8")
    marker = "# eas-skip-app-groups"
    if marker not in text and "post_install do |installer|" in text:
        guard = (
            "  " + marker + "\n"
            "  %w[Runner/Runner.entitlements DartNativeWidgets/DartNativeWidgets.entitlements].each do |rel|\n"
            "    ep = File.expand_path(rel, __dir__)\n"
            "    next unless File.exist?(ep)\n"
            "    system('/usr/libexec/PlistBuddy', '-c', 'Delete :com.apple.security.application-groups', ep)\n"
            "  end\n"
        )
        podfile.write_text(text.replace("post_install do |installer|\n", "post_install do |installer|\n" + guard, 1), encoding="utf-8")
PY
}

cmd_cache_pack() {
  local dir="${1:-/Users/expo}"
  run_cmd tar -cf "$dir/dn-sdk-cache.tar" -C "$HOME" zero
  if [ -d "$HOME/.pub-cache" ]; then
    run_cmd tar -cf "$dir/dn-pub-cache.tar" -C "$HOME" .pub-cache
  fi
}

cmd_cache_unpack() {
  local dir="${1:-/Users/expo}"
  if [ -f "$dir/dn-sdk-cache.tar" ]; then
    run_cmd tar -xf "$dir/dn-sdk-cache.tar" -C "$HOME"
    run_cmd rm -f "$dir/dn-sdk-cache.tar"
  fi
  if [ -f "$dir/dn-pub-cache.tar" ]; then
    run_cmd tar -xf "$dir/dn-pub-cache.tar" -C "$HOME"
    run_cmd rm -f "$dir/dn-pub-cache.tar"
  fi
}

cmd_test() {
  local analyze_only="false" max_retries="3"
  while [ $# -gt 0 ]; do
    case "$1" in
      --analyze-only) analyze_only="true"; shift ;;
      --retries) max_retries="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] dn analyze (errors gate) + dn test test/ (retries=$max_retries)"
    return 0
  fi
  cd "$REPO_ROOT"
  local status=0
  dn analyze > analyze.log 2>&1 || status=$?
  cat analyze.log
  if grep -q "error •" analyze.log; then
    ci_err "Analyzer reported errors."
    exit 1
  fi
  if [ "$status" -ne 0 ]; then
    if ! grep -q "issues found" analyze.log; then
      ci_err "dn analyze failed (exit $status)."
      exit 1
    fi
    ci_warn "dn analyze exited $status (warnings/info only)."
  fi
  [ "$analyze_only" = "true" ] && return 0

  python3 - "$max_retries" <<'PY'
import os, re, subprocess, sys
from pathlib import Path
max_retries = int(sys.argv[1])
LOG_PATH = Path("test.log")
SEGFAULT_MARKER = "TestDeviceException(Shell subprocess crashed with segmentation fault.)"
TEST_RESULT_RE = re.compile(r"^\d+:\d+ \+\d+(?: ~\d+)?(?: -\d+)?: (.*)$")

def run_dn_test(targets, append=False):
    cmd = ["dn", "test", *targets, "--reporter", "expanded"]
    if append:
        cmd[2:2] = ["-j", "1"]
    lines = []
    with LOG_PATH.open("a" if append else "w", encoding="utf-8") as lf:
        if append:
            b = f"\n=== Retrying SIGSEGV-crashed test(s): {' '.join(targets)} ===\n"
            sys.stdout.write(b); lf.write(b)
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
        for line in proc.stdout:
            sys.stdout.write(line); sys.stdout.flush(); lf.write(line)
            lines.append(line.rstrip("\r\n"))
        return proc.wait(), "\n".join(lines)

def segfault_only_targets(output, targets):
    lines = output.splitlines()
    crashed = []
    for i, line in enumerate(lines):
        if line.strip() == SEGFAULT_MARKER and i >= 2 and lines[i - 2].strip() == "unhandled error during finalization of test:":
            p = lines[i - 1].strip()
            if p and p not in crashed:
                crashed.append(p)
    if not crashed:
        return None
    crashed_set = set(crashed)
    single_file = len(targets) == 1 and targets[0].endswith(".dart") and crashed_set == {os.path.abspath(targets[0])}
    saw_error = False
    for line in lines:
        m = TEST_RESULT_RE.match(line)
        if not m: continue
        body = m.group(1)
        if not body.endswith("[E]"): continue
        saw_error = True
        if body.endswith(" - did not complete [E]"):
            matched = single_file or any(body.startswith(f"{p}: ") for p in crashed_set)
        elif body.startswith("loading "):
            matched = body[len("loading "):-len(" [E]")].strip() in crashed_set
        else:
            matched = False
        if not matched:
            return None
    return crashed if saw_error else None

targets = ["test/"]
for attempt in range(max_retries + 1):
    rc, out = run_dn_test(targets, append=attempt > 0)
    if rc == 0:
        sys.exit(0)
    retry = segfault_only_targets(out, targets)
    if not retry or attempt == max_retries:
        sys.exit(rc)
    targets = [os.path.relpath(p) if os.path.isabs(p) else p for p in retry]
PY
}

cmd_conformance() {
  local suite="all" filter="" diff_mode="none" update_baseline="false"
  while [ $# -gt 0 ]; do
    case "$1" in
      --suite) suite="$2"; shift 2 ;;
      --filter) filter="$2"; shift 2 ;;
      --diff) diff_mode="$2"; shift 2 ;;
      --update-baseline) update_baseline="true"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Conformance suite=$suite diff=$diff_mode update_baseline=$update_baseline"
    return 0
  fi
  cd "$REPO_ROOT/tool/dart_conformance"
  dart pub get
  dart analyze
  dart run bin/sync_sdk_tests.dart
  dart test test/conformance_harness_test.dart
  local args=(--suite "$suite" --diff "$diff_mode" --report-md reports/CI_REPORT.md --report-json reports/ci_results.json)
  [ -n "$filter" ] && args+=(--filter "$filter")
  if [ "$update_baseline" = "true" ]; then args+=(--update-baseline); else args+=(--check-baseline); fi
  dart run bin/run_conformance.dart "${args[@]}"
}

cmd_build_ios() {
  local mode="unsigned" build_number="" marketing_version="" with_sim="false"
  while [ $# -gt 0 ]; do
    case "$1" in
      --mode) mode="$2"; shift 2 ;;
      --build-number) build_number="$2"; shift 2 ;;
      --marketing-version) marketing_version="$2"; shift 2 ;;
      --simulator) with_sim="true"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  local dn_rel
  dn_rel="$(resolve_dn_release)"
  build_number="${build_number:-${BUILD_NUMBER:-${GITHUB_RUN_ID:-$(date -u +%Y%m%d%H%M)}}}"
  local build_name="${marketing_version:-$dn_rel}"

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Build iOS mode=$mode name=$build_name number=$build_number simulator=$with_sim"
    return 0
  fi

  cd "$REPO_ROOT"
  if [ "$mode" = "release" ]; then
    [ -n "${DN_PUBLISH_TOKEN:-}" ] || { ci_err "DN_PUBLISH_TOKEN is required for dn release ios"; exit 1; }
    ci_mask "$DN_PUBLISH_TOKEN"
    [ -n "$marketing_version" ] && cmd_stamp_version --version "$marketing_version" --build "$build_number"
    dn release ios
  else
    dn build ios --release --no-codesign --no-tree-shake-icons --build-name "$build_name" --build-number "$build_number"
    local plist="build/ios/iphoneos/Runner.app/Info.plist"
    test -f "$plist"
    local short
    short="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
    if [ "$(norm_semver "$short")" != "$(norm_semver "$build_name")" ]; then
      ci_err "IPA marketing version '$short' != expected '$build_name'"
      exit 1
    fi
  fi

  local app="build/ios/iphoneos/Runner.app"
  test -d "$app"
  if [ -f "ios/Runner/GoogleService-Info.plist" ]; then
    cp "ios/Runner/GoogleService-Info.plist" "$app/GoogleService-Info.plist"
  fi

  local ipa_dir="build/ios/ipa"
  local ipa="$ipa_dir/dngo-unsigned-${build_number}.ipa"
  rm -rf "$ipa_dir/Payload"
  mkdir -p "$ipa_dir/Payload"
  cp -R "$app" "$ipa_dir/Payload/Runner.app"
  ditto -c -k --sequesterRsrc --keepParent "$ipa_dir/Payload" "$ipa"
  rm -rf "$ipa_dir/Payload"

  ci_output path "$ipa"
  ci_output name "$(basename "$ipa")"
  ci_output artifact "dngo-ipa-${build_number}"
  ci_output sdk "$build_name"
  ci_info "Built unsigned IPA: $ipa"

  if [ "$with_sim" = "true" ]; then
    dn build ios --simulator --debug --build-number "$build_number"
    test -d "build/ios/iphonesimulator/Runner.app"
    ci_output simulator_path "build/ios/iphonesimulator/Runner.app"
  fi
}

cmd_sign_ios() {
  set +x
  local mode="app_store" input_ipa="" input_app="" out_dir="" build_override="" upload_dsym="true"
  while [ $# -gt 0 ]; do
    case "$1" in
      --mode) mode="$2"; shift 2 ;;
      --ipa) input_ipa="$2"; shift 2 ;;
      --app) input_app="$2"; shift 2 ;;
      --out-dir) out_dir="$2"; shift 2 ;;
      --build-number) build_override="$2"; shift 2 ;;
      --no-dsym) upload_dsym="false"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Sign iOS mode=$mode ipa=${input_ipa:-none} app=${input_app:-build/ios/iphoneos/Runner.app}"
    return 0
  fi

  ensure_sec_dir
  local tmp="$CI_SEC_DIR/signing"
  mkdir -p "$tmp"

  local app_prof="$tmp/app.mobileprovision" widgets_prof="$tmp/widgets.mobileprovision" identity=""
  if [ "$CI_PLATFORM" = "codemagic" ] && [ -n "${APP_PROFILE_PATH:-${ADHOC_APP_PROFILE_PATH:-}}" ]; then
    if [ "$mode" = "ad_hoc" ]; then
      cp "$ADHOC_APP_PROFILE_PATH" "$app_prof"
      cp "$ADHOC_WIDGETS_PROFILE_PATH" "$widgets_prof"
    else
      cp "$APP_PROFILE_PATH" "$app_prof"
      cp "$WIDGETS_PROFILE_PATH" "$widgets_prof"
    fi
    identity="$(security find-identity -v -p codesigning | sed -n 's/.*"\(.*\)"/\1/p' | head -1)"
  else
    local cert_b64="" cert_pass="" app_prof_b64="" widgets_prof_b64=""
    if [ "$mode" = "development" ]; then
      cert_b64="$(resolve_secret IOS_DEVELOPMENT_CERT_P12_BASE64 || true)"
      cert_pass="$(resolve_secret IOS_DEVELOPMENT_CERT_PASSWORD || true)"
      app_prof_b64="$(resolve_secret IOS_DEV_PROFILE_APP_BASE64 || true)"
      widgets_prof_b64="$(resolve_secret IOS_DEV_PROFILE_WIDGETS_BASE64 || true)"
    elif [ "$mode" = "ad_hoc" ]; then
      cert_b64="$(resolve_secret IOS_DISTRIBUTION_CERT_P12_BASE64 IOS_DISTRIBUTION_CERT_P12 || true)"
      cert_pass="$(resolve_secret IOS_DISTRIBUTION_CERT_PASSWORD || true)"
      app_prof_b64="$(resolve_secret IOS_ADHOC_PROFILE_APP_BASE64 IOS_ADHOC_PROFILE_APP || true)"
      widgets_prof_b64="$(resolve_secret IOS_ADHOC_PROFILE_WIDGETS_BASE64 IOS_ADHOC_PROFILE_WIDGETS || true)"
    else
      cert_b64="$(resolve_secret IOS_DISTRIBUTION_CERT_P12_BASE64 IOS_DISTRIBUTION_CERT_P12 || true)"
      cert_pass="$(resolve_secret IOS_DISTRIBUTION_CERT_PASSWORD || true)"
      app_prof_b64="$(resolve_secret IOS_APPSTORE_PROFILE_APP_BASE64 IOS_APPSTORE_PROFILE_APP || true)"
      widgets_prof_b64="$(resolve_secret IOS_APPSTORE_PROFILE_WIDGETS_BASE64 IOS_APPSTORE_PROFILE_WIDGETS || true)"
    fi

    [ -n "$cert_b64" ] && [ -n "$cert_pass" ] && [ -n "$app_prof_b64" ] && [ -n "$widgets_prof_b64" ] || {
      ci_err "Missing iOS signing certificate or provisioning profiles for mode=$mode."
      exit 1
    }

    b64_decode_to_file "$cert_b64" "$tmp/cert.p12"
    b64_decode_to_file "$app_prof_b64" "$app_prof"
    b64_decode_to_file "$widgets_prof_b64" "$widgets_prof"

    CI_KEYCHAIN="$tmp/dngo-sign.keychain-db"
    local kc_pass="dngo-kc-$$"
    security create-keychain -p "$kc_pass" "$CI_KEYCHAIN"
    security set-keychain-settings -lut 21600 "$CI_KEYCHAIN"
    security unlock-keychain -p "$kc_pass" "$CI_KEYCHAIN"
    security import "$tmp/cert.p12" -k "$CI_KEYCHAIN" -P "$cert_pass" -T /usr/bin/codesign
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kc_pass" "$CI_KEYCHAIN"
    security list-keychain -d user -s "$CI_KEYCHAIN"
    identity="$(security find-identity -v -p codesigning "$CI_KEYCHAIN" | sed -n 's/.*"\(.*\)"/\1/p' | head -1)"
  fi

  [ -n "$identity" ] || { ci_err "No valid codesigning identity found."; exit 1; }
  ci_info "Signing identity: $identity"

  prep_profile() {
    local prof="$1" prefix="$2"
    security cms -D -i "$prof" > "$tmp/$prefix.plist"
    /usr/libexec/PlistBuddy -x -c 'Print :Entitlements' "$tmp/$prefix.plist" > "$tmp/$prefix.entitlements"
    local bid
    bid="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$tmp/$prefix.plist")"
    bid="${bid#*.}"
    [ -n "$bid" ] && [[ "$bid" != *"*"* ]] || { ci_err "Profile $prefix must have a concrete bundle ID, got '$bid'"; exit 1; }
    printf '%s' "$bid"
  }

  local app_id widgets_id
  app_id="$(prep_profile "$app_prof" app)"
  widgets_id="$(prep_profile "$widgets_prof" widgets)"

  local app=""
  if [ -n "$input_ipa" ]; then
    local work="$CI_SEC_DIR/ipa-work"
    mkdir -p "$work"
    unzip -o -q "$input_ipa" -d "$work"
    app="$(find "$work/Payload" -maxdepth 1 -name '*.app' | head -1)"
  else
    app="${input_app:-$REPO_ROOT/build/ios/iphoneos/Runner.app}"
  fi
  test -d "$app"

  if [ -f "$REPO_ROOT/ios/Runner/GoogleService-Info.plist" ]; then
    cp "$REPO_ROOT/ios/Runner/GoogleService-Info.plist" "$app/GoogleService-Info.plist"
  fi

  APP_ID="$app_id" WIDGETS_ID="$widgets_id" BUILD_OVERRIDE="$build_override" APPEX_MAP="$tmp/appex-map.tsv" \
  python3 - "$app" <<'PY'
import os, plistlib, sys
from pathlib import Path
app = Path(sys.argv[1])
app_id, widgets_id = os.environ["APP_ID"], os.environ["WIDGETS_ID"]
build_override = os.environ.get("BUILD_OVERRIDE", "")
all_orient = [
    "UIInterfaceOrientationPortrait",
    "UIInterfaceOrientationPortraitUpsideDown",
    "UIInterfaceOrientationLandscapeLeft",
    "UIInterfaceOrientationLandscapeRight",
]
main_p = app / "Info.plist"
main = plistlib.loads(main_p.read_bytes())
old_main = main.get("CFBundleIdentifier", "")
main["CFBundleIdentifier"] = app_id
if build_override:
    main["CFBundleVersion"] = build_override
if "UISupportedInterfaceOrientations" in main:
    main["UISupportedInterfaceOrientations~ipad"] = all_orient
main_p.write_bytes(plistlib.dumps(main))

lines = []
for appex in sorted(app.rglob("*.appex")):
    pp = appex / "Info.plist"
    if not pp.exists(): continue
    data = plistlib.loads(pp.read_bytes())
    old_id = data.get("CFBundleIdentifier", "")
    if "widget" in f"{appex.name} {old_id}".lower():
        new_id, kind = widgets_id, "widgets"
    elif old_main and old_id.startswith(old_main):
        new_id, kind = app_id + old_id[len(old_main):], "app"
    else:
        new_id, kind = old_id, "app"
    data["CFBundleIdentifier"] = new_id
    pp.write_bytes(plistlib.dumps(data))
    lines.append(f"{appex}\t{kind}")
Path(os.environ["APPEX_MAP"]).write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8")
PY

  sign_bundle() {
    cp "$2" "$1/embedded.mobileprovision"
    codesign --force --timestamp --sign "$identity" --entitlements "$tmp/$3.entitlements" "$1"
  }
  sign_libs() {
    find "$1" \( -name '*.framework' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' f; do
      codesign --force --timestamp --sign "$identity" "$f"
    done
  }

  while IFS=$'\t' read -r appex kind; do
    [ -n "$appex" ] || continue
    sign_libs "$appex"
    sign_bundle "$appex" "$tmp/$kind.mobileprovision" "$kind"
  done < "$tmp/appex-map.tsv"

  find "$app" -path '*.appex' -prune -o \( -name '*.framework' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' f; do
    codesign --force --timestamp --sign "$identity" "$f"
  done
  sign_bundle "$app" "$app_prof" app
  codesign --verify --deep --strict --verbose=2 "$app"

  local version build_no
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")"
  build_no="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Info.plist")"
  out_dir="${out_dir:-$REPO_ROOT/build/ios/ipa-signed}"
  mkdir -p "$out_dir/Payload"
  rm -rf "$out_dir/Payload"/*.app
  cp -R "$app" "$out_dir/Payload/Runner.app"
  local ipa="$out_dir/dngo-${mode}-${build_no}.ipa"
  (cd "$out_dir" && ditto -c -k --sequesterRsrc --keepParent Payload "$(basename "$ipa")")
  rm -rf "$out_dir/Payload"

  if [ "$upload_dsym" = "true" ] && [ -f "$REPO_ROOT/ios/Runner/GoogleService-Info.plist" ] && [ -x "$REPO_ROOT/ios/Pods/FirebaseCrashlytics/upload-symbols" ]; then
    local dsym
    dsym="$(find "$REPO_ROOT/build/ios" -maxdepth 3 -name 'Runner.app.dSYM' -type d 2>/dev/null | head -1 || true)"
    if [ -n "$dsym" ]; then
      "$REPO_ROOT/ios/Pods/FirebaseCrashlytics/upload-symbols" -gsp "$REPO_ROOT/ios/Runner/GoogleService-Info.plist" -p ios "$dsym"
      ci_info "Uploaded dSYMs to Firebase Crashlytics"
    fi
  fi

  ci_output ipa "$ipa"
  ci_output bundle_id "$app_id"
  ci_output version "$version"
  ci_output build_number "$build_no"
  ci_info "Signed IPA ready: $ipa ($app_id $version build $build_no)"
}

cmd_publish_appdrop() {
  set +x
  local ipa="" label="" force="false" expected_version=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --ipa) ipa="$2"; shift 2 ;;
      --label) label="$2"; shift 2 ;;
      --force) force="true"; shift ;;
      --expected-version) expected_version="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  [ -n "${APPDROP_UPDATE_LINK:-}" ] || { ci_err "APPDROP_UPDATE_LINK is not set."; exit 1; }
  [[ "$APPDROP_UPDATE_LINK" =~ /d/[a-z0-9]{10} ]] || { ci_err "Invalid APPDROP_UPDATE_LINK format."; exit 1; }

  local key="${APPDROP_UPDATE_LINK##*#}"
  [ "$key" = "$APPDROP_UPDATE_LINK" ] && key="${APPDROP_MANAGE_KEY:-}"
  [ -n "$key" ] || { ci_err "Missing AppDrop manage key."; exit 1; }
  ci_mask "$key"

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Publish $ipa to AppDrop (label=${label:-default} force=$force)"
    return 0
  fi

  test -f "$ipa"
  local args=(--label "${label:-main}" --json --update "$APPDROP_UPDATE_LINK")
  [ "$force" = "true" ] && args+=(--force)

  ensure_sec_dir
  local raw="$CI_SEC_DIR/appdrop-raw.json" err="$CI_SEC_DIR/appdrop-err.log"
  if ! npx --yes appdrop "$ipa" "${args[@]}" > "$raw" 2> "$err"; then
    sed -E 's/(manageKey"?[: ]+"?)[A-Za-z0-9_-]{8,}/\1***/g; s/(#key=)[A-Za-z0-9_-]{8,}/\1***/g' "$err" "$raw" >&2
    exit 1
  fi
  mkdir -p "$REPO_ROOT/build/ios"
  jq '{url, id, name, bundleId, version, shortVersion}' "$raw" > "$REPO_ROOT/build/ios/appdrop.json"
  rm -f "$raw" "$err"

  local url short
  url="$(jq -r '.url // empty' "$REPO_ROOT/build/ios/appdrop.json")"
  short="$(jq -r '.shortVersion // empty' "$REPO_ROOT/build/ios/appdrop.json")"
  [ -n "$url" ] || { ci_err "AppDrop did not return a URL."; exit 1; }
  if [ -n "$expected_version" ] && [ "$(norm_semver "$short")" != "$(norm_semver "$expected_version")" ]; then
    ci_err "AppDrop shortVersion '$short' != expected '$expected_version'"
    exit 1
  fi
  ci_output url "$url"
  ci_summary "### AppDrop" "" "Install on iPhone: $url (v$short)"
  ci_info "Published to AppDrop: $url"
}

cmd_upload_asc() {
  set +x
  local ipa="" submit_tf="false" submit_beta="false" bundle_id="" version="" build_no=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --ipa) ipa="$2"; shift 2 ;;
      --testflight) submit_tf="true"; shift ;;
      --beta-review) submit_beta="true"; shift ;;
      --bundle-id) bundle_id="$2"; shift 2 ;;
      --version) version="$2"; shift 2 ;;
      --build-number) build_no="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  local key_id issuer_id key_p8
  key_id="$(resolve_secret APP_STORE_CONNECT_KEY_ID ASC_API_KEY_ID || true)"
  issuer_id="$(resolve_secret APP_STORE_CONNECT_ISSUER_ID ASC_API_ISSUER_ID || true)"
  key_p8="$(resolve_secret APP_STORE_CONNECT_API_KEY_P8_BASE64 APP_STORE_CONNECT_API_KEY_P8 ASC_API_KEY_P8 || true)"
  [ -n "$key_id" ] && [ -n "$issuer_id" ] && [ -n "$key_p8" ] || {
    ci_err "Missing App Store Connect API credentials."
    exit 1
  }

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Upload $ipa to App Store Connect (testflight=$submit_tf beta_review=$submit_beta)"
    return 0
  fi

  test -f "$ipa"
  ensure_sec_dir
  mkdir -p "$HOME/.private_keys"
  local key_path="$HOME/.private_keys/AuthKey_${key_id}.p8"
  b64_decode_to_file "$key_p8" "$key_path"

  if [ -z "$bundle_id" ] || [ -z "$version" ] || [ -z "$build_no" ]; then
    local meta
    meta="$(python3 - "$ipa" <<'PY'
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    plist_name = next(n for n in z.namelist() if n.startswith("Payload/") and n.endswith(".app/Info.plist") and n.count("/") == 2)
    d = plistlib.loads(z.read(plist_name))
    print(f"{d.get('CFBundleIdentifier','')}\t{d.get('CFBundleShortVersionString','')}\t{d.get('CFBundleVersion','')}")
PY
)"
    IFS=$'\t' read -r m_bid m_ver m_bno <<< "$meta"
    bundle_id="${bundle_id:-$m_bid}"
    version="${version:-$m_ver}"
    build_no="${build_no:-$m_bno}"
  fi

  ci_info "Uploading $(basename "$ipa") ($bundle_id $version build $build_no) to App Store Connect..."
  xcrun altool --upload-app --type ios --file "$ipa" --apiKey "$key_id" --apiIssuer "$issuer_id"

  if [ "$submit_tf" = "true" ]; then
    APP_BUNDLE_ID="$bundle_id" MARKETING_VERSION="$version" BUILD_VERSION="$build_no" \
    ASC_API_KEY_ID="$key_id" ASC_API_ISSUER_ID="$issuer_id" KEY_PATH="$key_path" SUBMIT_BETA_REVIEW="$submit_beta" \
    python3 - <<'PY'
import base64, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def der_to_raw(der):
    i = 2 if not (der[1] & 0x80) else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        assert der[i] == 0x02; i += 1
        ln = der[i]; i += 1
        if ln & 0x80:
            n = ln & 0x7F; ln = int.from_bytes(der[i:i+n], "big"); i += n
        parts.append(der[i:i+ln].lstrip(b"\x00").rjust(32, b"\x00")); i += ln
    return b"".join(parts)
now = int(time.time())
hdr = b64u(json.dumps({"alg":"ES256","kid":os.environ["ASC_API_KEY_ID"],"typ":"JWT"}, separators=(",",":")).encode())
pay = b64u(json.dumps({"iss":os.environ["ASC_API_ISSUER_ID"],"iat":now,"exp":now+1200}, separators=(",",":")).encode())
unsigned = f"{hdr}.{pay}".encode()
der = subprocess.check_output(["openssl","dgst","-sha256","-sign",os.environ["KEY_PATH"]], input=unsigned)
token = f"{hdr}.{pay}.{b64u(der_to_raw(der))}"
API = "https://api.appstoreconnect.apple.com/v1"
def call(m, p, body=None):
    req = urllib.request.Request(API + p, method=m)
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Accept", "application/json")
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        req.add_header("Content-Type", "application/vnd.api+json")
    try:
        with urllib.request.urlopen(req, data=data, timeout=60) as r:
            t = r.read().decode(); return r.status, (json.loads(t) if t else {})
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode() or "{}")

st, apps = call("GET", "/apps?" + urllib.parse.urlencode({"filter[bundleId]": os.environ["APP_BUNDLE_ID"]}))
if st != 200 or not apps.get("data"): sys.exit(f"ASC app lookup failed ({st})")
app_id = apps["data"][0]["id"]
build_id = None
for _ in range(20):
    st, bs = call("GET", "/builds?" + urllib.parse.urlencode({"filter[app]": app_id, "filter[version]": os.environ["BUILD_VERSION"], "include": "preReleaseVersion", "limit": "20"}))
    if st == 200:
        prs = {p["id"]: p["attributes"].get("version") for p in bs.get("included", []) if p.get("type") == "preReleaseVersions"}
        for b in bs.get("data", []):
            rel = b.get("relationships", {}).get("preReleaseVersion", {}).get("data", {})
            if prs.get(rel.get("id")) in (None, os.environ["MARKETING_VERSION"]):
                build_id = b["id"]; break
    if build_id: break
    time.sleep(30)
if not build_id: sys.exit("Build did not finish processing in ASC within 10 minutes")
st, gs = call("GET", f"/apps/{app_id}/betaGroups?" + urllib.parse.urlencode({"filter[isInternalGroup]": "true", "limit": "20"}))
internal = [g for g in gs.get("data", []) if g["attributes"].get("isInternalGroup")] if st == 200 else []
if internal:
    call("POST", "/betaGroupBuilds", {"data": {"type": "betaGroupBuilds", "relationships": {
        "builds": {"data": [{"type": "builds", "id": build_id}]},
        "betaGroups": {"data": [{"type": "betaGroups", "id": internal[0]["id"]}]},
    }}})
if os.environ.get("SUBMIT_BETA_REVIEW") == "true":
    st, resp = call("POST", "/betaSubmissions", {"data": {"type": "betaSubmissions", "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})
    if st not in (200, 201, 204): sys.exit(f"Beta review submit failed ({st}): {resp}")
print(f"TestFlight distribution complete for build {build_id}")
PY
  fi
  rm -f "$key_path"
}

cmd_build_android() {
  set +x
  local build_number="" build_name="" require_signed="false"
  while [ $# -gt 0 ]; do
    case "$1" in
      --build-number) build_number="$2"; shift 2 ;;
      --build-name) build_name="$2"; shift 2 ;;
      --require-signed) require_signed="true"; shift ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done

  build_number="${build_number:-${BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}}"
  if ! [[ "$build_number" =~ ^[0-9]+$ ]] || [ "$build_number" -lt 1 ] || [ "$build_number" -gt 2100000000 ]; then
    ci_err "Invalid Android versionCode '$build_number'"
    exit 1
  fi

  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Build Android AAB + universal APK (code=$build_number name=${build_name:-pubspec})"
    return 0
  fi

  cd "$REPO_ROOT"
  ensure_sec_dir
  local signed="false" ks="" ks_pass="" ks_alias="" key_pass=""
  if [ -n "${ANDROID_KEYSTORE_BASE64:-}" ] || [ -n "${ANDROID_KEYSTORE_FILE:-}" ]; then
    [ -n "${ANDROID_KEYSTORE_PASSWORD:-}" ] && [ -n "${ANDROID_KEY_ALIAS:-}" ] && [ -n "${ANDROID_KEY_PASSWORD:-}" ] || {
      ci_err "Incomplete Android signing credentials."
      exit 1
    }
    ks="$CI_SEC_DIR/upload-keystore.jks"
    if [ -n "${ANDROID_KEYSTORE_BASE64:-}" ]; then
      b64_decode_to_file "$ANDROID_KEYSTORE_BASE64" "$ks"
    else
      cp "$ANDROID_KEYSTORE_FILE" "$ks"
      chmod 600 "$ks"
    fi
    keytool -list -keystore "$ks" -storepass "$ANDROID_KEYSTORE_PASSWORD" -alias "$ANDROID_KEY_ALIAS" >/dev/null
    umask 077
    {
      printf 'storeFile=%s\n' "$ks"
      printf 'storePassword=%s\n' "$ANDROID_KEYSTORE_PASSWORD"
      printf 'keyAlias=%s\n' "$ANDROID_KEY_ALIAS"
      printf 'keyPassword=%s\n' "$ANDROID_KEY_PASSWORD"
    } > android/key.properties
    ks_pass="$ANDROID_KEYSTORE_PASSWORD"; ks_alias="$ANDROID_KEY_ALIAS"; key_pass="$ANDROID_KEY_PASSWORD"
    signed="true"
  elif [ "$require_signed" = "true" ]; then
    ci_err "Release signing credentials are required."
    exit 1
  else
    ci_warn "Android release signing secrets missing; falling back to debug keystore."
  fi

  local args=(build appbundle --release --no-tree-shake-icons --build-number "$build_number")
  [ -n "$build_name" ] && args+=(--build-name "$build_name")
  dn "${args[@]}"

  local src="build/app/outputs/bundle/release/app-release.aab"
  test -f "$src"
  local suffix=""
  [ "$signed" != "true" ] && suffix="-debug-signed"
  local dist_dir="build/app/outputs/dist"
  mkdir -p "$dist_dir"
  local aab_name="dngo-${build_number}${suffix}.aab"
  local aab_dest="$dist_dir/$aab_name"
  cp "$src" "$aab_dest"
  (cd "$dist_dir" && sha256sum "$aab_name" > "${aab_name}.sha256")

  local bt_ver="${BUNDLETOOL_VERSION:-1.18.3}"
  local bt_sha="${BUNDLETOOL_SHA256:-a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29}"
  local bt="$CI_SEC_DIR/bundletool-all-${bt_ver}.jar"
  curl -fsSL --retry 3 --retry-all-errors -o "$bt" "https://github.com/google/bundletool/releases/download/${bt_ver}/bundletool-all-${bt_ver}.jar"
  echo "${bt_sha}  ${bt}" | sha256sum -c -

  if [ "$signed" != "true" ]; then
    mkdir -p "$HOME/.android"
    ks="$HOME/.android/debug.keystore"
    if [ ! -f "$ks" ]; then
      keytool -genkeypair -v -keystore "$ks" -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US"
    fi
    ks_pass="android"; ks_alias="androiddebugkey"; key_pass="android"
  fi

  printf '%s' "$ks_pass" > "$CI_SEC_DIR/ks.pass"
  printf '%s' "$key_pass" > "$CI_SEC_DIR/key.pass"
  local apks="$CI_SEC_DIR/dngo-universal.apks"
  java -jar "$bt" build-apks --bundle="$aab_dest" --output="$apks" --mode=universal --overwrite \
    --ks="$ks" --ks-pass="file:$CI_SEC_DIR/ks.pass" --ks-key-alias="$ks_alias" --key-pass="file:$CI_SEC_DIR/key.pass"

  local apk_name="dngo-universal-${build_number}${suffix}.apk"
  local apk_dest="$dist_dir/$apk_name"
  unzip -p "$apks" universal.apk > "$apk_dest"
  local abis
  abis="$(unzip -Z1 "$apk_dest" 'lib/*/lib*.so' | cut -d/ -f2 | sort -u | tr '\n' ' ' | sed 's/ $//')"
  for req in arm64-v8a x86_64; do
    case " $abis " in
      *" $req "*) ;;
      *) ci_err "Universal APK missing required ABI '$req' (found: $abis)"; exit 1 ;;
    esac
  done
  (cd "$dist_dir" && sha256sum "$apk_name" > "${apk_name}.sha256")

  ci_output signed "$signed"
  ci_output aab_path "$aab_dest"
  ci_output aab_sha256_path "${aab_dest}.sha256"
  ci_output aab_filename "$aab_name"
  ci_output aab_artifact "dngo-android-aab-${build_number}"
  ci_output apk_path "$apk_dest"
  ci_output apk_sha256_path "${apk_dest}.sha256"
  ci_output apk_filename "$apk_name"
  ci_output apk_artifact "dngo-android-apk-${build_number}"
  ci_output abis "$abis"
  ci_info "Built Android AAB ($aab_dest) & APK ($apk_dest) [signed=$signed abis=$abis]"
}

cmd_upload_play() {
  set +x
  local aab="" track="${PLAY_DEFAULT_TRACK:-internal}" package_name="${PLAY_PACKAGE_NAME:-com.beatcodestudio.dngo}" status="completed" release_name=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --aab) aab="$2"; shift 2 ;;
      --track) track="$2"; shift 2 ;;
      --package) package_name="$2"; shift 2 ;;
      --status) status="$2"; shift 2 ;;
      --release-name) release_name="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  case "$track" in internal|alpha|beta|production) ;; *) ci_err "Invalid Play track '$track'"; exit 1 ;; esac
  [ -n "${PLAY_SERVICE_ACCOUNT_JSON:-}" ] || { ci_err "PLAY_SERVICE_ACCOUNT_JSON is not set."; exit 1; }
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Upload $aab to Google Play ($package_name track=$track status=$status)"
    return 0
  fi
  test -f "$aab"
  case "$aab" in *-debug-signed.aab) ci_err "Refusing to upload debug-signed AAB to Play."; exit 1 ;; esac

  ensure_sec_dir
  local sa="$CI_SEC_DIR/play-sa.json"
  b64_decode_to_file "$PLAY_SERVICE_ACCOUNT_JSON" "$sa"

  PLAY_SA="$sa" PLAY_PKG="$package_name" PLAY_AAB="$aab" PLAY_TRACK="$track" PLAY_STATUS="$status" PLAY_NAME="$release_name" \
  python3 - <<'PY'
import base64, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
sa = json.load(open(os.environ["PLAY_SA"], "r", encoding="utf-8"))
def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
now = int(time.time())
hdr = b64u(json.dumps({"alg":"RS256","typ":"JWT"}, separators=(",",":")).encode())
pay = b64u(json.dumps({
    "iss": sa["client_email"],
    "scope": "https://www.googleapis.com/auth/androidpublisher",
    "aud": "https://oauth2.googleapis.com/token",
    "iat": now, "exp": now + 3600,
}, separators=(",",":")).encode())
key_file = os.environ["PLAY_SA"] + ".pem"
with open(key_file, "w", encoding="utf-8") as f:
    f.write(sa["private_key"])
sig = subprocess.check_output(["openssl","dgst","-sha256","-sign",key_file], input=f"{hdr}.{pay}".encode())
os.remove(key_file)
jwt = f"{hdr}.{pay}.{b64u(sig)}"

req = urllib.request.Request("https://oauth2.googleapis.com/token", data=urllib.parse.urlencode({
    "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": jwt
}).encode(), headers={"Content-Type": "application/x-www-form-urlencoded"})
token = json.loads(urllib.request.urlopen(req, timeout=30).read().decode())["access_token"]
pkg = os.environ["PLAY_PKG"]
base = f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{pkg}"

def api(method, url, body=None, ctype="application/json"):
    r = urllib.request.Request(url, data=body, method=method)
    r.add_header("Authorization", f"Bearer {token}")
    if body is not None: r.add_header("Content-Type", ctype)
    try:
        with urllib.request.urlopen(r, timeout=300) as resp:
            t = resp.read().decode(); return json.loads(t) if t else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"Play API {method} {url} failed ({e.code}): {e.read().decode()[:500]}")

edit_id = api("POST", f"{base}/edits", b"{}")["id"]
aab_bytes = open(os.environ["PLAY_AAB"], "rb").read()
up = api("POST", f"https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/{pkg}/edits/{edit_id}/bundles?uploadType=media", aab_bytes, "application/octet-stream")
vc = up["versionCode"]
rel = {"versionCodes": [str(vc)], "status": os.environ["PLAY_STATUS"]}
if os.environ.get("PLAY_NAME"): rel["name"] = os.environ["PLAY_NAME"]
api("PUT", f"{base}/edits/{edit_id}/tracks/{os.environ['PLAY_TRACK']}", json.dumps({"track": os.environ["PLAY_TRACK"], "releases": [rel]}).encode())
api("POST", f"{base}/edits/{edit_id}:commit", b"{}")
print(f"Published versionCode {vc} to Play track '{os.environ['PLAY_TRACK']}'.")
PY
}

cmd_codepush() {
  local platform="ios"
  while [ $# -gt 0 ]; do
    case "$1" in
      --platform) platform="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  test -f "$REPO_ROOT/dn_code_push.yaml" || { ci_err "dn_code_push.yaml missing."; exit 1; }
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] dn patch $platform"
    return 0
  fi
  [ -n "${DN_PUBLISH_TOKEN:-}" ] || { ci_err "DN_PUBLISH_TOKEN is not set."; exit 1; }
  ci_mask "$DN_PUBLISH_TOKEN"
  cd "$REPO_ROOT"
  dn patch "$platform"
}

cmd_build_cli() {
  local targets=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --targets) targets="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  if [ "$DRY_RUN" = "true" ]; then
    ci_info "[dry-run] Build CLI targets=${targets:-host}"
    return 0
  fi
  cd "$REPO_ROOT"
  mkdir -p release
  if [ -z "$targets" ]; then
    dart tool/build_cli.dart -o dist/host/dngo/dngo
    chmod +x dist/host/dngo/dngo
    dist/host/dngo/dngo version
    tar -czf release/dngo-host.tar.gz -C dist/host dngo
    return 0
  fi
  IFS=',' read -r -a list <<< "$targets"
  for name in "${list[@]}"; do
    local t_os="" t_arch="" ext="" archive="tar.gz" smoke="true"
    case "$name" in
      linux-x64) ;;
      linux-arm64) t_os="linux"; t_arch="arm64"; smoke="false" ;;
      macos-arm64|macos-x64) ;;
      windows-x64|windows-arm64) ext=".exe"; archive="zip" ;;
      *) ci_err "Unknown CLI target '$name'"; exit 2 ;;
    esac
    local out="dist/${name}/dngo/dngo${ext}"
    local cmd=(dart tool/build_cli.dart -o "$out")
    [ -n "$t_os" ] && cmd+=("--target-os=$t_os")
    [ -n "$t_arch" ] && cmd+=("--target-arch=$t_arch")
    "${cmd[@]}"
    if [ "$ext" = "" ]; then
      chmod +x "$out"
      [ "$smoke" = "true" ] && "$out" version
      tar -czf "release/dngo-${name}.tar.gz" -C "dist/${name}" dngo
    else
      [ "$smoke" = "true" ] && "$out" version
      pwsh -NoProfile -Command "Compress-Archive -Path '$out' -DestinationPath 'release/dngo-${name}.zip' -Force"
    fi
  done
}

cmd_publish_cli() {
  local version="" sync_only="false" dry="false" force="false" owner="${GITHUB_REPOSITORY_OWNER:-crazidev}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) version="$2"; shift 2 ;;
      --sync-only) sync_only="true"; shift ;;
      --dry-run) dry="true"; shift ;;
      --force) force="true"; shift ;;
      --owner) owner="$2"; shift 2 ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  cd "$REPO_ROOT"
  local stage="/tmp/dngo_publish_$$"
  local stage_args=(--stage-only -o "$stage")
  [ -n "$version" ] && stage_args+=("--version=$version")
  dart run tool/publish_cli.dart "${stage_args[@]}"
  if [ "$dry" = "true" ]; then
    (cd "$stage" && dn publish --owner "$owner" --dry-run)
    rm -rf "$stage"
    return 0
  fi
  [ -n "${DN_PUBLISH_TOKEN:-}" ] || { ci_err "DN_PUBLISH_TOKEN required."; rm -rf "$stage"; exit 1; }
  ci_mask "$DN_PUBLISH_TOKEN"
  if [ "$sync_only" = "true" ]; then
    (cd "$stage" && (dn plugin sync --owner "$owner" || dn plugin sync))
  else
    local pub_args=(publish --owner "$owner")
    [ "$force" = "true" ] && pub_args+=(--force)
    set +e
    local out
    out="$(cd "$stage" && dn "${pub_args[@]}" 2>&1)"
    local rc=$?
    set -e
    printf '%s\n' "$out"
    if [ "$rc" -ne 0 ]; then
      if printf '%s' "$out" | grep -qi "already published"; then
        ci_warn "Version already published (409); syncing README & CHANGELOG instead."
      else
        rm -rf "$stage"; exit "$rc"
      fi
    fi
    (cd "$stage" && (dn plugin sync --owner "$owner" || dn plugin sync))
  fi
  rm -rf "$stage"
}

cmd_audit_env() {
  python3 - "$MANIFEST_PATH" "${GITHUB_REPO:-crazidev/dartnative_go}" <<'PY'
import json, os, shutil, subprocess, sys, urllib.request
m = json.load(open(sys.argv[1]))
repo = sys.argv[2]

gh_secrets, gh_vars = set(), set()
if shutil.which("gh"):
    for cmd, target in ((["gh","secret","list","-R",repo,"--json","name"], gh_secrets), (["gh","variable","list","-R",repo,"--json","name"], gh_vars)):
        try:
            for item in json.loads(subprocess.check_output(cmd, text=True)):
                target.add(item["name"])
        except Exception:
            pass

cm_vars = set()
if os.environ.get("CM_API_TOKEN") and os.environ.get("CM_APP_ID"):
    try:
        req = urllib.request.Request(f"https://api.codemagic.io/apps/{os.environ['CM_APP_ID']}", headers={"x-auth-token": os.environ["CM_API_TOKEN"]})
        data = json.loads(urllib.request.urlopen(req, timeout=15).read().decode())
        for v in data.get("application", {}).get("environmentVariables", []):
            cm_vars.add(v.get("name", ""))
    except Exception:
        pass

print(f"{'KEY':40s} {'LOCAL':7s} {'GITHUB':8s} {'CODEMAGIC':10s}")
print("-" * 68)
for e in m["entries"]:
    k = e["key"]
    local = "OK" if any(os.environ.get(c) for c in [k] + e.get("aliases", []) + ([e["fileEnv"]] if e.get("fileEnv") else [])) else "-"
    gh = "OK" if (k in gh_secrets or k in gh_vars) else "-"
    cm = "OK" if k in cm_vars else ("n/a" if not e.get("codemagic") else "-")
    print(f"{k:40s} {local:7s} {gh:8s} {cm:10s}")
PY
}

cmd_sync_env() {
  set +x
  local targets="github,codemagic,eas"
  while [ $# -gt 0 ]; do
    case "$1" in
      --to) targets="$2"; shift 2 ;;
      --dry-run) DRY_RUN="true"; shift ;;
      *) ci_err "Unknown option: $1"; exit 2 ;;
    esac
  done
  python3 - "$MANIFEST_PATH" "$targets" "$DRY_RUN" "${GITHUB_REPO:-crazidev/dartnative_go}" <<'PY'
import base64, json, os, shutil, subprocess, sys, urllib.request
m = json.load(open(sys.argv[1]))
targets = {t.strip() for t in sys.argv[2].split(",") if t.strip()}
dry = sys.argv[3] == "true"
repo = sys.argv[4]

def resolve_val(e):
    k = e["key"]
    if os.environ.get(k):
        return os.environ[k]
    fe = e.get("fileEnv")
    if fe and os.environ.get(fe) and os.path.isfile(os.environ[fe]):
        raw = open(os.environ[fe], "rb").read()
        return base64.b64encode(raw).decode("ascii") if e.get("encoding") == "base64_file" else raw.decode("utf-8")
    return ""

for e in m["entries"]:
    k = e["key"]
    val = resolve_val(e)
    if not val:
        continue
    if "github" in targets and e.get("github") and shutil.which("gh"):
        if dry:
            print(f"[dry-run] github {e['github']} set {k}")
        elif e["github"] == "secret":
            subprocess.run(["gh","secret","set",k,"-R",repo], input=val, text=True, check=True)
        else:
            subprocess.run(["gh","variable","set",k,"-R",repo,"--body",val], check=True)
    if "codemagic" in targets and e.get("codemagic") and os.environ.get("CM_API_TOKEN") and os.environ.get("CM_APP_ID"):
        cm = e["codemagic"]
        if dry:
            print(f"[dry-run] codemagic {cm['group']} set {k} (secure={cm['secure']})")
        else:
            body = json.dumps({"key": k, "value": val, "group": cm["group"], "secure": cm["secure"]}).encode()
            req = urllib.request.Request(
                f"https://api.codemagic.io/apps/{os.environ['CM_APP_ID']}/variables",
                data=body, method="POST",
                headers={"x-auth-token": os.environ["CM_API_TOKEN"], "Content-Type": "application/json"},
            )
            urllib.request.urlopen(req, timeout=20).read()
    if "eas" in targets and e.get("eas") and os.environ.get("EXPO_TOKEN") and shutil.which("eas"):
        eas = e["eas"]
        for env_name in eas["environments"]:
            if dry:
                print(f"[dry-run] eas env {env_name} set {k} ({eas['visibility']})")
            else:
                subprocess.run([
                    "eas","env:create","--name",k,"--value",val,
                    "--environment",env_name,"--visibility",eas["visibility"],"--force","--non-interactive"
                ], check=True)
PY
}

usage() {
  cat <<'EOF'
Usage: ./tool/ci.sh <command> [options]

Commands:
  doctor [--scope <scope>]
  pull-env --scope <scope> [--mode <mode>]
  setup-dn [--platform ios|android|linux|none] [--require-license] [--skip-precache]
  setup-android-sdk
  write-firebase [--platform ios|android|all] [--inject-podfile]
  stamp-version [--version X.Y.Z] [--build N|auto]
  strip-app-groups
  cache-pack [dir] | cache-unpack [dir]
  test [--analyze-only] [--retries 3]
  conformance [--suite all|language|hot_reload] [--filter <re>] [--diff none|failures|all] [--update-baseline]
  build-ios [--mode unsigned|release] [--build-number N] [--marketing-version X.Y.Z] [--simulator]
  sign-ios [--mode app_store|ad_hoc|development] [--ipa <path>|--app <path>] [--out-dir <dir>] [--build-number N]
  publish-appdrop --ipa <path> [--label <lbl>] [--expected-version X.Y.Z] [--force]
  upload-asc --ipa <path> [--testflight] [--beta-review]
  build-android [--build-number N] [--build-name X.Y.Z] [--require-signed]
  upload-play --aab <path> [--track internal|alpha|beta|production] [--package <id>] [--release-name <name>]
  codepush --platform ios|android
  build-cli [--targets linux-x64,linux-arm64,...]
  publish-cli [--version X.Y.Z] [--sync-only] [--dry-run] [--force] [--owner <org>]
  audit-env | sync-env [--to github,codemagic,eas] [--dry-run]
EOF
}

load_local_env
cmd="${1:-help}"
[ $# -gt 0 ] && shift

case "$cmd" in
  doctor) cmd_doctor "$@" ;;
  pull-env) cmd_pull_env "$@" ;;
  setup-dn) cmd_setup_dn "$@" ;;
  setup-android-sdk) cmd_setup_android_sdk "$@" ;;
  write-firebase) cmd_write_firebase "$@" ;;
  stamp-version) cmd_stamp_version "$@" ;;
  strip-app-groups) cmd_strip_app_groups "$@" ;;
  cache-pack) cmd_cache_pack "$@" ;;
  cache-unpack) cmd_cache_unpack "$@" ;;
  test) cmd_test "$@" ;;
  conformance) cmd_conformance "$@" ;;
  build-ios) cmd_build_ios "$@" ;;
  sign-ios) cmd_sign_ios "$@" ;;
  publish-appdrop) cmd_publish_appdrop "$@" ;;
  upload-asc) cmd_upload_asc "$@" ;;
  build-android) cmd_build_android "$@" ;;
  upload-play) cmd_upload_play "$@" ;;
  codepush) cmd_codepush "$@" ;;
  build-cli) cmd_build_cli "$@" ;;
  publish-cli) cmd_publish_cli "$@" ;;
  audit-env) cmd_audit_env "$@" ;;
  sync-env) cmd_sync_env "$@" ;;
  -h|--help|help) usage ;;
  *) ci_err "Unknown command: $cmd"; usage; exit 2 ;;
esac
