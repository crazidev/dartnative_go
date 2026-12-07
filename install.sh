#!/bin/sh
# DartNative Go (`dngo`) installer for Linux and macOS.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
#   curl -fsSL https://github.com/crazidev/dartnative_go/releases/latest/download/install.sh | sh
#
# Optional environment variables:
#   DNGO_VERSION      Release tag to install (default: latest, e.g. v0.1.0)
#   DNGO_REPO         GitHub owner/repo (default: crazidev/dartnative_go)
#   DNGO_BIN_DIR      Directory for the `dngo` symlink (default: /usr/local/bin if root, else ~/.local/bin)
#   DNGO_INSTALL_DIR  Directory for the installed bundle (default: /usr/local/lib/dngo if root, else ~/.local/share/dngo)

set -eu

REPO="${DNGO_REPO:-crazidev/dartnative_go}"
VERSION="${DNGO_VERSION:-latest}"

say() {
  printf '%s\n' "$*"
}

err() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || err "required command not found: $1"
}

detect_os() {
  raw_os="$(uname -s)"
  case "$raw_os" in
    Linux)  printf 'linux' ;;
    Darwin) printf 'macos' ;;
    *)
      err "unsupported operating system: $raw_os (use the Windows zip from https://github.com/$REPO/releases)"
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
      err "32-bit x86 ($raw_arch) is not supported by Dart AOT binaries. On iOS, use an ARM64 Linux environment (such as UTM or iSH+)."
      ;;
    *)
      err "unsupported CPU architecture: $raw_arch"
      ;;
  esac
}

verify_checksum() {
  archive_path="$1"
  checksum_path="$2"

  expected="$(awk '{print $1; exit}' "$checksum_path")"
  if [ -z "$expected" ]; then
    err "empty checksum file"
  fi

  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "$archive_path" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    actual="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
  else
    say "warning: neither sha256sum nor shasum found; skipping checksum verification"
    return 0
  fi

  if [ "$expected" != "$actual" ]; then
    err "checksum mismatch for $archive_path (expected $expected, got $actual)"
  fi
}

main() {
  need_cmd curl
  need_cmd tar

  os="$(detect_os)"
  arch="$(detect_arch)"
  target="${os}-${arch}"

  if [ "$os" = "macos" ] && [ "$arch" != "arm64" ] && [ "$arch" != "x64" ]; then
    err "unsupported macOS architecture: $arch"
  fi

  if [ "$(id -u)" -eq 0 ]; then
    bin_dir="${DNGO_BIN_DIR:-/usr/local/bin}"
    install_dir="${DNGO_INSTALL_DIR:-/usr/local/lib/dngo}"
  else
    bin_dir="${DNGO_BIN_DIR:-$HOME/.local/bin}"
    install_dir="${DNGO_INSTALL_DIR:-$HOME/.local/share/dngo}"
  fi

  archive="dngo-${target}.tar.gz"
  if [ "$VERSION" = "latest" ]; then
    base_url="https://github.com/${REPO}/releases/latest/download"
  else
    base_url="https://github.com/${REPO}/releases/download/${VERSION}"
  fi

  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' EXIT INT TERM

  say "Downloading dngo (${target}, ${VERSION}) from ${REPO}..."
  curl -fsSL --retry 3 "${base_url}/${archive}" -o "${tmp_dir}/${archive}"
  curl -fsSL --retry 3 "${base_url}/${archive}.sha256" -o "${tmp_dir}/${archive}.sha256"

  verify_checksum "${tmp_dir}/${archive}" "${tmp_dir}/${archive}.sha256"

  tar -xzf "${tmp_dir}/${archive}" -C "${tmp_dir}"
  if [ ! -x "${tmp_dir}/dngo/dngo" ]; then
    chmod +x "${tmp_dir}/dngo/dngo"
  fi

  mkdir -p "$(dirname "$install_dir")" "$bin_dir"
  stage_dir="${install_dir}.tmp.$$"
  rm -rf "$stage_dir"
  mv "${tmp_dir}/dngo" "$stage_dir"
  rm -rf "$install_dir"
  mv "$stage_dir" "$install_dir"

  if [ "$os" = "macos" ] && command -v xattr >/dev/null 2>&1; then
    xattr -dr com.apple.quarantine "$install_dir" 2>/dev/null || true
  fi

  ln -sf "${install_dir}/dngo" "${bin_dir}/dngo"

  say ""
  say "Installed dngo (${target}) to ${bin_dir}/dngo"

  if [ "$os" = "linux" ] && [ -e /etc/alpine-release ]; then
    if [ ! -e /lib/ld-linux-aarch64.so.1 ] && [ ! -e /lib64/ld-linux-x86-64.so.2 ]; then
      say "Note (Alpine Linux): install gcompat once before running dngo:"
      say "  apk add gcompat"
    fi
  fi

  case ":${PATH}:" in
    *":${bin_dir}:"*)
      "${bin_dir}/dngo" version || true
      ;;
    *)
      say ""
      say "Add ${bin_dir} to your PATH to run 'dngo' from anywhere:"
      say "  export PATH=\"${bin_dir}:\$PATH\""
      ;;
  esac
}

main "$@"
