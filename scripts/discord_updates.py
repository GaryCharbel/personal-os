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
MAX_POINTS = 5

# The line under the heading; the heading itself says what it is about.
MERGED = {
    "feat": [
        "Good news, a new feature is in.",
        "A new feature has joined the build.",
        "The latest addition has landed.",
    ],
    "fix": [
        "One problem fewer. The fix is in.",
        "Repairs complete.",
        "That one is dealt with.",
    ],
    "build": ["Parts replaced.", "Routine maintenance done."],
    "other": ["A little housekeeping is done.", "Some work behind the scenes."],
}
FAILED = [
    "We have a problem. The checks failed.",
    "I'm afraid the checks did not pass.",
    "This needs your attention: the checks failed.",
]
RELEASED = [
    "The new version is out, and the installers are ready.",
    "Your new version is ready to install.",
]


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


def message(heading, colour, *parts, url=None, link=None, facts=()):
    """One embed. Discord shows plain embed text small, so the subject is a
    large heading and every part gets its own paragraph.
    facts: (name, value) pairs, shown side by side."""
    text = "\n\n".join([f"## {heading}", *(p for p in parts if p)])
    end = f"\n\n**[{link}]({url})**" if url else ""
    embed = {"description": text[: 4000 - len(end)] + end, "color": colour}
    if facts:
        embed["fields"] = [
            {"name": n, "value": f"**{v}**", "inline": True} for n, v in facts
        ]
    return {
        "username": "JARVIS",
        "embeds": [embed],
        # Nothing written on GitHub can ping anyone.
        "allowed_mentions": {"parse": []},
    }


def bullets(title, items):
    """A titled list, or nothing when there are no items."""
    if not items:
        return ""
    lines = [f"- {plain(i, 90)}" for i in items[:MAX_POINTS]]
    if len(items) > MAX_POINTS:
        lines.append(f"- and {len(items) - MAX_POINTS} more")
    return f"### {title}\n" + "\n".join(lines)


def merged(event):
    pr = event["pull_request"]
    if not pr.get("merged"):
        return None
    kind, what = split_title(pr["title"])
    return message(
        plain(what),
        GREEN,
        pick(MERGED.get(kind, MERGED["other"]), pr["number"]),
        url=pr["html_url"],
        link="See what changed",
    )


def failed_jobs(run, api):
    """The names of the jobs that failed; none when GitHub had no machine for
    a job and cancelled it. ("CI passed" fails then, and the run with it, but
    the code is fine.) A job that ran out of time is also marked cancelled:
    it did get a machine, so it counts."""
    if run["conclusion"] not in ("failure", "timed_out", "startup_failure"):
        return []
    jobs = api(f"actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
    failed = []
    for j in jobs:
        if j["name"] == "CI passed":  # only repeats what the others say
            continue
        if j["conclusion"] in ("failure", "timed_out"):
            failed.append(j["name"])
        elif j["conclusion"] == "cancelled" and j.get("runner_id"):
            failed.append(j["name"] + " (stopped before it finished)")
    no_machine = any(j["conclusion"] == "cancelled" for j in jobs)
    return failed or ([] if no_machine else ["The run itself"])


def ci_failed(event, api):
    run = event["workflow_run"]
    # A fork's run isn't ours to report.
    if (run.get("head_repository") or {}).get("full_name") != event["repository"]["full_name"]:
        return None
    failed = failed_jobs(run, api)
    if not failed:
        return None
    on_branch = run["event"] == "push"
    on_pr = run["event"] == "pull_request"
    what = split_title(run["display_title"])[1] if on_pr else run["head_branch"]
    return message(
        plain(what),
        RED,
        pick(FAILED, run["id"]),
        bullets("What failed", failed),
        "This is the branch itself, so it comes first."
        if on_branch
        else "It can't be merged until this is fixed."
        if on_pr
        else "",
        url=run["html_url"],
        link="See the run",
    )


def headline(point):
    """'**Notes page:** your notes as cards...' -> 'Notes page', and GitHub's
    own 'feat(notes): add tags by @someone in https://...' -> 'Add tags'."""
    generated = re.match(r"(.+) by @\S+ in https://\S+$", point)
    if generated:
        return split_title(generated.group(1))[1]
    point = point.replace("**", "")
    head, colon, _ = point.partition(": ")
    return head if colon and len(head) <= 80 else point


def released(event, api):
    """The Release workflow also publishes development builds, and skips a
    version that is already out: only a release made by this run counts."""
    run = event["workflow_run"]
    if run["conclusion"] in ("failure", "timed_out", "startup_failure"):
        return message(
            "Publishing failed",
            RED,
            "The build passed its checks, but I could not publish it. "
            "Running the Release workflow again usually settles it.",
            url=run["html_url"],
            link="See the run",
        )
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
    notes = (rel["body"] or "").replace("\r", "").split("### Install")[0]
    # A point can go on over the next, indented lines.
    points = re.findall(r"^[-*] +(.+(?:\n[ \t]+(?![-*] )\S.*)*)", notes, re.M)
    return message(
        plain(rel["name"] or rel["tag_name"]),
        GOLD,
        pick(RELEASED, rel["id"]),
        bullets("What's new", [headline(p) for p in points]),
        url=rel["html_url"],
        link="Release notes and downloads",
    )


def recap(api, now, scheduled=False):
    """The last 24 hours. GitHub often starts scheduled runs late, so those
    always cover 18:00 to 18:00 UTC: no change is missed or told twice."""
    end = now
    if scheduled:
        end = now.replace(hour=18, minute=0, second=0, microsecond=0)
        if end > now:
            end -= dt.timedelta(days=1)
    form = "%Y-%m-%dT%H:%M:%SZ"
    stamp, until = (end - dt.timedelta(days=1)).strftime(form), end.strftime(form)
    pulls = api("pulls?state=closed&base=develop&sort=updated&direction=desc&per_page=100")
    done = [p for p in pulls if stamp <= (p["merged_at"] or "") < until]
    closed = [
        i
        for i in api(f"issues?state=closed&since={stamp}&per_page=100")
        if "pull_request" not in i and stamp <= i["closed_at"] < until
    ]
    if not done and not closed:
        return None  # a quiet day needs no message
    waiting = api("pulls?state=open&per_page=100")
    runs = api("actions/workflows/ci.yml/runs?branch=develop&event=push&per_page=1")
    last = (runs["workflow_runs"] or [None])[0]

    titles = [split_title(p["title"]) for p in done]
    build, colour, link = "", BLUE, None
    if last and last["status"] == "completed":
        if last["conclusion"] == "success":
            build = "The development build is healthy."
        elif failed_jobs(last, api):
            build = "The development build is failing, so I would start there."
            colour, link = RED, last["html_url"]
    return message(
        "Here is your day",
        colour,
        bullets("New", [what for kind, what in titles if kind == "feat"]),
        bullets("Fixed", [what for kind, what in titles if kind == "fix"]),
        build,
        url=link,
        link="See the failing run",
        facts=[
            ("Merged", len(done)),
            ("Issues closed", len(closed)),
            ("Still open", len(waiting)),
        ],
    )


def hello():
    return message("Good day", BLUE, "The connection works. I will keep you posted.")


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
    except OSError as e:  # no connection, or no answer in time
        sys.exit(f"::error::Couldn't reach Discord ({e}); run the workflow again.")


def main(argv):
    sys.stdout.reconfigure(encoding="utf-8")
    what, dry = argv[0], "--dry-run" in argv
    event = {}
    if os.environ.get("GITHUB_EVENT_PATH"):
        with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as f:
            event = json.load(f)
    makers = {
        "merged": lambda: merged(event),
        "ci-failed": lambda: ci_failed(event, github),
        "released": lambda: released(event, github),
        "recap": lambda: recap(
            github,
            dt.datetime.now(dt.timezone.utc),
            os.environ.get("GITHUB_EVENT_NAME") == "schedule",
        ),
        "hello": hello,
    }
    try:
        body = makers[what]()
    except OSError as e:  # includes GitHub's error answers
        sys.exit(f"::error::Couldn't read from GitHub ({e}); run the workflow again.")
    if body is None:
        print("Nothing to report.")
        return
    print(body["embeds"][0]["description"], body["embeds"][0].get("fields", ""))
    if dry:
        return
    url = os.environ.get("DISCORD_WEBHOOK_URL", "").strip()
    if not url:
        print("::notice::No DISCORD_WEBHOOK_URL secret, so nothing was sent.")
        return
    post(url, body)


if __name__ == "__main__":
    main(sys.argv[1:])
