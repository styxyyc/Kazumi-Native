"""Build or independently verify local artifacts for one exact Apple source commit."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from bundles import archive_app, build, check_app, run, verify_archives
from release_policy import Plan, digest, read_version, validate_zip

ROOT = Path(__file__).resolve().parents[2]
VERSION_FILE = Path("Config/Versions.xcconfig")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode().strip()


def resolve_plan(tag, rehearsal):
    version, number = read_version(ROOT / VERSION_FILE)
    commit = git("rev-parse", "--verify", "HEAD^{commit}")
    plan = Plan(tag, version, number, commit, rehearsal)
    if git("status", "--porcelain", "--untracked-files=normal"):
        raise ValueError("源码目录有未提交文件，请先在干净检出中构建")
    tags = set(git("tag", "--list").splitlines())
    if tag in tags:
        if git("rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}") != commit:
            raise ValueError("标签指向其他提交")
    elif not rehearsal:
        raise ValueError("正式校验需要已有标签，演练请使用 --rehearse")
    # A shared tag must never claim a platform built from another commit.
    siblings = {f"{platform}-v{version}" for platform in plan.platforms} | {f"v{version}"}
    for other in siblings & tags:
        if git("rev-parse", "--verify", f"refs/tags/{other}^{{commit}}") != commit:
            raise ValueError(f"本次发布与已有标签 {other} 的源码冲突")
    if os.getenv("GITHUB_ACTIONS") == "true":
        if (rehearsal or os.getenv("GITHUB_REF") != f"refs/tags/{tag}"
                or os.getenv("GITHUB_SHA") != commit):
            raise ValueError("Actions 事件、发布标签和检出提交必须相符")
    return plan


def verify_source(plan, archive):
    root = Path(plan.source).stem
    names = validate_zip(archive, root)
    listing = subprocess.check_output(["git", "ls-tree", "-rz", plan.commit], cwd=ROOT)
    expected = {}
    for line in listing.split(b"\0"):
        if not line:
            continue
        meta, path = line.split(b"\t", 1)
        mode, kind, sha = meta.split()
        if mode not in (b"100644", b"100755") or kind != b"blob":
            raise ValueError(f"源码中存在非普通文件 {path!r}")
        expected[f"{root}/{path.decode()}"] = sha.decode()
    with ZipFile(archive) as package:
        if package.comment != plan.commit.encode() or set(names) != set(expected):
            raise ValueError("源码压缩包里的提交或文件清单与 Git 树不一致")
        for name in names:
            body = package.read(name)
            blob = b"blob %d\0" % len(body) + body
            if hashlib.sha1(blob).hexdigest() != expected[name]:
                raise ValueError(f"源码文件与提交不一致 {name}")


def release_notes(plan, data):
    warning = "**本地演练，未发布。标签只是预期名称。**\n\n" if plan.rehearsal else ""
    source = data["source"]
    lines = [f"# Kazumi Native {plan.version} · 构建 {plan.build}", "", warning.rstrip(), "",
             f"标签 `{plan.tag}` · [完整提交 {plan.commit}]({source['url']})",
             f"对应源码 `{plan.source}` · SHA-256 `{source['sha256']}`", ""]
    if "ios" in plan.platforms:
        lines.extend(["**iPhone 与 iPad 共用未签名 IPA。** 请先校验原包，再用自己的有效签名安装。", ""])
    if "macos" in plan.platforms:
        lines.extend(["**Mac 仅支持 Apple 芯片（arm64），使用 ad hoc 临时签名，未经 Apple 公证。**",
                      "DMG 和 ZIP 任选其一。系统可能阻止启动，可从对应源码构建，请保持系统安全设置。", ""])
    lines.extend(["| 附件 | 最低系统 | 架构 | 签名 | SHA-256 |", "| --- | --- | --- | --- | --- |"])
    for item in data["packages"]:
        lines.append(f"| `{item['file']}` | {item['platform']} {item['minimumOS']} | "
                     f"{', '.join(item['architectures'])} | {item['signing']} | `{item['sha256']}` |")
    lines.extend(["", "将全部附件和 SHA256SUMS.txt 放在同一目录，执行 `shasum -a 256 -c SHA256SUMS.txt`。"
                  "只下载部分附件时，运行 `shasum -a 256 文件名` 并与表中同名文件的摘要逐字比较。",
                  "", "升级前先导出媒体库，保留视频原件和旧版安装包。保持应用标识、签名身份和现有容器。"
                  "便携备份不含媒体文件、凭据、播放地址、规则或全部偏好。恢复时先预览差异。",
                  "", f"[安装、回退限制和验证步骤]({source['url'].replace('/tree/', '/blob/')}/Documentation/Releases.md)"
                  f" · [测试记录]({source['url'].replace('/tree/', '/blob/')}/TEST_REPORT.md)", ""])
    return "\n".join(lines).replace("\n\n\n\n", "\n\n")


def descriptions(plan, folder):
    data = plan.metadata(folder)
    return {
        "Release.json": json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        "ReleaseNotes.md": release_notes(plan, data),
    }


def checksums(names, folder):
    return "".join(f"{digest(folder / name)}  {name}\n" for name in sorted(names))


def check_inventory(plan, folder):
    names = {plan.source, "Release.json", "ReleaseNotes.md", *(name for _, name in plan.packages())}
    if (folder.is_symlink() or {f.name for f in folder.iterdir()} != names | {"SHA256SUMS.txt"}
            or any(f.is_symlink() or not f.is_file() for f in folder.iterdir())):
        raise ValueError("目录有缺件、多余文件、链接或文件名与版本不符")
    if (folder / "SHA256SUMS.txt").read_bytes() != checksums(names, folder).encode():
        raise ValueError("SHA-256 清单未完整匹配所有附件")
    for name, expected in descriptions(plan, folder).items():
        if (folder / name).read_bytes() != expected.encode():
            raise ValueError(f"{name} 与标签、包名或构建元数据不符")


def produce(plan, folder, work):
    folder.mkdir()
    prefix = Path(plan.source).stem
    archive = folder / plan.source
    run("git", "archive", "--format=zip", f"--prefix={prefix}/", "-o", archive, plan.commit, cwd=ROOT)
    verify_source(plan, archive)
    with ZipFile(archive) as package:
        package.extractall(work)
    source = work / prefix
    # Build the bridge from the archived commit before SwiftPM sees the isolated package.
    archives = Path(os.environ.get("KAZUMI_ECH_ARCHIVES", ROOT / "Core/.builds")).resolve()
    download = ["--download"] if os.getenv("GITHUB_ACTIONS") == "true" else []
    run("python3", "Scripts/ECH/prepare.py", "--archives", archives, *download, cwd=source)
    asset_args = ["--mac"] if plan.platforms == ("macos",) else []
    run("python3", "Scripts/PrepareAssets.py", *asset_args, cwd=source)
    for platform in plan.platforms:
        app = build(plan, platform, source, work)
        files = check_app(plan, platform, app, source)
        archive_app(plan, platform, app, folder, files)
        verify_archives(plan, platform, folder, source, work, built=files)
    for name, content in descriptions(plan, folder).items():
        (folder / name).write_text(content, encoding="utf-8")
    sums = checksums([p.name for p in folder.iterdir()], folder)
    (folder / "SHA256SUMS.txt").write_text(sums, encoding="utf-8")
    check_inventory(plan, folder)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("build", "verify"))
    parser.add_argument("--tag", required=True)
    parser.add_argument("--rehearse", action="store_true", help="不要求已创建标签，结果标记为本地演练")
    parser.add_argument("--output", type=Path, help="构建必须使用尚不存在的输出目录")
    args = parser.parse_args()
    plan = resolve_plan(args.tag, args.rehearse)
    parent = ROOT / ".builds"
    parent.mkdir(exist_ok=True)
    folder = (args.output or parent / ("rehearsal" if args.rehearse else "release")).absolute()
    print(f"校验 {plan.tag} · 构建 {plan.build} · {plan.commit}", flush=True)
    with TemporaryDirectory(prefix="release-", dir=parent) as directory:
        work = Path(directory)
        if args.action == "build":
            if folder.exists() or folder.is_symlink():
                raise FileExistsError(f"拒绝覆盖已有目录 {folder}")
            staged = work / "validated"
            produce(plan, staged, work)
            folder.parent.mkdir(parents=True, exist_ok=True)
            staged.rename(folder)
        else:
            check_inventory(plan, folder)
            verify_source(plan, folder / plan.source)
            for platform in plan.platforms:
                verify_archives(plan, platform, folder, ROOT, work)
        print((folder / "SHA256SUMS.txt").read_text(encoding="utf-8"))
        print(f"产物验证完成 {folder}")


if __name__ == "__main__":
    main()
