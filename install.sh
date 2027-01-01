#!/bin/sh
# DartNative Go — CLI (`dngo`) installer for Linux and macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
#
# Checks whether the DartNative SDK (`dn`) is installed (offering an interactive
# choice to install or skip it, and installing automatically in non-interactive
# shells unless DNGO_SKIP_DN=1), adds Dart's global executable directories
# (`Dart/install/bin` for `dart install` and `.pub-cache/bin` for `pub global`)
# to your PATH, downloads the matching `dngo` archive from the unified DartNative
# Go GitHub Release (`v*`), caches it under ~/.dngo/versions/<tag>/dngo (so
# `dngo use <version>` can switch back without re-downloading), activates it at
# ~/.dngo/bin/dngo, and adds ~/.dngo/bin to your PATH. Re-run any time to update.
#
# Keep POSIX sh — it is piped straight to `sh`.
#
# Env overrides:
#   DNGO_INSTALL_DIR  Install root (default: ~/.dngo)
#   DNGO_VERSION      Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   DNGO_REPO         GitHub owner/repo (default: crazidev/dartnative_go)
#   DNGO_SKIP_DN      Set to 1 or true to skip the DartNative SDK check/install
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
    return 0
  fi

  should_install=1
  if [ -t 1 ] && ( : < /dev/tty ) 2>/dev/null; then
    say ""
    say "DartNative SDK (dn) is not installed."
    say "  1) Install DartNative SDK (recommended)"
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
    say "▸ DartNative SDK (dn) not found — installing automatically (set DNGO_SKIP_DN=1 to skip)"
  fi

  if [ "$should_install" -eq 1 ]; then
    say "▸ installing DartNative SDK..."
    curl -fsSL "$DN_INSTALL_URL" | sh
    PATH="$PATH:$DN_DEST/bin"
    export PATH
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

add_to_profile() {
  dir="$1"
  comment="$2"
  position="${3:-prepend}"
  if [ "$position" = "append" ]; then
    line="export PATH=\"\$PATH:$dir\""
  else
    line="export PATH=\"$dir:\$PATH\""
  fi
  if ! grep -Fq -- "$dir" "$PROFILE" 2>/dev/null; then
    printf '\n# %s\n%s\n' "$comment" "$line" >> "$PROFILE"
    say "▸ added $dir to PATH in $PROFILE"
  else
    say "▸ $dir already configured in $PROFILE"
  fi
}

OS="$(detect_os)"
ARCH="$(detect_arch)"
TARGET="${OS}-${ARCH}"

maybe_install_dartnative

# Resolve DartNative's own `dart` binary explicitly so stock Flutter or system
# `dart` earlier on PATH is never picked by mistake.
DN_DART="$(resolve_dn_dart 2>/dev/null || true)"
if [ -n "$DN_DART" ]; then
  say "▸ detected DartNative Dart SDK at $DN_DART"
  PATH_DART="$(command -v dart 2>/dev/null || true)"
  if [ -n "$PATH_DART" ] && [ "$PATH_DART" != "$DN_DART" ]; then
    say "▸ another dart is earlier on PATH ($PATH_DART); DartNative tools will use $DN_DART"
  fi
fi

if [ "$VERSION" = "latest" ]; then
  VERSION="$(resolve_latest_tag)"
  [ -n "$VERSION" ] || die "no published release found on $REPO yet. Set DNGO_VERSION=vX.Y once one exists."
else
  VERSION="$(normalize_tag "$VERSION")"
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

  # Verify the checksum when one is published next to the tarball.
  if curl -fsSL --retry 3 "$URL.sha256" -o "$TMP/sum" 2>/dev/null; then
    want="$(cut -d' ' -f1 < "$TMP/sum")"
    got="$( { shasum -a 256 "$TMP/$ARCHIVE" 2>/dev/null || sha256sum "$TMP/$ARCHIVE"; } | cut -d' ' -f1 )"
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

# Add to the profile of the user's login shell. A piped `| sh` runs in a
# subshell and cannot export into the caller's session, so this is the only way
# `dngo` and global Dart CLI tools survive the install.
SHELL_NAME="${SHELL:-}"
SHELL_NAME="${SHELL_NAME##*/}"
case "$SHELL_NAME" in
  zsh)  PROFILE="$HOME/.zshrc" ;;
  bash) if [ -f "$HOME/.bash_profile" ]; then PROFILE="$HOME/.bash_profile"; else PROFILE="$HOME/.bashrc"; fi ;;
  *)    PROFILE="$HOME/.profile" ;;
esac

LINE="export PATH=\"$BIN:\$PATH\""
add_to_profile "$BIN" "DartNative Go (dngo)" prepend

# Ensure Dart's global executable directories are on PATH (`dart install` first,
# ahead of legacy `dart pub global activate`).
DART_INSTALL_BIN="$(resolve_dart_install_bin)"
PUB_CACHE_BIN="${PUB_CACHE:-$HOME/.pub-cache}/bin"
add_to_profile "$DART_INSTALL_BIN" "Dart global tools (dart install)" append
add_to_profile "$PUB_CACHE_BIN" "Dart pub global tools" append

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
