#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p dist
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 -fobjc-arc -fblocks -O2 -dynamiclib -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics -install_name @rpath/LCNativeGrid.dylib Sources/LCNativeGrid.m -o dist/LCNativeGrid.dylib
codesign -f -s - dist/LCNativeGrid.dylib
file dist/LCNativeGrid.dylib
