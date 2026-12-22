#!/usr/bin/env bash
# Builds precompiled XCFrameworks for all third-party CocoaPods used by
# dartnative_go so `dn run` and `dn build ios` skip compiling 25+ pods from
# source on clean builds.
#
# Usage (macOS with Xcode & CocoaPods):
#   bash tool/prebuilt/build_ios_prebuilt_pods.sh
#
# Optional env vars:
#   DNGO_PREBUILT_OUT_DIR     Directory for the output .tar.gz + .sha256
#                             (default: build/prebuilt/ios)
#   DNGO_PREBUILT_FINGERPRINT Override computed fingerprint
#   DNGO_DN_RELEASE           Override DartNative release string
#   DNGO_PREBUILT_NO_INSTALL  Set to 1 to skip installing into ~/.dngo/prebuilt

set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: build_ios_prebuilt_pods.sh requires macOS with Xcode." >&2
  exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO_ROOT"

FINGERPRINT="${DNGO_PREBUILT_FINGERPRINT:-$(ruby tool/prebuilt/ios_prebuilt_pods.rb --fingerprint "$REPO_ROOT")}"
DN_RELEASE="${DNGO_DN_RELEASE:-$(sed -n 's/^# Built with DartNative \([^ ]*\)\.$/\1/p' dn_plugins.lock | head -1)}"
DN_RELEASE="${DN_RELEASE:-unknown}"
XCODE_VERSION="$(xcodebuild -version | sed -n '1s/^Xcode //p')"

OUT_ROOT="${DNGO_PREBUILT_OUT_DIR:-$REPO_ROOT/build/prebuilt/ios}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dngo_prebuilt_ios.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

BUNDLE_DIR="$WORK_DIR/bundle"
ARCHIVE_NAME="dngo-ios-prebuilt-pods-${FINGERPRINT}.tar.gz"
ARCHIVE_PATH="$OUT_ROOT/$ARCHIVE_NAME"

echo "▸ Building prebuilt iOS pods"
echo "  Fingerprint: $FINGERPRINT"
echo "  DartNative:  $DN_RELEASE"
echo "  Xcode:       $XCODE_VERSION"
echo "  Output:      $ARCHIVE_PATH"

# 1. Ensure DartNative iOS engine artifacts & plugin symlinks are up to date.
dn pub get
dn precache --ios

# 2. Install source pods (explicitly disabling prebuilt hook).
echo "▸ Running pod install (source mode)..."
DN_USE_PRECOMPILED_MODULES=0 pod install --project-directory=ios

# 3. Compile all pods for iOS device (arm64) in a single pass.
echo "▸ Compiling Pods-Runner for iphoneos (arm64)..."
xcodebuild \
  -project ios/Pods/Pods.xcodeproj \
  -scheme Pods-Runner \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  SYMROOT="$WORK_DIR/sym-iphoneos" \
  OBJROOT="$WORK_DIR/obj-iphoneos" \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  ONLY_ACTIVE_ARCH=NO \
  SKIP_INSTALL=NO \
  CODE_SIGNING_ALLOWED=NO \
  build | tail -n 40

# 4. Compile all pods for iOS Simulator (arm64 + x86_64) in a single pass.
echo "▸ Compiling Pods-Runner for iphonesimulator (arm64 + x86_64)..."
xcodebuild \
  -project ios/Pods/Pods.xcodeproj \
  -scheme Pods-Runner \
  -configuration Release \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  ARCHS="arm64 x86_64" \
  VALID_ARCHS="arm64 x86_64" \
  EXCLUDED_ARCHS="i386" \
  SYMROOT="$WORK_DIR/sym-iphonesimulator" \
  OBJROOT="$WORK_DIR/obj-iphonesimulator" \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  ONLY_ACTIVE_ARCH=NO \
  SKIP_INSTALL=NO \
  CODE_SIGNING_ALLOWED=NO \
  build | tail -n 40

# 5. Package compiled .framework pairs into XCFrameworks + drop-in podspecs.
echo "▸ Packaging XCFrameworks..."
ruby tool/prebuilt/package_ios_prebuilt_pods.rb \
  --ios-dir "$REPO_ROOT/ios" \
  --iphoneos-dir "$WORK_DIR/sym-iphoneos/Release-iphoneos" \
  --iphonesimulator-dir "$WORK_DIR/sym-iphonesimulator/Release-iphonesimulator" \
  --output-dir "$BUNDLE_DIR" \
  --fingerprint "$FINGERPRINT" \
  --dn-release "$DN_RELEASE" \
  --xcode-version "$XCODE_VERSION"

# 6. Tar + checksum.
mkdir -p "$OUT_ROOT"
tar -czf "$ARCHIVE_PATH" -C "$BUNDLE_DIR" .
(cd "$OUT_ROOT" && shasum -a 256 "$ARCHIVE_NAME" > "${ARCHIVE_NAME}.sha256")

echo "✓ Created $ARCHIVE_PATH ($(du -h "$ARCHIVE_PATH" | awk '{print $1}'))"
cat "${ARCHIVE_PATH}.sha256"

# 7. Optionally install into ~/.dngo/prebuilt for immediate local `dn run`.
if [ "${DNGO_PREBUILT_NO_INSTALL:-0}" != "1" ]; then
  INSTALL_ROOT="${DNGO_INSTALL_DIR:-$HOME/.dngo}/prebuilt/ios/$FINGERPRINT"
  rm -rf "$INSTALL_ROOT"
  mkdir -p "$INSTALL_ROOT"
  tar -xzf "$ARCHIVE_PATH" -C "$INSTALL_ROOT"
  mkdir -p "$REPO_ROOT/ios/.prebuilt_pods"
  cat > "$REPO_ROOT/ios/.prebuilt_pods/active.json" <<EOF
{
  "fingerprint": "$FINGERPRINT",
  "path": "$INSTALL_ROOT"
}
EOF
  echo "✓ Installed & activated prebuilt pods at $INSTALL_ROOT"
fi
