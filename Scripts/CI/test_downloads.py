import unittest
from downloads import BASE, render, select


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
