#!/usr/bin/env python3
"""A clean status screen for a GitHub Actions self-hosted runner.

Run it from the runner's folder in place of ./run.sh:  python3 runner_watch.py
It starts the runner itself and shows what it is doing. Ctrl+C stops both.

To also show the commit, each step of the job and the other jobs of the same
run, it asks GitHub through the GitHub CLI (gh). Give it a token that can
only read: a fine-grained personal access token for this one repository with
"Actions: Read-only", saved in a file only you can read:

    ~/.config/runner-watch/token      (chmod 600)

Don't sign in to gh on this machine, and don't export a token: every job the
runner starts could read either. This script reads the file itself and never
passes the token on to the runner. Standard library only.
"""
import datetime as dt
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time

RUNNER = sys.argv[1:] or ["./run.sh"]
GH = shlex.split(os.environ.get("RUNNER_WATCH_GH", "gh"))
TOKEN_FILE = os.path.expanduser(os.environ.get("RUNNER_WATCH_TOKEN_FILE", "~/.config/runner-watch/token"))
# Never handed to the runner, so no job can read them.
SECRET_NAMES = ("GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN")
DIM, BOLD, RESET = "\033[2m", "\033[1m", "\033[0m"
GREEN, RED, BLUE, YELLOW = "\033[32m", "\033[31m", "\033[34m", "\033[33m"
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
POLL_SECONDS = 5

state = {"status": "starting", "job": None, "since": time.time(), "exit": None}
details = {}  # what GitHub says about the running job; empty when unknown
history = []  # (name, result, seconds, finished at)
notes = []  # runner lines this screen doesn't understand, newest last
lock = threading.Lock()


def clock(seconds):
    m, s = divmod(max(0, int(seconds)), 60)
    h, m = divmod(m, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


def cut(text, width):
    return text if len(text) <= width else text[: max(0, width - 1)] + "…"


def read(proc):
    """Follows the runner's own output."""
    for raw in proc.stdout:
        line = raw.strip()
        if not line:
            continue
        text = re.sub(r"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\dZ: ", "", line)
        with lock:
            started = re.match(r"Running job: (.+)", text)
            done = re.match(r"Job (.+) completed with result: (\w+)", text)
            if started:
                state.update(status="running", job=started.group(1), since=time.time())
                details.clear()
            elif done:
                took = time.time() - state["since"]
                history.append((done.group(1), done.group(2), took, time.strftime("%H:%M")))
                state.update(status="idle", job=None, since=time.time())
                details.clear()
            elif "Listening for Jobs" in text:
                state.update(status="idle", job=None, since=time.time())
            elif "Connected to GitHub" in text or text.startswith("Current runner version"):
                pass
            else:
                notes.append(text)
    with lock:
        state.update(status="stopped", exit=proc.wait())


def token():
    try:
        with open(TOKEN_FILE, encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def gh(*args):
    env = {k: v for k, v in os.environ.items() if k not in SECRET_NAMES}
    env["GH_TOKEN"] = token()
    out = subprocess.run(GH + list(args), capture_output=True, text=True, encoding="utf-8", timeout=30, env=env)
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip().splitlines()[-1] if out.stderr.strip() else "gh failed")
    return json.loads(out.stdout)


def seconds_between(start, end):
    def at(stamp):
        return dt.datetime.fromisoformat(stamp.replace("Z", "+00:00"))

    if not start:
        return None
    finish = at(end) if end else dt.datetime.now(dt.timezone.utc)
    return (finish - at(start)).total_seconds()


def find_job(repo, runner):
    """The job this runner is working on, with its run and its sibling jobs."""
    runs = gh("api", f"repos/{repo}/actions/runs?status=in_progress&per_page=20")["workflow_runs"]
    for run in runs:
        jobs = gh("api", f"repos/{repo}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
        mine = [j for j in jobs if j.get("runner_name") == runner and j["status"] == "in_progress"]
        if not mine:
            continue
        job = mine[0]
        return {
            "branch": run.get("head_branch") or "",
            "event": run.get("event") or "",
            "sha": (run.get("head_sha") or "")[:7],
            "title": run.get("display_title") or "",
            "steps": [
                (s["name"], s["status"], s.get("conclusion"), seconds_between(s.get("started_at"), s.get("completed_at")))
                for s in job.get("steps", [])
            ],
            "others": [
                (j["name"], j["status"], j.get("conclusion"))
                for j in jobs
                if j["id"] != job["id"] and j["name"] != "CI passed"
            ],
        }
    return {}


def poll():
    """Asks GitHub about the running job, when the GitHub CLI is there."""
    try:
        with open(".runner", encoding="utf-8-sig") as f:
            config = json.load(f)
        repo = config["gitHubUrl"].rstrip("/").split("github.com/")[1]
        runner = config["agentName"]
    except (OSError, ValueError, KeyError, IndexError):
        state["hint"] = "no runner settings here: run this from the runner's folder"
        return
    if shutil.which(GH[0]) is None:
        state["hint"] = "install the GitHub CLI (gh) to see the steps"
        return
    if not token():
        state["hint"] = f"to see the steps, save a read-only token in {TOKEN_FILE}"
        return
    while state["status"] != "stopped":
        if state["status"] == "running":
            try:
                found = find_job(repo, runner)
                with lock:
                    if state["status"] == "running":
                        details.clear()
                        details.update(found)
                        state["hint"] = None
            except Exception as e:  # no network, not signed in, a changed API
                with lock:
                    state["hint"] = f"couldn't ask GitHub ({cut(str(e), 50)})"
        time.sleep(POLL_SECONDS)


def mark(status, conclusion, tick):
    if status != "completed":
        return f"{BLUE}{SPIN[tick % len(SPIN)]}{RESET}" if status == "in_progress" else f"{DIM}·{RESET}"
    if conclusion == "success":
        return f"{GREEN}✓{RESET}"
    if conclusion == "skipped":
        return f"{DIM}–{RESET}"
    return f"{RED}✗{RESET}"


def machine():
    parts = []
    try:
        parts.append(f"load {os.getloadavg()[0]:.1f}")
    except (AttributeError, OSError):
        pass
    try:
        parts.append(f"{shutil.disk_usage('.').free / 1e9:.0f} GB free")
    except OSError:
        pass
    return " · ".join(parts)


def draw(tick):
    width = max(48, min(shutil.get_terminal_size((80, 24)).columns, 84))
    title, right = "  Personal OS · Mac runner", machine()
    gap = max(2, width - len(title) - len(right) - 2)
    out = ["\033[H\033[J", f"{BOLD}{title}{RESET}{' ' * gap}{DIM}{right}{RESET}", f"{DIM}  {'─' * (width - 4)}{RESET}", ""]
    with lock:
        status, job, since = state["status"], state["job"], state["since"]
        if status == "running":
            spin = f"{BLUE}{SPIN[tick % len(SPIN)]}{RESET}"
            out.append(f"  {spin} {BOLD}Running{RESET}   {cut(job, width - 24)}  {DIM}{clock(time.time() - since)}{RESET}")
            if details.get("sha"):
                out.append(f"    {DIM}{details['branch']} · {details['event']} · {details['sha']}{RESET}")
                out.append(f"    {cut(details['title'], width - 6)}")
            out.append("")
            for name, s, c, took in details.get("steps", []):
                time_text = clock(took) if took is not None and s != "queued" else ""
                style = BOLD if s == "in_progress" else (DIM if s != "completed" else "")
                out.append(f"    {mark(s, c, tick)} {style}{cut(name, width - 18):<{width - 18}}{RESET} {DIM}{time_text:>7}{RESET}")
            if details.get("others"):
                out += ["", f"{BOLD}  Same run{RESET}"]
                out += [f"    {mark(s, c, tick)} {cut(n, width - 8)}" for n, s, c in details["others"]]
            if state.get("hint"):
                out.append(f"    {DIM}{state['hint']}{RESET}")
        elif status == "idle":
            out.append(f"  {GREEN}●{RESET} {BOLD}Idle{RESET}      waiting for a job  {DIM}{clock(time.time() - since)}{RESET}")
        elif status == "starting":
            out.append(f"  {YELLOW}{SPIN[tick % len(SPIN)]}{RESET} {BOLD}Starting{RESET}  connecting to GitHub")
        else:
            out.append(f"  {RED}■{RESET} {BOLD}Stopped{RESET}   the runner exited (code {state['exit']})")
        out += ["", f"{BOLD}  Recent jobs{RESET}"]
        if not history:
            out.append(f"    {DIM}none yet{RESET}")
        for name, result, took, at in history[-6:][::-1]:
            ok = result == "Succeeded"
            sign = f"{GREEN}✓{RESET}" if ok else f"{RED}✗{RESET}"
            label = "" if ok else f"  {RED}{result.lower()}{RESET}"
            out.append(f"    {sign} {cut(name, width - 32):<{width - 32}} {DIM}{clock(took):>8}  {at}{RESET}{label}")
        if notes:
            out += ["", f"{BOLD}  Runner messages{RESET}"]
            out += [f"    {DIM}{cut(n, width - 6)}{RESET}" for n in notes[-4:]]
    out += ["", f"{DIM}  Ctrl+C stops the runner{RESET}"]
    sys.stdout.write("\n".join(out) + "\n")
    sys.stdout.flush()


def main():
    try:
        proc = subprocess.Popen(
            RUNNER,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            env={k: v for k, v in os.environ.items() if k not in SECRET_NAMES},
        )
    except OSError as e:
        sys.exit(f"Couldn't start {' '.join(RUNNER)} ({e}). Run this from the runner's folder.")
    threading.Thread(target=read, args=(proc,), daemon=True).start()
    threading.Thread(target=poll, daemon=True).start()
    sys.stdout.write("\033[?25l")  # hide the cursor
    tick = 0
    try:
        while True:
            try:
                draw(tick)
            except Exception as e:  # a drawing error must never stop the runner
                sys.stdout.write(f"\n  (the status screen couldn't draw: {e})\n")
            if state["status"] == "stopped":
                break
            tick += 1
            time.sleep(0.15)
    except KeyboardInterrupt:
        pass
    finally:
        sys.stdout.write("\033[?25h\n")
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(15)
            except subprocess.TimeoutExpired:
                proc.kill()


if __name__ == "__main__":
    main()
