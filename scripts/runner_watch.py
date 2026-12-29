#!/usr/bin/env python3
"""A clean status screen for a GitHub Actions self-hosted runner.

Run it from the runner's folder in place of ./run.sh:  python3 runner_watch.py
It starts the runner itself and shows what it is doing. Ctrl+C stops both.
"""
import os
import re
import shutil
import subprocess
import sys
import threading
import time

RUNNER = sys.argv[1:] or ["./run.sh"]
DIM, BOLD, RESET = "\033[2m", "\033[1m", "\033[0m"
GREEN, RED, BLUE, YELLOW = "\033[32m", "\033[31m", "\033[34m", "\033[33m"
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"

state = {"status": "starting", "job": None, "since": time.time(), "exit": None}
history = []  # (name, result, seconds, finished at)
notes = []  # runner lines this screen doesn't understand, newest last
lock = threading.Lock()


def clock(seconds):
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


def read(proc):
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
            elif done:
                took = time.time() - state["since"]
                history.append((done.group(1), done.group(2), took, time.strftime("%H:%M")))
                state.update(status="idle", job=None, since=time.time())
            elif "Listening for Jobs" in text:
                state.update(status="idle", job=None, since=time.time())
            elif "Connected to GitHub" in text or text.startswith("Current runner version"):
                pass
            else:
                notes.append(text)
    with lock:
        state.update(status="stopped", exit=proc.wait())


def draw(tick):
    width = min(shutil.get_terminal_size((80, 24)).columns, 78)
    out = ["\033[H\033[J", f"{BOLD}  Personal OS · Mac runner{RESET}", f"{DIM}  {'─' * (width - 4)}{RESET}", ""]
    with lock:
        status, job, since = state["status"], state["job"], state["since"]
        if status == "running":
            out.append(f"  {BLUE}{SPIN[tick % len(SPIN)]}{RESET} {BOLD}Running{RESET}   {job}")
            out.append(f"    {DIM}for {clock(time.time() - since)}{RESET}")
        elif status == "idle":
            out.append(f"  {GREEN}●{RESET} {BOLD}Idle{RESET}      waiting for a job")
            out.append(f"    {DIM}for {clock(time.time() - since)}{RESET}")
        elif status == "starting":
            out.append(f"  {YELLOW}{SPIN[tick % len(SPIN)]}{RESET} {BOLD}Starting{RESET}  connecting to GitHub")
            out.append("")
        else:
            out.append(f"  {RED}■{RESET} {BOLD}Stopped{RESET}   the runner exited (code {state['exit']})")
            out.append("")
        out += ["", f"{BOLD}  Recent jobs{RESET}"]
        if not history:
            out.append(f"    {DIM}none yet{RESET}")
        for name, result, took, at in history[-6:][::-1]:
            ok = result == "Succeeded"
            mark = f"{GREEN}✓{RESET}" if ok else f"{RED}✗{RESET}"
            label = "" if ok else f"  {RED}{result.lower()}{RESET}"
            out.append(f"    {mark} {name[: width - 30]:<{width - 30}} {DIM}{clock(took):>8}  {at}{RESET}{label}")
        if notes:
            out += ["", f"{BOLD}  Runner messages{RESET}"]
            out += [f"    {DIM}{n[: width - 6]}{RESET}" for n in notes[-4:]]
    out += ["", f"{DIM}  Ctrl+C stops the runner{RESET}"]
    sys.stdout.write("\n".join(out) + "\n")
    sys.stdout.flush()


def main():
    try:
        proc = subprocess.Popen(
            RUNNER, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace"
        )
    except OSError as e:
        sys.exit(f"Couldn't start {' '.join(RUNNER)} ({e}). Run this from the runner's folder.")
    threading.Thread(target=read, args=(proc,), daemon=True).start()
    sys.stdout.write("\033[?25l")  # hide the cursor
    tick = 0
    try:
        while True:
            draw(tick)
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
