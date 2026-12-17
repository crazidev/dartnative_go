#!/bin/sh
# DartNative Go — CLI (`dngo`) installer for Linux and macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
#
# Detects your OS and CPU architecture, downloads the matching `dngo` archive
# from the unified DartNative Go GitHub Release (`v*`), caches it under
# ~/.dngo/versions/<tag>/dngo (so `dngo use <version>` can switch back without
# re-downloading), activates it at ~/.dngo/bin/dngo, and adds ~/.dngo/bin to
# your PATH. Re-run any time to update.
#
# Keep POSIX sh — it is piped straight to `sh`.
#
# Env overrides:
#   DNGO_INSTALL_DIR  Install root (default: ~/.dngo)
#   DNGO_VERSION      Release version/tag to install (default: latest, e.g. 1.0 or v1.0)
#   DNGO_REPO         GitHub owner/repo (default: crazidev/dartnative_go)
set -eu

REPO="${DNGO_REPO:-crazidev/dartnative_go}"
VERSION="${DNGO_VERSION:-latest}"
DEST="${DNGO_INSTALL_DIR:-$HOME/.dngo}"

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

OS="$(detect_os)"
ARCH="$(detect_arch)"
TARGET="${OS}-${ARCH}"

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
# `dngo` survives the install.
SHELL_NAME="${SHELL:-}"
SHELL_NAME="${SHELL_NAME##*/}"
case "$SHELL_NAME" in
  zsh)  PROFILE="$HOME/.zshrc" ;;
  bash) if [ -f "$HOME/.bash_profile" ]; then PROFILE="$HOME/.bash_profile"; else PROFILE="$HOME/.bashrc"; fi ;;
  *)    PROFILE="$HOME/.profile" ;;
esac

LINE="export PATH=\"$BIN:\$PATH\""
if ! grep -qs -- "$BIN" "$PROFILE" 2>/dev/null; then
  printf '\n# DartNative Go (dngo)\n%s\n' "$LINE" >> "$PROFILE"
  say "▸ added $BIN to PATH in $PROFILE"
else
  say "▸ PATH already configured in $PROFILE"
fi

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
