#!/bin/sh
set -eu

# Xcode does not always inherit Homebrew's bin directories.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v cmake >/dev/null 2>&1; then
    echo "error: CMake 3.22 or later is required to build the Osmium iOS engine."
    exit 1
fi

build="$TARGET_TEMP_DIR/osmium-engine"
archs=$(printf '%s' "$ARCHS" | tr ' ' ';')
cmake -S "$SRCROOT/../native" -B "$build" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$PLATFORM_NAME" --show-sdk-path)" \
    -DCMAKE_OSX_ARCHITECTURES="$archs" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$IPHONEOS_DEPLOYMENT_TARGET"
cmake --build "$build" --target osmium_ios_engine --parallel
export CARGO_TARGET_DIR="$TARGET_TEMP_DIR/osmium-h3"
python3 "$SRCROOT/../../native/osmium-h3/build.py" "$PLATFORM_NAME" "$ARCHS" "$build/libosmium_h3.a"
xcrun libtool -static -o "$SCRIPT_OUTPUT_FILE_0" \
    "$build/libosmium_h3.a" "$build/lib/libosmium_ios_engine.a" "$build/lib/libmbedx509.a" "$build/lib/libmbedcrypto.a" "$build/lib/libopus.a"
