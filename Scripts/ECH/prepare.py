"""Prepare the optional Apple Silicon ECH package. No build-time downloads."""
import argparse
import hashlib
import plistlib
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import zipfile

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / "Core" / ".builds"
BASE = "https://github.com/ech-research/libechhttp-darwin-build/releases/download/v0.1.2/"
# ech-research/ech_http lib/src/build_support/dependencies.json
PINS = {
    "ios-arm64-device": "3308c1e54cab207ed0c2af06ba7b1c28e82b41ebbe8234d16692bd35a4827d56",
    "ios-arm64-simulator": "dbf60eb43270d40d4ac5c34f83d76faf7ec137ff8ec870c98aaa065cc0dc7d4d",
    "macos-arm64": "f028e27032f13e235d355ccfd45b060f0846fb24edaae94d55f854bd345ceeb1",
}
PLATFORMS = {
    "macos-arm64": ("macosx", "arm64-apple-macos15.0"),
    "ios-arm64-device": ("iphoneos", "arm64-apple-ios27.0"),
    "ios-arm64-simulator": ("iphonesimulator", "arm64-apple-ios27.0-simulator"),
}

def prepare(root, name, archives, download):
    sdk, target = PLATFORMS[name]
    asset = f"libechhttp-deps-v0.1.2-{name}.zip"
    archive = archives / asset
    if not archive.exists():
        if not download:
            raise FileNotFoundError(f"缺少固定 ECH 归档 {asset}，停止构建")
        subprocess.run(["curl", "-q", "--proto", "=https", "-fsSL", "--max-time", "90",
                        BASE + asset, "-o", root / asset], check=True)
        archive = root / asset
    if hashlib.sha256(archive.read_bytes()).hexdigest() != PINS[name]:
        raise ValueError(f"unexpected digest for {asset}")
    work = root / name
    with zipfile.ZipFile(archive) as source:
        source.extractall(work)
    notices = (HERE.parents[1] / "THIRD_PARTY_LICENSES.md").read_text()
    for license_name in ("CURL_LICENSE", "BORINGSSL_LICENSE", "ZLIB_LICENSE"):
        text = (work / "licenses" / license_name).read_text().strip()
        if not text or text not in notices:
            raise ValueError(f"第三方许可不完整 {license_name}")
    obj = work / "Catalog.o"
    library = work / "libKazumiECH.a"
    subprocess.run(["xcrun", "--sdk", sdk, "clang", "-target", target, "-Os", "-fvisibility=hidden",
                    "-I", work / "include", "-I", HERE / "include", "-c", HERE / "Catalog.c", "-o", obj], check=True)
    libs = [work / "lib" / f"lib{dep}.a" for dep in ("curl", "ssl", "crypto", "zlib")]
    # The pinned SSL objects embed upstream __FILE__ diagnostics. Map only this
    # exact build root in extracted copies, keeping object offsets and sizes intact.
    prefix = b"/Users/runner/work/libechhttp-darwin-build/libechhttp-darwin-build"
    replacement = b"ech-research/libechhttp-darwin-build/v0.1.2".ljust(len(prefix), b"/")
    for archive_lib in libs:
        data = archive_lib.read_bytes()
        mapped = data.replace(prefix, replacement)
        if b"/Users/" in mapped:
            raise ValueError("ECH 依赖存在未识别的绝对路径")
        if mapped != data:
            archive_lib.write_bytes(mapped)
    subprocess.run(["xcrun", "libtool", "-static", "-o", library, obj, *libs], check=True)
    return ["-library", library, "-headers", HERE / "include"]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, default=OUT)
    parser.add_argument("--download", action="store_true", help="仅在缺少固定归档时允许从指定发行页下载")
    options = parser.parse_args()
    OUT.mkdir(exist_ok=True)
    result = OUT / "KazumiECH.xcframework"
    if result.is_symlink() or (result.exists() and not (result / "Info.plist").is_file()):
        raise ValueError("ECH 输出目录异常，停止准备")
    with TemporaryDirectory(dir=OUT) as temp:
        root = Path(temp)
        args = ["xcodebuild", "-create-xcframework"]
        for name in PLATFORMS:
            args += prepare(root, name, options.archives, options.download)
        subprocess.run(args + ["-output", root / result.name], check=True)
        shutil.copytree(root / "macos-arm64" / "licenses", OUT / "ECH-Licenses", dirs_exist_ok=True)
        package = root / result.name
        slices = plistlib.loads((package / "Info.plist").read_bytes())["AvailableLibraries"]
        actual = {(item["SupportedPlatform"], item.get("SupportedPlatformVariant")) for item in slices}
        if len(slices) != 3 or actual != {("ios", None), ("ios", "simulator"), ("macos", None)}:
            raise ValueError("ECH 三个平台切片不完整")
        for item in slices:
            library = package / item["LibraryIdentifier"] / item["LibraryPath"]
            if item["SupportedArchitectures"] != ["arm64"] or not library.stat().st_size:
                raise ValueError("ECH 切片架构或内容异常")
        if result.exists():
            result.rename(root / "previous.xcframework")
        package.replace(result)

if __name__ == "__main__":
    main()
