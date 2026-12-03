"""#912: a request to Spotify that comes back after the unit-test run's last test.

XCTest can't fail the run by then, so the test network guard writes the request
as a marked line and scripts/fail-on-late-test-requests.sh, which `make test` and
CI pipe xcodebuild's output through, fails the run on it. These tests feed the
script the lines the guard writes.
"""

import pathlib
import re
import subprocess
import unittest

REPO = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = REPO / "scripts" / "fail-on-late-test-requests.sh"
GUARD = REPO / "SpotiglassTests" / "Support" / "SpotifyNetworkGuard.swift"

LATE = (
    "error: Late test request after the last test: A test sent a real request to Spotify "
    "(sent after the run's last test had ended): GET https://api.spotify.com/v1/me/player. "
    "Use SpotiglassPlaybackHost.standIn() and a MockBrowsingAPI or QueueHTTPClient (#731)."
)
PASSING_RUN = [
    "Test Case '-[SpotiglassTests.ZTests testLast]' passed (0.012 seconds).",
    "Test Suite 'All tests' passed at 2026-12-03 16:40:00.000.",
    "** TEST SUCCEEDED **",
]


def run(lines):
    return subprocess.run(
        [str(SCRIPT)], input="\n".join(lines) + "\n", capture_output=True, text=True, check=False
    )


class LateTestRequestTests(unittest.TestCase):
    def test_the_script_looks_for_the_marker_the_guard_writes(self):
        guard = re.search(r'lateAfterLastTestMarker = "([^"]+)"', GUARD.read_text())
        script = re.search(r"^marker='([^']+)'", SCRIPT.read_text(), re.MULTILINE)
        self.assertIsNotNone(guard)
        self.assertIsNotNone(script)
        self.assertEqual(guard.group(1), script.group(1))
        self.assertTrue(LATE.startswith(guard.group(1)))

    def test_a_request_after_the_last_test_fails_the_run_and_names_it(self):
        result = run(PASSING_RUN[:2] + [LATE] + PASSING_RUN[2:])
        self.assertEqual(result.returncode, 1)
        self.assertIn("GET https://api.spotify.com/v1/me/player", result.stderr)
        self.assertIn("came back after the run's last test", result.stderr)

    def test_the_same_request_echoed_twice_is_named_once(self):
        result = run([LATE, LATE])
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr.count("GET https://api.spotify.com/v1/me/player"), 1)

    def test_a_run_without_one_is_unchanged(self):
        result = run(PASSING_RUN)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "\n".join(PASSING_RUN) + "\n")
        self.assertEqual(result.stderr, "")

    def test_a_line_that_only_quotes_the_marker_does_not_fail(self):
        result = run(["Test Case 'x' passed. note: " + LATE])
        self.assertEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
