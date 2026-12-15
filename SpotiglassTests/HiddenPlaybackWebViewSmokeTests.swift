import SwiftUI
import XCTest

@testable import Spotiglass

@MainActor
private struct LanguageKeyedPlaybackHostView: View {
    @ObservedObject var settingsStore: SpotiglassSettingsStore
    let host: SpotiglassPlaybackHost

    var body: some View {
        SpotiglassPlaybackHostView(host: host)
            .id(settingsStore.settings.appearance.language.rawValue)
    }
}

/// The real SDK page asks for a token as soon as it loads and then signs in to Spotify with it.
/// With a made-up token that was a real sign-in from a unit test, and its "authentication error"
/// could land in the middle of a later check (#731). This provider never answers, so the page
/// waits and never reaches Spotify.
@MainActor
private final class UnansweredPlaybackTokenProvider: PlaybackAccessTokenProviding {
    func playbackAccessToken() async throws -> String {
        try await Task.sleep(for: .seconds(24 * 60 * 60))
        throw CancellationError()
    }

    func refreshedPlaybackAccessToken() async throws -> String {
        try await playbackAccessToken()
    }
}

@MainActor
final class HiddenPlaybackWebViewSmokeTests: XCTestCase {
    override func tearDown() {
        ViewTestHost.tearDownAll()
        super.tearDown()
    }

    func testAppScopedHostRepresentableBuildsWebView() {
        let host = SpotiglassPlaybackHost(
            tokenProvider: UnansweredPlaybackTokenProvider(),
            // The real SDK page, but the player's Web API calls stay on the Mac (#731).
            playerHTTPClient: QueueHTTPClient([])
        )
        let view = SpotiglassPlaybackHostView(host: host)
            .frame(width: 4, height: 4)
        ViewTestHost.host(view, size: CGSize(width: 8, height: 8))
        XCTAssertNotNil(host.commander)
    }

    func testLegacyHostedRepresentableBuildsWebView() {
        let commander = WebPlaybackViewCommander()
        let coordinator = SpotifyPlaybackWebViewCoordinator(
            tokenBridge: PlaybackTokenBridge(provider: UnansweredPlaybackTokenProvider())
        )
        let view = HiddenPlaybackWebView(commander: commander, coordinator: coordinator)
            .frame(width: 4, height: 4)
        ViewTestHost.host(view, size: CGSize(width: 8, height: 8))
        XCTAssertNotNil(commander)
    }

    func testMultipleSceneContainersReuseAndTransferOneWebView() {
        let host = SpotiglassPlaybackHost(
            tokenProvider: UnansweredPlaybackTokenProvider(),
            // The real SDK page, but the player's Web API calls stay on the Mac (#731).
            playerHTTPClient: QueueHTTPClient([])
        )
        let first = SpotiglassPlaybackHostContainer(frame: .zero)
        let second = SpotiglassPlaybackHostContainer(frame: .zero)

        XCTAssertNil(host.webView, "App initialization must not start WebKit before a window mounts")
        host.mount(first)
        let original = host.webView
        XCTAssertNotNil(original)
        host.mount(second)

        XCTAssertEqual(first.subviews.count, 1)
        XCTAssertTrue(second.subviews.isEmpty)

        host.unmount(first)

        XCTAssertTrue(first.subviews.isEmpty)
        XCTAssertEqual(second.subviews.count, 1)
        XCTAssertTrue(second.subviews.first === original)

        host.unmount(second)
        XCTAssertTrue(second.subviews.isEmpty)
    }

    func testPlaybackStateSurvivesLanguageKeyedSceneReplacement() throws {
        let host = SpotiglassPlaybackHost(
            tokenProvider: UnansweredPlaybackTokenProvider(),
            // The real SDK page, but the player's Web API calls stay on the Mac (#731).
            playerHTTPClient: QueueHTTPClient([])
        )
        let playbackViewModel = host.playbackViewModel
        playbackViewModel.handle(.ready(deviceID: "device-1"))
        playbackViewModel.handle(
            .stateChanged(
                PlaybackNowPlaying(
                    name: "Track",
                    artists: ["Artist"],
                    albumName: nil,
                    albumID: nil,
                    albumArtURL: nil,
                    durationMilliseconds: 180_000,
                    positionMilliseconds: 12_000,
                    uri: "spotify:track:1"
                ),
                isPaused: false,
                nextTracks: []
            ))
        let initialState = playbackViewModel.connectionState

        let settingsStore = try ViewTestHost.makeSettingsStore()
        let view = LanguageKeyedPlaybackHostView(settingsStore: settingsStore, host: host)
        ViewTestHost.host(view, size: CGSize(width: 8, height: 8))

        try settingsStore.mutate { $0.appearance.language = .german }
        AppKitTestSupport.settle()

        XCTAssertTrue(host.playbackViewModel === playbackViewModel)
        XCTAssertEqual(playbackViewModel.connectionState, initialState)
    }
}
