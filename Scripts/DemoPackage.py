"""Prepare the two original episodes and manage the optional XCTest copy."""
from argparse import ArgumentParser
from pathlib import Path
import plistlib
import zipfile

title = "暮色湖畔"
names = (
    "暮色湖畔 01 · 归鸟.mp4",
    "暮色湖畔 01 · 归鸟.zh-Hans.srt",
    "暮色湖畔 02 · 末班车.mkv",
    "第 1 集弹幕.json",
    "体验说明.txt",
)
source = Path(".builds/Examples") / title
archive = Path(".builds/Deliverables/Kazumi-Demo.zip")
delivery = Path("交付/Kazumi-Demo.zip")
staged = Path("KazumiTests/SeasonExample.plist")


def create():
    archive.parent.mkdir(exist_ok=True, parents=True)
    originals = {name: (source / name).read_bytes() for name in names}
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as package:
        for name, content in originals.items():
            package.writestr(f"{title}/{name}", content)


def default_archive():
    return delivery if delivery.exists() or delivery.is_symlink() else archive


def verify(path=None):
    if path is None:
        path = default_archive()
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Expected a regular demo archive: {path}")
    with zipfile.ZipFile(path) as package:
        paths = [f"{title}/{name}" for name in names]
        if sorted(package.namelist()) != sorted(paths):
            raise ValueError("Expected two episodes and three companion files")
        if any(not info.flag_bits & 0x800 or info.file_size > 20 << 20 for info in package.infolist()):
            raise ValueError("Expected the small UTF-8 demo package")
        contents = {name: package.read(path) for name, path in zip(names, paths)}
    for name, data in contents.items():
        if not data or (source.exists() and data != (source / name).read_bytes()):
            raise ValueError(f"Unexpected sample data in {name}")
    return contents


def manage_test_copy(files, remove):
    payload = plistlib.dumps(files, fmt=plistlib.FMT_BINARY)
    if staged.is_symlink() or staged.parent.resolve() != Path.cwd() / "KazumiTests":
        raise ValueError("Unexpected link in test resource path")
    if staged.exists():
        if not staged.is_file() or staged.read_bytes() != payload:
            raise ValueError("The test resource differs from the verified ZIP. Left it untouched.")
        if remove:
            staged.unlink()
            print(f"Removed verified test-only copy {staged}")
            return
    elif remove:
        print("No test copy to remove")
        return
    else:
        with staged.open("xb") as output:
            output.write(payload)
    print(f"Prepared test-only resource {staged}")


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Read an existing demo ZIP at this location")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--stage-tests", action="store_true", help="Include this sample only in KazumiTests")
    group.add_argument("--unstage-tests", action="store_true", help="Remove only a matching test copy")
    args = parser.parse_args()
    path = args.archive or default_archive()
    if path.is_symlink() or (path.exists() and not path.is_file()):
        parser.error(f"Expected a regular demo archive: {path}")
    if not path.exists():
        if args.archive is not None:
            parser.error(f"Demo archive does not exist: {path}")
        if args.unstage_tests:
            parser.error("Cannot verify the test copy without the original ZIP")
        if not source.is_dir():
            parser.error("Pass --archive with the existing demo ZIP or generate the samples first")
        create()
    files = verify(path)
    print(f"Verified {len(files)} files in {path} ({path.stat().st_size:,} bytes)")
    if args.stage_tests or args.unstage_tests:
        manage_test_copy(files, args.unstage_tests)


if __name__ == "__main__":
    main()
