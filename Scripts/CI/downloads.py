"""Refresh only release blocks from the public GitHub asset inventory."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[2]
REPO = "styxyyc/Kazumi-Native"
BASE = f"https://github.com/{REPO}/releases"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
PLATFORMS = {
    "ios": ("iPhone / iPad", "Mobile", "IPA"),
    "macos": ("Mac", "Mac", "DMG"),
    "android": ("Android", "Android", "APK"),
    "windows": ("Windows", "Windows", "MSI"),
    "harmonyos": ("HarmonyOS", "HarmonyOS", "HAP"),
}


def gh_json(*args):
    return json.loads(subprocess.check_output(["gh", *args], stderr=subprocess.PIPE))


def inventory(*, use_gh=False):
    page = 1
    while True:
        endpoint = f"repos/{REPO}/releases?per_page=100&page={page}"
        if use_gh:
            releases = gh_json("api", endpoint)
        else:
            with urlopen(f"https://api.github.com/{endpoint}", timeout=45) as response:
                releases = json.load(response)
        yield from releases
        if len(releases) < 100:
            return
        page += 1


def package(platform, version, assets):
    v = re.escape(version)
    patterns = {
        "ios": rf"Kazumi-(?:iOS-iPadOS-)?{v}-build([0-9]+)(?:-[a-f0-9]{{12}})?-Unsigned\.ipa",
        "macos": rf"Kazumi-macOS-(?:arm64-)?{v}(?:-build([0-9]+)-[a-f0-9]{{12}}-AdHoc)?\.dmg",
        "android": rf"Kazumi-Android-{v}\.apk",
        "windows": rf"Kazumi-{v}-win-x64\.msi",
        "harmonyos": rf"Kazumi-HarmonyOS-{v}-release-unsigned\.hap",
    }
    matches = [name for name in assets if re.fullmatch(patterns[platform], name)]
    if len(matches) != 1:
        return
    name = matches[0]
    files = [name]
    if platform in ("macos", "windows"):
        files.append(name[:-3] + "zip")
    if not all(f in assets for f in files):
        return
    check = next((f for f in ("SHA256SUMS.txt", f"Kazumi-macOS-{version}-SHA256SUMS.txt"
                  if platform == "macos" else name + ".sha256") if f in assets), None)
    if not check:
        return
    if platform == "windows" and check != "SHA256SUMS.txt":
        if files[1] + ".sha256" not in assets:
            return
        files.append(files[1] + ".sha256")
    if platform == "android" and f"Kazumi-Android-{version}-source.zip" in assets:
        files.append(f"Kazumi-Android-{version}-source.zip")
    return files, check


def select(releases):
    selected = {}
    for release in releases:
        if release["draft"] or release["prerelease"]:
            continue
        tag = release["tag_name"]
        match = re.fullmatch(rf"(?:(ios|macos|android|windows|harmonyos)-)?v({VERSION})", tag)
        if not match or release["html_url"] != f"{BASE}/tag/{tag}":
            continue
        assets = {a["name"]: a["browser_download_url"] for a in release["assets"]
                  if a["state"] == "uploaded" and a["size"] > 0
                  and a["browser_download_url"] == f"{BASE}/download/{tag}/" + a["name"]}
        for platform in ([match[1]] if match[1] else ["ios", "macos"]):
            version = match[2]
            # Mac 0.2.4 was published on the mobile 0.2.3 page.
            if platform == "macos" and tag == "v0.2.3":
                version = "0.2.4"
            result = package(platform, version, assets)
            if not result:
                if (match[1] or tuple(map(int, version.split("."))) >= (0, 2, 5)):
                    print(f"{tag} {platform} 附件不完整或命名不符，跳过", file=sys.stderr)
                continue
            files, checksum = result
            build = re.search(r"-build([0-9]+)-", files[0])
            key = (*map(int, version.split(".")), int(build[1]) if build else 0)
            if platform not in selected or key > selected[platform][0]:
                selected[platform] = key, release["html_url"], [assets[f] for f in files], assets[checksum]
    return selected


def render(text, selected, prefix):
    def block(m):
        platform, kind, previous = m.groups()
        if platform not in selected:
            if kind == "links":
                print(f"{platform} 暂无完整正式版，保留原入口", file=sys.stderr)
            return m[0]
        key, url, files, checksum = selected[platform]
        if previous != "init" and tuple(map(int, previous.split("."))) > key:
            print(f"{platform} 忽略旧版本", file=sys.stderr)
            return m[0]
        title, image, ext = PLATFORMS[platform]
        version = ".".join(map(str, key[:3]))
        label = f"{title} {version}" + (f" · 构建 {key[3]}" if key[3] else "")
        if kind == "button":
            body = (f'<a href="{url}"><img src="{prefix}Brand/Download{image}.svg" '
                    f'width="210" alt="{label} · {ext} 发布页"></a>')
        else:
            body = f"[{label}]({url}) · [{ext}]({files[0]})"
            for extra in files[1:]:
                name = "ZIP 校验" if extra.endswith(".sha256") else ("源码 ZIP" if platform == "android" else "ZIP")
                body += f" · [{name}]({extra})"
            body += f" · [SHA-256]({checksum})"
        return f'<!-- release {platform} {kind} {".".join(map(str, key))} -->\n{body}\n<!-- /release -->'
    return re.sub(r"<!-- release (\w+) (button|links) ([\d.]+|init) -->.*?<!-- /release -->", block, text, flags=re.S)


def refresh(published=None, *, use_gh=False):
    releases = list(inventory(use_gh=use_gh))
    # GitHub can serve a cached release list immediately after publication.
    if published:
        releases.insert(0, published)
    selected = select(releases)
    for name in ("README.md", "使用说明.md", "Documentation/OtherPlatforms.md"):
        path = ROOT / name
        old = path.read_text(encoding="utf-8")
        new = render(old, selected, "" if "/" in name else "Documentation/")
        if new != old:
            path.write_text(new, encoding="utf-8")
            print(name)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gh", action="store_true", help="使用已登录的 gh 读取发行清单，仅更新本地下载区")
    args = parser.parse_args(argv)
    refresh(use_gh=args.gh)


if __name__ == "__main__":
    main()
