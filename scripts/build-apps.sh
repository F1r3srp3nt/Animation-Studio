#!/usr/bin/env bash
# Builds AnimationStudio.app and AnimationPlayerSample.app into ./build (macOS only).
#
#   scripts/build-apps.sh              release build for this Mac's architecture
#   scripts/build-apps.sh --universal  arm64 + x86_64
#   scripts/build-apps.sh --debug      debug build
#
# Bundles are ad-hoc signed for local development. They are not Developer ID signed,
# not notarized and not published anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

fail() { echo "error: $*" >&2; exit 1; }
[[ "$(uname)" == "Darwin" ]] || fail "build-apps.sh must run on macOS (found $(uname)). On Linux use scripts/test.sh."
for t in swift codesign plutil; do
  command -v "$t" >/dev/null || fail "'$t' is required. Install Xcode 16 or later (or the Command Line Tools: xcode-select --install)."
done

CONFIG=release
ARCH_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --universal) ARCH_ARGS=(--arch arm64 --arch x86_64) ;;
    --debug) CONFIG=debug ;;
    *) fail "unknown option $arg" ;;
  esac
done

OUT="${HCG_BUILD_DIR:-$ROOT/build}"
mkdir -p "$OUT"
BUILD_NUMBER="${HCG_BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
VERSION=$(grep -o 'string = "[^"]*"' Sources/HCGAnimationCore/Model/Compatibility.swift | head -1 | cut -d'"' -f2)

build_app() {
  local product="$1" bundle_name="$2" plist="$3"
  echo "==> swift build $product ($CONFIG ${ARCH_ARGS[*]:-native})"
  swift build -c "$CONFIG" --product "$product" "${ARCH_ARGS[@]}"
  local bin
  bin="$(swift build -c "$CONFIG" --product "$product" "${ARCH_ARGS[@]}" --show-bin-path)"
  [[ -x "$bin/$product" ]] || fail "$bin/$product was not produced"

  local app="$OUT/$bundle_name"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$bin/$product" "$app/Contents/MacOS/$product"
  cp "$plist" "$app/Contents/Info.plist"
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$app/Contents/Info.plist"
  printf 'APPL????' > "$app/Contents/PkgInfo"
  plutil -lint "$app/Contents/Info.plist" >/dev/null || fail "Info.plist for $product is invalid"
  [[ "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" == "$product" ]] || fail "CFBundleExecutable mismatch"
  codesign --force --sign - --timestamp=none "$app"
  codesign --verify --strict "$app" || fail "signature of $bundle_name does not verify"
  echo "    $app"
}

build_app AnimationStudio AnimationStudio.app Packaging/AnimationStudio/Info.plist
build_app AnimationPlayerSample AnimationPlayerSample.app Packaging/AnimationPlayerSample/Info.plist

echo "==> done (version $VERSION, build $BUILD_NUMBER)"
echo "    open \"$OUT/AnimationStudio.app\""
