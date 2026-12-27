"""Collect named Kazumi UI screenshots without retaining an extra export of the test run."""
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def captures(folder, wanted):
    results = json.loads((folder / "manifest.json").read_text())
    latest = {}
    for result in results:
        for item in result.get("attachments", []):
            name = item.get("suggestedHumanReadableName", "")
            if not name.endswith(".png") or name.startswith(("Screenshot", "Failure", "自动")):
                continue
            title = name.split("_", 1)[0].removesuffix(".png")
            if not title.isalnum() or (wanted and title not in wanted):
                continue
            path = folder / item["exportedFileName"]
            if path.parent != folder or path.is_symlink() or not path.is_file() or path.suffix != ".png":
                raise ValueError(f"Unexpected exported file for {title}")
            when = float(item.get("timestamp", 0))
            if title not in latest or latest[title][0] < when:
                latest[title] = (when, path)
    missing = wanted.difference(latest)
    if missing:
        raise ValueError("Missing screenshots: " + ", ".join(sorted(missing)))
    return {title: image for title, (_, image) in latest.items()}


def export(bundle, device, target, wanted):
    target.mkdir(parents=True, exist_ok=True)
    # Only request PNGs, even for a failed test with screen recordings. Move the
    # selected images within a single volume, then release all temporary copies.
    with TemporaryDirectory(prefix=".kazumi-export-", dir=target) as temporary:
        folder = Path(temporary)
        subprocess.run([
            "xcrun", "xcresulttool", "export", "attachments", "--filter", "*.png",
            "--path", bundle, "--output-path", folder,
        ], check=True)
        for title, source in sorted(captures(folder, wanted).items()):
            destination = target / f"{device}-{title}.png"
            source.replace(destination)
            print(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("device", choices=["Phone", "Pad", "Mac"])
    parser.add_argument("target", type=Path, nargs="?", default=Path("Documentation/Screenshots"))
    parser.add_argument("--only", nargs="+", metavar="NAME", help="Keep only these named captures")
    args = parser.parse_args()
    export(args.bundle, args.device, args.target, set(args.only or []))
