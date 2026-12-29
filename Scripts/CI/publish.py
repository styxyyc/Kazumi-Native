"""Publish a verified draft and refresh release links in the working tree."""
import json
import subprocess
import sys

from downloads import REPO, refresh


if __name__ == "__main__":
    tag, = sys.argv[1:]
    release = json.loads(subprocess.check_output([
        "gh", "release", "view", tag, "-R", REPO, "--json", "isDraft,isPrerelease,assets",
    ]))
    if not release["isDraft"] or release["isPrerelease"] or not release["assets"]:
        sys.exit("仅可公开已核验且含附件的正式版草稿")
    subprocess.run(["gh", "release", "edit", tag, "-R", REPO, "--draft=false"], check=True)
    refresh()
