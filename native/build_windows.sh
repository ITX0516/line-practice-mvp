#!/usr/bin/env bash
# Builds the rustyAC GDExtension bridge for Windows (64-bit) and installs it into the addon.
# Needs: Rust 1.97.0 GNU toolchain (rustup toolchain install 1.97.0-x86_64-pc-windows-gnu)
# and MSYS2 ucrt64 gcc. Adjust MINGW_BIN if gcc lives elsewhere.
set -euo pipefail
cd "$(dirname "$0")/rustyac_bridge"
export PATH="$HOME/.cargo/bin:${MINGW_BIN:-/d/MSY32/ucrt64/bin}:$PATH"
cargo +1.97.0-x86_64-pc-windows-gnu build --locked --release --target x86_64-pc-windows-gnu
OUTPUT="${CARGO_TARGET_DIR:-target}/x86_64-pc-windows-gnu/release"
cp "$OUTPUT/rustyac_bridge.dll" ../../addons/rustyac_physics/bin/rustyac_bridge.dll
# meshopt (C++) links libstdc++ dynamically with the GNU toolchain: ship its runtime DLLs too.
MINGW="${MINGW_BIN:-/d/MSY32/ucrt64/bin}"
cp "$MINGW/libstdc++-6.dll" "$MINGW/libgcc_s_seh-1.dll" "$MINGW/libwinpthread-1.dll" ../../addons/rustyac_physics/bin/
echo "installed addons/rustyac_physics/bin/rustyac_bridge.dll (+ MinGW runtime DLLs)"
