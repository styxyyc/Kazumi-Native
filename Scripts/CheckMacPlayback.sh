#!/bin/bash
# Run a standalone command-line decoder against the same Swift objects as
# the Debug target. The app executable and XCTest bundles are never started.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$PWD/.builds/mac-background"
build="$work/DerivedData/Build"
products="$build/Products/Debug"
library="$products/KazumiMac.app/Contents/MacOS"
map="$build/Intermediates.noindex/GeneratedModuleMaps/CXPath.modulemap"
if [[ ! -s "$library/KazumiMac.debug.dylib" || ! -s "$map" ]]; then
    echo "请先运行 bash Scripts/CheckMac.sh 编译本机 Debug 目标。" >&2
    exit 1
fi
nice -n 15 xcrun --sdk macosx swiftc -parse-as-library -j 2 -swift-version 6 \
    -target "$(uname -m)-apple-macosx26.0" -I "$products" -I "$products/include" -Xcc "-fmodule-map-file=$map" \
    -Xlinker -rpath -Xlinker "$library" "$library/KazumiMac.debug.dylib" \
    Scripts/VerifyMacPlayback.swift Scripts/VerifyMacBrowsing.swift Scripts/VerifyMacRulePicks.swift \
    Scripts/VerifyMacTracking.swift -o "$work/VerifyMacPlayback"
nice -n 15 "$work/VerifyMacPlayback" --verify-mac-playback "$PWD/Kazumi/Resources/Dusk.mp4" "$products/KazumiMac.app"
