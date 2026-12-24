"""Writes CHANGELOG.md from changelog.json, or prints one build's notes.

python3 tool/changelog.py          -> rewrites CHANGELOG.md
python3 tool/changelog.py notes 79 -> that build's notes as one line (CI)
"""
import json
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
data = json.loads((root / "changelog.json").read_text(encoding="utf-8"))

if len(sys.argv) == 3 and sys.argv[1] == "notes":
    entry = next((b for b in data["builds"] if str(b["build"]) == sys.argv[2]), None)
    if entry:
        print(entry["title"] + ": " + " ".join(entry["changes"]))
    sys.exit(0)

lines = [
    "# TrailerSaver changelog",
    "",
    "What changed in each build, newest first. Download the newest build from the "
    f"[release page]({data['downloads']}). The same list for apps: "
    "[changelog.json](changelog.json).",
    "",
]
for b in data["builds"]:
    lines += [f"## Build {b['build']}: {b['title']}", "", f"_{b['date']}_", ""]
    lines += [f"- {c}" for c in b["changes"]]
    lines.append("")
(root / "CHANGELOG.md").write_text("\n".join(lines), encoding="utf-8")
