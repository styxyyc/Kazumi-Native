#!/bin/bash
# Cross-read a synthetic test container with two separately compiled Mac app versions.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 3 ]]; then
    echo "Usage: bash Scripts/CheckMacUpgrade.sh <previous-checkout> <previous-version> <previous-build>" >&2
    exit 2
fi
previous=$(cd "$1" && pwd)
current=$(PYTHONPATH=Scripts/CI python3 - "$2" "$3" <<'PYTHON'
import sys
from release_policy import read_version, validate_previous
version = read_version("Config/Versions.xcconfig")
validate_previous(*sys.argv[1:], *version)
print(*version)
PYTHON
)
read -r next_version next_build <<< "$current"
mkdir -p "$PWD/.builds"
work=$(mktemp -d "$PWD/.builds/upgrade-mac.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
compile_verifier() {
    local base="$1" phase="$2" version="$3" build="$4"
    local tree="$base/.builds/mac-background/DerivedData/Build"
    local products="$tree/Products/Debug" map="$tree/Intermediates.noindex/GeneratedModuleMaps/CXPath.modulemap"
    local app="$products/KazumiMac.app/Contents"
    local library="$app/MacOS"
    if [[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" != app.kazuminative.viewer.mac.debug \
       || "$(plutil -extract DTPlatformName raw "$app/Info.plist")" != macosx \
       || "$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")" != "$version" \
       || "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" != "$build" \
       || ! -f "$library/KazumiMac.debug.dylib" ]]; then
        echo "需要 Mac $version 构建 $build 的 Debug 应用，请先运行对应版本的 CheckMac.sh。" >&2
        exit 1
    fi
    nice -n 15 xcrun --sdk macosx swiftc -parse-as-library -j 2 -swift-version 6 \
        -target "$(uname -m)-apple-macosx26.0" -I "$products" -I "$products/include" -Xcc "-fmodule-map-file=$map" \
        -Xlinker -rpath -Xlinker "$library" "$library/KazumiMac.debug.dylib" \
        Scripts/VerifyMacUpgrade.swift -o "$work/$phase"
}
compile_verifier "$previous" old "$2" "$3"
compile_verifier "$PWD" new "$next_version" "$next_build"
for phase in seed upgrade rollback; do
    executable=old
    if [[ "$phase" = upgrade ]]; then executable=new; fi
    "$work/$executable" --verify-mac-playback "$phase" "$work" "$PWD/Kazumi/Resources/Dusk.mp4"
done
