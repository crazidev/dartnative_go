#!/bin/sh
# DartNative Go — CLI (`dngo`) installer for Linux and macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
#
# Resolves the target `dngo` release and its required DartNative SDK version:
# - If the DartNative SDK (`dn`) is not installed, downloads and installs the
#   required SDK version directly in a single pass without prompting (unless
#   DNGO_SKIP_DN=1).
# - If another version of `dn` is already installed, shows an interactive
#   arrow-key selector to switch to the required version or keep the current
#   one (or switches automatically in non-interactive shells unless
#   DNGO_KEEP_DN_VERSION=1).
# Configures PATH in your shell profile(s) (`~/.dngo/bin`, `~/zero/bin`, and
# Dart's global bin directories), downloads and verifies `dngo`, caches it
# under ~/.dngo/versions/<tag>/dngo, and activates ~/.dngo/bin/dngo.
#
# Keep POSIX sh — it is piped straight to `sh`.
#
# Env overrides:
#   DNGO_INSTALL_DIR      Install root (default: ~/.dngo)
#   DNGO_VERSION          Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   DNGO_REPO             GitHub owner/repo (default: crazidev/dartnative_go)
#   DNGO_SKIP_DN          Set to 1 or true to skip the DartNative SDK check/install/switch
#   DNGO_KEEP_DN_VERSION  Set to 1 or true to keep an already-installed different `dn` version
#   DNGO_VERBOSE          Set to 1 or true to stream sub-installer output
#   DN_VERSION            Override the target DartNative SDK version (default: release's required version)
#   DN_INSTALL_DIR        DartNative SDK root (default: ~/zero)
#   DN_CDN                DartNative CDN base URL (default: https://cdn.dartnative.com)
#   DN_INSTALL_URL        DartNative SDK installer URL (default: $DN_CDN/install.sh)
#   DN_SDK_URL            Direct DartNative SDK archive URL override
set -eu

REPO="${DNGO_REPO:-crazidev/dartnative_go}"
VERSION="${DNGO_VERSION:-latest}"
DEST="${DNGO_INSTALL_DIR:-$HOME/.dngo}"
DN_DEST="${DN_INSTALL_DIR:-$HOME/zero}"
DN_CDN="${DN_CDN:-https://cdn.dartnative.com}"
DN_INSTALL_URL="${DN_INSTALL_URL:-$DN_CDN/install.sh}"
VERBOSE=0
case "${DNGO_VERBOSE:-}" in
  1|true|TRUE|yes|YES) VERBOSE=1 ;;
esac

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

pretty_path() {
  case "$1" in
    "$HOME")   printf '~' ;;
    "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;;
    *)         printf '%s' "$1" ;;
  esac
}

for tool in curl tar; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is required but not installed"
done

# Ensure SHELL is always populated before invoking sub-installers (such as
# cdn.dartnative.com/install.sh, which reads ${SHELL##*/} under `set -u`) and
# before picking shell rc files.
detect_user_shell() {
  if [ -n "${SHELL:-}" ]; then
    printf '%s' "$SHELL"
    return 0
  fi
  user_name="$(id -un 2>/dev/null || printf '%s' "${USER:-}")"
  if [ -n "$user_name" ]; then
    passwd_shell="$(getent passwd "$user_name" 2>/dev/null | cut -d: -f7 || true)"
    if [ -z "$passwd_shell" ] && [ -r /etc/passwd ]; then
      passwd_shell="$(awk -F: -v u="$user_name" '$1 == u { print $7; exit }' /etc/passwd 2>/dev/null || true)"
    fi
    if [ -n "$passwd_shell" ]; then
      printf '%s' "$passwd_shell"
      return 0
    fi
  fi
  if [ -f "$HOME/.zshrc" ]; then
    printf '%s' "/bin/zsh"
  elif [ -f "$HOME/.bashrc" ]; then
    printf '%s' "/bin/bash"
  else
    printf '%s' "/bin/sh"
  fi
}

SHELL="$(detect_user_shell)"
export SHELL

TMP_ROOT="$(mktemp -d)"
cleanup() { rm -rf "$TMP_ROOT"; }
trap cleanup EXIT INT TERM

# Resolve the latest published GitHub release tag.
resolve_latest_tag() {
  payload="$(curl -fsSL --retry 3 \
    -H "Accept: application/vnd.github+json" \
    -H "User-Agent: dngo-install" \
    "https://api.github.com/repos/${REPO}/releases/latest")" || die "could not fetch latest release of $REPO"
  printf '%s\n' "$payload" | awk '
    /"tag_name"/ {
      tag = $0
      sub(/.*"tag_name"[[:space:]]*:[[:space:]]*"/, "", tag)
      sub(/".*/, "", tag)
      print tag
      exit
    }
  '
}

normalize_tag() {
  raw="$1"
  case "$raw" in
    v[0-9]*) printf '%s' "$raw" ;;
    [0-9]*)  printf 'v%s' "$raw" ;;
    *)       die "DNGO_VERSION must be a version like 1.0 or v1.0 (got '$raw')" ;;
  esac
}

detect_os() {
  raw_os="$(uname -s)"
  case "$raw_os" in
    Linux)  printf 'linux' ;;
    Darwin) printf 'macos' ;;
    *)
      die "unsupported operating system: $raw_os (download the Windows zip from https://github.com/$REPO/releases)"
      ;;
  esac
}

detect_arch() {
  raw_arch="$(uname -m)"
  case "$raw_arch" in
    x86_64|amd64)   printf 'x64' ;;
    aarch64|arm64)  printf 'arm64' ;;
    *)
      die "unsupported CPU architecture: $raw_arch"
      ;;
  esac
}

# Read a simple string field from JSON text using POSIX awk.
json_string_field() {
  field="$1"
  awk -v k="$field" '
    index($0, "\"" k "\"") > 0 {
      val = $0
      sub(".*\"" k "\"[[:space:]]*:[[:space:]]*\"", "", val)
      sub("\".*", "", val)
      print val
      exit
    }
  '
}

# Resolve the DartNative SDK version required by the target `dngo` release tag.
resolve_supported_dn_version() {
  if [ -n "${DN_VERSION:-}" ]; then
    printf '%s' "$DN_VERSION"
    return 0
  fi
  lock_url="https://raw.githubusercontent.com/${REPO}/${VERSION}/dn_plugins.lock"
  ver="$(curl -fsSL --retry 2 "$lock_url" 2>/dev/null \
    | sed -n 's/^# Built with DartNative \([0-9][0-9A-Za-z._-]*\)\..*/\1/p' \
    | head -n1 || true)"
  if [ -n "$ver" ]; then
    printf '%s' "$ver"
    return 0
  fi
  if [ -n "${MAIN_VERSION_JSON:-}" ] && [ "${MAIN_VERSION_TAG:-}" = "$VERSION" ]; then
    ver="$(printf '%s\n' "$MAIN_VERSION_JSON" | json_string_field dartnative_version || true)"
    if [ -n "$ver" ] && [ "$ver" != "unknown" ]; then
      printf '%s' "$ver"
      return 0
    fi
  fi
  return 1
}

# Look up the engine pin for a DartNative release version from releases.json.
lookup_dn_pin_for_release() {
  target_ver="$1"
  catalog_file="$2"
  [ -r "$catalog_file" ] || return 1
  awk -v target="$target_ver" '
    {
      if (index($0, "\"release\"") > 0) {
        v = $0
        sub(/.*"release"[[:space:]]*:[[:space:]]*"/, "", v)
        sub(/".*/, "", v)
        in_target = (v == target)
      }
      if (in_target && index($0, "\"pin\"") > 0) {
        p = $0
        sub(/.*"pin"[[:space:]]*:[[:space:]]*"/, "", p)
        sub(/".*/, "", p)
        print p
        exit
      }
    }
  ' "$catalog_file"
}

# Look up the release version matching an engine pin from releases.json.
lookup_dn_release_for_pin() {
  target_pin="$1"
  catalog_file="$2"
  [ -r "$catalog_file" ] || return 1
  awk -v pin="$target_pin" '
    {
      if (index($0, "\"release\"") > 0) {
        v = $0
        sub(/.*"release"[[:space:]]*:[[:space:]]*"/, "", v)
        sub(/".*/, "", v)
        last_release = v
      }
      if (index($0, "\"pin\"") > 0) {
        p = $0
        sub(/.*"pin"[[:space:]]*:[[:space:]]*"/, "", p)
        sub(/".*/, "", p)
        if (p == pin && last_release != "") {
          print last_release
          exit
        }
      }
    }
  ' "$catalog_file"
}

# Resolve a direct versioned `dn-sdk.tar.gz` URL so fresh installs fetch the
# required DartNative release in a single download (instead of latest + switch).
DN_RESOLVED_PIN=""
DN_RESOLVED_SDK_URL=""
resolve_direct_dn_sdk() {
  target_ver="$1"
  if [ -n "${DN_SDK_URL:-}" ]; then
    DN_RESOLVED_SDK_URL="$DN_SDK_URL"
    return 0
  fi
  [ -n "$target_ver" ] || return 1
  catalog="$TMP_ROOT/dn_releases.json"
  curl -fsSL --retry 2 "$DN_CDN/dn_infra/releases.json" -o "$catalog" 2>/dev/null || return 1
  pin="$(lookup_dn_pin_for_release "$target_ver" "$catalog" || true)"
  [ -n "$pin" ] || return 1
  by_pin="$(curl -fsSL --retry 2 "$DN_CDN/dn_infra/sdk/by-pin/${pin}.json" 2>/dev/null || true)"
  [ -n "$by_pin" ] || return 1
  archive="$(printf '%s\n' "$by_pin" | json_string_field archive || true)"
  [ -n "$archive" ] || return 1
  DN_RESOLVED_PIN="$pin"
  DN_RESOLVED_SDK_URL="$DN_CDN/$archive"
  return 0
}

resolve_dn_bin_dir() {
  if [ -x "$DN_DEST/bin/dn" ]; then
    printf '%s' "$DN_DEST/bin"
    return 0
  fi
  dn_cmd="$(command -v dn 2>/dev/null || true)"
  if [ -n "$dn_cmd" ] && [ -x "$dn_cmd" ]; then
    while [ -L "$dn_cmd" ]; do
      link_target="$(readlink "$dn_cmd" 2>/dev/null || true)"
      [ -n "$link_target" ] || break
      case "$link_target" in
        /*) dn_cmd="$link_target" ;;
        *)  dn_cmd="$(dirname "$dn_cmd")/$link_target" ;;
      esac
    done
    dn_dir="$(CDPATH= cd -- "$(dirname "$dn_cmd")" 2>/dev/null && pwd -P)"
    if [ -n "$dn_dir" ] && [ -x "$dn_dir/dn" ]; then
      printf '%s' "$dn_dir"
      return 0
    fi
  fi
  return 1
}

current_dn_version() {
  dn_exe="$1"
  dn_bin_dir="$(dirname "$dn_exe")"
  dn_root="$(dirname "$dn_bin_dir")"

  # Fast path: inspect local DartNative SDK metadata before spawning `dn`.
  installed_pin=""
  if [ -r "$dn_root/bin/internal/engine.version" ]; then
    installed_pin="$(tr -d ' \t\r\n' < "$dn_root/bin/internal/engine.version" 2>/dev/null || true)"
  fi
  if [ -r "$dn_root/bin/cache/dartnative_release.json" ]; then
    state_pin="$(json_string_field pin < "$dn_root/bin/cache/dartnative_release.json" || true)"
    state_rel="$(json_string_field release < "$dn_root/bin/cache/dartnative_release.json" || true)"
    if [ -n "$state_rel" ] && { [ -z "$installed_pin" ] || [ "$state_pin" = "$installed_pin" ]; }; then
      printf '%s' "$state_rel"
      return 0
    fi
  fi
  if [ -n "$installed_pin" ]; then
    if [ -r "$dn_root/bin/cache/dn_release_list.json" ]; then
      cached_rel="$(lookup_dn_release_for_pin "$installed_pin" "$dn_root/bin/cache/dn_release_list.json" || true)"
      if [ -n "$cached_rel" ]; then
        printf '%s' "$cached_rel"
        return 0
      fi
    fi
    catalog="$TMP_ROOT/dn_releases.json"
    if [ ! -r "$catalog" ]; then
      curl -fsSL --retry 2 "$DN_CDN/dn_infra/releases.json" -o "$catalog" 2>/dev/null || true
    fi
    if [ -r "$catalog" ]; then
      remote_rel="$(lookup_dn_release_for_pin "$installed_pin" "$catalog" || true)"
      if [ -n "$remote_rel" ]; then
        printf '%s' "$remote_rel"
        return 0
      fi
    fi
  fi

  ver="$("$dn_exe" releases 2>/dev/null | awk '/in use/ { print $1; exit }' || true)"
  if [ -z "$ver" ]; then
    ver="$("$dn_exe" --version 2>/dev/null | sed -n 's/^DartNative \([0-9][0-9A-Za-z._-]*\).*/\1/p' | head -n1 || true)"
  fi
  printf '%s' "$ver"
}

# Interactive arrow-key single-select menu over /dev/tty (POSIX sh).
# Usage: prompt_select_two "Header" "Option 1" "Option 2"
# Returns 0 for option 1, 1 for option 2.
prompt_select_two() {
  header="$1"
  opt0="$2"
  opt1="$3"

  old_tty="$(stty -g < /dev/tty 2>/dev/null || true)"
  if [ -z "$old_tty" ]; then
    # Fallback when stty is unavailable on the tty.
    printf '\n%s\n' "$header" > /dev/tty
    printf '  1) %s\n  2) %s\n' "$opt0" "$opt1" > /dev/tty
    while :; do
      printf 'Select [1/2] (default: 1): ' > /dev/tty
      if ! IFS= read -r choice < /dev/tty; then
        return 0
      fi
      case "$choice" in
        ""|1) return 0 ;;
        2)    return 1 ;;
        *)    printf '  Please enter 1 or 2.\n' > /dev/tty ;;
      esac
    done
  fi

  idx=0
  render_menu() {
    if [ "$idx" -eq 0 ]; then
      printf '\033[2K\r  \033[1;36m❯ %s\033[0m\n' "$opt0" > /dev/tty
      printf '\033[2K\r    \033[2m%s\033[0m\n' "$opt1" > /dev/tty
    else
      printf '\033[2K\r    \033[2m%s\033[0m\n' "$opt0" > /dev/tty
      printf '\033[2K\r  \033[1;36m❯ %s\033[0m\n' "$opt1" > /dev/tty
    fi
  }

  restore_tty() {
    stty "$old_tty" < /dev/tty 2>/dev/null || true
    printf '\033[?25h' > /dev/tty 2>/dev/null || true
  }

  trap 'restore_tty; cleanup; exit 130' INT TERM
  stty -icanon -echo min 1 time 0 < /dev/tty 2>/dev/null
  printf '\033[?25l' > /dev/tty
  printf '\033[1;33m!\033[0m %s \033[2m(↑/↓, Enter)\033[0m\n' "$header" > /dev/tty
  render_menu

  while :; do
    b1="$(dd bs=1 count=1 2>/dev/null < /dev/tty | od -An -tu1 | tr -d ' \n')"
    case "$b1" in
      ""|10|13) break ;;
      3)
        restore_tty
        trap cleanup EXIT INT TERM
        printf '\n' > /dev/tty
        exit 130
        ;;
      49) idx=0; printf '\033[2A' > /dev/tty; render_menu; break ;;
      50) idx=1; printf '\033[2A' > /dev/tty; render_menu; break ;;
      107|75)
        if [ "$idx" -ne 0 ]; then
          idx=0
          printf '\033[2A' > /dev/tty
          render_menu
        fi
        ;;
      106|74)
        if [ "$idx" -ne 1 ]; then
          idx=1
          printf '\033[2A' > /dev/tty
          render_menu
        fi
        ;;
      27)
        b2="$(dd bs=1 count=1 2>/dev/null < /dev/tty | od -An -tu1 | tr -d ' \n')"
        if [ "$b2" = "91" ] || [ "$b2" = "79" ]; then
          b3="$(dd bs=1 count=1 2>/dev/null < /dev/tty | od -An -tu1 | tr -d ' \n')"
          if [ "$b3" = "65" ] && [ "$idx" -ne 0 ]; then
            idx=0
            printf '\033[2A' > /dev/tty
            render_menu
          elif [ "$b3" = "66" ] && [ "$idx" -ne 1 ]; then
            idx=1
            printf '\033[2A' > /dev/tty
            render_menu
          fi
        fi
        ;;
    esac
  done

  restore_tty
  trap cleanup EXIT INT TERM
  return "$idx"
}

run_quiet_cmd() {
  log_file="$TMP_ROOT/cmd.log"
  if [ "$VERBOSE" -eq 1 ]; then
    "$@"
    return $?
  fi
  if "$@" >"$log_file" 2>&1; then
    return 0
  else
    rc=$?
    cat "$log_file" >&2
    return "$rc"
  fi
}

switch_dn_version() {
  dn_exe="$1"
  target="$2"
  force_switch="${3:-0}"
  [ -n "$target" ] || return 0

  cur="$(current_dn_version "$dn_exe")"
  if [ "$cur" = "$target" ]; then
    say "✓ DartNative SDK $target ready"
    return 0
  fi

  should_switch=1
  if [ "$force_switch" -eq 0 ] && [ -n "$cur" ]; then
    case "${DNGO_KEEP_DN_VERSION:-}" in
      1|true|TRUE|yes|YES)
        say "▸ Keeping DartNative SDK $cur (DNGO_KEEP_DN_VERSION set)"
        return 0
        ;;
    esac
    if ( : < /dev/tty ) 2>/dev/null; then
      if prompt_select_two \
        "DartNative $cur is installed, but dngo $VERSION requires $target" \
        "Switch to DartNative $target (recommended)" \
        "Keep DartNative $cur (switch later)"; then
        should_switch=1
      else
        should_switch=0
      fi
    else
      say "▸ Switching DartNative SDK $cur → $target (set DNGO_KEEP_DN_VERSION=1 to keep $cur)..."
    fi
  fi

  if [ "$should_switch" -eq 1 ]; then
    if [ "$force_switch" -eq 1 ] || [ -z "$cur" ] || ( : < /dev/tty ) 2>/dev/null; then
      say "▸ Switching DartNative SDK to $target..."
    fi
    if run_quiet_cmd "$dn_exe" use "$target"; then
      say "✓ DartNative SDK $target ready"
    else
      say "! warning: could not switch DartNative SDK to $target (run: dn use $target)"
    fi
  else
    say "▸ Keeping DartNative SDK $cur"
  fi
}

is_dn_installed() {
  resolve_dn_bin_dir >/dev/null 2>&1
}

maybe_install_dartnative() {
  case "${DNGO_SKIP_DN:-}" in
    1|true|TRUE|yes|YES)
      return 0
      ;;
  esac

  if is_dn_installed; then
    dn_bin="$(resolve_dn_bin_dir)"
    if [ -n "$DN_TARGET_VERSION" ]; then
      switch_dn_version "$dn_bin/dn" "$DN_TARGET_VERSION" 0
    else
      say "✓ DartNative SDK ready"
    fi
    return 0
  fi

  dn_label="DartNative SDK"
  if [ -n "$DN_TARGET_VERSION" ]; then
    dn_label="DartNative SDK $DN_TARGET_VERSION"
  fi

  # Resolve the exact versioned SDK archive URL first so we install the required
  # version in a single download instead of downloading latest and switching.
  direct_resolved=0
  if [ -n "$DN_TARGET_VERSION" ] && resolve_direct_dn_sdk "$DN_TARGET_VERSION"; then
    direct_resolved=1
  fi

  say "▸ Installing $dn_label..."
  dn_installer="$TMP_ROOT/dn_install.sh"
  curl -fsSL "$DN_INSTALL_URL" -o "$dn_installer" || die "could not download DartNative installer from $DN_INSTALL_URL"
  dn_log="$TMP_ROOT/dn_install.log"
  if [ "$direct_resolved" -eq 1 ]; then
    if [ "$VERBOSE" -eq 1 ]; then
      DN_SDK_URL="$DN_RESOLVED_SDK_URL" DN_INSTALL_DIR="$DN_DEST" sh "$dn_installer" || die "DartNative SDK installation failed"
    elif ! DN_SDK_URL="$DN_RESOLVED_SDK_URL" DN_INSTALL_DIR="$DN_DEST" sh "$dn_installer" >"$dn_log" 2>&1; then
      cat "$dn_log" >&2
      die "DartNative SDK installation failed"
    fi
  else
    if [ "$VERBOSE" -eq 1 ]; then
      DN_INSTALL_DIR="$DN_DEST" sh "$dn_installer" || die "DartNative SDK installation failed"
    elif ! DN_INSTALL_DIR="$DN_DEST" sh "$dn_installer" >"$dn_log" 2>&1; then
      cat "$dn_log" >&2
      die "DartNative SDK installation failed"
    fi
  fi

  PATH="$PATH:$DN_DEST/bin"
  export PATH
  dn_bin="$(resolve_dn_bin_dir 2>/dev/null || true)"
  if [ -n "$dn_bin" ] && [ -x "$dn_bin/dn" ]; then
    # Verify whether the direct archive already matches the target pin so we
    # never download or switch a second time.
    installed_pin=""
    if [ -r "$DN_DEST/bin/internal/engine.version" ]; then
      installed_pin="$(tr -d ' \t\r\n' < "$DN_DEST/bin/internal/engine.version" 2>/dev/null || true)"
    fi
    if [ "$direct_resolved" -eq 1 ] && [ -n "$DN_RESOLVED_PIN" ] && [ "$installed_pin" = "$DN_RESOLVED_PIN" ]; then
      say "✓ $dn_label installed"
    elif [ -n "$DN_TARGET_VERSION" ]; then
      switch_dn_version "$dn_bin/dn" "$DN_TARGET_VERSION" 1
    else
      say "✓ $dn_label installed"
    fi
  fi
}

resolve_dart_install_bin() {
  if [ -n "${DART_DATA_HOME:-}" ]; then
    printf '%s/install/bin' "$DART_DATA_HOME"
  elif [ "$OS" = "macos" ]; then
    printf '%s/Library/Application Support/Dart/install/bin' "$HOME"
  else
    printf '%s/Dart/install/bin' "${XDG_STATE_HOME:-$HOME/.local/state}"
  fi
}

resolve_profiles() {
  shell_name="${SHELL##*/}"
  case "$shell_name" in
    zsh)
      printf '%s\n' "$HOME/.zshrc"
      ;;
    bash)
      printf '%s\n' "$HOME/.bashrc"
      if [ -f "$HOME/.bash_profile" ]; then
        printf '%s\n' "$HOME/.bash_profile"
      fi
      ;;
    *)
      printf '%s\n' "$HOME/.profile"
      if [ -f "$HOME/.bashrc" ]; then
        printf '%s\n' "$HOME/.bashrc"
      fi
      ;;
  esac
}

UPDATED_PROFILES=""
record_updated_profile() {
  p="$(pretty_path "$1")"
  case ",$UPDATED_PROFILES," in
    *",$p,"*) ;;
    *)
      if [ -z "$UPDATED_PROFILES" ]; then
        UPDATED_PROFILES="$p"
      else
        UPDATED_PROFILES="$UPDATED_PROFILES, $p"
      fi
      ;;
  esac
}

add_to_profiles() {
  dir="$1"
  comment="$2"
  position="${3:-prepend}"
  if [ "$position" = "append" ]; then
    line="export PATH=\"\$PATH:$dir\""
  else
    line="export PATH=\"$dir:\$PATH\""
  fi
  for profile in $PROFILES; do
    if ! grep -Fq -- "$dir" "$profile" 2>/dev/null; then
      printf '\n# %s\n%s\n' "$comment" "$line" >> "$profile"
      record_updated_profile "$profile"
    fi
  done
}

# Check whether another `flutter` binary exists on PATH outside `$1` (so adding
# DartNative's `zero/bin` never shadows stock Flutter).
has_other_flutter() {
  dn_bin="$1"
  ifs_save="$IFS"
  IFS=:
  for d in ${PATH:-}; do
    [ -n "$d" ] || continue
    [ "$d" = "$dn_bin" ] && continue
    if [ -x "$d/flutter" ]; then
      IFS="$ifs_save"
      return 0
    fi
  done
  IFS="$ifs_save"
  return 1
}

OS="$(detect_os)"
ARCH="$(detect_arch)"
TARGET="${OS}-${ARCH}"

if [ "$VERSION" = "latest" ]; then
  VERSION="$(resolve_latest_tag)"
  [ -n "$VERSION" ] || die "no published release found on $REPO yet. Set DNGO_VERSION=vX.Y once one exists."
else
  VERSION="$(normalize_tag "$VERSION")"
fi

# Fetch main's version.json once (used for required DartNative fallback and
# SHA256SUMS.txt verification when installing the current release).
MAIN_VERSION_JSON="$(curl -fsSL --retry 2 "https://raw.githubusercontent.com/${REPO}/main/version.json" 2>/dev/null || true)"
MAIN_VERSION_TAG=""
if [ -n "$MAIN_VERSION_JSON" ]; then
  MAIN_VERSION_TAG="$(printf '%s\n' "$MAIN_VERSION_JSON" | json_string_field tag || true)"
fi

DN_TARGET_VERSION="$(resolve_supported_dn_version 2>/dev/null || true)"

maybe_install_dartnative

DN_BIN_DIR="$(resolve_dn_bin_dir 2>/dev/null || true)"

VERSION_DIR="$DEST/versions/$VERSION"
CACHED_BIN="$VERSION_DIR/dngo"
BIN="$DEST/bin"
ACTIVE_BIN="$BIN/dngo"

mkdir -p "$VERSION_DIR" "$BIN"

if [ ! -s "$CACHED_BIN" ]; then
  ARCHIVE="dngo-${TARGET}.tar.gz"
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
  URL="${BASE_URL}/${ARCHIVE}"

  say "▸ Installing dngo $VERSION ($TARGET)..."
  curl -fsSL --retry 3 "$URL" -o "$TMP_ROOT/$ARCHIVE" || die "download failed: $URL"

  # Verify SHA-256 checksum from per-asset `.sha256` sidecar or `SHA256SUMS.txt`.
  want=""
  if curl -fsSL --retry 2 "$URL.sha256" -o "$TMP_ROOT/sum" 2>/dev/null; then
    want="$(awk '{ print $1; exit }' "$TMP_ROOT/sum")"
  elif [ "$MAIN_VERSION_TAG" = "$VERSION" ] \
    && curl -fsSL --retry 2 "https://raw.githubusercontent.com/${REPO}/main/SHA256SUMS.txt" -o "$TMP_ROOT/sums" 2>/dev/null; then
    want="$(awk -v f="$ARCHIVE" '$2 == f { print $1; exit }' "$TMP_ROOT/sums")"
  fi
  if [ -n "$want" ]; then
    got="$( { shasum -a 256 "$TMP_ROOT/$ARCHIVE" 2>/dev/null || sha256sum "$TMP_ROOT/$ARCHIVE"; } | awk '{ print $1 }' )"
    [ "$want" = "$got" ] || die "checksum mismatch — expected $want, got $got"
  fi

  mkdir -p "$TMP_ROOT/x"
  tar -xzf "$TMP_ROOT/$ARCHIVE" -C "$TMP_ROOT/x"
  [ -f "$TMP_ROOT/x/dngo/dngo" ] || die "unexpected archive layout (no dngo/dngo at the root)"
  chmod +x "$TMP_ROOT/x/dngo/dngo"
  mv "$TMP_ROOT/x/dngo/dngo" "$CACHED_BIN.tmp.$$"
  mv "$CACHED_BIN.tmp.$$" "$CACHED_BIN"

  if [ "$OS" = "macos" ] && command -v xattr >/dev/null 2>&1; then
    xattr -d com.apple.quarantine "$CACHED_BIN" 2>/dev/null || true
  fi
fi

# Atomically replace the active binary.
cp "$CACHED_BIN" "$ACTIVE_BIN.tmp.$$"
chmod +x "$ACTIVE_BIN.tmp.$$"
mv "$ACTIVE_BIN.tmp.$$" "$ACTIVE_BIN"
printf '%s\n' "$VERSION" > "$DEST/current"

if [ "$OS" = "macos" ] && command -v xattr >/dev/null 2>&1; then
  xattr -d com.apple.quarantine "$ACTIVE_BIN" 2>/dev/null || true
fi

# Update shell profile(s) quietly with dngo, dn, and Dart global tool paths.
PROFILES="$(resolve_profiles)"
add_to_profiles "$BIN" "DartNative Go (dngo)" prepend

if [ -n "$DN_BIN_DIR" ]; then
  if has_other_flutter "$DN_BIN_DIR"; then
    add_to_profiles "$DN_BIN_DIR" "DartNative (dn)" append
  else
    add_to_profiles "$DN_BIN_DIR" "DartNative (dn)" prepend
  fi
fi

DART_INSTALL_BIN="$(resolve_dart_install_bin)"
PUB_CACHE_BIN="${PUB_CACHE:-$HOME/.pub-cache}/bin"
add_to_profiles "$DART_INSTALL_BIN" "Dart global tools (dart install)" append
add_to_profiles "$PUB_CACHE_BIN" "Dart pub global tools" append

say "✓ dngo $VERSION installed → $(pretty_path "$ACTIVE_BIN")"
if [ -n "$UPDATED_PROFILES" ]; then
  say "  Updated PATH in $UPDATED_PROFILES — open a new terminal and run: dngo version"
else
  say "  Run: dngo version"
fi
