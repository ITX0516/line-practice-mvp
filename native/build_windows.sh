#!/usr/bin/env bash
# Builds the rustyAC GDExtension bridge for Windows (64-bit) and installs it into the addon.
# Needs: Rust 1.97.0 GNU toolchain (rustup toolchain install 1.97.0-x86_64-pc-windows-gnu)
# and MSYS2 ucrt64 gcc. Adjust MINGW_BIN if gcc lives elsewhere.
set -euo pipefail
cd "$(dirname "$0")/rustyac_bridge"
export PATH="$HOME/.cargo/bin:${MINGW_BIN:-/d/MSY32/ucrt64/bin}:$PATH"
cargo +1.97.0-x86_64-pc-windows-gnu build --release
cp target/release/rustyac_bridge.dll ../../addons/rustyac_physics/bin/rustyac_bridge.dll
echo "installed addons/rustyac_physics/bin/rustyac_bridge.dll"
