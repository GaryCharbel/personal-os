<p align="center">
  <img src="docs/readme/hero.svg" alt="Personal OS: work and life, one local-first command center" width="100%">
</p>

<p align="center">
  <a href="https://github.com/GaryCharbel/personal-os/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/GaryCharbel/personal-os/actions/workflows/ci.yml/badge.svg?branch=main"></a>
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white">
  <img alt="Dart" src="https://img.shields.io/badge/Dart-3.14-0175C2?logo=dart&logoColor=white">
  <img alt="Platforms" src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux-4D8DFF">
  <img alt="Local-first" src="https://img.shields.io/badge/data-local--first-8B5CF6">
  <img alt="No telemetry" src="https://img.shields.io/badge/telemetry-none-22D3EE">
  <a href="https://github.com/GaryCharbel/personal-os/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/GaryCharbel/personal-os?label=release&color=4D8DFF"></a>
</p>

<p align="center">
  <b>A premium desktop command center for work and life.</b><br>
  Tasks, calendar, reminders, projects, notes, habits, focus sessions, an inbox and
  finance in one fast, private app, with an optional voice assistant on the way.
</p>

<p align="center">
  <img src="docs/readme/demo.webp" alt="Personal OS: switching themes, accent colours and panels in the real app" width="880">
  <br><sub>Real app, rendered from its own widget tree: dark/light themes, live accent colours, collapsible glass sidebar.</sub>
</p>

<p align="center">
  <a href="https://github.com/GaryCharbel/personal-os/releases/latest"><b>⬇ Download for Windows, macOS or Linux</b></a>
</p>

---

## Install

Get the latest version from [**Releases**](https://github.com/GaryCharbel/personal-os/releases/latest):

| Platform | Download | How |
|---|---|---|
| **Windows** 10/11 (x64) | `…-windows-x64-setup.exe` | Run it. Installs for your user only (no administrator rights) with a Start-menu entry. A portable `.zip` is there too. |
| **macOS** | `…-macos.dmg` | Open it and drag *Personal OS* to Applications. The app isn't notarized yet, so the first time right-click it and choose **Open**. |
| **Linux** (x64, Debian/Ubuntu) | `…-linux-x64.deb` | `sudo apt install ./PersonalOS-…-linux-x64.deb`, then find *Personal OS* in your app menu. Other distributions: the `.tar.gz`. |

Updating is installing the new version over the old one. Your data lives in your
user profile and is never touched by installing, updating or uninstalling.
Want the newest changes before a release? The **Development build** pre-release is
rebuilt from `develop` after every merge.

## Why Personal OS

Most people juggle six apps to run their week: a task manager, a calendar, a notes
app, reminders, a habit tracker, and a spreadsheet for the rest. Personal OS
brings them into **one keyboard-first desktop app** that understands the difference between
**Work** and **Personal**, and shows you what matters today the moment you open it.

- **Local-first.** Your data is a SQLite file on your computer. No account, no cloud, no telemetry.
- **Fast.** In a Windows release build we measured the window appearing in about 0.8 s, with idle CPU around 1%.
- **Work ≠ Personal.** Separate tasks, projects, tags and stats, with one ALL view when you want everything together.
- **Built to last.** Versioned database migrations, automatic backups, crash recovery, and CI on three operating systems.

## Highlights

<table>
<tr>
<td width="50%" valign="top">

**🪟 Glass design system**<br>
A restrained visionOS-inspired dark/light interface with live accent colours and
adjustable glass and blur. Every surface comes from one token system.

**⏰ Reminders that survive restarts**<br>
Native notifications with *Done · Snooze · Open* (Windows adds *Dismiss* and a snooze
choice from 5 min to tomorrow; macOS and Linux snooze 15 min, macOS also 1 hour). Anything that came due while the app was closed is
delivered at the next launch.

**🧠 Natural-language engine**<br>
*"Finish the landing page tomorrow at 3 PM #design !!"* is parsed offline into a
title, date, time, priority, project, category and environment. Quick capture
(`Ctrl+Space`, or `Ctrl+Shift+Space` from any app) shows what it understood and
saves only after you confirm.

</td>
<td width="50%" valign="top">

**🔁 Real recurrence engine**<br>
Daily, weekly, monthly and yearly series with intervals, weekdays, counts and end
dates. A series on the 31st returns to the 31st after short months, and occurrences
keep their local time across daylight-saving changes.

**🛟 Your data is safe**<br>
Rotating automatic backups, validated JSON export/import with rollback, a movable
database, and a recovery screen if the file is ever damaged.

**🖥️ A native desktop citizen**<br>
System tray, launch at sign-in, window position remembered across monitors,
keyboard shortcuts, and *Reduce motion* support.

</td>
</tr>
</table>

## Screenshots

<p align="center">
  <img src="docs/readme/screenshot-dark.png" alt="Personal OS in dark mode" width="49%">
  <img src="docs/readme/screenshot-light.png" alt="Personal OS in light mode with a violet accent" width="49%">
</p>

## Status & roadmap

Personal OS is built **one module at a time**: a module only ships when it's implemented,
tested, and green in CI. No placeholder screens.

| | Module | What it covers |
|:-:|---|---|
| ✅ | **Foundation** | Design system, app shell, SQLite schema & migrations, reminder engine, backups & recovery, tray & window persistence, settings |
| ✅ | **Tasks & Overview** | Task list, Kanban board, calendar and timeline views, details editor (filters, subtasks, checklist, tags, projects), bulk actions and dependencies, repeat and reminders, attachments, quick capture, *My Day* and the Overview start page (today's numbers, schedule and priority tasks) |
| ✅ | **Calendar · Reminders · Projects** | Month / week / day / agenda, drag-to-reschedule, a Reminders page, project dashboards with milestones and progress |
| ✅ | **Notes** | Markdown notes with checklists, tags and search, linked to projects and tasks, and `note:` in quick capture |
| ✅ | **Habits · Analytics** | Habits with streaks, a 26-week calendar and archiving; Analytics with a tasks-per-day chart and habit and project cards |
| ⏳ | **Command palette** | ✅ `Ctrl+K` finds pages, tasks, projects, notes and habits. Next: finding events and reminders, and commands such as creating a task |
| ⏳ | **Focus · Inbox · Planner · Finance · Archive** | ✅ Pomodoro and stopwatch sessions, the Inbox (organise an item into a task, note, reminder or event), a morning plan and evening review inside My Day, monthly income and expenses, and an Archive that restores deleted items or deletes them for good. Next: focus history and finance budgets |
| ⏳ | **JARVIS** | ✅ Text chat with Claude on your own key, model choice and a strict monthly spend limit. Next: conversation history, tools that read and change your data with confirmation, voice. Fully optional |
| ✅ | **Releases & installers** | Versioned releases with a Windows installer, macOS disk image and Linux .deb, built and test-installed by CI |

## Architecture

```mermaid
flowchart LR
  subgraph UI["Presentation"]
    Shell["App shell<br/>sidebar · panels · shortcuts"]
    Features["Feature modules<br/>settings, tasks, …"]
  end
  subgraph App["Application"]
    Providers["Riverpod providers<br/>(dependency injection)"]
  end
  subgraph Domain["Domain (pure Dart)"]
    Parser["Capture parser"]
    Recurrence["Recurrence engine"]
  end
  subgraph Data["Data"]
    Repos["Repositories"]
    DB[("SQLite · drift<br/>versioned schema")]
    Backup["Backups"]
  end
  subgraph Infra["Infrastructure"]
    Scheduler["Reminder scheduler"]
    Notify["Native notifications"]
    Desktop["Tray · window · autostart"]
  end
  Shell --> Providers
  Features --> Providers
  Providers --> Repos
  Providers --> Scheduler
  Repos --> DB
  Backup --> DB
  Repos -.-> Recurrence
  Features -.-> Parser
  Scheduler --> Repos
  Scheduler --> Notify
```

Widgets never run SQL: every write goes through a repository, and the future AI assistant
will use the same repositories through validated commands.

## Tech stack

| Layer | Choice |
|---|---|
| UI | Flutter (Material 3, fully custom design system), flutter_animate |
| State & navigation | Riverpod 3, go_router |
| Data | SQLite via drift, freezed + json_serializable |
| Desktop | flutter_local_notifications, window_manager, tray_manager, screen_retriever |
| Quality | Unit, widget, database and migration tests; GitHub Actions on Windows, macOS and Linux |

## Getting started

```bash
git clone https://github.com/GaryCharbel/personal-os.git
cd personal-os
flutter pub get
scripts/install-hooks.sh        # once: pre-push guard + local CI gates
flutter run -d windows          # or -d macos / -d linux
```

Requires Flutter **3.50.2** (the version CI pins). On Windows, Visual Studio 2022 with
*Desktop development with C++*.

<details>
<summary><b>Developer guide: tests, analysis, builds and CI</b></summary>

### Everyday commands

| What | Command |
|---|---|
| Run CI's gates locally | `scripts/check.sh` (`--fast` skips code generation) |
| Tests (unit, widget, database, migration) | `flutter test` |
| Static analysis | `flutter analyze` |
| Format | `dart format lib test` |
| Regenerate drift/freezed code | `dart run build_runner build` |
| Export a new schema version | `dart run drift_dev make-migrations` |
| Release build | `flutter build windows --release` (or `macos` / `linux`) |

### How CI works

Every pull request and every push to `main`/`develop` runs
[`ci.yml`](.github/workflows/ci.yml):

1. **Quality gates** (Linux, runs first, fails fast): dependencies resolved with the
   lockfile enforced; generated code and schema exports up to date; formatting;
   `flutter analyze`; no committed databases or secret files; a gitleaks secret scan
   of the new commits.
2. **One job per platform** that runs the full test suite *and* a release build:
   Linux and Windows always; **macOS** on pushes to `develop`/`main`, PRs into `main`,
   release tags, manual runs, or a PR labelled `ci: macos`. (Windows is the primary
   platform.)
3. **`CI passed`**, a single job that is green only if everything that ran passed.
   It's the check that must pass before merging.

Every platform job also **packages the installers and test-installs them** (the
.deb with apt, the Windows setup silently installed and uninstalled, the disk image
mounted and checked). Each run writes a summary (version, platforms, tests
passed/failed, PASS/FAIL); superseded PR runs are cancelled automatically.

**Releases** ([`release.yml`](.github/workflows/release.yml)) publish exactly what CI
built, once CI passes on a push: `main` publishes **vX.Y.Z** from the `pubspec.yaml`
version with release notes, and `develop` replaces the rolling **Development
build** pre-release. A PR into `main` fails early if its version is already
released.

### Interpreting failures

| Failed step | Meaning | Fix |
|---|---|---|
| Resolve dependencies | `pubspec.lock` doesn't match the pinned Flutter | Run `flutter pub get` with Flutter 3.50.2 and commit the lockfile |
| Generated code is up to date | A table or `@freezed` class changed without regenerating | `dart run build_runner build && dart run drift_dev make-migrations`, commit |
| Formatting | Unformatted Dart | `dart format lib test` |
| Static analysis | Analyzer error, warning or lint | Fix it; don't suppress it |
| No local databases or secrets | A `.sqlite`, `.env` or key file is tracked | `git rm --cached <file>`, and rotate the secret if it was real |
| Secret scan | gitleaks found something that looks like a credential | Remove it from history and rotate it |
| *platform* · test + build | A test failed, or the native build broke, on that OS | Open the job log; reproduce with `flutter test` / `flutter build <platform>` |

</details>

## Engineering

- **CI on every PR:** locked dependencies, generated code checked for staleness,
  formatting, static analysis, secret scanning, then tests and a release build per
  platform (macOS on `develop`/`main` and releases). One `CI passed` gate decides merges.
- **Database:** versioned schema snapshots, with migration tests from every past
  version.
- **Security & privacy:** no accounts, no telemetry; anything secret (like the
  future assistant's API key) is designed to live only in the OS credential store.
  Found a vulnerability? Report it privately from the **Security** tab.
- **Process:** Conventional Commits, `main` ← `develop` ← `feature/*`, small
  reviewed PRs.

## License

[MIT](LICENSE)

<p align="center"><sub>Built by <a href="https://github.com/GaryCharbel">@GaryCharbel</a>.</sub></p>
