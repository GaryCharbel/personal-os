#!/usr/bin/env python3
"""Tells a Discord channel what happened in the repository, as JARVIS.

Usage: discord_updates.py merged|ci-failed|released|recap|hello [--dry-run]

Run by .github/workflows/discord.yml. The lines are prepared here and filled
in with what GitHub reports, so nothing is ever made up. Standard library only.

Environment:
  DISCORD_WEBHOOK_URL  where to post; without it nothing is sent
  GH_TOKEN             reads the repository (jobs, releases, pull requests)
  GITHUB_REPOSITORY    owner/name
  GITHUB_EVENT_PATH    the event that started the workflow (JSON)
"""

import datetime as dt
import json
import os
import re
import sys
import urllib.error
import urllib.request

BLUE, GREEN, RED, GOLD = 0x4D8DFF, 0x2ECC71, 0xE74C3C, 0xF1C40F
MAX_LINES = 10

MERGED = {
    "feat": [
        "Something new is in: **{what}**.",
        "The latest addition has landed: **{what}**.",
        "A new feature has joined the build: **{what}**.",
    ],
    "fix": [
        "One problem fewer: **{what}**.",
        "Repairs complete: **{what}**.",
        "That one is dealt with: **{what}**.",
    ],
    "build": [
        "Parts replaced: **{what}**.",
        "Routine maintenance done: **{what}**.",
    ],
    "other": [
        "A little housekeeping: **{what}**.",
        "Behind the scenes: **{what}**.",
    ],
}
FAILED = [
    "We have a problem. The checks failed on **{what}**.",
    "I'm afraid the checks did not pass on **{what}**.",
    "Something needs your attention: the checks failed on **{what}**.",
]
RELEASED = [
    "**{what}** is out, and the installers are ready.",
    "**{what}** has been released. It is ready to install.",
]
QUIET_END = ["Nothing is waiting for you.", "All quiet otherwise."]


def pick(lines, seed):
    """The same event always gets the same line; different events vary."""
    return lines[seed % len(lines)]


def plain(text, limit=200):
    """Text from GitHub, safe inside a Discord message: one line, with
    Discord's formatting characters shown as typed."""
    text = " ".join(str(text).split())
    if len(text) > limit:
        text = text[: limit - 1].rstrip() + "…"
    return re.sub(r"([\\*_~`|\[\]<>#])", r"\\\1", text)


def split_title(title):
    """'feat(focus): start a session' -> ('feat', 'Start a session')."""
    m = re.match(r"(\w+)(?:\([^)]*\))?!?:\s*(.+)", title.strip(), re.S)
    kind, rest = (m.group(1).lower(), m.group(2)) if m else ("other", title.strip())
    return kind, rest[:1].upper() + rest[1:]


def count(n, one, many=None):
    return f"{n} {one if n == 1 else many or one + 's'}"


def message(text, colour, url=None, link=None):
    if url:
        text += f"\n[{link}]({url})"
    return {
        "username": "JARVIS",
        "embeds": [{"description": text[:4000], "color": colour}],
        # Nothing written on GitHub can ping anyone.
        "allowed_mentions": {"parse": []},
    }


def merged(event):
    pr = event["pull_request"]
    if not pr.get("merged"):
        return None
    kind, what = split_title(pr["title"])
    line = pick(MERGED.get(kind, MERGED["other"]), pr["number"])
    return message(
        line.format(what=plain(what)),
        GREEN,
        pr["html_url"],
        f"Pull request {pr['number']}",
    )


def ci_failed(event, api):
    run = event["workflow_run"]
    # A cancelled run is GitHub or a newer push, not a failure. A fork's run
    # isn't ours to report.
    if run["conclusion"] not in ("failure", "timed_out", "startup_failure"):
        return None
    if (run.get("head_repository") or {}).get("full_name") != event["repository"]["full_name"]:
        return None
    branch = run["head_branch"]
    what = branch if run["event"] == "push" else split_title(run["display_title"])[1]
    text = pick(FAILED, run["id"]).format(what=plain(what))
    jobs = api(f"actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
    # "CI passed" only repeats what the other jobs say.
    bad = [
        j["name"]
        for j in jobs
        if j["conclusion"] in ("failure", "timed_out") and j["name"] != "CI passed"
    ]
    if not bad and any(j["conclusion"] == "cancelled" for j in jobs):
        # GitHub had no machine for a job and cancelled it. "CI passed" then
        # fails, and the run with it, but nothing is wrong with the code.
        return None
    if bad:
        text += "\nWhat failed: " + ", ".join(plain(n) for n in bad) + "."
    if run["event"] == "push":
        text += f"\nThis is on {plain(branch)} itself, so it comes first."
    else:
        text += "\nIt can't be merged until this is fixed."
    return message(text, RED, run["html_url"], "See the run")


def headline(point):
    """'**Notes page:** your notes as cards...' -> 'Notes page'."""
    point = point.replace("**", "")
    head, colon, _ = point.partition(": ")
    return head if colon and len(head) <= 80 else point


def released(event, api):
    """The Release workflow also publishes development builds, and skips a
    version that is already out: only a release made by this run counts."""
    run = event["workflow_run"]
    if run["conclusion"] != "success":
        return None
    try:
        rel = api("releases/latest")
    except urllib.error.HTTPError as e:
        if e.code == 404:  # no release yet
            return None
        raise
    if rel["published_at"] < run["run_started_at"]:
        return None
    text = pick(RELEASED, rel["id"]).format(what=plain(rel["name"] or rel["tag_name"]))
    notes = (rel["body"] or "").replace("\r", "").split("### Install")[0]
    # A point can go on over the next, indented lines.
    points = re.findall(r"^[-*] +(.+(?:\n[ \t]+(?![-*] )\S.*)*)", notes, re.M)
    if points:
        text += "\n" + "\n".join(
            "• " + plain(headline(p), 160) for p in points[:5]
        )
        if len(points) > 5:
            text += f"\n…and {len(points) - 5} more."
    return message(text, GOLD, rel["html_url"], "Release notes and downloads")


def recap(api, now):
    since = now - dt.timedelta(days=1)
    stamp = since.strftime("%Y-%m-%dT%H:%M:%SZ")
    pulls = api("pulls?state=closed&base=develop&sort=updated&direction=desc&per_page=100")
    done = [p for p in pulls if (p["merged_at"] or "") >= stamp]
    closed = [
        i
        for i in api(f"issues?state=closed&since={stamp}&per_page=100")
        if "pull_request" not in i and i["closed_at"] >= stamp
    ]
    if not done and not closed:
        return None  # a quiet day needs no message
    waiting = api("pulls?state=open&per_page=100")
    runs = api("actions/workflows/ci.yml/runs?branch=develop&event=push&per_page=1")
    last = (runs["workflow_runs"] or [None])[0]

    text = (
        f"Your daily summary: {count(len(done), 'change')} merged and "
        f"{count(len(closed), 'issue')} closed."
    )
    for p in done[:MAX_LINES]:
        text += f"\n• {plain(split_title(p['title'])[1], 120)}"
    if len(done) > MAX_LINES:
        text += f"\n…and {len(done) - MAX_LINES} more."
    colour = BLUE
    if last and last["status"] == "completed":
        if last["conclusion"] == "success":
            text += "\nThe development build is healthy."
        elif last["conclusion"] != "cancelled":
            text += f"\n[The development build is failing.]({last['html_url']})"
            colour = RED
    if waiting:
        text += f"\nStill open: {count(len(waiting), 'pull request')}."
    else:
        text += "\n" + pick(QUIET_END, now.toordinal())
    return message(text, colour)


def hello():
    return message("Good day. The connection works, and I will keep you posted.", BLUE)


def github(path):
    req = urllib.request.Request(
        f"https://api.github.com/repos/{os.environ['GITHUB_REPOSITORY']}/{path}",
        headers={
            "Authorization": f"Bearer {os.environ['GH_TOKEN']}",
            "Accept": "application/vnd.github+json",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def post(url, body):
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode(),
        # Discord refuses Python's default User-Agent.
        headers={"Content-Type": "application/json", "User-Agent": "ci-notifier/1.0"},
    )
    try:
        urllib.request.urlopen(req, timeout=30).close()
    except urllib.error.HTTPError as e:
        hint = (
            "the webhook was deleted or its URL is wrong: update the "
            "DISCORD_WEBHOOK_URL secret"
            if e.code in (401, 403, 404)
            else "try running the workflow again"
        )
        sys.exit(f"::error::Discord refused the message ({e.code}); {hint}.")
    except urllib.error.URLError as e:
        sys.exit(f"::error::Couldn't reach Discord ({e.reason}); run the workflow again.")


def main(argv):
    sys.stdout.reconfigure(encoding="utf-8")
    what, dry = argv[0], "--dry-run" in argv
    event = {}
    if os.environ.get("GITHUB_EVENT_PATH"):
        with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as f:
            event = json.load(f)
    body = {
        "merged": lambda: merged(event),
        "ci-failed": lambda: ci_failed(event, github),
        "released": lambda: released(event, github),
        "recap": lambda: recap(github, dt.datetime.now(dt.timezone.utc)),
        "hello": hello,
    }[what]()
    if body is None:
        print("Nothing to report.")
        return
    print(body["embeds"][0]["description"])
    if dry:
        return
    url = os.environ.get("DISCORD_WEBHOOK_URL", "").strip()
    if not url:
        print("::notice::No DISCORD_WEBHOOK_URL secret, so nothing was sent.")
        return
    post(url, body)


if __name__ == "__main__":
    main(sys.argv[1:])
