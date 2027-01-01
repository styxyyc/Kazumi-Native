"""Build and inspect Apple release bundles. Never install or upload an application."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

from release_policy import PLATFORMS, digest, validate_zip

MAC_RESOURCES = (
    "Kazumi.icns", "LICENSE", "NOTICE.md", "KazumiRules-MIT.txt", "THIRD_PARTY_LICENSES.md",
    *(f"Mac{color}{mode}.png" for color in ("Amber", "Ocean", "Teal", "Indigo") for mode in ("Default", "Dark")),
)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def check_architectures(binary, platform):
    _, _, _, minimum, expected, _ = PLATFORMS[platform]
    actual = output("xcrun", "lipo", "-archs", binary).split()
    if sorted(actual) != sorted(expected):
        raise ValueError(f"{platform} 架构不匹配，实际为 {actual}")
    for arch in actual:
        commands = output("xcrun", "vtool", "-arch", arch, "-show-build", binary)
        device = "IOS" if platform == "ios" else "MACOS"
        if (re.findall(r"^\s*platform\s+(\S+)", commands, re.M) != [device]
                or re.findall(r"^\s*minos\s+(\S+)", commands, re.M) != [minimum]):
            raise ValueError(f"{platform} {arch} 设备平台或最低系统不匹配")


def check_signing(app, binary, platform, source):
    if platform == "ios":
        if any(path.name in ("_CodeSignature", "CodeResources", "embedded.mobileprovision")
               or path.suffix in (".mobileprovision", ".provisionprofile", ".xcent")
               for path in app.rglob("*")):
            raise ValueError("未签名 IPA 内有签名或描述文件")
        if "LC_CODE_SIGNATURE" in output("xcrun", "otool", "-l", binary):
            raise ValueError("未签名 IPA 可执行文件含签名")
        if subprocess.run(["codesign", "-d", app], capture_output=True).returncode == 0:
            raise ValueError("未签名 IPA 可识别为已签名应用")
        return

    run("codesign", "--verify", "--deep", "--strict", app)
    expected = plistlib.loads((source / "KazumiMac.entitlements").read_bytes())
    if not expected.get("com.apple.security.app-sandbox") or expected.get("com.apple.security.get-task-allow"):
        raise ValueError("Mac 应用必须启用沙盒且不能附带调试权限")
    for arch in PLATFORMS["macos"][4]:
        args = ["codesign", "-d", "--arch", arch]
        info = subprocess.run([*args, "--verbose=4", app], capture_output=True, text=True, check=True).stderr
        if "Signature=adhoc" not in info.splitlines() or "TeamIdentifier=not set" not in info.splitlines():
            raise ValueError(f"{arch} 未使用无团队的临时签名")
        signed = plistlib.loads(subprocess.check_output([*args, "--entitlements", "-", "--xml", app]))
        if expected != signed:
            raise ValueError(f"{arch} 签名权限与源文件不一致")


def check_build_paths(path):
    """Reject paths left in linker debug maps, resources or build metadata."""
    data = path.read_bytes()
    for directory in ("/Users/", "/private/var/folders/", "/home/runner/", "/Build/Intermediates.noindex/"):
        if any(directory.encode(encoding) in data for encoding in ("utf-8", "utf-16-le", "utf-16-be")):
            # Never echo the captured path into a public CI log.
            raise ValueError(f"应用包内仍含构建环境的绝对路径，文件名 {path.name}")


def tree(app):
    files = {}
    for path in sorted(app.rglob("*")):
        if path.is_symlink() or path.name.startswith(".") or not (path.is_dir() or path.is_file()):
            raise ValueError(f"应用包有意外文件 {path.name}")
        if path.is_file():
            check_build_paths(path)
            files[path.relative_to(app)] = digest(path)
    return files


def check_app(plan, platform, app, source):
    mac = platform == "macos"
    contents = app / "Contents" if mac else app
    resources = contents / "Resources" if mac else contents
    binary = contents / "MacOS/Kazumi" if mac else contents / "Kazumi"
    files = tree(app)
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise ValueError("应用缺少可执行程序或执行权限")
    plan.validate_info(platform, plistlib.loads((contents / "Info.plist").read_bytes()))
    required = (
        "Assets.car", "Dusk.mp4", "PrivacyInfo.xcprivacy", "MacRulePicks.json", "MacRulePicks-MIT.txt",
    ) + (MAC_RESOURCES if mac else ())
    for name in required:
        if not (resources / name).is_file() or not (resources / name).stat().st_size:
            raise ValueError(f"应用缺少必要资源 {name}")
    if digest(resources / "THIRD_PARTY_LICENSES.md") != digest(source / "THIRD_PARTY_LICENSES.md"):
        raise ValueError("随包第三方许可与源码不一致")
    if b"crypto.cloudflare.com" not in binary.read_bytes():
        raise ValueError("正式构建缺少 ECH 原站传输，停止打包")
    if digest(resources / "Dusk.mp4") != digest(source / "Kazumi/Resources/Dusk.mp4"):
        raise ValueError("随包样片与源码不一致")
    if any(path.suffix in (".xctest", ".dylib", ".framework") or "PlugIns" in path.parts for path in files):
        raise ValueError("当前工程不应打入测试目标或额外的运行库")
    check_architectures(binary, platform)
    check_signing(app, binary, platform, source)
    return files


def build(plan, platform, source, work):
    mac = platform == "macos"
    scheme = "KazumiMac" if mac else "Kazumi"
    destination = "generic/platform=macOS" if mac else "generic/platform=iOS"
    settings = (["ARCHS=" + " ".join(PLATFORMS["macos"][4]), "CODE_SIGN_IDENTITY=-"] if mac else
                ["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=",
                 "AD_HOC_CODE_SIGNING_ALLOWED=NO"])
    derived = work / platform
    run("xcodebuild", "-quiet", "-project", "Kazumi.xcodeproj", "-scheme", scheme,
        "-configuration", "Release", "-destination", destination, "-derivedDataPath", derived, "-jobs", "2",
        "-disableAutomaticPackageResolution", "DEPLOYMENT_POSTPROCESSING=YES", "STRIP_INSTALLED_PRODUCT=YES",
        f"KAZUMI_SOURCE_SHA={plan.commit}", *settings, "build", cwd=source)
    products = derived / "Build/Products" / ("Release" if mac else "Release-iphoneos")
    return products / "Kazumi.app"


def archive_app(plan, platform, app, folder, files):
    mac = platform == "macos"
    prefix = Path("Kazumi.app" if mac else "Payload/Kazumi.app")
    with ZipFile(folder / plan.filename(platform, "zip" if mac else "ipa"), "x", ZIP_DEFLATED) as package:
        for path in files:
            package.write(app / path, prefix / path)
    if mac:
        with TemporaryDirectory(dir=folder.parent) as staging:
            volume = Path(staging)
            run("ditto", "--norsrc", "--noextattr", app, volume / "Kazumi.app")
            (volume / "Applications").symlink_to("/Applications")
            run("hdiutil", "create", "-quiet", "-volname", "Kazumi", "-srcfolder", volume,
                "-fs", "HFS+", "-format", "UDZO", folder / plan.filename("macos", "dmg"))


def verify_archives(plan, platform, folder, source, work, built=None):
    mac = platform == "macos"
    prefix = "Kazumi.app" if mac else "Payload/Kazumi.app"
    package = folder / plan.filename(platform, "zip" if mac else "ipa")
    validate_zip(package, prefix)
    with TemporaryDirectory(dir=work) as directory:
        run("ditto", "-x", "-k", package, directory)
        files = check_app(plan, platform, Path(directory) / prefix, source)
        if built is not None and built != files:
            raise ValueError(f"{package.name} 与构建结果不一致")
    if not mac:
        return
    image = folder / plan.filename("macos", "dmg")
    run("hdiutil", "verify", "-quiet", image)
    mount = work / "mounted"
    mount.mkdir()
    run("hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount, image)
    try:
        visible = {path.name for path in mount.iterdir() if not path.name.startswith(".")}
        if visible != {"Kazumi.app", "Applications"} or os.readlink(mount / "Applications") != "/Applications":
            raise ValueError("磁盘映像缺少应用或安装位置不符")
        if (mount / "Kazumi.app").is_symlink() or check_app(plan, platform, mount / "Kazumi.app", source) != files:
            raise ValueError("DMG 和 ZIP 中的应用内容不一致")
    finally:
        run("hdiutil", "detach", "-quiet", mount)
