"""Publish a verified draft and refresh release links in the working tree."""
import subprocess
import sys

from downloads import REPO, gh_json, refresh


def publish(tag):
    release = gh_json("release", "view", tag, "-R", REPO, "--json", "isDraft,isPrerelease,assets,databaseId")
    if not release["isDraft"] or release["isPrerelease"] or not release["assets"]:
        sys.exit("仅可公开已核验且含附件的正式版草稿")
    try:
        subprocess.run(["gh", "release", "edit", tag, "-R", REPO, "--draft=false"], check=True, capture_output=True)
        published = gh_json("api", f"repos/{REPO}/releases/{release['databaseId']}")
    except (OSError, subprocess.CalledProcessError, ValueError):
        sys.exit("未能确认发布结果，请先核对发布页，勿重复发布")
    if published["draft"] or published["prerelease"] or published["tag_name"] != tag:
        sys.exit("未确认公开正式版，请核对状态，勿重复发布")
    try:
        refresh(published, use_gh=True)
    except (OSError, subprocess.CalledProcessError, ValueError):
        sys.exit("正式版已发布，下载区同步未完成。请仅运行 python3 Scripts/CI/downloads.py --gh，勿重复发布")


if __name__ == "__main__":
    tag, = sys.argv[1:]
    publish(tag)
