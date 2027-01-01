#!/bin/sh
# DartNative Go — CLI (`dngo`) installer for Linux and macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
#
# Resolves the target `dngo` release and its supported DartNative SDK version,
# checks whether the DartNative SDK (`dn`) is installed (offering an interactive
# choice to install/switch to the supported version, and installing/switching
# automatically in non-interactive shells unless DNGO_SKIP_DN=1), ensures
# `~/zero/bin` and Dart's global executable directories (`Dart/install/bin` for
# `dart install` and `.pub-cache/bin` for `pub global`) are on your PATH,
# downloads and verifies the matching `dngo` archive from GitHub Releases,
# caches it under ~/.dngo/versions/<tag>/dngo (so `dngo use <version>` can
# switch back without re-downloading), activates it at ~/.dngo/bin/dngo, and
# adds ~/.dngo/bin to your shell profile(s). Re-run any time to update.
#
# Keep POSIX sh — it is piped straight to `sh`.
#
# Env overrides:
#   DNGO_INSTALL_DIR  Install root (default: ~/.dngo)
#   DNGO_VERSION      Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   DNGO_REPO         GitHub owner/repo (default: crazidev/dartnative_go)
#   DNGO_SKIP_DN      Set to 1 or true to skip the DartNative SDK check/install/switch
#   DN_VERSION        Override the target DartNative SDK version (default: release's supported version)
#   DN_INSTALL_DIR    DartNative SDK root (default: ~/zero)
#   DN_INSTALL_URL    DartNative SDK installer URL (default: https://cdn.dartnative.com/install.sh)
set -eu

REPO="${DNGO_REPO:-crazidev/dartnative_go}"
VERSION="${DNGO_VERSION:-latest}"
DEST="${DNGO_INSTALL_DIR:-$HOME/.dngo}"
DN_DEST="${DN_INSTALL_DIR:-$HOME/zero}"
DN_INSTALL_URL="${DN_INSTALL_URL:-https://cdn.dartnative.com/install.sh}"

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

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

# Read a simple top-level string field from JSON text using POSIX awk.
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

# Resolve the DartNative SDK version supported by the target `dngo` release tag.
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

resolve_dn_bin_dir() {
  if [ -x "$DN_DEST/bin/dn" ]; then
    printf '%s' "$DN_DEST/bin"
    return 0
  fi
  dn_cmd="$(command -v dn 2>/dev/null || true)"
  if [ -n "$dn_cmd" ] && [ -x "$dn_cmd" ]; then
    # Resolve symlinks portably (macOS + Linux POSIX sh) to find <sdk>/bin.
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

resolve_dn_dart() {
  dn_bin="$(resolve_dn_bin_dir 2>/dev/null || true)"
  [ -n "$dn_bin" ] || return 1
  if [ -x "$dn_bin/dart" ]; then
    printf '%s' "$dn_bin/dart"
    return 0
  fi
  if [ -x "$dn_bin/cache/dart-sdk/bin/dart" ]; then
    printf '%s' "$dn_bin/cache/dart-sdk/bin/dart"
    return 0
  fi
  return 1
}

current_dn_version() {
  dn_exe="$1"
  ver="$("$dn_exe" releases 2>/dev/null | awk '/in use/ { print $1; exit }' || true)"
  if [ -z "$ver" ]; then
    ver="$("$dn_exe" --version 2>/dev/null | sed -n 's/^DartNative \([0-9][0-9A-Za-z._-]*\).*/\1/p' | head -n1 || true)"
  fi
  printf '%s' "$ver"
}

switch_dn_version() {
  dn_exe="$1"
  target="$2"
  force_switch="${3:-0}"
  [ -n "$target" ] || return 0

  cur="$(current_dn_version "$dn_exe")"
  if [ "$cur" = "$target" ]; then
    say "▸ DartNative SDK (dn) already on supported version $target"
    return 0
  fi

  should_switch=1
  if [ "$force_switch" -eq 0 ] && [ -n "$cur" ] && [ -t 1 ] && ( : < /dev/tty ) 2>/dev/null; then
    say ""
    say "DartNative SDK (dn) is currently on $cur (dngo $VERSION supports DartNative $target)."
    say "  1) Switch DartNative SDK to $target (recommended)"
    say "  2) Keep $cur"
    while :; do
      printf 'Select an option [1/2] (default: 1): ' > /dev/tty
      if ! IFS= read -r choice < /dev/tty; then
        choice="1"
      fi
      case "$choice" in
        ""|1) should_switch=1; break ;;
        2)    should_switch=0; break ;;
        *)    say "  Please enter 1 or 2." ;;
      esac
    done
  elif [ -n "$cur" ]; then
    say "▸ switching DartNative SDK from $cur to supported version $target..."
  else
    say "▸ switching DartNative SDK to supported version $target..."
  fi

  if [ "$should_switch" -eq 1 ]; then
    if "$dn_exe" use "$target"; then
      say "▸ DartNative SDK switched to $target"
    else
      say "▸ warning: could not switch DartNative SDK to $target (run: dn use $target)"
    fi
  else
    say "▸ keeping DartNative SDK $cur"
  fi
}

is_dn_installed() {
  resolve_dn_bin_dir >/dev/null 2>&1
}

maybe_install_dartnative() {
  case "${DNGO_SKIP_DN:-}" in
    1|true|TRUE|yes|YES)
      say "▸ skipping DartNative SDK check (DNGO_SKIP_DN set)"
      return 0
      ;;
  esac

  if is_dn_installed; then
    dn_bin="$(resolve_dn_bin_dir)"
    say "▸ DartNative SDK (dn) already installed at $dn_bin/dn"
    switch_dn_version "$dn_bin/dn" "$DN_TARGET_VERSION" 0
    return 0
  fi

  dn_label="DartNative SDK"
  if [ -n "$DN_TARGET_VERSION" ]; then
    dn_label="DartNative SDK $DN_TARGET_VERSION"
  fi

  should_install=1
  if [ -t 1 ] && ( : < /dev/tty ) 2>/dev/null; then
    say ""
    say "DartNative SDK (dn) is not installed."
    say "  1) Install $dn_label (recommended)"
    say "  2) Skip (install dngo CLI only)"
    while :; do
      printf 'Select an option [1/2] (default: 1): ' > /dev/tty
      if ! IFS= read -r choice < /dev/tty; then
        choice="1"
      fi
      case "$choice" in
        ""|1)
          should_install=1
          break
          ;;
        2)
          should_install=0
          break
          ;;
        *)
          say "  Please enter 1 or 2."
          ;;
      esac
    done
  else
    say "▸ DartNative SDK (dn) not found — installing $dn_label automatically (set DNGO_SKIP_DN=1 to skip)"
  fi

  if [ "$should_install" -eq 1 ]; then
    say "▸ installing DartNative SDK..."
    curl -fsSL "$DN_INSTALL_URL" | sh
    PATH="$PATH:$DN_DEST/bin"
    export PATH
    dn_bin="$(resolve_dn_bin_dir 2>/dev/null || true)"
    if [ -n "$dn_bin" ] && [ -x "$dn_bin/dn" ]; then
      switch_dn_version "$dn_bin/dn" "$DN_TARGET_VERSION" 1
    fi
  else
    say "▸ skipping DartNative SDK installation"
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
      say "▸ added $dir to PATH in $profile"
    else
      say "▸ $dir already configured in $profile"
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

# Fetch main's version.json once (used for supported DartNative fallback and
# SHA256SUMS.txt verification when installing the current release).
MAIN_VERSION_JSON="$(curl -fsSL --retry 2 "https://raw.githubusercontent.com/${REPO}/main/version.json" 2>/dev/null || true)"
MAIN_VERSION_TAG=""
if [ -n "$MAIN_VERSION_JSON" ]; then
  MAIN_VERSION_TAG="$(printf '%s\n' "$MAIN_VERSION_JSON" | json_string_field tag || true)"
fi

DN_TARGET_VERSION="$(resolve_supported_dn_version 2>/dev/null || true)"

maybe_install_dartnative

# Resolve DartNative's own `dart` binary explicitly so stock Flutter or system
# `dart` earlier on PATH is never picked by mistake.
DN_BIN_DIR="$(resolve_dn_bin_dir 2>/dev/null || true)"
DN_DART="$(resolve_dn_dart 2>/dev/null || true)"
if [ -n "$DN_DART" ]; then
  say "▸ detected DartNative Dart SDK at $DN_DART"
  PATH_DART="$(command -v dart 2>/dev/null || true)"
  if [ -n "$PATH_DART" ] && [ "$PATH_DART" != "$DN_DART" ]; then
    say "▸ another dart is earlier on PATH ($PATH_DART); DartNative tools will use $DN_DART"
  fi
fi

VERSION_DIR="$DEST/versions/$VERSION"
CACHED_BIN="$VERSION_DIR/dngo"
BIN="$DEST/bin"
ACTIVE_BIN="$BIN/dngo"

mkdir -p "$VERSION_DIR" "$BIN"

if [ -s "$CACHED_BIN" ]; then
  say "▸ reusing cached dngo ($TARGET, $VERSION)"
else
  ARCHIVE="dngo-${TARGET}.tar.gz"
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
  URL="${BASE_URL}/${ARCHIVE}"

  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT INT TERM

  say "▸ downloading dngo ($TARGET, $VERSION)"
  curl -fsSL --retry 3 "$URL" -o "$TMP/$ARCHIVE" || die "download failed: $URL"

  # Verify the SHA-256 checksum from a per-asset `.sha256` sidecar or from the
  # repo's `SHA256SUMS.txt` when installing the current release.
  want=""
  if curl -fsSL --retry 2 "$URL.sha256" -o "$TMP/sum" 2>/dev/null; then
    want="$(awk '{ print $1; exit }' "$TMP/sum")"
  elif [ "$MAIN_VERSION_TAG" = "$VERSION" ] \
    && curl -fsSL --retry 2 "https://raw.githubusercontent.com/${REPO}/main/SHA256SUMS.txt" -o "$TMP/sums" 2>/dev/null; then
    want="$(awk -v f="$ARCHIVE" '$2 == f { print $1; exit }' "$TMP/sums")"
  fi
  if [ -n "$want" ]; then
    got="$( { shasum -a 256 "$TMP/$ARCHIVE" 2>/dev/null || sha256sum "$TMP/$ARCHIVE"; } | awk '{ print $1 }' )"
    [ "$want" = "$got" ] || die "checksum mismatch — expected $want, got $got"
    say "  checksum verified"
  fi

  say "▸ caching in $VERSION_DIR"
  mkdir -p "$TMP/x"
  tar -xzf "$TMP/$ARCHIVE" -C "$TMP/x"
  [ -f "$TMP/x/dngo/dngo" ] || die "unexpected archive layout (no dngo/dngo at the root)"
  chmod +x "$TMP/x/dngo/dngo"
  mv "$TMP/x/dngo/dngo" "$CACHED_BIN.tmp.$$"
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

case ":${PATH-}:" in
  *":$BIN:"*) ON_PATH=1 ;;
  *)          ON_PATH=0 ;;
esac

# Add to the user's shell rc file(s). A piped `| sh` runs in a subshell and
# cannot export into the caller's session, so updating the rc file(s) is how
# `dngo`, `dn`, and global Dart CLI tools survive the install.
PROFILES="$(resolve_profiles)"

LINE="export PATH=\"$BIN:\$PATH\""
add_to_profiles "$BIN" "DartNative Go (dngo)" prepend

# Self-heal `~/zero/bin` on PATH whenever DartNative is installed (including
# recovery from an interrupted prior install or manual SDK unpack).
if [ -n "$DN_BIN_DIR" ]; then
  if has_other_flutter "$DN_BIN_DIR"; then
    add_to_profiles "$DN_BIN_DIR" "DartNative (dn)" append
  else
    add_to_profiles "$DN_BIN_DIR" "DartNative (dn)" prepend
  fi
fi

# Ensure Dart's global executable directories are on PATH (`dart install` first,
# ahead of legacy `dart pub global activate`).
DART_INSTALL_BIN="$(resolve_dart_install_bin)"
PUB_CACHE_BIN="${PUB_CACHE:-$HOME/.pub-cache}/bin"
add_to_profiles "$DART_INSTALL_BIN" "Dart global tools (dart install)" append
add_to_profiles "$PUB_CACHE_BIN" "Dart pub global tools" append

say ""
say "✓ dngo $VERSION ($TARGET) installed to $ACTIVE_BIN"
say ""
if [ "$ON_PATH" -eq 0 ]; then
  say "  Open a new terminal (or run: $LINE), then:"
else
  say "▸ a terminal opened before this install keeps its old PATH: open a new one, or run $ACTIVE_BIN by path"
  say "  Next:"
fi
say "    dngo version"
say "    dngo use --list"
say "    dngo start"
