#!/bin/bash
# Run without starting Kazumi, the XCTest host, or any UI automation.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then
    echo 'Usage: bash Scripts/CheckMac.sh [path/to/Kazumi.app]' >&2
    exit 2
fi
mac_only=false
if [[ "${1:-}" == --mac-only ]]; then
    mac_only=true
    shift
elif [[ $# -eq 1 && ! -d "$1/Contents" ]]; then
    echo "找不到 Mac 应用包 $1" >&2
    exit 2
fi

work="$PWD/.builds/mac-background"
mkdir -p "$work"
unset KAZUMI_NETWORK_TESTS
if [[ "$mac_only" == false ]]; then
    if [[ -z "${KAZUMI_RULES_DIR:-}" && -d .reference/KazumiRules ]]; then
        export KAZUMI_RULES_DIR="$PWD/.reference/KazumiRules"
    fi
    nice -n 15 xcrun swift test --package-path Core --scratch-path "$work/Core" --jobs 2
fi

# Keep UI automation out of the normal Test action even if the schemes change.
python3 - <<'PY'
from pathlib import Path
from xml.etree import ElementTree

for scheme, target in (("KazumiMac", "KazumiMacTests"), ("KazumiMacUI-Foreground", "KazumiMacUITests")):
    root = ElementTree.parse(Path("Kazumi.xcodeproj/xcshareddata/xcschemes") / (scheme + ".xcscheme"))
    tests = root.findall("./TestAction/Testables/TestableReference/BuildableReference")
    if [test.get("BlueprintName") for test in tests] != [target]:
        raise SystemExit(f"请检查 {scheme} 的测试目标，预期只有 {target}")
PY

if [[ $# -eq 1 ]]; then
    app="$1"
    codesign --verify --deep --strict "$app"
    echo "发布应用签名检查通过。"
else
    # Compile only. Never run an application, test runner or GUI.
    signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${KAZUMI_MAC_XCTEST:-}" == 1 ]]; then
        # The isolated runner reuses this build for test-without-building.
        signing=(CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES)
    fi
    nice -n 15 xcodebuild -quiet -project Kazumi.xcodeproj -scheme KazumiMac \
        -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
        -derivedDataPath "$work/DerivedData" -jobs 2 -disableAutomaticPackageResolution \
        "${signing[@]}" ENABLE_DEBUG_DYLIB=YES build-for-testing
    app="$work/DerivedData/Build/Products/Debug/KazumiMac.app"
    echo "Mac 应用与宿主测试目标编译完成，未启动测试宿主和界面自动化。"
fi
test "$(plutil -extract DTPlatformName raw "$app/Contents/Info.plist")" = macosx
executable=$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")
if [[ "$(xcrun lipo -archs "$app/Contents/MacOS/$executable")" != arm64 ]]; then
    echo "整合版 Mac 应用应仅包含 Apple 芯片架构 arm64。" >&2
    exit 1
fi
echo "Mac 应用架构检查通过，仅包含 arm64。"
files=(Dusk.mp4 Kazumi.icns Assets.car PrivacyInfo.xcprivacy)
if [[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" -ge 5 ]]; then
    files+=(Mac{Amber,Ocean,Teal,Indigo}{Default,Dark}.png)
fi
if [[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" -ge 6 ]]; then
    files+=(MacRulePicks.json MacRulePicks-MIT.txt)
fi
for file in "${files[@]}"; do
    if [[ ! -s "$app/Contents/Resources/$file" ]]; then
        echo "应用缺少资源 $file" >&2
        exit 1
    fi
done
movie="$app/Contents/Resources/Dusk.mp4"
cmp Kazumi/Resources/Dusk.mp4 "$movie"
nice -n 15 xcrun swift Scripts/VerifyMacSample.swift "$movie"
if [[ $# -eq 0 ]]; then
    bash Scripts/CheckMacPlayback.sh
fi
