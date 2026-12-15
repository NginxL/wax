"""
Tests for the verdicts of scripts/latency_gate.py, which scripts/latency-test.sh and the CI job
"Interaction latency (Release)" run on the app's latency report (#656).

The times are real: the CI runner's run of the job on PR #684, my Mac mini's run of the same probe,
and the play/pause times my work Mac logged before #645 was fixed.

Run from the repository root:  python3 -m unittest discover -s scripts/tests
"""
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import latency_gate  # noqa: E402


def m(id, times, timed_out=0):
    return {"id": id, "title": id, "milliseconds": times, "timedOut": timed_out}


def report(*measurements):
    return {"appVersion": "0.8.67", "configuration": "Release", "frameMilliseconds": 16.7,
            "setupFailure": None, "measurements": list(measurements)}


BASELINE = {
    "known": {
        "palette.open": {"issue": 671, "measuredMs": 88},
        "playback.next": {"issue": 687, "measuredMs": None},
    },
    "ci": {"playback.toggle.key": 83, "palette.open": 291, "queue.toggle": 279, "playback.next": None},
}

# The CI runner's times on PR #684.
CI_TOGGLE = m("playback.toggle.key", [104, 72, 90, 60, 64, 75, 72, 75])
CI_PALETTE = m("palette.open", [376, 240, 203, 220, 183, 179, 196, 178])
CI_QUEUE = m("queue.toggle", [513, 166, 358, 269, 289, 213, 321, 172])


def verdict(mode, *measurements):
    _, failed, fixed = latency_gate.judge(report(*measurements), BASELINE, mode)
    return failed, fixed


class CIGateTests(unittest.TestCase):
    def test_the_ci_runners_own_times_pass(self):
        self.assertEqual(verdict("ci", CI_TOGGLE, CI_PALETTE, CI_QUEUE), ([], []))

    def test_play_pause_as_slow_as_before_645_fails(self):
        # 50-610 ms per press on a Mac; on the runner, 2-4 times that.
        failed, _ = verdict("ci", m("playback.toggle.key", [180, 1830, 420, 290, 210, 260, 690]))
        self.assertEqual(len(failed), 1)
        self.assertIn("median over twice", failed[0])

    def test_one_press_that_never_shows_is_forgiven_but_not_two(self):
        self.assertEqual(verdict("ci", m("playback.toggle.key", [72, 90, 60, 64, 75, 72, 75], 1))[0], [])
        failed, _ = verdict("ci", m("playback.toggle.key", [72, 90, 60, 64, 75, 72], 2))
        self.assertIn("2 of 8 tries never showed", failed[0])

    def test_showing_once_in_eight_fails(self):
        failed, _ = verdict("ci", m("playback.toggle.key", [70], 7))
        self.assertIn("7 of 8 tries never showed", failed[0])

    def test_a_few_multi_second_tries_fail_even_with_a_fast_median(self):
        failed, _ = verdict("ci", m("palette.open", [190, 200, 210, 220, 230, 2500, 2600, 2700]))
        self.assertIn("checked time over four times", failed[0])

    def test_an_interaction_without_a_ci_time_fails_until_it_has_one(self):
        failed, _ = verdict("ci", m("settings.open", [300] * 8))
        self.assertIn("not in the ci list yet", failed[0])

    def test_one_that_never_showed_on_the_runner_is_only_reported(self):
        self.assertEqual(verdict("ci", m("playback.next", [], 8)), ([], []))

    def test_once_it_shows_on_the_runner_the_gate_asks_for_its_time(self):
        failed, fixed = verdict("ci", m("playback.next", [40, 42, 41, 39, 40, 43, 41, 40]))
        self.assertEqual(failed, [])
        self.assertEqual(fixed, ["playback.next (shows here now: set its ci time to 40)"])


class MacGateTests(unittest.TestCase):
    def test_an_unlisted_interaction_over_50_ms_fails(self):
        failed, _ = verdict("mac", m("queue.toggle", [87, 90, 100, 85, 88, 86, 87, 89]))
        self.assertEqual(failed, ["queue.toggle"])

    def test_a_listed_one_passes_until_it_doubles_or_stops_showing(self):
        self.assertEqual(verdict("mac", m("palette.open", [96, 99, 95, 97, 94, 96, 98, 99]))[0], [])
        self.assertEqual(len(verdict("mac", m("palette.open", [190, 200, 180, 185, 190, 195, 200, 210]))[0]), 1)
        self.assertEqual(len(verdict("mac", m("palette.open", [], 8))[0]), 1)

    def test_play_pause_is_held_to_50_ms_once_off_the_list(self):
        # My Mac mini's run: within 50 ms, one try at 50.
        self.assertEqual(verdict("mac", m("playback.toggle.key", [43, 38, 42, 40, 50, 40, 43, 41])), ([], []))
        # The same at 75 ms fails; while it was listed at 40 ms it would have passed up to 80.
        self.assertEqual(verdict("mac", m("playback.toggle.key", [75, 74, 76, 75, 73, 77, 75, 74]))[0],
                         ["playback.toggle.key"])

    def test_a_listed_one_well_under_50_ms_is_called_fixed(self):
        failed, fixed = verdict("mac", m("palette.open", [30, 31, 29, 32, 30, 31, 30, 33]))
        self.assertEqual((failed, fixed), ([], ["palette.open (#671)"]))

    def test_the_median_matches_the_apps_report_for_an_even_count(self):
        self.assertEqual(latency_gate.median([10, 40, 20, 30]), 25)

    def test_a_broken_setup_fails(self):
        r = report()
        r["setupFailure"] = "the library never loaded"
        lines, failed, _ = latency_gate.judge(r, BASELINE, "mac")
        self.assertTrue(failed)
        self.assertIn("setup failed: the library never loaded", lines)



class KeyWindowTests(unittest.TestCase):
    """The full run on #1185 (a PR that only changed sidebar tile shapes): the scrubber and three
    Settings clicks never showed in 8 of 8 tries, each with "key window none", because a test run's
    window on the same Mac had taken the keyboard. That is a setup failure, not a slow app (#1195)."""

    LOST = ("the app had no key window in 8 tries: another app kept the keyboard (key window none, "
            "window 1320×860, page library, app active false, focus none)")

    def test_tries_without_a_key_window_fail_as_setup_not_as_slow(self):
        for mode in ("mac", "ci"):
            scrub = dict(m("player.scrub", []), setupProblem=self.LOST)
            lines, failed, _ = latency_gate.judge(report(m("queue.toggle", [30] * 8), scrub), BASELINE, mode)
            self.assertEqual(failed, [f"player.scrub (setup failed: {self.LOST})"], mode)
            row = next(line for line in lines if "player.scrub" in line and not line.startswith("1 "))
            self.assertTrue(row.startswith("SETUP player.scrub"), row)
            self.assertNotIn("SLOW", "\n".join(lines))
            self.assertNotIn("never showed", "\n".join(lines))
            self.assertIn("another app on the same desktop took the keyboard", "\n".join(lines))

    def test_a_step_with_a_follow_up_fails_as_setup_on_both_lines(self):
        # lyrics.toggle's frames line is null in the real ci list: an empty one there used to raise.
        with open(os.path.join(os.path.dirname(__file__), "..", "latency-baseline.json")) as file:
            real = json.load(file)
        toggle = dict(m("lyrics.toggle", []), setupProblem=self.LOST)
        frames = dict(m("lyrics.toggle.frames", []), budgetMilliseconds=16.7, setupProblem=self.LOST)
        for mode in ("mac", "ci"):
            lines, failed, fixed = latency_gate.judge(report(toggle, frames), real, mode)
            self.assertEqual(
                failed,
                [f"lyrics.toggle (setup failed: {self.LOST})", f"lyrics.toggle.frames (setup failed: {self.LOST})"],
                mode,
            )
            self.assertEqual(fixed, [], mode)
            self.assertNotIn("SLOW", "\n".join(lines))

    def test_redone_tries_are_judged_on_the_tries_that_had_the_keyboard(self):
        toggle = dict(CI_TOGGLE, triesRedone=3)
        lines, failed, _ = latency_gate.judge(report(toggle), BASELINE, "ci")
        self.assertEqual(failed, [])
        self.assertIn("3 tries redone: the app had lost its key window", "\n".join(lines))


class LongListTests(unittest.TestCase):
    """CI holds the long-list interactions of LongListScrollCostTests through the probe's `list.*`
    steps (#749), checked here against the real baseline file. The slow times are #683's "before"
    on my Mac mini, in an optimized build of the test."""

    with open(os.path.join(os.path.dirname(__file__), "..", "latency-baseline.json")) as file:
        REAL = json.load(file)
    LONG_LIST = ["list.scroll", "list.flick", "list.firstClick", "list.click", "list.shiftClick",
                 "list.shiftDown", "list.down", "list.clickAfterRange", "list.selectAll", "menu.song"]

    def judge(self, mode, *measurements):
        return latency_gate.judge(report(*measurements), self.REAL, mode)[1]

    def test_every_long_list_interaction_has_a_time_on_the_runner(self):
        for id in self.LONG_LIST:
            self.assertIsInstance(self.REAL["ci"].get(id), (int, float), id)

    def test_a_click_as_slow_as_before_683_fails_on_the_runner(self):
        # Clicking another song went from 48.2 to 21.5 ms with #683; the same step back, on the
        # runner's own time.
        slow = self.REAL["ci"]["list.click"] * 48.2 / 21.5
        failed = self.judge("ci", m("list.click", [slow] * 8))
        self.assertEqual(len(failed), 1)
        self.assertIn("median over twice", failed[0])

    def test_a_click_over_50_ms_fails_on_a_mac(self):
        # 55.3 ms: the test's click on one song after a range, before #683.
        self.assertEqual(self.judge("mac", m("list.click", [55.3] * 8)), ["list.click"])

    def test_a_click_after_a_range_twice_as_slow_as_listed_fails_on_a_mac(self):
        # Listed with #837 at 49 ms; at twice that it's a new slowdown, not #837.
        failed = self.judge("mac", m("list.clickAfterRange", [150] * 8))
        self.assertEqual(failed, ["list.clickAfterRange (listed at 49 ms for #837)"])

    def test_select_all_as_slow_as_694_found_it_fails(self):
        # ⌘A took 7.7 s: it never shows within the probe's 3 s.
        failed = self.judge("mac", m("list.selectAll", [], 8))
        self.assertEqual(failed, ["list.selectAll (listed at 93 ms for #694)"])



class FadeFrameTests(unittest.TestCase):
    """The slowest frame of the lyrics' fade after ⌥⌘L is held to one display refresh, not 50 ms
    (#752), checked here against the real baseline file. The times are my Mac mini's Release runs
    on 2026-12-03 at 60 Hz."""

    with open(os.path.join(os.path.dirname(__file__), "..", "latency-baseline.json")) as file:
        REAL = json.load(file)

    def frames(self, times):
        measurement = m("lyrics.toggle.frames", times)
        measurement["budgetMilliseconds"] = 16.7
        return measurement

    def judge(self, mode, measurement, baseline=None):
        return latency_gate.judge(report(measurement), baseline or self.REAL, mode)[1:]

    # A run at a load average of 8-14 before #933: checked 18.3 ms, over one refresh though far
    # under 50.
    BUSY = [12.5, 12.9, 17.0, 17.4, 17.4, 17.6, 18.3, 29.9]

    def unlisted(self):
        baseline = json.loads(json.dumps(self.REAL))
        baseline["known"].pop("lyrics.toggle.frames", None)
        return baseline

    def test_a_frame_over_one_refresh_fails(self):
        self.assertEqual(self.judge("mac", self.frames(self.BUSY), self.unlisted())[0],
                         ["lyrics.toggle.frames (over its 16.7 ms)"])

    # Counted per display refresh (#937), the fade was over one refresh again: a run on
    # 2026-12-07 at a load average of 5-8, checked 26.1 ms. Since #987 it isn't listed, so a run
    # like that fails again.
    PER_REFRESH = [15.0, 15.3, 15.5, 15.5, 15.6, 16.0, 26.1, 31.0]

    def test_the_fade_per_refresh_from_before_987_fails(self):
        self.assertEqual(self.judge("mac", self.frames(self.PER_REFRESH))[0],
                         ["lyrics.toggle.frames (over its 16.7 ms)"])

    def test_the_fade_since_987_passes(self):
        # A run on 2026-12-08 at a load average of 22, checked 10.9 ms. The slowest try is the
        # first open, where the song's lyrics are laid out for the first time.
        after = [36.1, 5.4, 10.6, 4.3, 10.7, 4.3, 10.9, 6.5]
        self.assertEqual(self.judge("mac", self.frames(after)), ([], []))

    def test_the_fade_since_933_passes(self):
        # A run on 2026-12-07 at a load average of 5: checked 12.8 ms. The slowest try is the
        # first open, where the song's lyrics are laid out for the first time. Those were run loop
        # passes, before #937 counted them per refresh.
        after = [25.5, 7.6, 8.4, 8.0, 12.8, 7.4, 7.7, 7.0]
        self.assertEqual(self.judge("mac", self.frames(after), self.unlisted()), ([], []))

if __name__ == "__main__":
    unittest.main()
