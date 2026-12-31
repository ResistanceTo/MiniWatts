#!/bin/bash
# Runs every test that needs no device. CI runs this, and nothing else, so that a green
# run here and a green run there mean the same thing.
#
#   ./scripts/test.sh             all of them
#   ./scripts/test.sh swift       Core/ and Shared/, on macOS (the MiniWattsTests target)
#   ./scripts/test.sh rust        the pairing library in RemoteBattery/
#   ./scripts/test.sh pairing     Swift calling that library through its C interface
set -euo pipefail

cd "$(dirname "$0")/.."

# As in build-ios.sh: Xcode and CI steps start without a login shell's PATH.
export PATH="/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
CARGO_TARGET="${CARGO_TARGET_DIR:-$PWD/RemoteBattery/target}"

swift_tests() {
  echo "==> Core and Shared"
  xcodebuild test \
    -project MiniWatts.xcodeproj \
    -scheme MiniWattsTests \
    -destination 'platform=macOS' \
    -derivedDataPath build/DerivedData-tests \
    -quiet
}

rust_tests() {
  echo "==> RemoteBattery"
  cargo test --manifest-path RemoteBattery/Cargo.toml --locked
}

# A program of its own rather than part of the Xcode target, which would otherwise need
# the Rust library before it could build at all.
pairing_tests() {
  echo "==> Swift → C → Rust"
  cargo build --manifest-path RemoteBattery/Cargo.toml --locked --lib
  mkdir -p build
  xcrun swiftc -swift-version 6 -default-isolation MainActor -D PAIRED_BATTERY \
    -I RemoteBattery/include -L "$CARGO_TARGET/debug" \
    Core/Pairing/*.swift Shared/*/*.swift RemoteBattery/swift-tests/PairingImportTests.swift \
    -o build/pairing-tests
  build/pairing-tests
}

case "${1:-all}" in
  swift) swift_tests ;;
  rust) rust_tests ;;
  pairing) pairing_tests ;;
  all) swift_tests; rust_tests; pairing_tests ;;
  *) echo "usage: $0 [swift|rust|pairing]" >&2; exit 1 ;;
esac
