#!/usr/bin/env python3
"""A three-screen heads-up display for a self-hosted GitHub Actions runner.

    python3 runner_hud.py            open one panel per screen (macOS Terminal)
    python3 runner_hud.py mission    the running job: gauge, steps, live output
    python3 runner_hud.py pipeline   the whole run, recent runs, open pull requests
    python3 runner_hud.py systems    this machine: processor, memory, disk, network

Run it from the runner's folder (the one with run.sh). The panels only watch:
closing them never stops the runner or a job. They ask GitHub through the
GitHub CLI (gh) and read the runner's own log files. Add --demo to see the
panels with made-up data. Standard library only; works with Python 3.9.
"""
import datetime as dt
import glob
import json
import math
import os
import random
import re
import shutil
import subprocess
import sys
import threading
import time

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
DEMO = "--demo" in sys.argv
ONCE = "--once" in sys.argv  # draw one frame and exit (for tests)
HOME = os.getcwd()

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
}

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


def pad(text, width):
    return text + " " * max(0, width - visible(text))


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
    return json.loads(out.stdout)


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
                    data.pop(key + "_error", None)
            except Exception as e:  # no network, not signed in, a missing tool
                with lock:
                    data[key + "_error"] = cut(str(e), 70)
            time.sleep(seconds)

    threading.Thread(target=loop, daemon=True).start()


# ------------------------------------------------------------ data sources
def fetch_job():
    """The job this runner is working on, with its run and sibling jobs."""
    if DEMO:
        return demo_job()
    repo, runner = runner_settings()
    for run in gh(f"repos/{repo}/actions/runs?status=in_progress&per_page=20")["workflow_runs"]:
        jobs = gh(f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
        mine = [j for j in jobs if j.get("runner_name") == runner and j["status"] == "in_progress"]
        if not mine:
            continue
        job = mine[0]
        return {
            "runner": runner,
            "name": job["name"],
            "started": job.get("started_at"),
            "branch": run.get("head_branch") or "",
            "event": run.get("event") or "",
            "sha": (run.get("head_sha") or "")[:7],
            "title": run.get("display_title") or "",
            "steps": [
                (s["name"], s["status"], s.get("conclusion"), between(s.get("started_at"), s.get("completed_at")))
                for s in job.get("steps", [])
            ],
            "others": [(j["name"], j["status"], j.get("conclusion")) for j in jobs if j["id"] != job["id"]],
        }
    return {"runner": runner, "name": None}


def fetch_feed():
    """The newest lines the running step printed, from the runner's own log."""
    if DEMO:
        return [f"{random.randint(1, 9):02d}:{random.randint(10, 59)} +{900 + i}: test/widget/sample_test.dart: case {i}" for i in range(30)]
    pages = glob.glob(os.path.join(HOME, "_diag", "pages", "*.log"))
    if not pages:
        return []
    newest = max(pages, key=os.path.getmtime)
    if time.time() - os.path.getmtime(newest) > 120:
        return []
    with open(newest, "rb") as f:
        f.seek(0, 2)
        f.seek(max(0, f.tell() - 6000))
        text = f.read().decode("utf-8", "replace")
    lines = []
    for line in text.replace("\r", "\n").split("\n")[1:]:
        line = re.sub(r"^\d{4}-\d\d-\d\dT[\d:.]+Z ?", "", line)
        line = re.sub(r"\033\[[0-9;]*[A-Za-z]", "", line).rstrip()
        # Lines the runner marks as secrets, and its own bookkeeping, stay out.
        if line and not line.startswith("##[") and "***" not in line:
            lines.append(line)
    return lines[-40:]


def fetch_pipeline():
    if DEMO:
        return demo_pipeline()
    repo, _ = runner_settings()
    runs = gh(f"repos/{repo}/actions/runs?per_page=14")["workflow_runs"]
    pulls = gh(f"repos/{repo}/pulls?state=open&per_page=12")
    return {
        "repo": repo,
        "runs": [
            (r["status"], r.get("conclusion"), r.get("name") or "", r.get("head_branch") or "", r.get("display_title") or "",
             r.get("event") or "", r.get("created_at"), between(r.get("run_started_at"), r.get("updated_at") if r["status"] == "completed" else None))
            for r in runs
        ],
        "pulls": [(p["number"], p["title"], p["head"]["ref"], p["user"]["login"]) for p in pulls],
    }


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
    return {
        "cpu": (100 - float(cpu.group(3))) if cpu else 0.0,
        "load": os.getloadavg(),
        "cores": os.cpu_count() or 1,
        "mem_used": used,
        "mem_total": used + unused,
        "disk_used": disk.used,
        "disk_total": disk.total,
        "net": (received, sent, time.time()),
        "procs": procs,
    }


# --------------------------------------------------------------- demo data
def demo_job():
    t = time.time() % 240
    names = ["Set up job", "Checkout", "Flutter", "Dependencies", "Tests (unit, widget, database, migration)", "Release build", "Package installers", "Test-install the packages", "Upload packages"]
    current = int(t // 27)
    steps = [(n, "completed" if i < current else "in_progress" if i == current else "queued", "success" if i < current else None, 27 if i < current else t % 27 if i == current else None) for i, n in enumerate(names)]
    stamp = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(seconds=t)).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {"runner": "build-mac", "name": "macos · test + build", "started": stamp, "branch": "develop", "event": "push", "sha": "f85d812",
            "title": "Merge pull request #222: keep the side panel's day and month on today after midnight", "steps": steps,
            "others": [("Quality gates", "completed", "success"), ("linux · test + build", "completed", "success"), ("windows · test + build", "in_progress", None), ("CI passed", "queued", None)]}


def demo_pipeline():
    stamp = lambda m: (dt.datetime.now(dt.timezone.utc) - dt.timedelta(minutes=m)).strftime("%Y-%m-%dT%H:%M:%SZ")  # noqa: E731
    runs = [("in_progress", None, "CI", "develop", "Merge pull request #222: keep the side panel's day and month on today", "push", stamp(4), 240),
            ("completed", "success", "CI", "fix/log-without-typed-text", "fix(logging): keep typed text and paths out of the local log", "pull_request", stamp(21), 910),
            ("completed", "success", "Release", "develop", "Release", "workflow_run", stamp(40), 95),
            ("completed", "failure", "CI", "develop", "Merge pull request #219: word dates from the app clock", "push", stamp(75), 1100),
            ("completed", "cancelled", "CI", "feat/archive-empty", "feat(archive): empty the archive", "pull_request", stamp(140), 300)]
    return {"repo": "owner/project", "runs": runs * 2, "pulls": [(227, "fix(logging): keep typed text and paths out of the local log", "fix/log-without-typed-text", "owner"), (212, "build(deps): bump flutter_local_notifications from 23.0.4 to 23.2.0", "dependabot/pub/x", "dependabot[bot]")]}


def demo_systems():
    t = time.time()
    return {"cpu": 50 + 40 * math.sin(t / 5), "load": (3.2, 2.8, 2.1), "cores": 12, "mem_used": 14000 + 2000 * math.sin(t / 9), "mem_total": 32768,
            "disk_used": 340e9, "disk_total": 466e9, "net": (int(t * 800_000), int(t * 60_000), t),
            "procs": [(180.2, "dart"), (95.0, "flutter_tester"), (40.1, "xcodebuild"), (12.5, "Runner.Worker"), (3.0, "Terminal"), (1.2, "WindowServer")]}


# ------------------------------------------------------------------ panels
def size():
    s = shutil.get_terminal_size((120, 40))
    return max(60, s.columns), max(24, s.lines)


def header(name, width):
    return [frame(f"J.A.R.V.I.S. // {name}", width, time.strftime("%H:%M:%S")), ""]


def note(key):
    error = data.get(key + "_error")
    return [f"  {AMBER}⚠ {error}{RESET}"] if error else []


def mission(tick):
    width, height = size()
    out = header("BUILD SYSTEMS", width)
    job = data.get("job") or {}
    out += note("job")
    running = bool(job.get("name"))
    steps = job.get("steps", [])
    done = len([s for s in steps if s[1] == "completed"])
    progress = done / len(steps) if steps else 0.0
    elapsed = between(job.get("started"), None) if running else 0
    radius = 9 if height >= 46 else 6
    gauge = ring(progress if running else 0.0, tick, radius, running)
    centre = f"{int(progress * 100):3d}%" if running else "IDLE"
    mid = len(gauge) // 2
    span = radius * 4 + 1
    start = (span - len(centre)) // 2
    plain = re.sub(r"\033\[[0-9;]*m", "", gauge[mid])
    gauge[mid] = f"{DEEP}{plain[:start]}{RESET}{BOLD}{WHITE}{centre}{RESET}{DEEP}{plain[start + len(centre):]}{RESET}"
    side = []
    state_text = f"{GREEN}◉ ENGAGED{RESET}" if running else f"{BLUE}◎ STANDBY{RESET}  waiting for a job"
    side.append(f"{GREY}UNIT    {RESET}{ICE}{job.get('runner', '—')}{RESET}")
    side.append(f"{GREY}STATUS  {RESET}{state_text}")
    side.append("")
    if running:
        room = width - span - 12
        side.append(f"{GREY}MISSION {RESET}{BOLD}{WHITE}{cut(job['name'], room)}{RESET}")
        side.append(f"{GREY}SOURCE  {RESET}{ICE}{job['branch']} · {job['event']} · {job['sha']}{RESET}")
        side.append(f"{GREY}CHANGE  {RESET}{cut(job['title'], room)}")
        side.append("")
        side.append(f"{GREY}ELAPSED{RESET}")
        side += [f"{CYAN}{row}{RESET}" for row in big(clock(elapsed))]
        side.append("")
        side.append(f"{GREY}SEQUENCE {RESET}{bar(progress, 30)} {ICE}{done}/{len(steps)}{RESET}")
    else:
        side += ["", f"{DIM}All systems nominal. Standing by.{RESET}"]
    top = (len(gauge) - len(side)) // 2
    for i, row in enumerate(gauge):
        extra = side[i - top] if 0 <= i - top < len(side) else ""
        out.append(f"    {row}    {extra}")
    out.append("")
    if running:
        out.append(heading("SEQUENCE", width))
        for name, status, conclusion, took in steps:
            took_text = clock(took) if took is not None and status != "queued" else ""
            style = f"{BOLD}{WHITE}" if status == "in_progress" else (GREY if status != "completed" else ICE)
            out.append(f"   {mark(status, conclusion, tick)} {style}{pad(cut(name, 60), 60)}{RESET} {GREY}{took_text:>8}{RESET}")
        out.append("")
        out.append(heading("LIVE FEED", width))
        feed = data.get("feed") or []
        room = max(3, height - len(out) - 2)
        for line in feed[-room:]:
            out.append(f"   {DEEP}│{RESET} {BLUE}{cut(line, width - 8)}{RESET}")
    return out


def pipeline(tick):
    width, height = size()
    out = header("PIPELINE", width)
    out += note("job") + note("pipeline")
    job = data.get("job") or {}
    if job.get("name"):
        out.append(heading("CURRENT RUN", width))
        out.append(f"   {ICE}{job['branch']} · {job['event']} · {job['sha']}{RESET}  {cut(job['title'], width - 40)}")
        out.append("")
        jobs = [(job["name"], "in_progress", None)] + list(job.get("others", []))
        for name, status, conclusion in jobs:
            label = {"in_progress": "RUNNING", "queued": "WAITING", "completed": (conclusion or "").upper()}.get(status, status.upper())
            out.append(f"   {mark(status, conclusion, tick)} {pad(cut(name, 44), 44)} {GREY}{label}{RESET}")
        out.append("")
    pipe = data.get("pipeline") or {}
    out.append(heading(f"RECENT RUNS  {pipe.get('repo', '')}", width))
    room = max(4, height - len(out) - 4 - min(8, len(pipe.get("pulls", [])) + 2))
    for status, conclusion, name, branch, title, event, created, took in pipe.get("runs", [])[:room]:
        took_text = clock(took) if took else ""
        out.append(f"   {mark(status, conclusion, tick)} {GREY}{ago(created):>4}{RESET} {BLUE}{pad(cut(name, 9), 9)}{RESET} "
                   f"{ICE}{pad(cut(branch, 34), 34)}{RESET} {pad(cut(title, max(10, width - 74)), max(10, width - 74))} {GREY}{took_text:>8}{RESET}")
    out.append("")
    out.append(heading("OPEN PULL REQUESTS", width))
    pulls = pipe.get("pulls", [])
    if not pulls and "pipeline" in data:
        out.append(f"   {DIM}none{RESET}")
    for number, title, ref, user in pulls[:8]:
        out.append(f"   {CYAN}#{number:<5}{RESET} {pad(cut(title, max(10, width - 60)), max(10, width - 60))} {GREY}{cut(ref, 30)}{RESET}")
    return out


history = {"down": [0.0] * 60, "up": [0.0] * 60, "cpu": [0.0] * 60, "last": None}


def spark(values, top, tone):
    top = max(top, 1e-9)
    return tone + "".join(SPARK[min(7, int(v / top * 7.999))] for v in values) + RESET


def systems(tick):
    width, height = size()
    out = header("SYSTEMS", width)
    out += note("systems")
    s = data.get("systems")
    if not s:
        return out + [f"   {DIM}reading sensors…{RESET}"]
    stamp = s["net"][2]
    if history["last"] and history["last"][2] != stamp:
        dt_s = max(0.1, stamp - history["last"][2])
        history["down"] = history["down"][1:] + [max(0, s["net"][0] - history["last"][0]) / dt_s]
        history["up"] = history["up"][1:] + [max(0, s["net"][1] - history["last"][1]) / dt_s]
        history["cpu"] = history["cpu"][1:] + [s["cpu"]]
    if not history["last"] or history["last"][2] != stamp:
        history["last"] = s["net"]
    wide = max(20, min(70, width - 34))
    tone = RED if s["cpu"] > 90 else AMBER if s["cpu"] > 70 else CYAN
    out.append(heading("PROCESSOR", width))
    out.append(f"   {bar(s['cpu'] / 100, wide, tone)} {BOLD}{WHITE}{s['cpu']:5.1f}%{RESET}")
    out.append(f"   {spark(history['cpu'], 100, BLUE)}")
    out.append(f"   {GREY}load {s['load'][0]:.2f} · {s['load'][1]:.2f} · {s['load'][2]:.2f}   cores {s['cores']}{RESET}")
    out.append("")
    out.append(heading("MEMORY", width))
    total = max(1.0, s["mem_total"])
    out.append(f"   {bar(s['mem_used'] / total, wide)} {BOLD}{WHITE}{s['mem_used'] / 1024:5.1f}{RESET} {GREY}of {total / 1024:.0f} GB{RESET}")
    out.append("")
    out.append(heading("STORAGE", width))
    out.append(f"   {bar(s['disk_used'] / s['disk_total'], wide)} {BOLD}{WHITE}{(s['disk_total'] - s['disk_used']) / 1e9:5.0f}{RESET} {GREY}GB free of {s['disk_total'] / 1e9:.0f}{RESET}")
    out.append("")
    out.append(heading("NETWORK", width))
    down, up = history["down"][-1], history["up"][-1]
    peak = max(max(history["down"]), max(history["up"]), 1.0)
    out.append(f"   {GREY}DOWN{RESET} {spark(history['down'], peak, CYAN)} {BOLD}{WHITE}{down / 1024:8.0f}{RESET} {GREY}KB/s{RESET}")
    out.append(f"   {GREY}UP  {RESET} {spark(history['up'], peak, BLUE)} {BOLD}{WHITE}{up / 1024:8.0f}{RESET} {GREY}KB/s{RESET}")
    out.append("")
    out.append(heading("BUSIEST PROCESSES", width))
    for cpu, name in s["procs"]:
        out.append(f"   {bar(min(1.0, cpu / (100 * s['cores'])) * 4, 16, BLUE)} {ICE}{cpu:6.1f}%{RESET}  {cut(name, width - 34)}")
    return out


PANELS = {"mission": mission, "pipeline": pipeline, "systems": systems}


def run_panel(name):
    paint = PANELS[name]
    if name in ("mission", "pipeline"):
        every(6, "job", fetch_job)
    if name == "mission":
        every(1, "feed", fetch_feed)
    if name == "pipeline":
        every(25, "pipeline", fetch_pipeline)
    if name == "systems":
        every(2, "systems", fetch_systems)
    sys.stdout.write("\033[?25l\033[2J")
    tick = 0
    try:
        while True:
            try:
                with lock:
                    lines = paint(tick)
            except Exception as e:  # a drawing error must not end the panel
                lines = [f"  the panel couldn't draw: {e}"]
            _, height = size()
            body = "\n".join(line + "\033[K" for line in lines[: height - 1])
            sys.stdout.write("\033[H" + body + "\033[J")
            sys.stdout.flush()
            if ONCE and tick >= 12:
                break
            tick += 1
            time.sleep(0.12)
    except KeyboardInterrupt:
        pass
    finally:
        sys.stdout.write("\033[?25h\n")


# ---------------------------------------------------------------- launcher
SCREENS = """ObjC.import("AppKit"); var s=$.NSScreen.screens, out=[];
for (var i=0;i<s.count;i++){var f=s.objectAtIndex(i).frame; out.push([f.origin.x,f.origin.y,f.size.width,f.size.height].join(","));}
out.join(";")"""


def launch():
    """One Terminal window per screen: the largest gets the mission panel."""
    if sys.platform != "darwin":
        sys.exit("Opening the panels needs macOS Terminal. Start one panel yourself: python3 runner_hud.py mission")
    raw = sh("osascript", "-l", "JavaScript", "-e", SCREENS).strip()
    screens = [[float(v) for v in part.split(",")] for part in raw.split(";") if part]
    if not screens:
        sys.exit("Couldn't read the screens. Start one panel yourself: python3 runner_hud.py mission")
    primary_height = screens[0][3]
    by_size = sorted(screens, key=lambda f: -f[2] * f[3])
    names = ["mission", "pipeline", "systems"]
    while len(by_size) < 3:  # fewer screens than panels: share the largest
        by_size.append(by_size[0])
    script = ['tell application "Terminal"', "activate"]
    here = os.path.abspath(__file__)
    demo = " --demo" if DEMO else ""
    for name, f in zip(names, by_size):
        left, top = int(f[0]), int(primary_height - (f[1] + f[3]))
        right, bottom = int(f[0] + f[2]), int(top + f[3])
        command = f"cd {json.dumps(HOME)} && clear && exec python3 {json.dumps(here)} {name}{demo}"
        script += [
            f"set t to do script {json.dumps(command)}",
            "delay 0.6",
            'set current settings of t to settings set "Pro"',
            "set background color of t to {0, 0, 0}",
            f'set custom title of t to "JARVIS {name}"',
            f"set bounds of front window to {{{left}, {top}, {right}, {bottom}}}",
        ]
    script.append("end tell")
    result = subprocess.run(["osascript", "-"], input="\n".join(script), capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"Terminal didn't open the panels ({result.stderr.strip()}). Start one yourself: python3 runner_hud.py mission")


if __name__ == "__main__":
    if ARGS and ARGS[0] in PANELS:
        run_panel(ARGS[0])
    elif ARGS:
        sys.exit(f"Unknown panel '{ARGS[0]}'. Choose mission, pipeline or systems, or none to open all three.")
    else:
        launch()
