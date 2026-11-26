#!/bin/zsh
# Builds the idevice FFI static library for iOS (arm64) and copies it, with its
# header, into Vendor/idevice. Also copies Xcode's iOS Developer Disk Image into
# the app resources so the app can mount it on the phone.
set -euo pipefail

ROOT="${0:A:h:h}"
SRC="$ROOT/Vendor/idevice-src"
OUT="$ROOT/Vendor/idevice"
DDI_SRC="/Library/Developer/DeveloperDiskImages/iOS_DDI/Restore"
DDI_DST="$ROOT/ElseWhere/Resources/DDI"

export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

if [[ ! -d "$SRC" ]]; then
  git clone --depth 1 https://github.com/jkcoxson/idevice.git "$SRC"
fi

rustup target add aarch64-apple-ios aarch64-apple-ios-sim >/dev/null

cd "$SRC/ffi"
# LTO is turned off so the archive holds machine code that Apple's linker can
# read (Rust's LLVM is newer than Xcode's, so LTO bitcode would not link).
CARGO_PROFILE_RELEASE_LTO=false \
CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
RUSTFLAGS="-C embed-bitcode=no" \
BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET=17.0 \
  cargo build --release --target aarch64-apple-ios

# Simulator slice, only used to preview the UI on a Mac.
CARGO_PROFILE_RELEASE_LTO=false \
CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
RUSTFLAGS="-C embed-bitcode=no" \
BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphonesimulator --show-sdk-path)" \
IPHONEOS_DEPLOYMENT_TARGET=17.0 \
  cargo build --release --target aarch64-apple-ios-sim

mkdir -p "$OUT/lib" "$OUT/lib-sim" "$OUT/include"
cp "$SRC/target/aarch64-apple-ios/release/libidevice_ffi.a" "$OUT/lib/"
cp "$SRC/target/aarch64-apple-ios-sim/release/libidevice_ffi.a" "$OUT/lib-sim/"
cp "$SRC/ffi/idevice.h" "$OUT/include/"

if [[ -d "$DDI_SRC" ]]; then
  rm -rf "$DDI_DST"
  mkdir -p "$DDI_DST"
  cp -R "$DDI_SRC/" "$DDI_DST/"
  echo "DDI copied from $DDI_SRC"
else
  echo "warning: $DDI_SRC not found. Open Xcode once so it installs the iOS DDI." >&2
fi

echo "idevice ready in $OUT"
