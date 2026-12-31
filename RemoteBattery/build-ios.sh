#!/bin/sh
# Builds libminiwatts_rp.a for aarch64-apple-ios on a Mac and copies it to
# RemoteBattery/lib/ios/, where the Xcode target links it from.
#   ./RemoteBattery/build-ios.sh
# Needs rustup with the aarch64-apple-ios target (`rustup target add aarch64-apple-ios`).
set -eu
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
TC="$(rustup run stable rustc --print sysroot)/bin"
export PATH="$TC:$PATH" RUSTC="$TC/rustc"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
# Keep the builder's paths out of the library (verify-clean.sh greps the ipa for /Users/).
# The encoded form separates flags with 0x1f instead of a space, so a path may contain one.
# It replaces the flags in .cargo/config.toml, hence the repeated `--cfg aes_armv8`.
SEP=$(printf '\037')
export CARGO_ENCODED_RUSTFLAGS="--cfg${SEP}aes_armv8${SEP}--remap-path-prefix=$HOME=/build${SEP}--remap-path-prefix=$PWD=/MiniWatts/RemoteBattery"
cargo build --release --locked --lib --target aarch64-apple-ios
mkdir -p lib/ios
cp "$CARGO_TARGET_DIR/aarch64-apple-ios/release/libminiwatts_rp.a" lib/ios/
ls -l lib/ios/libminiwatts_rp.a
