#!/usr/bin/env bash
# Runs the unit tests and the headless milestone workflow.
#
# macOS: builds everything (including the Metal renderer and both apps), runs `swift test`.
# Linux: builds and tests the Foundation-only engine modules (the apps are macOS-only).
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> swift build"
swift build

echo "==> tests"
LOG="$(mktemp "${TMPDIR:-/tmp}/hcganim-test.XXXXXX")"
status=0
swift test >"$LOG" 2>&1 || status=$?
if grep -qE "Executed [1-9][0-9]* tests" "$LOG"; then
  [[ $status -eq 0 ]] || { cat "$LOG"; exit "$status"; }
  grep -E "Executed [0-9]+ tests" "$LOG" | tail -1
elif [[ $status -ne 0 ]] && ! grep -q "no tests found" "$LOG"; then
  cat "$LOG"
  exit "$status"
else
  # Some repackaged Linux toolchains build the XCTest bundle but do not run it; run it directly.
  swift build --product AnimationStudioPackageTests
  "$(swift build --show-bin-path)/AnimationStudioPackageTests.xctest" 2>&1 | tee "$LOG" | grep -E "error|Executed [0-9]+ tests" | tail -20
  grep -qE "Executed [1-9][0-9]* tests, with 0 failures" "$LOG" || { echo "error: XCTest did not pass" >&2; exit 1; }
fi
rm -f "$LOG"

echo "==> headless workflow (new project → objects → keyframes → save → reopen → export → play)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hcganim-workflow.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
"$(swift build --show-bin-path)/hcganim" workflow "$WORK"

echo "==> sample package"
"$(swift build --show-bin-path)/hcganim" sample "$WORK/sample"
"$(swift build --show-bin-path)/hcganim" export "$WORK/sample/HCG Orbit.animstudio" "$WORK/out" --version 1.0.0
"$(swift build --show-bin-path)/hcganim" validate "$WORK/out/HCG Orbit-1.0.0.hcganim"
echo "All checks passed."
