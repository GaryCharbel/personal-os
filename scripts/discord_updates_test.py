"""Tests for discord_updates.py: python3 -m unittest scripts/discord_updates_test.py"""

import datetime as dt
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import discord_updates as d  # noqa: E402

REPO = {"full_name": "o/r"}


def text(body):
    return body["embeds"][0]["description"]


def pr(title, number=1, merged=True, merged_at=None):
    return {
        "title": title,
        "number": number,
        "merged": merged,
        "merged_at": merged_at,
        "html_url": f"https://x/pull/{number}",
    }


def run(**kw):
    return {
        "id": 3,
        "event": "pull_request",
        "conclusion": "failure",
        "head_branch": "fix/a",
        "display_title": "fix(tasks): keep the page inside the window",
        "head_repository": REPO,
        "html_url": "https://x/run",
        "run_started_at": "2026-01-02T10:00:00Z",
        **kw,
    }


class Merged(unittest.TestCase):
    def test_says_what_was_merged_without_the_commit_prefix(self):
        t = text(d.merged({"pull_request": pr("feat(focus): start a session", 7)}))
        self.assertIn("**Start a session**", t)
        self.assertIn("(https://x/pull/7)", t)
        self.assertNotIn("feat", t)

    def test_closed_without_merging_says_nothing(self):
        self.assertIsNone(d.merged({"pull_request": pr("fix: a", merged=False)}))

    def test_titles_cannot_format_link_or_ping(self):
        body = d.merged({"pull_request": pr("fix: **x** [a](http://b) @everyone")})
        self.assertIn(r"\*\*x\*\* \[a\]", text(body))
        self.assertEqual(body["allowed_mentions"], {"parse": []})

    def test_a_title_without_a_prefix_or_a_very_long_one(self):
        self.assertIn("**Hello**", text(d.merged({"pull_request": pr("hello")})))
        self.assertIn("…**", text(d.merged({"pull_request": pr("fix: " + "a" * 900)})))


class CiFailed(unittest.TestCase):
    def failed(self, *names, **kw):
        jobs = [{"name": n, "conclusion": "failure"} for n in names]
        jobs.append({"name": "Quality gates", "conclusion": "success"})
        return d.ci_failed(
            {"workflow_run": run(**kw), "repository": REPO}, lambda _: {"jobs": jobs}
        )

    def test_names_the_jobs_that_failed_but_not_the_summary_job(self):
        t = text(self.failed("windows · test + build", "CI passed"))
        self.assertIn("Keep the page inside the window", t)
        self.assertIn("What failed: windows · test + build.", t)
        self.assertIn("can't be merged", t)

    def test_a_failure_on_develop_names_the_branch(self):
        t = text(self.failed("Quality gates", event="push", head_branch="develop"))
        self.assertIn("**develop**", t)
        self.assertNotIn("can't be merged", t)

    def test_a_job_github_cancelled_is_not_a_failure(self):
        jobs = [
            {"name": "macos · test + build", "conclusion": "cancelled"},
            {"name": "CI passed", "conclusion": "failure"},
        ]
        event = {"workflow_run": run(event="push"), "repository": REPO}
        self.assertIsNone(d.ci_failed(event, lambda _: {"jobs": jobs}))
        jobs.append({"name": "Quality gates", "conclusion": "failure"})
        t = text(d.ci_failed(event, lambda _: {"jobs": jobs}))
        self.assertIn("What failed: Quality gates.", t)

    def test_cancelled_runs_and_forks_say_nothing(self):
        self.assertIsNone(self.failed("a", conclusion="cancelled"))
        self.assertIsNone(self.failed("a", head_repository={"full_name": "z/r"}))
        self.assertIsNone(self.failed("a", head_repository=None))


class Released(unittest.TestCase):
    def rel(self, published, body="- **One:** a\n- Two\n\n### Install\n- Windows"):
        r = {
            "id": 1,
            "name": "App 0.9.0",
            "tag_name": "v0.9.0",
            "body": body,
            "published_at": published,
            "html_url": "https://x/rel",
        }
        return d.released({"workflow_run": run(conclusion="success")}, lambda _: r)

    def test_a_new_version_lists_its_points_but_not_how_to_install(self):
        t = text(self.rel("2026-01-02T10:01:00Z"))
        self.assertIn("**App 0.9.0**", t)
        self.assertIn("• One\n• Two", t)
        self.assertNotIn("Windows", t)

    def test_a_point_over_two_lines_is_read_whole(self):
        t = text(self.rel("2026-01-02T10:01:00Z", "- a note opens,\n  formatted\n- b"))
        self.assertIn("• a note opens, formatted\n• b", t)

    def test_a_development_build_says_nothing(self):
        self.assertIsNone(self.rel("2026-01-01T00:00:00Z"))

    def test_long_notes_are_shortened(self):
        t = text(self.rel("2026-01-02T10:01:00Z", "- a\n" * 9))
        self.assertIn("…and 4 more.", t)


class Recap(unittest.TestCase):
    NOW = dt.datetime(2026, 1, 2, 18, tzinfo=dt.timezone.utc)

    def recap(self, merged_n=0, issues=0, open_n=0, ci="success"):
        at = "2026-01-02T09:00:00Z"
        old = pr("fix: old", merged_at="2025-12-01T00:00:00Z")
        dropped = pr("fix: dropped", merged_at=None)
        replies = {
            "pulls?state=closed": [pr(f"fix: n{i}", merged_at=at) for i in range(merged_n)]
            + [old, dropped],
            "issues?": [{"closed_at": at}] * issues + [{"closed_at": at, "pull_request": 1}],
            "pulls?state=open": [pr("x")] * open_n,
            "actions/": {
                "workflow_runs": [
                    {"status": "completed", "conclusion": ci, "html_url": "https://x"}
                ]
            },
        }
        api = lambda path: next(v for k, v in replies.items() if path.startswith(k))  # noqa: E731
        return d.recap(api, self.NOW)

    def test_counts_only_the_last_day(self):
        t = text(self.recap(merged_n=2, issues=1, open_n=3))
        self.assertIn("2 changes merged and 1 issue closed", t)
        self.assertIn("Still open: 3 pull requests.", t)
        self.assertIn("healthy", t)
        self.assertNotIn("Old", t)
        self.assertNotIn("Dropped", t)

    def test_a_day_without_changes_says_nothing(self):
        self.assertIsNone(self.recap(open_n=3))

    def test_a_busy_day_is_shortened_and_a_failing_build_is_named(self):
        t = text(self.recap(merged_n=14, ci="failure"))
        self.assertIn("…and 4 more.", t)
        self.assertIn("failing", t)


if __name__ == "__main__":
    unittest.main()
