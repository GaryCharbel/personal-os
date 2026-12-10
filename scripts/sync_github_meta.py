"""Syncs labels and milestones from .github/project-meta.yml to GitHub.

Usage:  python scripts/sync_github_meta.py [owner/repo]
Needs:  the GitHub CLI (`gh`, authenticated) and PyYAML.

Idempotent: creates what is missing and updates colour/description changes.
It never deletes labels or milestones.
"""
import json
import subprocess
import sys
from pathlib import Path
from urllib.parse import quote

import yaml

ROOT = Path(__file__).resolve().parents[1]
REPO = sys.argv[1] if len(sys.argv) > 1 else "GaryCharbel/personal-management"


def gh(*args: str, body: dict | None = None) -> object:
    cmd = ["gh", "api", *args]
    if body is not None:
        cmd += ["--input", "-"]
    result = subprocess.run(
        cmd,
        input=json.dumps(body).encode() if body is not None else None,
        capture_output=True,
        check=True,
    )
    out = result.stdout.decode("utf-8").strip()
    return json.loads(out) if out else None


def main() -> None:
    meta = yaml.safe_load((ROOT / ".github" / "project-meta.yml").read_text("utf-8"))

    existing = {l["name"]: l for l in gh(f"repos/{REPO}/labels?per_page=100", "--paginate")}
    for label in meta["labels"]:
        name = label["name"]
        want = {"color": label["color"].lower(), "description": label.get("description", "")}
        have = existing.get(name)
        if have is None:
            gh(f"repos/{REPO}/labels", "-X", "POST", body={"name": name, **want})
            print(f"+ label  {name}")
        elif (have["color"].lower(), have.get("description") or "") != (want["color"], want["description"]):
            gh(f"repos/{REPO}/labels/{quote(name)}", "-X", "PATCH", body=want)
            print(f"~ label  {name}")

    milestones = {
        m["title"]: m
        for m in gh(f"repos/{REPO}/milestones?state=all&per_page=100", "--paginate")
    }
    for ms in meta["milestones"]:
        title, desc = ms["title"], ms.get("description", "")
        have = milestones.get(title)
        if have is None:
            gh(f"repos/{REPO}/milestones", "-X", "POST", body={"title": title, "description": desc})
            print(f"+ milestone  {title}")
        elif (have.get("description") or "") != desc:
            gh(f"repos/{REPO}/milestones/{have['number']}", "-X", "PATCH", body={"description": desc})
            print(f"~ milestone  {title}")
    print("Labels and milestones are in sync.")


if __name__ == "__main__":
    main()
