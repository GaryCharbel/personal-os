#!/usr/bin/env python3
"""A three-screen heads-up display for a self-hosted GitHub Actions runner.

    python3 runner_hud.py            open the panels, laid out for the screens there are
    python3 runner_hud.py mission    the running job: gauge, steps, tests, live output
    python3 runner_hud.py pipeline   the whole run, recent runs, open pull requests
    python3 runner_hud.py systems    this machine, the runner and today's jobs

Run it from the runner's folder (the one with run.sh). The panels only watch:
closing them never stops the runner or a job. They ask GitHub through the
GitHub CLI (gh) and read the runner's own log files. What each step usually
takes is remembered in .hud_history.json, which gives the time estimates.
Add --demo to see the panels with made-up data. Standard library only; works
with Python 3.9.
"""
import datetime as dt
import glob
import json
import math
import os
import random
import re
import shlex
import shutil
import statistics
import subprocess
import sys
import threading
import time

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
DEMO = "--demo" in sys.argv
ONCE = "--once" in sys.argv  # draw a few frames and exit (for tests)
HOME = os.getcwd()
HISTORY_FILE = os.path.join(HOME, ".hud_history.json")

RESET, BOLD, DIM = "\033[0m", "\033[1m", "\033[2m"


def colour(n):
    return f"\033[38;5;{n}m"


CYAN, ICE, BLUE, DEEP = colour(51), colour(123), colour(39), colour(24)
AMBER, RED, GREEN, GREY, WHITE = colour(214), colour(196), colour(48), colour(240), colour(255)
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
SPARK = "▁▂▃▄▅▆▇█"
DIGITS = {
    "0": ["█████", "█   █", "█   █", "█   █", "█████"],
    "1": ["    █", "    █", "    █", "    █", "    █"],
    "2": ["█████", "    █", "█████", "█    ", "█████"],
    "3": ["█████", "    █", "█████", "    █", "█████"],
    "4": ["█   █", "█   █", "█████", "    █", "    █"],
    "5": ["█████", "█    ", "█████", "    █", "█████"],
    "6": ["█████", "█    ", "█████", "█   █", "█████"],
    "7": ["█████", "    █", "    █", "    █", "    █"],
    "8": ["█████", "█   █", "█████", "█   █", "█████"],
    "9": ["█████", "█   █", "█████", "    █", "█████"],
    ":": ["     ", "  █  ", "     ", "  █  ", "     "],
    ".": ["  ", "  ", "  ", "  ", "█ "],
    " ": ["  ", "  ", "  ", "  ", "  "],
}
# What a step is, in plain words (matched on the start of its name).
PLAIN = [
    ("Set up job", "Prepare the job"),
    ("Run actions/checkout", "Get the code"),
    ("Run subosito/flutter-action", "Install Flutter"),
    ("Cache compiled native assets", "Restore compiled parts"),
    ("Run flutter pub get", "Get the packages"),
    ("Tests", "Run every test"),
    ("Release build", "Build the app"),
    ("Package installers", "Make the installers"),
    ("Test-install the packages", "Try the installers"),
    ("Upload packages", "Upload the installers"),
    ("Upload coverage", "Upload test coverage"),
    ("Summary", "Write the summary"),
    ("Complete job", "Finish up"),
]

data = {}  # filled by the background threads, read by the painter
lock = threading.Lock()


# ----------------------------------------------------------------- helpers
def clock(seconds):
    m, s = divmod(max(0, int(seconds)), 60)
    h, m = divmod(m, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


def cut(text, width):
    text = str(text)
    return text if len(text) <= width else text[: max(0, width - 1)] + "…"


def visible(text):
    return len(re.sub(r"\033\[[0-9;]*m", "", text))


def clip(text, width):
    """[text] cut to [width] visible characters, keeping its colour codes."""
    if visible(text) <= width:
        return text
    out, shown = "", 0
    for part in re.split(r"(\033\[[0-9;]*m)", text):
        if part.startswith("\033["):
            out += part
        elif shown < width:
            out += part[: width - shown]
            shown += len(part[: width - shown])
    return out + RESET


def pad(text, width):
    return text + " " * max(0, width - visible(text))


def plain(step):
    for start, words in PLAIN:
        if step.startswith(start):
            return words
    return step[4:] if step.startswith("Run ") else step


def other_platform(step):
    """A step meant for another kind of machine: it will be skipped here."""
    mine = {"darwin": "macos", "win32": "windows"}.get(sys.platform, "linux")
    return any(word in step.lower() and word != mine for word in ("windows", "linux", "macos")) or (
        "inno setup" in step.lower() and mine != "windows")


def bar(fraction, width, on=CYAN, off=DEEP):
    fraction = min(1.0, max(0.0, fraction))
    full = int(round(fraction * width))
    return f"{on}{'▰' * full}{off}{'▱' * (width - full)}{RESET}"


def big(text):
    rows = ["", "", "", "", ""]
    for ch in text:
        glyph = DIGITS.get(ch, DIGITS[":"])
        for i in range(5):
            rows[i] += glyph[i] + "  "
    return rows


def ring(progress, tick, radius=9, active=True):
    """A round gauge, drawn with characters twice as tall as wide."""
    rows = []
    sweep = (tick * 0.07) % 1.0
    for y in range(-radius, radius + 1):
        row = ""
        for x in range(-radius * 2, radius * 2 + 1):
            d = math.hypot(x / 2.0, y)
            if radius - 2.2 <= d <= radius:
                turn = (math.atan2(x / 2.0, -y) / (2 * math.pi)) % 1.0
                if active and abs(turn - sweep) < 0.03:
                    row += f"{WHITE}█"
                elif turn <= progress:
                    row += f"{CYAN}█"
                else:
                    row += f"{DEEP}░"
            elif radius - 3.4 <= d < radius - 2.6:
                row += f"{DEEP}·"
            else:
                row += " "
        rows.append(row + RESET)
    return rows


def frame(title, width, right=""):
    left = f"{CYAN}╔═{RESET}{BOLD}{ICE} {title} {RESET}"
    tail = f"{BOLD}{ICE} {right} {RESET}{CYAN}═╗{RESET}" if right else f"{CYAN}═╗{RESET}"
    fill = max(2, width - visible(left) - visible(tail))
    return f"{left}{CYAN}{'═' * fill}{RESET}{tail}"


def heading(text, width):
    line = f"{BLUE}▌{RESET} {BOLD}{ICE}{text}{RESET} "
    return line + f"{DEEP}{'─' * max(0, width - visible(line))}{RESET}"


def fact(label, value, width=10):
    return f"{GREY}{label:<{width}}{RESET}{value}"


MARGIN = 3  # blank columns around every panel


def mark(status, conclusion, tick):
    if status != "completed":
        if status == "in_progress":
            return f"{WHITE}{SPIN[tick % len(SPIN)]}{RESET}"
        return f"{GREY}·{RESET}"
    if conclusion == "success":
        return f"{GREEN}✓{RESET}"
    if conclusion in ("skipped", "neutral"):
        return f"{GREY}–{RESET}"
    if conclusion == "cancelled":
        return f"{AMBER}⊘{RESET}"
    return f"{RED}✗{RESET}"


def word(status, conclusion):
    if status == "in_progress":
        return "running"
    if status != "completed":
        return "waiting"
    return {"success": "passed", "failure": "FAILED", "cancelled": "cancelled", "skipped": "skipped"}.get(conclusion or "", conclusion or "")


def ago(stamp):
    if not stamp:
        return ""
    then = dt.datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    s = (dt.datetime.now(dt.timezone.utc) - then).total_seconds()
    if s < 90:
        return "now"
    if s < 5400:
        return f"{int(s // 60)}m"
    if s < 172800:
        return f"{int(s // 3600)}h"
    return f"{int(s // 86400)}d"


def between(start, end):
    if not start:
        return None

    def at(stamp):
        return dt.datetime.fromisoformat(stamp.replace("Z", "+00:00"))

    finish = at(end) if end else dt.datetime.now(dt.timezone.utc)
    return (finish - at(start)).total_seconds()


def sh(*cmd, timeout=20):
    out = subprocess.run(list(cmd), capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
    return out.stdout


def find_gh():
    for path in (shutil.which("gh"), "/usr/local/bin/gh", "/opt/homebrew/bin/gh"):
        if path and os.path.exists(path):
            return path
    return None


GH = find_gh()


def gh(path):
    if not GH:
        raise RuntimeError("the GitHub CLI (gh) is not installed")
    out = subprocess.run([GH, "api", path], capture_output=True, text=True, encoding="utf-8", timeout=30)
    if out.returncode != 0:
        raise RuntimeError((out.stderr.strip().splitlines() or ["gh failed"])[-1])
    return clean(json.loads(out.stdout))


def clean(value):
    """[value] with control characters taken out of its text: titles and
    branch names are written by anyone, and a terminal obeys what it is sent."""
    if isinstance(value, str):
        return re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", value)
    if isinstance(value, list):
        return [clean(v) for v in value]
    if isinstance(value, dict):
        return {k: clean(v) for k, v in value.items()}
    return value


def shared(key, max_age, fetch):
    """What [fetch] returns, asked at most once per [max_age] seconds across
    all the panels: the answer is kept in a small file beside the runner, so
    three panels cost GitHub's hourly allowance no more than one."""
    if DEMO:
        return fetch()
    path = os.path.join(HOME, f".hud_{key}.json")
    try:
        if time.time() - os.path.getmtime(path) < max_age:
            with open(path, encoding="utf-8") as f:
                return json.load(f)
    except (OSError, ValueError):
        pass
    value = fetch()
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(value, f)
    os.replace(tmp, path)
    return value


def runner_settings():
    with open(os.path.join(HOME, ".runner"), encoding="utf-8-sig") as f:
        config = json.load(f)
    return config["gitHubUrl"].rstrip("/").split("github.com/")[1], config["agentName"]


def every(seconds, key, fetch):
    """Keeps data[key] fresh in the background; errors become data[key + '_error']."""

    def loop():
        while True:
            try:
                value = fetch()
                with lock:
                    data[key] = value
                    data[key + "_at"] = time.time()
                    data.pop(key + "_error", None)
            except Exception as e:  # no network, not signed in, a missing tool
                with lock:
                    data[key + "_error"] = cut(str(e), 70)
            time.sleep(seconds)

    threading.Thread(target=loop, daemon=True).start()


# ----------------------------------------------------------------- history
def load_history():
    if DEMO:
        return demo_history()
    try:
        with open(HISTORY_FILE, encoding="utf-8") as f:
            return json.load(f)
    except OSError:
        return {"steps": {}, "jobs": [], "tests": 0}
    except ValueError:
        # Unreadable: keep it aside rather than write over what it held.
        try:
            os.replace(HISTORY_FILE, f"{HISTORY_FILE}.{int(time.time())}.unreadable")
        except OSError:
            pass
        return {"steps": {}, "jobs": [], "tests": 0}


def remember(job, tests):
    """Records a finished job: how long each step took, and how it ended."""
    history = load_history()
    for name, status, conclusion, took in job["steps"]:
        if status == "completed" and conclusion == "success" and took is not None:
            history["steps"][name] = (history["steps"].get(name, []) + [round(took)])[-5:]
    # Recorded once, however often it is seen to have ended.
    if any(j.get("id") == job.get("id") for j in history["jobs"]):
        return
    history["last"] = [(n, s, c, round(t) if t is not None else None) for n, s, c, t in job["steps"] if not (c == "skipped")]
    history["jobs"] = (history["jobs"] + [{
        "id": job.get("id"), "name": job["name"], "result": job.get("conclusion") or "unknown", "seconds": round(between(job.get("started"), job.get("completed")) or 0),
        "at": time.strftime("%Y-%m-%d %H:%M"), "sha": job["sha"], "title": job["title"], "tests": tests,
    }])[-40:]
    if tests and job.get("conclusion") == "success":
        history["tests"] = tests
    tmp = f"{HISTORY_FILE}.{os.getpid()}.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(history, f)
    os.replace(tmp, HISTORY_FILE)


def usual(history, name):
    times = history["steps"].get(name)
    return statistics.median(times) if times else None


def forecast(job, history):
    """Seconds left and the share done, from what each step usually takes;
    (None, share of steps done) while there is nothing to go by."""
    steps = [s for s in job["steps"] if not (s[1] == "completed" and s[2] == "skipped")]
    done = len([s for s in steps if s[1] == "completed"])
    known = [usual(history, s[0]) for s in steps]
    # Nothing to go by until at least one of the steps still to come has run
    # here before. A step that never has (one that is skipped on this kind of
    # machine, but waits its turn first) counts as taking no time.
    if not steps or not any(k is not None for k, s in zip(known, steps) if s[1] != "completed"):
        return None, (done / len(steps) if steps else 0.0)
    left = 0.0
    for (name, status, _, took), expect in zip(steps, known):
        expect = expect or 0
        if status == "in_progress":
            left += max(5.0, expect - (took or 0))
        elif status != "completed":
            left += expect
    spent = between(job.get("started"), None) or 0
    return left, spent / max(1.0, spent + left)


# ------------------------------------------------------------ data sources
SCREENS = """ObjC.import("AppKit"); var s=$.NSScreen.screens, out=[];
for (var i=0;i<s.count;i++){var f=s.objectAtIndex(i).frame; out.push([f.origin.x,f.origin.y,f.size.width,f.size.height].join(","));}
out.join(";")"""


def shape(run, job, jobs):
    return {
        "id": job["id"],
        "name": job["name"],
        "started": job.get("started_at"),
        "completed": job.get("completed_at"),
        "conclusion": job.get("conclusion"),
        "branch": run.get("head_branch") or "",
        "event": run.get("event") or "",
        "sha": (run.get("head_sha") or "")[:7],
        "title": run.get("display_title") or "",
        "by": (run.get("triggering_actor") or {}).get("login", ""),
        "attempt": run.get("run_attempt", 1),
        "steps": [
            (s["name"], s["status"], s.get("conclusion"), between(s.get("started_at"), s.get("completed_at")))
            for s in job.get("steps", [])
        ],
        "others": [
            (j["name"], j["status"], j.get("conclusion"),
             next((s["name"] for s in j.get("steps", []) if s["status"] == "in_progress"), ""),
             between(j.get("started_at"), j.get("completed_at")) if j.get("started_at") and j["status"] != "queued" else None)
            for j in jobs if j["id"] != job["id"]
        ],
    }


watching = {"job": None, "tests": 0, "failures": [], "change": {}, "samples": []}


def change_of(repo, sha):
    """The commit being built: who wrote it and how big it is (asked once)."""
    if sha not in watching["change"]:
        try:
            c = gh(f"repos/{repo}/commits/{sha}")
            watching["change"] = {sha: {"author": c["commit"]["author"]["name"], "files": len(c.get("files", [])),
                                        "added": c["stats"]["additions"], "removed": c["stats"]["deletions"]}}
        except Exception:
            watching["change"] = {sha: {}}
    return watching["change"][sha]


def waiting_runs(repo):
    try:
        return gh(f"repos/{repo}/actions/runs?status=queued&per_page=1").get("total_count", 0)
    except Exception:
        return None


def watch_job():
    """The job panel's own view of the job: it shares what it learns with the
    other panels, and it alone records a job that just ended (it is the only
    panel that reads the test output, so only it knows the test count)."""
    found = shared("job", 14, fetch_job)
    last = watching["job"]
    if not DEMO and last and last.get("id") != found.get("id"):
        try:
            repo, _ = runner_settings()
            ended = gh(f"repos/{repo}/actions/jobs/{last['id']}")
            if ended["status"] == "completed":
                run = {"head_branch": last["branch"], "event": last["event"], "head_sha": last["sha"], "display_title": last["title"]}
                final = shape(run, ended, [])
                remember(dict(last, steps=final["steps"], conclusion=final["conclusion"], completed=final["completed"], started=final["started"]), watching["tests"])
        except Exception:
            pass
        watching.update(tests=0, failures=[], samples=[])
    watching["job"] = found if found.get("name") else None
    return found


def fetch_job():
    """The job this runner is working on, as GitHub reports it."""
    if DEMO:
        return demo_job()
    repo, runner = runner_settings()
    found = {"runner": runner, "name": None}
    for run in gh(f"repos/{repo}/actions/runs?status=in_progress&per_page=20")["workflow_runs"]:
        jobs = gh(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
        mine = [j for j in jobs if j.get("runner_name") == runner and j["status"] == "in_progress"]
        if mine:
            found = dict(shape(run, mine[0], jobs), runner=runner)
            found["change"] = change_of(repo, run.get("head_sha") or "")
            break
    if not found.get("name"):
        found["waiting"] = waiting_runs(repo)
    return found


TEST_LINE = re.compile(r"^(\d+:\d+) \+(\d+)(?: ~(\d+))?(?: -(\d+))?: (.*)$")
CURL_LINE = re.compile(r"^\s*(\d+)\s+(\S+)\s+\d+\s+(\S+)\s+\d+\s+\d+\s+(\S+)\s+\d+\s+[\d:\-]+\s+[\d:\-]+\s+([\d:\-]+)\s+(\S+)\s*$")


def fetch_feed():
    """The newest lines the running step printed, and what they say about it."""
    if DEMO:
        return demo_feed()
    pages = glob.glob(os.path.join(HOME, "_diag", "pages", "*.log"))
    if not pages:
        return {"lines": [], "now": None}
    newest = max(pages, key=os.path.getmtime)
    if time.time() - os.path.getmtime(newest) > 120:
        return {"lines": [], "now": None}
    with open(newest, "rb") as f:
        f.seek(0, 2)
        f.seek(max(0, f.tell() - 12000))
        text = f.read().decode("utf-8", "replace")
    lines = []
    for line in text.replace("\r", "\n").split("\n")[1:]:
        line = re.sub(r"^\d{4}-\d\d-\d\dT[\d:.]+Z ?", "", line)
        line = re.sub(r"\033\[[0-9;]*[A-Za-z]", "", line)
        line = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", line).rstrip()
        # The job's own folder says nothing: show paths from the project's root.
        line = re.sub(r"(?:[A-Za-z]:)?[/\\]\S*?[/\\](test|lib|tool|integration_test)[/\\]", lambda m: m.group(1) + "/", line)
        # Lines the runner marks as secrets, and its own bookkeeping, stay out.
        if line and not line.startswith("##[") and "***" not in line:
            lines.append(line)
    return {"lines": lines[-60:], "now": read_feed(lines)}


def read_feed(lines):
    """What the step is doing, when its output says so: tests or a download."""
    for line in reversed(lines):
        t = TEST_LINE.match(line)
        if t:
            for other in lines:
                failed = TEST_LINE.match(other)
                if failed and other.rstrip().endswith("[E]"):
                    name = failed.group(5)[:-3].strip()
                    if name not in watching["failures"]:
                        watching["failures"].append(name)
            watching["tests"] = int(t.group(2))
            watching["samples"] = (watching["samples"] + [(time.time(), int(t.group(2)))])[-90:]
            return {"kind": "tests", "at": t.group(1), "passed": int(t.group(2)), "skipped": int(t.group(3) or 0),
                    "failed": int(t.group(4) or 0), "current": t.group(5), "failures": watching["failures"][-6:]}
        c = CURL_LINE.match(line)
        if c:
            return {"kind": "download", "percent": int(c.group(1)), "total": c.group(2), "got": c.group(3),
                    "average": c.group(4), "left": c.group(5), "speed": c.group(6)}
    return None


def fetch_pipeline():
    if DEMO:
        return demo_pipeline()
    repo, _ = runner_settings()
    runs = gh(f"repos/{repo}/actions/runs?per_page=40")["workflow_runs"]
    pulls = gh(f"repos/{repo}/pulls?state=open&per_page=12")
    releases = gh(f"repos/{repo}/releases?per_page=6")
    return {
        "repo": repo,
        "runs": [
            (r["status"], r.get("conclusion"), r.get("name") or "", r.get("head_branch") or "", r.get("display_title") or "",
             r.get("event") or "", r.get("created_at"), between(r.get("run_started_at"), r.get("updated_at")) if r["status"] == "completed" else between(r.get("run_started_at"), None))
            for r in runs
        ],
        "pulls": [(p["number"], p["title"], p["head"]["ref"], p["user"]["login"], p.get("created_at"), p.get("draft", False)) for p in pulls],
        "releases": [(r.get("name") or r["tag_name"], r["prerelease"], r.get("published_at")) for r in releases],
    }


def fetch_branches():
    """main (what is released) and develop (what comes next), side by side."""
    if DEMO:
        return demo_branches()
    repo, _ = runner_settings()
    out = {}
    for branch in ("main", "develop"):
        commits = gh(f"repos/{repo}/commits?sha={branch}&per_page=30")
        runs = gh(f"repos/{repo}/actions/runs?branch={branch}&per_page=8")["workflow_runs"]
        try:
            import base64
            text = base64.b64decode(gh(f"repos/{repo}/contents/pubspec.yaml?ref={branch}")["content"]).decode("utf-8", "replace")
            version = (re.search(r"^version:\s*(\S+)", text, re.M) or [None, "—"])[1]
        except Exception:
            version = "—"
        out[branch] = {
            "version": version,
            "commits": [(c["commit"]["message"].splitlines()[0], c["commit"]["committer"]["date"], c["sha"][:7]) for c in commits
                        if not c["commit"]["message"].startswith(("Merge remote-tracking branch", "Merge branch"))],
            "runs": [(r["status"], r.get("conclusion"), r.get("name") or "", r.get("display_title") or "", r.get("created_at"),
                      between(r.get("run_started_at"), r.get("updated_at")) if r["status"] == "completed" else between(r.get("run_started_at"), None)) for r in runs],
        }
    gap = gh(f"repos/{repo}/compare/main...develop?per_page=1")
    out["ahead"], out["behind"] = gap.get("ahead_by", 0), gap.get("behind_by", 0)
    return out


BUILD_PROGRAMS = ("dart", "dartaotruntime", "dartvm", "flutter_tester", "xcodebuild", "clang", "swift-frontend", "ld", "pod", "Runner.Worker", "XCBBuildService")


def fetch_load():
    """What the build itself is using: its programs, processor and memory."""
    if DEMO:
        t = time.time()
        return {"count": 9, "cpu": 640 + 200 * math.sin(t / 4), "mem": 5.2e9, "testers": 6,
                "top_mem": [(2.1e9, "dart"), (1.6e9, "flutter_tester"), (0.9e9, "xcodebuild"), (0.4e9, "Terminal"), (0.3e9, "WindowServer")]}
    rows = []
    for line in sh("ps", "-Aco", "%cpu,rss,comm").splitlines()[1:]:
        parts = line.strip().split(None, 2)
        if len(parts) == 3:
            try:
                rows.append((float(parts[0]), int(parts[1]) * 1024, parts[2]))
            except ValueError:
                pass
    build = [r for r in rows if r[2] in BUILD_PROGRAMS]
    by_name = {}
    for cpu, mem, name in rows:
        by_name[name] = by_name.get(name, 0) + mem
    return {
        "count": len(build),
        "cpu": sum(r[0] for r in build),
        "mem": sum(r[1] for r in build),
        "testers": len([r for r in build if r[2] == "flutter_tester"]),
        "top_mem": sorted(((m, n) for n, m in by_name.items()), reverse=True)[:6],
    }


setup = {"last": None, "rate": 0.0}


def fetch_setup():
    """A tool being fetched outside any job (Flutter, the first time): how far
    it is. Reads the file being written in _flutter_dl; None when there is none."""
    path = os.path.join(HOME, "_flutter_dl", "flutter.zip")
    if not os.path.exists(path):
        setup.update(last=None, rate=0.0)
        return None
    got, now = os.path.getsize(path), time.time()
    if setup["last"] and now > setup["last"][0]:
        rate = max(0.0, (got - setup["last"][1]) / (now - setup["last"][0]))
        setup["rate"] = rate if not setup["rate"] else setup["rate"] * 0.8 + rate * 0.2
    setup["last"] = (now, got)
    total = None
    try:
        with open(os.path.join(HOME, "_flutter_dl", "total"), encoding="utf-8") as f:
            total = int(f.read().strip())
    except (OSError, ValueError):
        pass
    return {"got": got, "total": total, "rate": setup["rate"]}


def fetch_systems():
    if DEMO:
        return demo_systems()
    top = sh("top", "-l", "1", "-n", "0")
    cpu = re.search(r"CPU usage: ([\d.]+)% user, ([\d.]+)% sys, ([\d.]+)% idle", top)
    mem = re.search(r"PhysMem: (\d+)([MG]) used .*?(\d+)([MG]) unused", top)
    used = unused = 0.0
    if mem:
        used = float(mem.group(1)) * (1024 if mem.group(2) == "G" else 1)
        unused = float(mem.group(3)) * (1024 if mem.group(4) == "G" else 1)
    received = sent = 0
    seen = set()
    for line in sh("netstat", "-ib").splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 10 and parts[0].startswith("en") and parts[0] not in seen and parts[-5].isdigit():
            seen.add(parts[0])
            received += int(parts[-5])
            sent += int(parts[-2])
    procs = []
    for line in sh("ps", "-Arco", "%cpu,comm").splitlines()[1:7]:
        parts = line.strip().split(None, 1)
        if len(parts) == 2:
            procs.append((float(parts[0]), parts[1]))
    disk = shutil.disk_usage(HOME)
    power = sh("pmset", "-g", "batt")
    battery = re.search(r"(\d+)%; ([^;]+);", power)
    limit = re.search(r"CPU_Speed_Limit\s*=\s*(\d+)", sh("pmset", "-g", "therm"))
    swap = re.search(r"total = ([\d.]+)M\s+used = ([\d.]+)M", sh("sysctl", "-n", "vm.swapusage"))
    # Two samples a second apart: the second one is what the disk is doing now.
    io = sh("iostat", "-d", "-c", "2", "-w", "1").splitlines()
    numbers = io[-1].split() if io else []
    disk_rate = sum(float(numbers[i]) for i in range(2, len(numbers), 3)) if numbers and all(re.match(r"^[\d.]+$", n) for n in numbers) else 0.0
    return {
        "cpu": (100 - float(cpu.group(3))) if cpu else 0.0,
        "user": float(cpu.group(1)) if cpu else 0.0,
        "system": float(cpu.group(2)) if cpu else 0.0,
        "load": os.getloadavg(),
        "cores": os.cpu_count() or 1,
        "mem_used": used,
        "mem_total": used + unused,
        "disk_used": disk.used,
        "disk_total": disk.total,
        "net": (received, sent, time.time()),
        "procs": procs,
        "mains": "AC Power" in power,
        "battery": int(battery.group(1)) if battery else None,
        "charge": battery.group(2) if battery else "",
        "speed_limit": int(limit.group(1)) if limit else None,
        "swap": (float(swap.group(2)), float(swap.group(1))) if swap else None,
        "disk_rate": disk_rate,
        "setup": fetch_setup(),
    }


def runner_version():
    """Read from the runner's own files: starting its program, even to ask
    its version, writes a new log file into its folder every time."""
    try:
        with open(os.path.join(HOME, "bin", "Runner.Listener.deps.json"), encoding="utf-8") as f:
            found = re.search(r'"Runner\.Listener/([0-9.]+)"', f.read())
        return found.group(1) if found else ""
    except OSError:
        return ""


def folder_size(path):
    out = sh("du", "-sk", path, timeout=180).split()
    return int(out[0]) * 1024 if out and out[0].isdigit() else 0


def fetch_facts():
    """Things that rarely change: versions, the runner, its folders, the charger."""
    if DEMO:
        return {"macos": "15.8", "xcode": "Xcode 26.1", "flutter": "3.50.2", "chip": "Intel Core i7", "runner": "2.339.1", "work": 6.4e9, "tools": 4.1e9, "up": 86400 * 2.2,
                "listening": True, "listener_up": "3:12:40", "watts": 87, "cycles": 212, "condition": "Normal", "screens": 3, "link": "Wi-Fi", "address": "10.0.0.12", "memory_gb": 32}
    boot = re.search(r"sec = (\d+)", sh("sysctl", "-n", "kern.boottime"))
    tools = glob.glob(os.path.join(HOME, "_work", "_tool", "flutter", "*", "flutter", "bin", "cache", "flutter.version.json"))
    flutter = "not installed yet"
    if tools:
        try:
            with open(tools[0], encoding="utf-8") as f:
                flutter = json.load(f).get("frameworkVersion", "installed")
        except (OSError, ValueError):
            flutter = "installed"
    listener = sh("pgrep", "-f", "Runner.Listener").split()
    power = sh("system_profiler", "SPPowerDataType", timeout=60)
    watts = re.search(r"Wattage \(W\): (\d+)", power)
    cycles = re.search(r"Cycle Count: (\d+)", power)
    condition = re.search(r"Condition: (.+)", power)
    device = (re.search(r"interface: (\S+)", sh("route", "-n", "get", "default")) or [None, ""])[1]
    ports = sh("networksetup", "-listallhardwareports")
    port = re.search(r"Hardware Port: (.+)\nDevice: " + re.escape(device) + r"\b", ports) if device else None
    return {
        "macos": sh("sw_vers", "-productVersion").strip(),
        "xcode": (sh("xcodebuild", "-version").splitlines() or [""])[0],
        "flutter": flutter,
        "chip": re.sub(r"\(R\)|\(TM\)| CPU.*", "", sh("sysctl", "-n", "machdep.cpu.brand_string")).strip(),
        "runner": runner_version(),
        "work": folder_size(os.path.join(HOME, "_work")),
        "tools": folder_size(os.path.join(HOME, "_work", "_tool")),
        "up": time.time() - int(boot.group(1)) if boot else 0,
        "listening": bool(listener),
        "listener_up": sh("ps", "-o", "etime=", "-p", listener[0]).strip() if listener else "",
        "watts": int(watts.group(1)) if watts else None,
        "cycles": int(cycles.group(1)) if cycles else None,
        "condition": condition.group(1).strip() if condition else "",
        "screens": len([x for x in sh("osascript", "-l", "JavaScript", "-e", SCREENS).strip().split(";") if x]),
        "link": port.group(1) if port else device,
        "address": sh("ipconfig", "getifaddr", device).strip() if device else "",
        "memory_gb": round(int(sh("sysctl", "-n", "hw.memsize").strip() or 0) / 1073741824),
    }


# --------------------------------------------------------------- demo data
DEMO_STEPS = ["Set up job", "Run actions/checkout@v7", "Run subosito/flutter-action@v2", "Run flutter pub get --enforce-lockfile", "Tests (unit, widget, database, migration)", "Release build", "Package installers", "Test-install the packages", "Upload packages"]
DEMO_TIMES = [8, 6, 40, 12, 150, 80, 20, 10, 8]


def demo_history():
    today = time.strftime("%Y-%m-%d")
    return {"steps": {n: [t] for n, t in zip(DEMO_STEPS, DEMO_TIMES)}, "tests": 1648,
            "last": [(n, "completed", "success", t) for n, t in zip(DEMO_STEPS, DEMO_TIMES)],
            "jobs": [{"name": "macos · test + build", "result": r, "seconds": s, "at": f"{today} 0{i}:1{i}", "sha": "abc1234", "title": t, "tests": 1648}
                     for i, (r, s, t) in enumerate([("success", 1290, "Merge pull request #219: word dates from the app clock"), ("failure", 610, "Merge pull request #222: keep the side panel's day on today"), ("success", 1310, "Merge pull request #225: let the top bar grow with large text")])]}


def demo_job():
    t = time.time() % sum(DEMO_TIMES)
    steps, spent = [], 0
    for name, length in zip(DEMO_STEPS, DEMO_TIMES):
        if t >= spent + length:
            steps.append((name, "completed", "success", length))
        elif t >= spent:
            steps.append((name, "in_progress", None, t - spent))
        else:
            steps.append((name, "queued", None, None))
        spent += length
    stamp = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(seconds=t)).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {"change": {"author": "owner", "files": 9, "added": 312, "removed": 40},
            "id": 1, "runner": "build-mac", "name": "macos · test + build", "started": stamp, "branch": "develop", "event": "push", "sha": "f85d812", "by": "owner", "attempt": 1,
            "title": "Merge pull request #222: keep the side panel's day and month on today after midnight", "steps": steps,
            "others": [("Quality gates", "completed", "success", "", 190), ("linux · test + build", "completed", "success", "", 840), ("windows · test + build", "in_progress", None, "Release build", 700), ("CI passed", "queued", None, "", None)]}


def demo_feed():
    n = int(time.time() * 6) % 1648
    lines = [f"0{(n - 20 + i) // 360}:{((n - 20 + i) // 6) % 60:02d} +{n - 20 + i}: test/widget/tasks_screen_test.dart: bulk actions case {i}" for i in range(20)]
    return {"lines": lines, "now": {"kind": "tests", "at": "03:10", "passed": n, "skipped": 1, "failed": 1 if n > 800 else 0,
                                    "current": "test/widget/tasks_screen_test.dart: bulk actions Ctrl+A selects everything shown",
                                    "failures": ["test/widget/notes_test.dart: a note and its project"] if n > 800 else []}}


def demo_pipeline():
    stamp = lambda m: (dt.datetime.now(dt.timezone.utc) - dt.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%SZ")  # noqa: E731
    runs = [("in_progress", None, "CI", "develop", "Merge pull request #222: keep the side panel's day and month on today", "push", stamp(4), 240),
            ("completed", "success", "CI", "fix/log-without-typed-text", "fix(logging): keep typed text and paths out of the local log", "pull_request", stamp(21), 910),
            ("completed", "success", "Release", "develop", "Release", "workflow_run", stamp(40), 95),
            ("completed", "failure", "CI", "develop", "Merge pull request #219: word dates from the app clock", "push", stamp(75), 1100),
            ("completed", "cancelled", "CI", "feat/archive-empty", "feat(archive): empty the archive", "pull_request", stamp(140), 300)]
    return {"repo": "owner/project", "runs": runs * 3,
            "pulls": [(227, "fix(logging): keep typed text and paths out of the local log", "fix/log-without-typed-text", "owner", stamp(30), False), (212, "build(deps): bump flutter_local_notifications from 23.0.4 to 23.2.0", "dependabot/pub/x", "dependabot[bot]", stamp(4000), False)],
            "releases": [("Development build 0.8.0-dev.213", True, stamp(4300)), ("Project 0.8.0", False, stamp(10000))]}


def demo_branches():
    stamp = lambda m: (dt.datetime.now(dt.timezone.utc) - dt.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%SZ")  # noqa: E731
    main = {"version": "0.8.0+8", "commits": [("Merge pull request #171: Release 0.8.0", stamp(10000), "5a1b2c3"), ("Merge pull request #160: Release 0.7.0", stamp(19000), "9d8e7f6")],
            "runs": [("completed", "success", "Release", "Release", stamp(10000), 95), ("completed", "success", "CI", "Merge pull request #171: Release 0.8.0", stamp(10020), 1100)]}
    develop = {"version": "0.8.0+8", "commits": [(f"Merge pull request #{229 - i}: {t}", stamp(30 + i * 40), "abc123" + str(i)) for i, t in enumerate(
        ["move a task's reminders with it to the other side", "keep typed text and paths out of the local log", "put details labels above their values", "let the top bar and sidebar grow with large text", "keep the side panel's day on today", "word dates from the app clock"])],
               "runs": [("in_progress", None, "CI", "Merge pull request #229: move a task's reminders with it", stamp(4), 240), ("completed", "success", "Release", "Release", stamp(40), 95), ("completed", "failure", "CI", "Merge pull request #227: keep typed text out of the log", stamp(60), 900)]}
    return {"main": main, "develop": develop, "ahead": 142, "behind": 0}


def demo_systems():
    t = time.time()
    return {"setup": {"got": 902e6, "total": 2144274984, "rate": 740e3}, "speed_limit": 100, "swap": (230.0, 1024.0), "disk_rate": 12.4 + 10 * math.sin(t / 3) ** 2,
            "cpu": 50 + 40 * math.sin(t / 5), "user": 40.0, "system": 10.0, "load": (3.2, 2.8, 2.1), "cores": 12, "mem_used": 14000 + 2000 * math.sin(t / 9), "mem_total": 32768,
            "disk_used": 340e9, "disk_total": 466e9, "net": (int(t * 800_000), int(t * 60_000), t), "mains": True, "battery": 82, "charge": "charging",
            "procs": [(180.2, "dart"), (95.0, "flutter_tester"), (40.1, "xcodebuild"), (12.5, "Runner.Worker"), (3.0, "Terminal"), (1.2, "WindowServer")]}


# ----------------------------------------------------------------- effects
NOISE = "#$%&@!?/\\<>[]{}=+*^~"
TICK = [0]


def fetch_link():
    """Is GitHub reachable, how fast, how much of the hourly allowance is left,
    and is the runner program itself alive."""
    if DEMO:
        return {"ok": True, "ms": 48.0, "left": 4812, "limit": 5000, "listener": True, "mains": True, "battery": 82}
    out = {"ok": False, "ms": None, "left": None, "limit": None}
    try:
        started = time.time()
        core = gh("rate_limit")["resources"]["core"]  # asking this is free
        out.update(ok=True, ms=(time.time() - started) * 1000, left=core["remaining"], limit=core["limit"])
    except Exception:
        pass
    out["listener"] = bool(sh("pgrep", "-f", "Runner.Listener").strip())
    power = sh("pmset", "-g", "batt")
    level = re.search(r"(\d+)%;", power)
    out["mains"] = "AC Power" in power
    out["battery"] = int(level.group(1)) if level else None
    return out


def status_bar(width):
    """One fixed line of real readings: the link to GitHub, the runner, the
    hourly allowance of questions to GitHub, power, and how old the data is."""
    link = data.get("link")
    if not link:
        return f"{GREY}checking the link to GitHub…{RESET}"

    def light(ok, label, value):
        return f"{GREEN if ok else RED}●{RESET} {GREY}{label}{RESET} {ICE if ok else RED}{value}{RESET}"

    parts = [light(link["ok"], "GITHUB LINK", "connected" if link["ok"] else "NO ANSWER")]
    parts.append(light(link["listener"], "RUNNER", "online" if link["listener"] else "NOT RUNNING"))
    if link.get("left") is not None:
        parts.append(light(link["left"] > 500, "GITHUB ALLOWANCE", f"{link['left']:,} of {link['limit']:,} questions left this hour"))
    if link.get("battery") is not None:
        parts.append(light(link["mains"], "POWER", ("mains" if link["mains"] else "ON BATTERY") + f" · {link['battery']}%"))
    newest = max([data.get(k + "_at", 0) for k in ("job", "systems", "pipeline", "branches")] or [0])
    if newest:
        age = time.time() - newest
        # A steady word, not a counter: the line should not flicker.
        parts.append(light(age < 90, "DATA", "live" if age < 90 else "no update since " + time.strftime("%H:%M", time.localtime(newest))))
    line = "   ".join(parts)
    while visible(line) > width and len(parts) > 1:
        parts.pop()
        line = "   ".join(parts)
    return line


def glitch(text):
    """Now and then the title flickers for a frame or two."""
    if TICK[0] % 97 not in (0, 1, 2) and TICK[0] % 211 not in (5, 6):
        return text
    letters = list(text)
    for _ in range(max(1, len(letters) // 6)):
        i = random.randrange(len(letters))
        if letters[i] != " ":
            letters[i] = random.choice(NOISE)
    return "".join(letters)


BOOT = [
    "> waking build systems",
    "> establishing uplink to github",
    "> reading runner telemetry",
    "> decrypting job channel",
    "> calibrating displays",
]


def boot(name):
    """A short start-up sequence, for show."""
    columns, rows = screen()
    left = max(2, (columns - 60) // 2)
    top = max(1, rows // 2 - 6)
    sys.stdout.write("\033[2J")
    for i, line in enumerate(BOOT):
        for n in range(len(line) + 1):
            sys.stdout.write(f"\033[{top + i};{left}H{colour(46)}{line[:n]}{WHITE}█{RESET}")
            sys.stdout.flush()
            time.sleep(0.006)
        for dots in range(random.randint(3, 9)):
            sys.stdout.write(f"\033[{top + i};{left + len(line)}H{colour(34)}{'.' * dots}{RESET} ")
            sys.stdout.flush()
            time.sleep(0.03)
        sys.stdout.write(f"\033[{top + i};{left + len(line) + 10}H{BOLD}{colour(46)}[ OK ]{RESET}")
    banner = f"ACCESS GRANTED  //  {name.upper()} ONLINE"
    for blink in range(6):
        tone = f"{BOLD}{WHITE}" if blink % 2 else f"{BOLD}{colour(46)}"
        sys.stdout.write(f"\033[{top + len(BOOT) + 2};{left}H{tone}{banner}{RESET}")
        sys.stdout.flush()
        time.sleep(0.12)
    sys.stdout.write("\033[2J")


# ------------------------------------------------------------------ panels
def screen():
    s = shutil.get_terminal_size((120, 40))
    return max(60, s.columns), max(24, s.lines)


def size():
    """The room a panel draws in: the whole window less its margins."""
    columns, lines = screen()
    return columns - 2 * MARGIN, lines - 2


def side_by_side(blocks, gap=3):
    """Blocks of lines next to each other; each block is (lines, width)."""
    rows = max(len(lines) for lines, _ in blocks)
    out = []
    for i in range(rows):
        cells = [pad(lines[i] if i < len(lines) else "", width) for lines, width in blocks]
        out.append((" " * gap).join(cells).rstrip())
    return out


def header(name, width):
    live = f"{RED}●{RESET}{BOLD}{ICE} LIVE" if TICK[0] // 5 % 2 else f"{DEEP}●{RESET}{BOLD}{ICE} LIVE"
    return [frame(glitch(f"J.A.R.V.I.S. // {name}"), width, time.strftime("%a %d %b  %H:%M:%S") + "  " + live), ""]


def note(*keys):
    out = []
    for key in keys:
        if data.get(key + "_error"):
            out.append(f"  {AMBER}⚠ {data[key + '_error']}{RESET}")
    return out


def now_lines(now, history, width):
    """The current step in plain figures: tests, or a download."""
    if not now:
        return []
    out = []
    if now["kind"] == "tests":
        expected = history.get("tests") or 0
        failed = now["failed"]
        tone = RED if failed else GREEN
        counts = f"{BOLD}{WHITE}{now['passed']:,}{RESET} passed   {tone}{BOLD}{failed}{RESET} failed   {GREY}{now['skipped']} skipped{RESET}"
        if expected:
            share = min(1.0, now["passed"] / expected)
            counts += f"    {bar(share, 30)} {ICE}{int(share * 100)}%{RESET} {GREY}of about {expected:,}{RESET}"
        out.append(fact('TESTS', counts))
        samples = watching["samples"]
        recent = [x for x in samples if x[0] >= time.time() - 45]
        if len(recent) >= 2 and recent[-1][0] > recent[0][0]:
            rate = (recent[-1][1] - recent[0][1]) / (recent[-1][0] - recent[0][0]) * 60
            line = f"{ICE}{rate:,.0f} a minute{RESET}"
            if expected and rate > 0 and now["passed"] < expected:
                line += f"   {GREY}about {clock((expected - now['passed']) / rate * 60)} of tests left{RESET}"
            out.append(fact('SPEED', line))
        out.append(fact('TESTING', ICE + cut(now['current'], width - 12) + RESET))
        for name in now["failures"]:
            out.append(f"{RED}✗ FAILED  {cut(name, width - 16)}{RESET}")
    else:
        out.append(fact('DOWNLOAD', bar(now['percent'] / 100, 40) + f' {BOLD}{WHITE}' + str(now['percent']) + f'%{RESET}  {ICE}' + now['got'] + f'{RESET} {GREY}of ' + now['total'] + f'{RESET}'))
        out.append(fact('SPEED', ICE + now['speed'] + '/s' + RESET + GREY + '   time left ' + RESET + ICE + now['left'] + RESET))
    return out


def mission(tick):
    width, height = size()
    out = header("BUILD SYSTEMS", width)
    job = data.get("job") or {}
    history = data.get("history") or {"steps": {}, "jobs": [], "tests": 0}
    out += note("job", "feed")
    running = bool(job.get("name"))
    left, progress = forecast(job, history) if running else (None, 0.0)
    elapsed = between(job.get("started"), None) if running else 0
    radius = 10 if height >= 50 else (8 if height >= 40 else 6)
    gauge = ring(progress, tick, radius, running)
    centre = f"{int(progress * 100):3d}%" if running else "IDLE"
    mid, span = len(gauge) // 2, radius * 4 + 1
    start = (span - len(centre)) // 2
    bare = re.sub(r"\033\[[0-9;]*m", "", gauge[mid])
    gauge[mid] = f"{DEEP}{bare[:start]}{RESET}{BOLD}{WHITE}{centre}{RESET}{DEEP}{bare[start + len(centre):]}{RESET}"

    roomy = width >= 150  # room for the list of past jobs beside the gauge
    recent_width = max(40, min(64, width // 3)) if roomy else 0
    room = max(30, width - span - recent_width - 6)
    side = [fact("UNIT", ICE + str(job.get("runner", "—")) + RESET)]
    steps = []
    if running:
        steps = [s for s in job["steps"] if not (s[1] == "completed" and s[2] == "skipped")]
        done = len([s for s in steps if s[1] == "completed"])
        side.append(fact("STATUS", f"{GREEN}◉ ENGAGED{RESET}"))
        side.append("")
        side.append(fact("JOB", f"{BOLD}{WHITE}{cut(job['name'], room - 10)}{RESET}"))
        side.append(fact("CHANGE", cut(short(job["title"]), room - 10)))
        side.append(fact("SOURCE", f"{ICE}{job['branch']}{RESET} {GREY}·{RESET} {job['sha']}"))
        side.append(fact("STARTED", f"{GREY}by {job.get('by') or '—'} · attempt {job.get('attempt', 1)}{RESET}"))
        change = job.get("change") or {}
        if change.get("files") is not None:
            side.append(fact("SIZE", f"{ICE}{change['files']} files{RESET}  {GREEN}+{change['added']:,}{RESET} {RED}−{change['removed']:,}{RESET} {GREY}lines · by {change.get('author', '—')}{RESET}"))
        load = data.get("load") or {}
        if load.get("count"):
            side.append(fact("USING", f"{ICE}{load['count']} programs{RESET} {GREY}·{RESET} {ICE}{load['cpu'] / 100:.1f} cores{RESET} {GREY}·{RESET} {ICE}{load['mem'] / 1e9:.1f} GB{RESET}" + (f" {GREY}· {load['testers']} test runners{RESET}" if load.get("testers") else "")))
        side.append("")
        side.append(f"{GREY}ELAPSED{RESET}")
        side += [f"{CYAN}{row}{RESET}" for row in big(clock(elapsed))]
        side.append("")
        if left is None:
            side.append(fact("FINISH", f"{GREY}first run here: learning the timings{RESET}"))
        else:
            side.append(fact("FINISH", f"{BOLD}{WHITE}about {time.strftime('%H:%M', time.localtime(time.time() + left))}{RESET}  {GREY}({clock(left)} left){RESET}"))
        side.append(fact("STEPS", f"{bar(done / max(1, len(steps)), min(30, room - 26))} {ICE}{done} of {len(steps)}{RESET}"))
    else:
        side.append(fact("STATUS", f"{BLUE}◎ STANDBY{RESET}  waiting for the next merge into develop"))
        waiting = job.get("waiting")
        if waiting is not None:
            side.append(fact("QUEUE", f"{ICE}{waiting} runs{RESET} {GREY}waiting on GitHub for a machine{RESET}"))
        past_jobs = history.get("jobs", [])
        if past_jobs:
            last_job = past_jobs[-1]
            tone = GREEN if last_job["result"] == "success" else RED
            side += ["", fact("LAST JOB", f"{tone}{last_job['result']}{RESET} {GREY}on {last_job['at'][5:]} · took {clock(last_job['seconds'])}{RESET}")]
            side.append(fact("", cut(short(last_job["title"]), room - 10)))
            if last_job.get("tests"):
                side.append(fact("", f"{GREY}{last_job['tests']:,} tests{RESET}"))
            times = [j["seconds"] for j in past_jobs][-40:]
            side += ["", fact("JOB TIMES", spark(times, max(times), CYAN) + f" {GREY}oldest to newest{RESET}")]
        side += ["", f"{DIM}All systems nominal.{RESET}"]

    recent = [f"{BLUE}▌{RESET} {BOLD}{ICE}JOBS ON THIS MAC{RESET}", f"{DEEP}{'─' * recent_width}{RESET}"]
    past = history.get("jobs", [])
    if not past:
        recent.append(f"{GREY}none finished yet{RESET}")
    for j in past[-(len(gauge) - 6):][::-1]:
        tone = GREEN if j["result"] == "success" else RED
        sign = "✓" if j["result"] == "success" else "✗"
        recent.append(f"{tone}{sign}{RESET} {GREY}{j['at'][5:]}  {clock(j['seconds']):>7}{RESET}  {cut(short(j['title']), recent_width - 24)}")
    if past:
        good = len([j for j in past if j["result"] == "success"])
        times = [j["seconds"] for j in past if j["result"] == "success"]
        recent += ["", fact("PASSED", f"{ICE}{good} of {len(past)}{RESET}")]
        if times:
            recent.append(fact("USUALLY", f"{ICE}{clock(statistics.median(times))}{RESET} {GREY}a job{RESET}"))
        if history.get("tests"):
            recent.append(fact("TESTS", f"{ICE}{history['tests']:,}{RESET} {GREY}in the last passing job{RESET}"))

    def centred(lines):
        top = max(0, (len(gauge) - len(lines)) // 2)
        return [""] * top + lines

    blocks = [(gauge, span), (centred(side), room)] + ([(centred(recent), recent_width)] if roomy else [])
    out += side_by_side(blocks)
    out.append("")
    left_width = max(50, min(74, width * 2 // 5))
    if not running:
        # Standing by: what the last job did, and what a job usually takes.
        right_width = width - left_width - 3
        name_width = left_width - 24
        col_left = [heading("WHAT A JOB USUALLY TAKES", left_width), f"{GREY}  {'':<{name_width}} {'USUALLY':>8}  {'LAST':>8}{RESET}"]
        last = {n: t for n, _, _, t in history.get("last", [])}
        names = [n for n in history.get("steps", {}) if not n.startswith("Post ") and not other_platform(n)]
        total = 0.0
        for name in names:
            expect = usual(history, name) or 0
            total += expect
            took = last.get(name)
            col_left.append(f"{GREY}·{RESET} {ICE}{pad(cut(plain(name), name_width), name_width)}{RESET} {WHITE}{clock(expect):>8}{RESET}  {GREY}{clock(took) if took is not None else '—':>8}{RESET}")
        if names:
            col_left += [f"{DEEP}{'─' * left_width}{RESET}", f"  {BOLD}{WHITE}{pad('A whole job', name_width)}{RESET} {BOLD}{WHITE}{clock(total):>8}{RESET}"]
            widest = max((usual(history, n) or 0) for n in names) or 1
            col_right = [heading("WHERE THE TIME GOES", right_width)]
            for name in names:
                expect = usual(history, name) or 0
                col_right.append(f"{GREY}{pad(cut(plain(name), 24), 24)}{RESET} {bar(expect / widest, max(10, right_width - 36))} {GREY}{int(expect / max(1, total) * 100):>3}%{RESET}")
        else:
            col_left.append(f"{GREY}nothing yet: the first finished job fills this in{RESET}")
            col_right = [heading("WHERE THE TIME GOES", right_width), f"{GREY}nothing yet{RESET}"]
        out += side_by_side([(col_left, left_width), (col_right, right_width)])
        return out

    right_width = width - left_width - 3
    name_width = left_width - 24
    col_left = [heading("STEPS", left_width), f"{GREY}  {'':<{name_width}} {'TOOK':>8}  {'USUALLY':>8}{RESET}"]
    for name, status, conclusion, took in steps:
        if name.startswith("Post ") and status != "in_progress":
            continue
        if status not in ("completed", "in_progress") and other_platform(name):
            continue
        took_text = clock(took) if took is not None and status in ("completed", "in_progress") else ""
        expect = usual(history, name)
        style = f"{BOLD}{WHITE}" if status == "in_progress" else (GREY if status != "completed" else ICE)
        slow = AMBER if expect and took and status in ("completed", "in_progress") and took > expect * 1.5 + 20 else GREY
        col_left.append(f"{mark(status, conclusion, tick)} {style}{pad(cut(plain(name), name_width), name_width)}{RESET} {slow}{took_text:>8}{RESET}  {GREY}{clock(expect) if expect else '—':>8}{RESET}")

    feed = data.get("feed") or {"lines": [], "now": None}
    current = next((s[0] for s in steps if s[1] == "in_progress"), "")
    col_right = [heading(f"NOW  {plain(current)}" if current else "NOW", right_width)]
    col_right += now_lines(feed.get("now"), history, right_width) or [f"{GREY}working…{RESET}"]
    col_right += ["", heading("LIVE OUTPUT", right_width)]
    lines_room = max(3, height - len(out) - len(col_right) - 3)
    for line in feed["lines"][-lines_room:]:
        tone = RED if line.rstrip().endswith("[E]") or "error" in line.lower() else BLUE
        col_right.append(f"{DEEP}│{RESET} {tone}{cut(line, right_width - 3)}{RESET}")
    out += side_by_side([(col_left, left_width), (col_right, right_width)])
    return out


def short(title):
    """'Merge pull request #222: keep the day' -> '#222 keep the day'."""
    m = re.match(r"Merge pull request #(\d+)(?: from \S+)?:?\s*(.*)", title)
    return f"#{m.group(1)} {m.group(2)}".strip() if m else title


def branch_column(name, role, info, releases, width, tick, extra):
    """Everything about one branch, as lines no wider than [width]."""
    tone = GREEN if name == "main" else CYAN
    out = [f"{tone}▌{RESET} {BOLD}{WHITE}{name.upper()}{RESET}  {GREY}{role}{RESET}", f"{DEEP}{'─' * width}{RESET}"]
    if not info:
        return out + [f"{DIM}reading…{RESET}"]
    runs = info["runs"]
    ci = next((r for r in runs if r[2] == "CI"), None)
    if ci:
        state = f"{mark(ci[0], ci[1], tick)} {WHITE if ci[0] != 'completed' else (GREEN if ci[1] == 'success' else RED)}checks {word(ci[0], ci[1])}{RESET} {GREY}{ago(ci[4])} ago{RESET}"
    else:
        state = f"{GREY}no runs yet{RESET}"
    out.append(fact("VERSION", f"{BOLD}{WHITE}{info['version']}{RESET}"))
    out.append(fact("STATE", state))
    for label, text in extra:
        out.append(fact(label, text))
    wanted = [r for r in releases if r[1] == (name != "main")][:1]
    for title, pre, published in wanted:
        out.append(fact("PUBLISHED", f"{ICE}{cut(title, width - 24)}{RESET} {GREY}{ago(published)} ago{RESET}"))
    out.append("")
    out.append(f"{GREY}LATEST CHANGES{RESET}")
    for title, date, sha in info["commits"][:9]:
        out.append(f"{GREY}{ago(date):>4}{RESET}  {cut(short(title), width - 6)}")
    out.append("")
    out.append(f"{GREY}LATEST RUNS{RESET}")
    for status, conclusion, kind, title, created, took in runs[:5]:
        out.append(f"{mark(status, conclusion, tick)} {GREY}{ago(created):>4}{RESET} {BLUE}{pad(cut(kind, 8), 8)}{RESET} {pad(cut(short(title), width - 34), width - 34)} {GREY}{word(status, conclusion):<9}{clock(took) if took else '':>6}{RESET}")
    return out


def pipeline(tick):
    width, height = size()
    out = header("PIPELINE", width)
    out += note("job", "pipeline", "branches")
    job = data.get("job") or {}
    pipe = data.get("pipeline") or {}
    branches = data.get("branches") or {}
    half = (width - 5) // 2
    ahead = branches.get("ahead")
    waiting = f"{BOLD}{WHITE}{ahead}{RESET} {GREY}commits not released yet{RESET}" if ahead is not None else f"{GREY}…{RESET}"
    left = branch_column("main", "what is released", branches.get("main"), pipe.get("releases", []), half, tick, [("NEXT", f"{GREY}moves when a release is made from develop{RESET}")])
    right = branch_column("develop", "what comes next", branches.get("develop"), pipe.get("releases", []), half, tick, [("AHEAD", waiting)])
    for i in range(max(len(left), len(right))):
        a = left[i] if i < len(left) else ""
        b = right[i] if i < len(right) else ""
        out.append(f"{pad(a, half)}  {DEEP}│{RESET}  {b}")
    out.append("")
    if job.get("name"):
        mine = next((plain(s[0]) for s in job["steps"] if s[1] == "in_progress"), "")
        rows = [(job["name"] + " ◀ this Mac", "in_progress", None, mine, between(job.get("started"), None))]
        rows += [(n, s, c, plain(step) if step else "", took) for n, s, c, step, took in job.get("others", [])]
        out.append(heading(f"RUNNING NOW  {job['branch']} · {cut(short(job['title']), width - 50)}", width))
        cells = []
        for name, status, conclusion, step, took in rows:
            cells.append(f"{mark(status, conclusion, tick)} {pad(cut(name, 30), 30)} {GREY}{word(status, conclusion):<9}{clock(took) if took else '':>6}{RESET}  {cut(step, max(4, half - 54))}")
        for i in range(0, len(cells), 2):
            out.append(f"{pad(cells[i], half)}  {DEEP}│{RESET}  {cells[i + 1] if i + 1 < len(cells) else ''}")
        out.append("")
    pulls = pipe.get("pulls", [])
    out.append(heading(f"WAITING TO GO INTO DEVELOP  {len(pulls)} open pull requests", width))
    if not pulls and "pipeline" in data:
        out.append(f"{DIM}none{RESET}")
    room = max(2, height - len(out) - 2)
    for number, title, ref, user, created, draft in pulls[:room]:
        out.append(f"{CYAN}#{number:<5}{RESET} {pad(cut(title, width - 40), width - 40)} {GREY}{pad(cut(user, 16), 16)} {ago(created):>4} old{RESET}")
    return out


trend = {"down": [0.0] * 60, "up": [0.0] * 60, "cpu": [0.0] * 60, "last": None}


def spark(values, top, tone):
    top = max(top, 1e-9)
    return tone + "".join(SPARK[min(7, int(v / top * 7.999))] for v in values) + RESET


def tile(title, figure, unit, under, width, tone=CYAN):
    """One large reading: a title, a big figure, its unit, and a line under it."""
    rows = big(figure)
    lines = [f"{GREY}{title}{RESET}", ""]
    lines += [f"{tone}{row}{RESET}" for row in rows[:4]]
    lines.append(f"{tone}{rows[4]}{RESET} {BOLD}{WHITE}{unit}{RESET}")
    lines += ["", under]
    return (lines, width)


def reading(label, graphic, value, unit="", note_text="", graphic_width=30):
    """One line of a section: name, bar or trend, figure, unit, a short note."""
    line = f"{GREY}{label:<11}{RESET}{pad(graphic, graphic_width)}  {BOLD}{WHITE}{value:>7}{RESET} {GREY}{unit:<5}{RESET}"
    return line + (f"  {GREY}{note_text}{RESET}" if note_text else "")


def words(label, text):
    return f"{GREY}{label:<11}{RESET}{text}"


def section(title, lines, width):
    """A titled block with air around it."""
    return [heading(title, width), ""] + lines + [""]


def systems(tick):
    width, height = size()
    out = header("SYSTEMS", width)
    out += note("systems", "facts", "job", "load")
    s = data.get("systems")
    facts = data.get("facts") or {}
    history = data.get("history") or {"jobs": []}
    job = data.get("job") or {}
    load = data.get("load") or {}
    if not s:
        return out + [f"{DIM}reading sensors…{RESET}"]
    stamp = s["net"][2]
    if trend["last"] and trend["last"][2] != stamp:
        gap = max(0.1, stamp - trend["last"][2])
        trend["down"] = trend["down"][1:] + [max(0, s["net"][0] - trend["last"][0]) / gap]
        trend["up"] = trend["up"][1:] + [max(0, s["net"][1] - trend["last"][1]) / gap]
        trend["cpu"] = trend["cpu"][1:] + [s["cpu"]]
        trend.setdefault("disk", [0.0] * 60)
        trend["disk"] = trend["disk"][1:] + [s.get("disk_rate", 0.0)]
    if not trend["last"] or trend["last"][2] != stamp:
        trend["last"] = s["net"]
    two = width >= 150
    col = (width - 6) // 2 if two else width
    graphic = 30

    # ---- four large readings across the top
    total = max(1.0, s["mem_total"])
    free = (s["disk_total"] - s["disk_used"]) / 1e9
    down, up = trend["down"][-1] / 1024, trend["up"][-1] / 1024
    peak = max(max(trend["down"]), max(trend["up"]), 1.0)
    cpu_tone = RED if s["cpu"] > 90 else AMBER if s["cpu"] > 70 else CYAN
    mem_tone = AMBER if s["mem_used"] / total > 0.85 else CYAN
    disk_tone = AMBER if free < 20 else CYAN
    tile_width = (width - 9) // 4 if two else (width - 3) // 2
    wide = max(12, min(34, tile_width - 6))
    tiles = [
        tile("PROCESSOR", f"{s['cpu']:.0f}", "% busy", spark(trend["cpu"][-wide:], 100, BLUE), tile_width, cpu_tone),
        tile("MEMORY", f"{s['mem_used'] / 1024:.1f}", f"GB of {total / 1024:.0f} used", bar(s["mem_used"] / total, wide, mem_tone), tile_width, mem_tone),
        tile("DISK", f"{free:.0f}", "GB free", bar(s["disk_used"] / s["disk_total"], wide, disk_tone), tile_width, disk_tone),
        tile("NETWORK", f"{down:.0f}", "KB/s down", spark(trend["down"][-wide:], peak, CYAN), tile_width),
    ]
    out += side_by_side(tiles) if two else side_by_side(tiles[:2]) + [""] + side_by_side(tiles[2:])
    out += ["", ""]

    # ---- left column: the runner and the power
    a = []
    if job.get("name"):
        state = f"{GREEN}◉ running a job{RESET}"
    elif facts.get("listening", True):
        state = f"{BLUE}◎ listening for jobs{RESET}"
    else:
        state = f"{RED}■ not running{RESET}"
    runner = [words("STATE", state + (f"   {GREY}up for {facts['listener_up']}{RESET}" if facts.get("listener_up") else ""))]
    today = time.strftime("%Y-%m-%d")
    past = history.get("jobs", [])
    jobs = [j for j in past if j["at"].startswith(today)]
    good = len([j for j in jobs if j["result"] == "success"])
    bad = len(jobs) - good
    runner.append(words("TODAY", f"{BOLD}{WHITE}{len(jobs)}{RESET} jobs    {GREEN}{good} passed{RESET}    {RED if bad else GREY}{bad} not{RESET}    {GREY}{clock(sum(j['seconds'] for j in jobs))} building{RESET}"))
    if past:
        all_good = len([j for j in past if j["result"] == "success"])
        runner.append(words("ALL TIME", f"{BOLD}{WHITE}{len(past)}{RESET} jobs    {GREEN}{int(all_good / len(past) * 100)}% passed{RESET}    {GREY}{clock(sum(j['seconds'] for j in past))} building{RESET}"))
    fetching = s.get("setup")
    if fetching:
        got, whole, rate = fetching["got"], fetching["total"], fetching["rate"]
        runner.append("")
        if whole:
            runner.append(reading("FETCHING", bar(got / whole, graphic), f"{int(got / whole * 100)}", "%", f"Flutter · {got / 1048576:,.0f} of {whole / 1048576:,.0f} MB"))
        if whole and got >= whole:
            runner.append(words("", f"{ICE}downloaded{RESET} {GREY}· checking and unpacking{RESET}"))
        elif whole and rate > 1024:
            left = (whole - got) / rate
            runner.append(words("", f"{BOLD}{WHITE}done at about {time.strftime('%H:%M', time.localtime(time.time() + left))}{RESET}   {GREY}{clock(left)} left at {rate / 1024:,.0f} KB/s{RESET}"))
        else:
            runner.append(words("", f"{AMBER}not moving right now{RESET}"))
    if load.get("count"):
        runner.append("")
        runner.append(words("BUILD", f"{BOLD}{WHITE}{load['count']}{RESET} programs    {ICE}{load['cpu'] / 100:.1f} cores{RESET}    {ICE}{load['mem'] / 1e9:.1f} GB{RESET}" + (f"    {GREY}{load['testers']} test runners{RESET}" if load.get("testers") else "")))
    if jobs:
        runner.append("")
        for j in jobs[-4:][::-1]:
            tone = GREEN if j["result"] == "success" else RED
            sign = "✓" if j["result"] == "success" else "✗"
            runner.append(words("", f"{tone}{sign}{RESET}  {GREY}{j['at'][11:]}   {clock(j['seconds']):>7}{RESET}   {cut(short(j['title']), col - 40)}"))
    a += section("RUNNER", runner, col)

    power = []
    if s.get("battery") is not None:
        charging = s["charge"] in ("charging", "charged", "finishing charge")
        tone = GREEN if s["mains"] and charging else (RED if s["battery"] < 25 else AMBER)
        where = "on mains" if s["mains"] else "ON BATTERY"
        power.append(reading("BATTERY", bar(s["battery"] / 100, graphic, tone), f"{s['battery']}", "%", f"{where} · {s['charge']}"))
    if facts.get("watts") or facts.get("cycles"):
        power.append(words("CHARGER", f"{ICE}{facts.get('watts') or '—'} W{RESET}    {GREY}battery {facts.get('condition', '').lower() or '—'} · {facts.get('cycles') or '—'} charge cycles{RESET}"))
    if power:
        a += section("POWER", power, col)

    software = []
    if facts:
        days, hours = int(facts["up"] // 86400), int(facts["up"] % 86400 // 3600)
        software.append(words("SYSTEM", f"{ICE}macOS {facts['macos']}{RESET}    {GREY}on for {days} days {hours} hours{RESET}"))
        software.append(words("MACHINE", f"{ICE}{facts.get('chip', '')}{RESET}    {GREY}{s['cores']} cores · {facts.get('memory_gb', '—')} GB memory · {facts.get('screens', '—')} screens{RESET}"))
        software.append(words("TOOLS", f"{ICE}{facts['xcode']}{RESET}    {ICE}Flutter {facts['flutter']}{RESET}    {GREY}runner {facts['runner']}{RESET}"))
        a += section("SOFTWARE", software, col)

    # ---- right column: the details behind the large readings
    b = []
    processor = [
        reading("LOAD", bar(min(1.0, s["load"][0] / s["cores"]), graphic, cpu_tone), f"{s['load'][0]:.1f}", "now", f"{s['load'][1]:.1f} over 5 min · {s['load'][2]:.1f} over 15 min"),
        words("SPLIT", f"{ICE}apps {s['user']:.0f}%{RESET}    {ICE}system {s['system']:.0f}%{RESET}"),
    ]
    if s.get("speed_limit") is not None:
        cool = s["speed_limit"] >= 100
        processor.append(words("HEAT", f"{GREEN}cool: running at full speed{RESET}" if cool else f"{AMBER}too warm: slowed to {s['speed_limit']}% speed{RESET}"))
    b += section("PROCESSOR", processor, col)

    memory = []
    if s.get("swap"):
        memory.append(reading("OVERFLOW", bar(s["swap"][0] / max(1.0, s["swap"][1]), graphic, AMBER if s["swap"][0] > 2048 else BLUE), f"{s['swap'][0] / 1024:.1f}", "GB", "spilled from memory to disk"))
    memory.append(reading("ACTIVITY", spark(trend.get("disk", [0.0])[-graphic:], max(max(trend.get("disk", [1.0])), 1.0), BLUE), f"{s.get('disk_rate', 0.0):.1f}", "MB/s", "read and written"))
    if facts.get("work"):
        memory.append(words("RUNNER", f"{ICE}{facts['work'] / 1e9:.1f} GB{RESET}    {GREY}its folder, of which tools {facts.get('tools', 0) / 1e9:.1f} GB{RESET}"))
    b += section("MEMORY AND DISK", memory, col)

    network = [
        reading("UP", spark(trend["up"][-graphic:], peak, BLUE), f"{up:.0f}", "KB/s"),
        words("TOTAL", f"{ICE}{s['net'][0] / 1e9:.1f} GB down{RESET}    {ICE}{s['net'][1] / 1e9:.1f} GB up{RESET}    {GREY}since the Mac started{RESET}"),
    ]
    if facts.get("link"):
        network.append(words("LINK", f"{ICE}{facts['link']}{RESET}    {GREY}{facts.get('address', '')}{RESET}"))
    b += section("NETWORK", network, col)

    programs = []
    for cpu, name in s["procs"][:4]:
        programs.append(reading("", bar(min(1.0, cpu / 100 / s["cores"] * 4), graphic, BLUE), f"{cpu:.0f}", "%", cut(name, col - 62)))
    b += section("BUSIEST PROGRAMS", programs, col)
    if load.get("top_mem"):
        biggest = load["top_mem"][0][0] or 1
        heavy = [reading("", bar(mem / biggest, graphic, BLUE), f"{mem / 1e9:.1f}", "GB", cut(name, col - 62)) for mem, name in load["top_mem"][:4]]
        b += section("MOST MEMORY", heavy, col)

    out += side_by_side([(a, col), (b, col)], gap=6) if two else a + b
    return out


PANELS = {"mission": mission, "pipeline": pipeline, "systems": systems}


def run_panel(name):
    paint = PANELS[name]
    if name == "pipeline":
        every(45, "branches", lambda: shared("branches", 150, fetch_branches))
    every(5, "job", (lambda: shared("job", 14, fetch_job)) if name != "mission" else watch_job)
    every(15, "history", load_history)
    every(20, "link", fetch_link)
    if name == "mission":
        every(1, "feed", fetch_feed)
    if name == "pipeline":
        every(30, "pipeline", lambda: shared("pipeline", 60, fetch_pipeline))
    if name in ("mission", "systems"):
        every(3, "load", fetch_load)
    if name == "systems":
        every(2, "systems", fetch_systems)
        every(600, "facts", fetch_facts)  # it measures folders: not often
    sys.stdout.write("\033[?25l\033[2J")
    tick = 0
    try:
        if not ONCE and "--no-boot" not in sys.argv:
            boot(name)
        while True:
            TICK[0] = tick
            try:
                with lock:
                    lines = paint(tick)
            except Exception as e:  # a drawing error must not end the panel
                lines = [f"  the panel couldn't draw: {type(e).__name__}: {e}"]
            _, rows = screen()
            body_rows = rows - 1
            lines = ([""] + lines)[: body_rows - 2]
            lines += [""] * (body_rows - 2 - len(lines)) + [f"{DEEP}{'─' * size()[0]}{RESET}", status_bar(size()[0])]
            body = "\n".join(" " * MARGIN + clip(line, size()[0]) + "\033[K" for line in lines)
            sys.stdout.write("\033[H" + body + "\033[J")
            sys.stdout.flush()
            if ONCE and tick >= 25:
                break
            tick += 1
            time.sleep(0.16)
    except KeyboardInterrupt:
        pass
    finally:
        sys.stdout.write("\033[?25h\n")


# ---------------------------------------------------------------- launcher
def saved_order():
    """Panels from left to right, from .hud_layout.json in the runner's folder:
    {"left_to_right": ["systems", "pipeline", "mission"]}. None when unset."""
    try:
        with open(os.path.join(HOME, ".hud_layout.json"), encoding="utf-8") as f:
            order = json.load(f)["left_to_right"]
    except (OSError, ValueError, KeyError):
        return None
    return order if sorted(order) == sorted(PANELS) else None


def layout(screens):
    """Where each panel goes: (panel, left, top, right, bottom, text size).
    Screens are (x, y, width, height) from the top-left of the main one."""
    by_size = sorted(screens, key=lambda f: -f[2] * f[3])

    def part(f, x0, x1, y0=0.0, y1=1.0):
        return int(f[0] + f[2] * x0), int(f[1] + f[3] * y0), int(f[0] + f[2] * x1), int(f[1] + f[3] * y1)

    order = saved_order()
    if len(by_size) >= 3 and order:
        # The owner's own choice of which panel goes on which screen, left to right.
        across = sorted(by_size[:3], key=lambda f: f[0])
        return [(name,) + part(f, 0, 1) + (14,) for name, f in zip(order, across)]
    if len(by_size) >= 3:
        return [("mission",) + part(by_size[0], 0, 1) + (14,), ("pipeline",) + part(by_size[1], 0, 1) + (14,), ("systems",) + part(by_size[2], 0, 1) + (14,)]
    if len(by_size) == 2:
        # The job and this machine share the larger screen; the branches get the other.
        return [("mission",) + part(by_size[0], 0, 0.64) + (12,), ("systems",) + part(by_size[0], 0.64, 1) + (12,), ("pipeline",) + part(by_size[1], 0, 1) + (14,)]
    one = by_size[0]
    return [("mission",) + part(one, 0, 0.58) + (11,), ("pipeline",) + part(one, 0.58, 1, 0, 0.55) + (11,), ("systems",) + part(one, 0.58, 1, 0.55, 1) + (11,)]


def launch():
    """Opens the three panels, laid out for however many screens there are."""
    if sys.platform != "darwin":
        sys.exit("Opening the panels needs macOS Terminal. Start one panel yourself: python3 runner_hud.py mission")
    raw = sh("osascript", "-l", "JavaScript", "-e", SCREENS).strip()
    frames = [[float(v) for v in part.split(",")] for part in raw.split(";") if part]
    if not frames:
        sys.exit("Couldn't read the screens. Start one panel yourself: python3 runner_hud.py mission")
    primary_height = frames[0][3]
    # macOS measures up from the bottom of the main screen; Terminal measures down from its top.
    screens = [(f[0], primary_height - (f[1] + f[3]), f[2], f[3]) for f in frames]
    places = layout(screens)
    # Panels from an earlier launch: stop them, so their windows close quietly.
    for name in PANELS:
        subprocess.run(["pkill", "-f", f"runner_hud.py {name}"], capture_output=True)
    time.sleep(0.5)
    script = ['tell application "Terminal"', "activate", 'close (every window whose name contains "JARVIS ")']
    here = os.path.abspath(__file__)
    demo = " --demo" if DEMO else ""
    for name, left, top, right, bottom, text_size in places:
        command = f"cd {shlex.quote(HOME)} && clear && exec python3 {shlex.quote(here)} {name}{demo}"
        quoted = '"' + command.replace("\\", "\\\\").replace('"', '\\"') + '"'
        script += [
            f"set t to do script {quoted}",
            "delay 0.6",
            'set current settings of t to settings set "Pro"',
            "set background color of t to {0, 0, 0}",
            f"set font size of t to {text_size}",
            f'set custom title of t to "JARVIS {name}"',
        ]
    # Place the windows last: a new text size resizes a window a moment later.
    script.append("delay 2")
    for name, left, top, right, bottom, _ in places:
        script.append(f'set bounds of (first window whose name contains "JARVIS {name}") to {{{left}, {top}, {right}, {bottom}}}')
    script.append("end tell")
    result = subprocess.run(["osascript", "-"], input="\n".join(script), capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"Terminal didn't open the panels ({result.stderr.strip()}). Start one yourself: python3 runner_hud.py mission")
    print(f"{len(frames)} screen(s): " + ", ".join(f"{n} at {l},{t} to {r},{b}" for n, l, t, r, b, _ in places))
    # True full screen (no menu bar) needs macOS's permission to control windows.
    full = subprocess.run(["osascript", "-"], capture_output=True, text=True, input="""
tell application "System Events" to tell process "Terminal"
  repeat with w in (every window whose name contains "JARVIS ")
    set value of attribute "AXFullScreen" of w to true
    delay 1.2
  end repeat
end tell""")
    if full.returncode != 0:
        print("The panels fill their screens below the menu bar. For true full screen, run this command in Terminal on the Mac itself,")
        print("allow Terminal under System Settings > Privacy & Security > Accessibility when macOS asks, then run it again.")


if __name__ == "__main__":
    if ARGS and ARGS[0] in PANELS:
        run_panel(ARGS[0])
    elif ARGS:
        sys.exit(f"Unknown panel '{ARGS[0]}'. Choose mission, pipeline or systems, or none to open all three.")
    else:
        launch()
