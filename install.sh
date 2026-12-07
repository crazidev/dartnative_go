#!/bin/sh
# DartNative Go — CLI (`dngo`) installer for Linux and macOS.
#
#   curl -fsSL https://github.com/crazidev/dartnative_go/releases/latest/download/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
#
# Detects your OS and CPU architecture, downloads the matching `dngo` archive
# from GitHub Releases, unpacks it to ~/.dngo, and adds ~/.dngo/bin to your PATH.
# Re-run any time to update.
#
# Keep POSIX sh — it is piped straight to `sh`.
#
# Env overrides:
#   DNGO_INSTALL_DIR  Install root (default: ~/.dngo)
#   DNGO_VERSION      Release tag to install (default: latest, e.g. v0.1.0)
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

detect_os() {
  raw_os="$(uname -s)"
  case "$raw_os" in
    Linux)  printf 'linux' ;;
    Darwin) printf 'macos' ;;
    *)
      die "unsupported operating system: $raw_os (use the Windows zip from https://github.com/$REPO/releases)"
      ;;
  esac
}

detect_arch() {
  raw_arch="$(uname -m)"
  case "$raw_arch" in
    x86_64|amd64)   printf 'x64' ;;
    aarch64|arm64)  printf 'arm64' ;;
    armv7l|armv7*)  printf 'arm' ;;
    riscv64)        printf 'riscv64' ;;
    i386|i686)
      die "32-bit x86 ($raw_arch) is not supported by Dart AOT binaries (on iOS, use an ARM64 Linux environment such as UTM or iSH+)"
      ;;
    *)
      die "unsupported CPU architecture: $raw_arch"
      ;;
  esac
}

OS="$(detect_os)"
ARCH="$(detect_arch)"
TARGET="${OS}-${ARCH}"

if [ "$OS" = "macos" ] && [ "$ARCH" != "arm64" ] && [ "$ARCH" != "x64" ]; then
  die "unsupported macOS architecture: $ARCH"
fi

ARCHIVE="dngo-${TARGET}.tar.gz"
if [ "$VERSION" = "latest" ]; then
  BASE_URL="https://github.com/${REPO}/releases/latest/download"
else
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
fi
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

say "▸ unpacking to $DEST"
mkdir -p "$TMP/x"
tar -xzf "$TMP/$ARCHIVE" -C "$TMP/x"
[ -d "$TMP/x/dngo" ] || die "unexpected archive layout (no dngo/ at the root)"
chmod +x "$TMP/x/dngo/dngo"

mkdir -p "$(dirname "$DEST")"
STAGE="${DEST}.tmp.$$"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin"
mv "$TMP/x/dngo" "$STAGE/runtime"
ln -sf "$DEST/runtime/dngo" "$STAGE/bin/dngo"

rm -rf "$DEST"
mv "$STAGE" "$DEST"

if [ "$OS" = "macos" ] && command -v xattr >/dev/null 2>&1; then
  xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
fi

BIN="$DEST/bin"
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

if [ "$OS" = "linux" ] && [ -e /etc/alpine-release ]; then
  if [ ! -e /lib/ld-linux-aarch64.so.1 ] && [ ! -e /lib64/ld-linux-x86-64.so.2 ]; then
    say "▸ Alpine Linux detected: install gcompat once before running dngo:"
    say "    apk add gcompat"
  fi
fi

say ""
say "✓ dngo ($TARGET) installed to $DEST"
say ""
if [ "$ON_PATH" -eq 0 ]; then
  say "  Open a new terminal (or run: $LINE), then:"
else
  say "▸ a terminal opened before this install keeps its old PATH: open a new one, or run $BIN/dngo by path"
  say "  Next:"
fi
say "    dngo version"
say "    dngo start"
