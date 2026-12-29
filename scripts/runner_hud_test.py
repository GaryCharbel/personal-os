"""Tests for runner_hud.py: python3 -m unittest scripts/runner_hud_test.py"""

import os
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(__file__))
sys.argv = [sys.argv[0]]
import runner_hud as h  # noqa: E402


def step(name, status, conclusion=None, took=None):
    return (name, status, conclusion, took)


class Text(unittest.TestCase):
    def test_a_line_is_cut_at_the_edge_with_its_colours_kept(self):
        line = h.CYAN + "abcdef" + h.RESET + "ghij"
        cut = h.clip(line, 8)
        self.assertEqual(h.visible(cut), 8)
        self.assertTrue(cut.startswith(h.CYAN))
        self.assertEqual(h.clip("short", 8), "short")

    def test_control_characters_are_taken_out_of_text_from_github(self):
        got = h.clean({"title": "fix\x1b[2J\x07 it", "list": ["a\x00b"], "n": 3})
        self.assertEqual(got, {"title": "fix[2J it", "list": ["ab"], "n": 3})

    def test_steps_are_named_in_plain_words(self):
        self.assertEqual(h.plain("Run subosito/flutter-action@v2"), "Install Flutter")
        self.assertEqual(h.plain("Tests (unit, widget, database, migration)"), "Run every test")
        self.assertEqual(h.plain("Run something else"), "something else")

    def test_a_merge_title_is_shortened_to_its_number_and_subject(self):
        self.assertEqual(h.short("Merge pull request #222: keep the day"), "#222 keep the day")
        self.assertEqual(h.short("fix(tasks): a title"), "fix(tasks): a title")

    def test_steps_for_other_machines_are_recognised(self):
        self.assertTrue(h.other_platform("unzip for Flutter setup (Windows)") or sys.platform == "win32")
        self.assertFalse(h.other_platform("Release build"))


class Feed(unittest.TestCase):
    def setUp(self):
        h.watching.update(tests=0, failures=[], samples=[])

    def test_test_output_gives_counts_and_failures(self):
        now = h.read_feed([
            "00:10 +40: test/unit/a_test.dart: first",
            "00:11 +40 -1: test/unit/a_test.dart: second [E]",
            "00:12 +41 ~1 -1: test/unit/b_test.dart: third",
        ])
        self.assertEqual((now["kind"], now["passed"], now["skipped"], now["failed"]), ("tests", 41, 1, 1))
        self.assertEqual(now["failures"], ["test/unit/a_test.dart: second"])
        self.assertEqual(h.watching["tests"], 41)

    def test_a_download_gives_its_progress(self):
        now = h.read_feed([" 50 2044M   50 1030M    0     0   785k      0  0:44:26  0:22:23  0:22:03  774k"])
        self.assertEqual((now["kind"], now["percent"], now["total"], now["left"]), ("download", 50, "2044M", "0:22:03"))

    def test_other_output_says_nothing(self):
        self.assertIsNone(h.read_feed(["Compiling the app"]))


class Forecast(unittest.TestCase):
    def test_without_past_timings_it_counts_steps(self):
        job = {"started": None, "steps": [step("a", "completed", "success", 5), step("b", "in_progress", None, 1)]}
        left, share = h.forecast(job, {"steps": {}})
        self.assertIsNone(left)
        self.assertEqual(share, 0.5)

    def test_with_past_timings_it_gives_the_time_left(self):
        job = {"started": None, "steps": [step("a", "completed", "success", 5), step("b", "in_progress", None, 10), step("c", "queued")]}
        left, _ = h.forecast(job, {"steps": {"a": [5], "b": [30], "c": [60]}})
        self.assertEqual(left, 80)

    def test_a_step_that_never_ran_here_does_not_hide_the_finish_time(self):
        # "Upload coverage" only runs on Linux: on a Mac it waits its turn, then is skipped.
        job = {"started": None, "steps": [step("a", "in_progress", None, 10), step("Upload coverage", "queued")]}
        left, _ = h.forecast(job, {"steps": {"a": [30]}})
        self.assertEqual(left, 20)

    def test_skipped_steps_do_not_count(self):
        job = {"started": None, "steps": [step("a", "completed", "skipped"), step("b", "in_progress", None, 1)]}
        self.assertEqual(h.forecast(job, {"steps": {}})[1], 0.0)


class History(unittest.TestCase):
    def setUp(self):
        self.old = h.HISTORY_FILE
        self.folder = tempfile.mkdtemp()
        h.HISTORY_FILE = os.path.join(self.folder, "history.json")

    def tearDown(self):
        h.HISTORY_FILE = self.old
        shutil.rmtree(self.folder)

    def job(self, ident, conclusion="success"):
        return {"id": ident, "name": "macos", "conclusion": conclusion, "started": None, "completed": None, "sha": "abc", "title": "t",
                "steps": [step("Tests", "completed", "success", 400), step("Upload coverage", "completed", "skipped", 0)]}

    def test_a_finished_job_is_recorded_once_with_its_timings_and_tests(self):
        h.remember(self.job(1), 1648)
        h.remember(self.job(1), 0)  # another panel seeing the same job
        saved = h.load_history()
        self.assertEqual(len(saved["jobs"]), 1)
        self.assertEqual(saved["tests"], 1648)
        self.assertEqual(saved["steps"], {"Tests": [400]})

    def test_a_failed_job_keeps_the_last_good_test_count(self):
        h.remember(self.job(1), 1648)
        h.remember(self.job(2, "failure"), 300)
        self.assertEqual(h.load_history()["tests"], 1648)

    def test_an_unreadable_history_is_kept_aside_not_overwritten(self):
        with open(h.HISTORY_FILE, "w", encoding="utf-8") as f:
            f.write("{broken")
        self.assertEqual(h.load_history()["jobs"], [])
        self.assertEqual(len([f for f in os.listdir(self.folder) if f.endswith(".unreadable")]), 1)


class Layout(unittest.TestCase):
    def test_three_screens_get_one_panel_each(self):
        places = h.layout([(0, 0, 1600, 900), (-1680, 0, 1680, 1050), (1600, 80, 1180, 820)])
        self.assertEqual([p[0] for p in places], ["mission", "pipeline", "systems"])
        self.assertEqual(places[0][1:5], (-1680, 0, 0, 1050))

    def test_two_screens_share_the_larger_one(self):
        places = h.layout([(0, 0, 1680, 1050), (1680, 0, 1600, 900)])
        self.assertEqual([p[0] for p in places], ["mission", "systems", "pipeline"])
        self.assertEqual(places[0][3], places[1][1])  # side by side, no gap
        self.assertEqual(places[2][1:5], (1680, 0, 3280, 900))

    def test_one_screen_holds_all_three(self):
        places = h.layout([(0, 0, 1680, 1050)])
        self.assertEqual(len(places), 3)
        for _, left, top, right, bottom, _ in places:
            self.assertTrue(0 <= left < right <= 1680 and 0 <= top < bottom <= 1050)


class Panels(unittest.TestCase):
    def test_every_panel_draws_with_sample_data_at_several_sizes(self):
        h.DEMO = True
        h.data.update(job=h.demo_job(), history=h.demo_history(), feed=h.demo_feed(), pipeline=h.demo_pipeline(),
                      branches=h.demo_branches(), systems=h.demo_systems(), facts=h.fetch_facts(), load=h.fetch_load(), link=h.fetch_link())
        real = h.screen
        try:
            for columns, lines in ((210, 56), (130, 40), (76, 30)):
                h.screen = lambda c=columns, r=lines: (c, r)
                for name, paint in h.PANELS.items():
                    drawn = paint(3)
                    self.assertTrue(drawn, name)
                    self.assertTrue(all(isinstance(line, str) for line in drawn), name)
        finally:
            h.screen = real
            h.DEMO = False


if __name__ == "__main__":
    unittest.main()
