#!/usr/bin/env bash
# Passes the unit-test run's output through unchanged and fails when the test
# network guard reported a request to Spotify or LRCLIB that came back after the
# run's last test had ended (#912).
#
# The guard fails the test that sent a real request, and a request still in
# flight when its test ends fails the next test. After the last test there is no
# next test, and XCTest can't fail the run any more: xcodebuild relaunches a
# runner that exits and keeps a "Passed" result when a suite records an issue.
# So the guard writes such a request as one line starting with the marker below
# (SpotifyNetworkGuardObserver.lateAfterLastTestMarker), and this check turns it
# into a failed `make test` and CI unit-test job.
#
# Usage: set -o pipefail; xcodebuild ... test 2>&1 | scripts/fail-on-late-test-requests.sh
set -euo pipefail

marker='error: Late test request after the last test:'

awk -v marker="$marker" '
  { print; fflush() }
  index($0, marker) == 1 && !(seen[$0]++) { late[++n] = $0 }
  END {
    if (n == 0) exit 0
    print "" > "/dev/stderr"
    print "error: Failing the test run: a test left a request in flight that came back after the run'"'"'s last test:" > "/dev/stderr"
    for (i = 1; i <= n; i++) print "  " substr(late[i], length(marker) + 2) > "/dev/stderr"
    exit 1
  }
'
