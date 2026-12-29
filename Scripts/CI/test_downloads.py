from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from downloads import BASE, REPO, main, render, select
from publish import publish


def release(version, *, draft=False, preview=False, missing=False):
    tag = "v" + version
    names = [f"Kazumi-iOS-iPadOS-{version}-build9-0123456789ab-Unsigned.ipa"]
    if not missing:
        names.append("SHA256SUMS.txt")
    return dict(tag_name=tag, html_url=f"{BASE}/tag/{tag}", draft=draft, prerelease=preview,
                assets=[dict(name=n, state="uploaded", size=1,
                             browser_download_url=f"{BASE}/download/{tag}/{n}") for n in names])


class Downloads(unittest.TestCase):
    def test_numeric_stable_and_complete(self):
        items = select([release("0.2.10"), release("0.2.9"), release("0.3.0", draft=True),
                        release("0.4.0", preview=True), release("0.5.0", missing=True)])
        self.assertEqual(set(items), {"ios"})
        self.assertEqual(items["ios"][0], (0, 2, 10, 9))

    def test_late_event_preserves_published_block(self):
        text = "<!-- release ios links 0.3.0.9 -->current<!-- /release -->"
        self.assertEqual(render(text, select([release("0.2.5")]), ""), text)


class DownloadSync(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.page = root / "README.md"
        self.original = "<!-- release ios links init -->old<!-- /release -->"
        self.page.write_text(self.original, encoding="utf-8")
        (root / "使用说明.md").touch()
        (root / "Documentation").mkdir()
        (root / "Documentation/OtherPlatforms.md").touch()
        location = patch("downloads.ROOT", root)
        location.start()
        self.addCleanup(location.stop)
        self.draft = json.dumps(dict(isDraft=True, isPrerelease=False, assets=[{}], databaseId=42))
        self.published = json.dumps(release("0.2.6"))

    def test_publish_uses_gh_for_every_page_and_keeps_confirmed_release(self):
        pages = [json.dumps([release("0.3.0", draft=True)] * 100), json.dumps([release("0.2.5")])]
        with patch("subprocess.check_output", side_effect=[self.draft, self.published, *pages]) as read, \
                patch("subprocess.run") as edit, patch("downloads.urlopen") as anonymous:
            publish("v0.2.6")
        anonymous.assert_not_called()
        edit.assert_called_once()
        self.assertEqual([item.args[0] for item in read.call_args_list[1:]], [
            ["gh", "api", f"repos/{REPO}/releases/42"],
            ["gh", "api", f"repos/{REPO}/releases?per_page=100&page=1"],
            ["gh", "api", f"repos/{REPO}/releases?per_page=100&page=2"],
        ])
        self.assertIn("ios links 0.2.6.9", self.page.read_text(encoding="utf-8"))

    def test_failed_sync_can_resume_without_republishing(self):
        responses = [self.draft, self.published, subprocess.CalledProcessError(1, "gh"),
                     json.dumps([release("0.2.6")])]
        with patch("subprocess.check_output", side_effect=responses) as read, \
                patch("subprocess.run") as edit, patch("downloads.urlopen") as anonymous:
            with self.assertRaisesRegex(SystemExit, "已发布.*downloads.py --gh"):
                publish("v0.2.6")
            self.assertEqual(self.page.read_text(encoding="utf-8"), self.original)
            main(["--gh"])
        edit.assert_called_once()
        self.assertEqual(edit.call_args.args[0], ["gh", "release", "edit", "v0.2.6", "-R", REPO, "--draft=false"])
        self.assertEqual(read.call_args.args[0], ["gh", "api", f"repos/{REPO}/releases?per_page=100&page=1"])
        anonymous.assert_not_called()
        self.assertIn("ios links 0.2.6.9", self.page.read_text(encoding="utf-8"))

    def test_default_sync_stays_anonymous(self):
        data = BytesIO(json.dumps([release("0.2.5")]).encode())
        with patch("downloads.urlopen", return_value=data) as anonymous, patch("subprocess.check_output") as gh:
            main([])
        anonymous.assert_called_once()
        gh.assert_not_called()
        self.assertIn("ios links 0.2.5.9", self.page.read_text(encoding="utf-8"))
