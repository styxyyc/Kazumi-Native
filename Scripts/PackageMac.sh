#!/bin/bash
# Build and verify a local, ad-hoc signed Mac app. No uploads or signing account.
set -euo pipefail
if [[ "$#" -gt 1 || ( "$#" = 1 && "${1:-}" != "--dmg" ) ]]; then
    echo "Usage: bash Scripts/PackageMac.sh [--dmg]" >&2
    exit 2
fi
cd "$(dirname "$0")/.."
derived="$PWD/.builds/mac-release"
mkdir -p "$derived"
xcodebuild -project Kazumi.xcodeproj -scheme KazumiMac \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$derived" -jobs 2 ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build

sourceApp="$derived/Build/Products/Release/Kazumi.app"
plist="$sourceApp/Contents/Info.plist"
readInfo() {
    plutil -extract "$1" raw "$plist"
}
checkInfo() {
    local value
    value="$(readInfo "$1")"
    if [[ "$value" != "$2" ]]; then
        printf 'Info.plist %s = %s (expected %s)\n' "$1" "$value" "$2" >&2
        exit 1
    fi
}
checkInfo CFBundleIdentifier app.kazuminative.viewer.mac
checkInfo DTPlatformName macosx
checkInfo CFBundleName Kazumi
version="$(readInfo CFBundleShortVersionString)"
exe="Contents/MacOS/$(readInfo CFBundleExecutable)"
for resource in Dusk.mp4 Kazumi.icns Assets.car PrivacyInfo.xcprivacy LICENSE NOTICE.md KazumiRules-MIT.txt THIRD_PARTY_LICENSES.md Mac{Amber,Ocean,Teal,Indigo}{Default,Dark}.png MacRulePicks.json MacRulePicks-MIT.txt; do
    test -s "$sourceApp/Contents/Resources/$resource"
done
codesign --verify --deep --strict --verbose=2 "$sourceApp"
for arch in arm64 x86_64; do
    xcrun lipo "$sourceApp/$exe" -verify_arch "$arch"
    codesign -d --arch "$arch" --entitlements - --xml "$sourceApp" > "$derived/$arch-entitlements.plist"
done
python3 - "$derived"/{arm64,x86_64}-entitlements.plist <<'PY'
from pathlib import Path
import plistlib, sys

expected = plistlib.loads(Path("KazumiMac.entitlements").read_bytes())
for source in sys.argv[1:]:
    signed = plistlib.loads(Path(source).read_bytes())
    if signed != expected or not signed.get("com.apple.security.app-sandbox") or signed.get("com.apple.security.get-task-allow"):
        sys.exit(f"{Path(source).name} 的权限与 Mac 沙盒配置不一致。")
PY

out="$(mktemp -d "$PWD/.builds/KazumiMac.XXXXXXXX")"
check="$(mktemp -d "$derived/verify.XXXXXXXX")"
archive="Kazumi-macOS-$version.zip"
ditto --norsrc --noextattr "$sourceApp" "$out/Kazumi.app"
cd "$out"
python3 - "$archive" <<'PY'
from pathlib import Path
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

with ZipFile(sys.argv[1], "x", compression=ZIP_DEFLATED) as package:
    for f in sorted(Path("Kazumi.app").rglob("*")):
        if f.is_symlink() or f.name.startswith("."):
            raise SystemExit(f"应用内含意外文件 {f}")
        if f.is_file():
            item = ZipInfo(str(f), date_time=(2026, 12, 27, 0, 0, 0))
            item.create_system = 3
            item.external_attr = (0o100755 if f.parent.name == "MacOS" else 0o100644) << 16
            package.writestr(item, f.read_bytes(), compress_type=ZIP_DEFLATED)
PY
ditto -x -k "$archive" "$check"
codesign --verify --deep --strict --verbose=2 "$check/Kazumi.app"
diff -qr Kazumi.app "$check/Kazumi.app"
shasum -a 256 "$archive" > SHA256SUMS.txt
if [[ "${1:-}" = --dmg ]]; then
    volume="$(mktemp -d "$derived/disk.XXXXXXXX")"
    image="Kazumi-macOS-$version.dmg"
    ditto --norsrc --noextattr Kazumi.app "$volume/Kazumi.app"
    ln -s /Applications "$volume/Applications"
    hdiutil create -quiet -volname "Kazumi" -srcfolder "$volume" -fs HFS+ -format UDZO "$image"
    hdiutil verify -quiet "$image"
    shasum -a 256 "$image" >> SHA256SUMS.txt
fi
shasum -a 256 -c SHA256SUMS.txt
printf 'Kazumi for Mac %s\n%s\n' "$version" "$out"
