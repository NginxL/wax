import XCTest

@testable import Spotiglass

/// #731: view tests built a real API client with a made-up token and sent requests to
/// api.spotify.com. The guard stops such a request before it leaves the Mac and fails the test
/// that sent it, so a new test can't quietly depend on the network again.
final class SpotifyNetworkGuardTests: XCTestCase {
    override func tearDown() {
        SpotifyNetworkGuardObserver.shared.capturingReports(nil)
        super.tearDown()
    }

    /// The client the view tests used to build: the shared URLSession and a made-up token.
    func testARealRequestToSpotifyIsStoppedBeforeItLeavesTheMac() async {
        let stopped = StoppedRequests()
        SpotifyNetworkGuardObserver.shared.capturingReports { request in stopped.append(request) }
        let client = SpotifyAPIClient(tokenProvider: StaticSpotifyAccessTokenProvider(token: "made-up"))
        do {
            _ = try await client.currentUserProfile()
            XCTFail("the request got an answer, so it reached Spotify")
        } catch let error as SpotifyAPIError {
            XCTAssertNotEqual(error, .unauthorized, "Spotify answered the made-up token with a 401")
        } catch {}
        XCTAssertEqual(stopped.all, ["GET https://api.spotify.com/v1/me"])
    }

    func testAStoppedRequestFailsTheRunningTest() {
        XCTExpectFailure("the guard fails the test that reached Spotify") { issue in
            issue.compactDescription.contains(
                "A test sent a real request to Spotify: GET https://api.spotify.com/v1/me")
        }
        SpotifyNetworkGuardObserver.shared.report("GET https://api.spotify.com/v1/me")
    }

    func testOnlySpotifyHostsAreStopped() {
        XCTAssertTrue(SpotifyNetworkGuard.isSpotify(URL(string: "https://api.spotify.com/v1/me")))
        XCTAssertTrue(SpotifyNetworkGuard.isSpotify(URL(string: "https://accounts.spotify.com/api/token")))
        XCTAssertFalse(SpotifyNetworkGuard.isSpotify(URL(string: "https://lrclib.net/api/get")))
        XCTAssertFalse(SpotifyNetworkGuard.isSpotify(URL(string: "https://notspotify.com/")))
    }

    /// #747: the view tests' lyrics prefetch went to the real LRCLIB and a test loop ran into its
    /// rate limit. The app's own client, on the shared session, is stopped the same way.
    func testARealRequestToLRCLIBIsStoppedBeforeItLeavesTheMac() async {
        let stopped = StoppedRequests()
        SpotifyNetworkGuardObserver.shared.capturingReports { request in stopped.append(request) }
        let track = PlaybackNowPlaying(
            name: "Title", artists: ["Artist"], albumName: "Album", albumID: nil, albumArtURL: nil,
            durationMilliseconds: 180_000, positionMilliseconds: 0, uri: "spotify:track:guard")
        do {
            _ = try await LrcLibClient().fetchLyrics(for: track)
            XCTFail("the request got an answer, so it reached LRCLIB")
        } catch {
            XCTAssertFalse(error is LrcLibClient.Failure, "LRCLIB answered: \(error)")
        }
        XCTAssertFalse(stopped.all.isEmpty)
        XCTAssertTrue(stopped.all.allSatisfy { $0.hasPrefix("GET https://lrclib.net/api/") }, "\(stopped.all)")
    }

    func testAStoppedLRCLIBRequestNamesLRCLIBAndItsStandIn() {
        XCTExpectFailure("the guard fails the test that reached LRCLIB") { issue in
            issue.compactDescription.contains("A test sent a real request to LRCLIB: GET https://lrclib.net/api/get")
                && issue.compactDescription.contains("fetchLyrics")
        }
        SpotifyNetworkGuardObserver.shared.report("GET https://lrclib.net/api/get?track_name=Title")
    }

    /// #912: a request that came back after the run's last test had no next test to fail and was
    /// only printed as a warning, so the run stayed green. It's now written as a marked line that
    /// scripts/fail-on-late-test-requests.sh fails `make test` and CI on, naming the request.
    func testARequestThatComesBackAfterTheLastTestIsWrittenForTheRunToFail() {
        let output = StoppedRequests()
        let observer = SpotifyNetworkGuardObserver(writeOutput: { output.append($0) })
        observer.report("GET https://api.spotify.com/v1/me/player")
        XCTAssertTrue(output.all.isEmpty, "a late request waits for the next test while the run goes on")

        observer.testBundleDidFinish(Bundle(for: Self.self))
        observer.report("PUT https://api.spotify.com/v1/me/player/play")

        let marker = SpotifyNetworkGuardObserver.lateAfterLastTestMarker
        XCTAssertEqual(
            output.all,
            [
                "\(marker) A test sent a real request to Spotify (sent after the run's last test had ended): "
                    + "GET https://api.spotify.com/v1/me/player. "
                    + "Use SpotiglassPlaybackHost.standIn() and a MockBrowsingAPI or QueueHTTPClient (#731).\n",
                "\(marker) A test sent a real request to Spotify (sent after the run's last test had ended): "
                    + "PUT https://api.spotify.com/v1/me/player/play. "
                    + "Use SpotiglassPlaybackHost.standIn() and a MockBrowsingAPI or QueueHTTPClient (#731).\n",
            ])
    }

    func testARunWithoutALateRequestWritesNothing() {
        let output = StoppedRequests()
        let observer = SpotifyNetworkGuardObserver(writeOutput: { output.append($0) })
        observer.testBundleDidFinish(Bundle(for: Self.self))
        XCTAssertTrue(output.all.isEmpty)
    }

    func testOnlyLRCLIBAndSpotifyHostsAreStopped() {
        XCTAssertEqual(SpotifyNetworkGuard.stoppedService(for: URL(string: "https://lrclib.net/api/get")), "LRCLIB")
        XCTAssertEqual(SpotifyNetworkGuard.stoppedService(for: URL(string: "https://api.spotify.com/v1/me")), "Spotify")
        XCTAssertNil(SpotifyNetworkGuard.stoppedService(for: URL(string: "https://notlrclib.net/")))
        XCTAssertNil(SpotifyNetworkGuard.stoppedService(for: URL(string: "https://lyrics.example/api/get")))
    }
}

private final class StoppedRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [String] = []
    var all: [String] { lock.withLock { requests } }
    func append(_ request: String) { lock.withLock { requests.append(request) } }
}
