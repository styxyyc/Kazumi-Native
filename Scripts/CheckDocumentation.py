"""Validate local Markdown links, anchors, and embedded screenshots."""
from pathlib import Path
from urllib.parse import unquote, urlsplit
import re

root = Path(__file__).resolve().parent.parent
docs = sorted(root.glob("*.md")) + sorted((root / "Documentation").rglob("*.md"))
images, count = set(), 0
for doc in docs:
    text = re.sub(r"^```.*?^```", "", doc.read_text(), flags=re.S | re.M)
    links = re.findall(r"\]\(([^)]+)\)|(?:href|src|srcset)=\"([^\"]+)\"", text)
    for markdown, html in links:
        ref = urlsplit(markdown or html)
        if ref.scheme in {"https", "http"}:
            continue
        count += 1
        target = (doc.parent / unquote(ref.path)).resolve() if ref.path else doc
        if not target.is_relative_to(root) or not target.exists():
            raise SystemExit(f"Missing link in {doc.name}: {ref.path}")
        if target.suffix in {".png", ".jpg"}:
            images.add(target)
        if ref.fragment:
            titles = re.findall(r"^#{1,6}\s+(.+)$", target.read_text(), re.M)
            anchors = {re.sub(r"[^\w -]", "", t.lower()).replace(" ", "-") for t in titles}
            if unquote(ref.fragment) not in anchors:
                raise SystemExit(f"Missing anchor in {doc.name}: {ref.fragment}")
unused = set((root / "Documentation/Images").glob("*")) - images
if unused:
    raise SystemExit(f"Unreferenced images: {unused}")
print(f"{len(docs)} documents, {count} local links, {len(images)} images")
