import Foundation
import XCTest

/// Unit tests never talk to Spotify (#731). A test that built a real player or API client with a
/// made-up token used to send requests to api.spotify.com and get 401s back, so what it saw
/// depended on whether the answer arrived in time and on the runner having network at all.
///
/// The test bundle's principal class (`INFOPLIST_KEY_NSPrincipalClass`) installs this guard before
/// the first test runs. Every request to a Spotify host through `URLSession.shared`, which is what
/// `SpotifyAPIClient`, `SpotifyPlaybackAPI` and `SpotifyTokenClient` use unless a test hands them
/// an `HTTPClient`, fails at once without leaving the Mac, and the test that was running when it
/// was sent fails with the request's address. Use the stand-ins instead:
/// `SpotiglassPlaybackHost.standIn()` and a `MockBrowsingAPI` or a `QueueHTTPClient`.
///
/// LRCLIB, the free lyrics service, is stopped the same way (#747): `LrcLibClient` uses the shared
/// session too, and a test loop ran into its rate limit. Give a test's lyrics model its own
/// `fetchLyrics`, or an `LrcLibClient` with a stubbed session.
@objc(SpotiglassTestsPrincipal)
final class SpotiglassTestsPrincipal: NSObject {
    override init() {
        super.init()
        SpotifyNetworkGuard.install()
        XCTestObservationCenter.shared.addTestObserver(TestLeftoversObserver.shared)
    }
}

enum SpotifyNetworkGuard {
    private static let installOnce: Void = {
        URLProtocol.registerClass(SpotifyNetworkGuardURLProtocol.self)
        XCTestObservationCenter.shared.addTestObserver(SpotifyNetworkGuardObserver.shared)
    }()

    static func install() {
        _ = installOnce
    }

    static func isSpotify(_ url: URL?) -> Bool {
        isHost(url, "spotify.com")
    }

    /// The outside service a request would reach, if it's one the tests must never reach.
    static func stoppedService(for url: URL?) -> String? {
        if isSpotify(url) { return "Spotify" }
        if isHost(url, "lrclib.net") { return "LRCLIB" }
        return nil
    }

    private static func isHost(_ url: URL?, _ domain: String) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return host == domain || host.hasSuffix(".\(domain)")
    }
}

/// Stops the request and reports it; nothing reaches the network.
final class SpotifyNetworkGuardURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        SpotifyNetworkGuard.stoppedService(for: request.url) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        SpotifyNetworkGuardObserver.shared.report("\(method) \(request.url?.absoluteString ?? "?")")
        // Not an offline error: the player retries those, and the retries would fail later tests.
        client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
    }

    override func stopLoading() {}
}

/// Fails the running test for each request the guard stopped. A request sent while no test runs
/// (it was still in flight when its test ended) fails the next test, naming that it came late.
/// One after the run's last test has no next test, and XCTest can't fail the run by then:
/// xcodebuild's result counts only test cases. An exit after the last test is taken as a
/// crash and the run is relaunched; an issue recorded on the still-running suite marks that
/// suite failed but the result stays "Passed". So that one is written to the test output as a
/// line starting with ``lateAfterLastTestMarker``, and `make test` and CI fail the run on it
/// (scripts/fail-on-late-test-requests.sh, #912).
final class SpotifyNetworkGuardObserver: NSObject, XCTestObservation {
    static let shared = SpotifyNetworkGuardObserver()

    /// Must match the marker in scripts/fail-on-late-test-requests.sh.
    static let lateAfterLastTestMarker = "error: Late test request after the last test:"

    private let lock = NSLock()
    private var running: XCTestCase?
    private var late: [String] = []
    private var bundleFinished = false
    private let writeOutput: (String) -> Void

    init(writeOutput: @escaping (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }) {
        self.writeOutput = writeOutput
        super.init()
    }

    private var capture: ((String) -> Void)?

    /// The guard's own tests see a stopped request here instead of failing themselves.
    func capturingReports(_ handler: ((String) -> Void)?) {
        lock.withLock { capture = handler }
    }

    func report(_ request: String) {
        let (testCase, handler, afterLastTest) = lock.withLock {
            () -> (XCTestCase?, ((String) -> Void)?, Bool) in
            let afterLastTest = capture == nil && running == nil && bundleFinished
            if capture == nil, running == nil, !bundleFinished { late.append(request) }
            return (running, capture, afterLastTest)
        }
        if let handler {
            handler(request)
            return
        }
        if afterLastTest {
            writeAfterLastTest([request])
            return
        }
        testCase?.record(Self.issue(for: request, late: false))
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        let pending = lock.withLock { () -> [String] in
            running = testCase
            defer { late.removeAll() }
            return late
        }
        for request in pending {
            testCase.record(Self.issue(for: request, late: true))
        }
    }

    /// Also covers a request that arrives after this, while the process is still shutting down.
    func testBundleDidFinish(_ testBundle: Bundle) {
        let pending = lock.withLock { () -> [String] in
            bundleFinished = true
            defer { late.removeAll() }
            return late
        }
        writeAfterLastTest(pending)
    }

    private func writeAfterLastTest(_ requests: [String]) {
        for request in requests {
            let issue = Self.issue(for: request, late: true, afterLastTest: true)
            writeOutput("\(Self.lateAfterLastTestMarker) \(issue.compactDescription)\n")
        }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.withLock {
            if running === testCase { running = nil }
        }
    }

    private static func issue(for request: String, late: Bool, afterLastTest: Bool = false) -> XCTIssue {
        let when =
            afterLastTest
            ? " (sent after the run's last test had ended)"
            : late ? " (sent after an earlier test had ended)" : ""
        let url = request.split(separator: " ").last.flatMap { URL(string: String($0)) }
        let service = SpotifyNetworkGuard.stoppedService(for: url) ?? "Spotify"
        let instead =
            service == "LRCLIB"
            ? "Give the lyrics model its own fetchLyrics, or an LrcLibClient with a stubbed session (#747)."
            : "Use SpotiglassPlaybackHost.standIn() and a MockBrowsingAPI or QueueHTTPClient (#731)."
        return XCTIssue(
            type: .assertionFailure,
            compactDescription: "A test sent a real request to \(service)\(when): \(request). \(instead)"
        )
    }
}
