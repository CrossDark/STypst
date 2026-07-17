#!/bin/bash
# Builds the native Typst engine (Rust staticlib) and copies it to TypstCore/lib/.
# Run this before building the Xcode target whenever TypstCore/ Rust sources change.
set -euo pipefail

cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"

cargo build --release --manifest-path TypstCore/Cargo.toml

mkdir -p TypstCore/lib
cp TypstCore/target/release/libtypst_core.a TypstCore/lib/
echo "Copied: TypstCore/lib/libtypst_core.a"
