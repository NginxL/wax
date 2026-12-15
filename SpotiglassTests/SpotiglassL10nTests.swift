import XCTest
import os

@testable import Spotiglass

@MainActor
final class SpotiglassL10nTests: XCTestCase {
    override func tearDown() {
        SpotiglassL10n.settingsStore = nil
        super.tearDown()
    }

    func testLocaleUsesSettingsStoreOnMainThread() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("l10n-\(UUID().uuidString).json")
        let store = SpotiglassSettingsStore(fileURL: url)
        try store.mutate { $0.appearance.language = .german }
        SpotiglassL10n.settingsStore = store
        XCTAssertEqual(SpotiglassL10n.locale.identifier, "de")
    }

    func testLocaleFallsBackToEnglishOffMainThread() {
        SpotiglassL10n.settingsStore = nil
        let locale = onBackgroundThread { SpotiglassL10n.locale }
        XCTAssertEqual(locale.identifier, "en")
    }

    /// Each lookup used to ask every loaded bundle and framework for the language's folder
    /// again; a track row looks up several strings, so an 800-song list spent most of its
    /// layout there (#442). The folders are found once per language.
    func testTheLanguageBundlesAreFoundOncePerLanguage() {
        let german = Locale(identifier: "de")
        let english = Locale(identifier: "en")
        _ = SpotiglassL10n.string("browser.home", locale: german)
        _ = SpotiglassL10n.string("browser.home", locale: english)
        let searches = SpotiglassL10n.localizationBundleSearches.withLock { $0 }

        for _ in 0..<500 {
            _ = SpotiglassL10n.string("browser.track.play", locale: german)
            _ = SpotiglassL10n.string("playback.pause", locale: english)
        }

        XCTAssertEqual(SpotiglassL10n.localizationBundleSearches.withLock { $0 }, searches)
        XCTAssertNotEqual(
            SpotiglassL10n.string("browser.home", locale: german),
            SpotiglassL10n.string("browser.home", locale: english),
            "each language still gets its own strings")
    }

    /// The first menu lookup used to open the language folders of hundreds of
    /// frameworks before the first window appeared (#1188). Check the actual
    /// search result and every key, including runtime keys and plural entries.
    func testLaunchLookupUsesOnlyTheAppCatalogInEveryLanguage() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Spotiglass/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any]
        let strings = try XCTUnwrap(json?["strings"] as? [String: Any])
        XCTAssertFalse(strings.isEmpty)
        let app = Bundle(for: SpotiglassSettingsStore.self)
        for language in AppLanguage.allCases {
            let locale = Locale(identifier: language.rawValue)
            let url = try XCTUnwrap(app.url(forResource: language.rawValue, withExtension: "lproj"))
            let expected = try XCTUnwrap(Bundle(url: url))
            XCTAssertEqual(SpotiglassL10n.localizationBundles(for: locale).map(\.bundleURL), [expected.bundleURL])
            for key in strings.keys {
                let value = expected.localizedString(forKey: key, value: "__missing__", table: nil)
                XCTAssertNotEqual(value, "__missing__", "\(language.rawValue): \(key)")
                XCTAssertEqual(SpotiglassL10n.string(key, locale: locale), value, "\(language.rawValue): \(key)")
            }
        }
    }

    func testStringAndFormatResolveKeys() {
        SpotiglassL10n.settingsStore = nil
        let home = SpotiglassL10n.string("browser.home")
        XCTAssertFalse(home.isEmpty)
        let formatted = SpotiglassL10n.format("settings.account.validUntil", "12:00 PM")
        XCTAssertFalse(formatted.isEmpty)
    }

    /// The catalog's first plural entries. This asserts the whole chain works,
    /// not just the JSON: Xcode has to compile the variations into a stringsdict
    /// and the bundle lookup plus String(format:) has to pick the right case
    /// (#156, #151).
    func testPluralKeysResolveThroughTheBundle() {
        SpotiglassL10n.settingsStore = nil

        let one = SpotiglassL10n.format("browser.trackCount", Int64(1))
        let many = SpotiglassL10n.format("browser.trackCount", Int64(4))
        XCTAssertEqual(one, "1 track")
        XCTAssertEqual(many, "4 tracks")

        // Zero takes the plural form, which the old count == 1 branch also did
        // but only by accident.
        XCTAssertEqual(SpotiglassL10n.format("browser.trackCount", Int64(0)), "0 tracks")

        XCTAssertEqual(
            SpotiglassL10n.format("queue.subtitle.upNext", Int64(1)),
            "1 track up next"
        )
        XCTAssertEqual(
            SpotiglassL10n.format("queue.subtitle.upNext", Int64(3)),
            "3 tracks up next"
        )

        // The alert that used to render "canciónes" in Spanish.
        XCTAssertEqual(
            SpotiglassL10n.format("playlist.detail.newPlaylist.withTracks", Int64(1)),
            "Create a new playlist with 1 track added."
        )
        XCTAssertEqual(
            SpotiglassL10n.format("playlist.detail.newPlaylist.withTracks", Int64(2)),
            "Create a new playlist with 2 tracks added."
        )

        // No key resolves to itself, which is what the bundle returns on a miss.
        for key in ["browser.trackCount", "queue.subtitle.upNext", "playlist.detail.newPlaylist.empty"] {
            XCTAssertNotEqual(SpotiglassL10n.string(key), key, "\(key) did not resolve")
        }
    }

    /// A 2,000-song playlist read "2000 tracks" in the sidebar and "(it has 2000)" in the
    /// Add to Queue line: counts were formatted without the app language, so digits never
    /// grouped (#1124). Spanish writes four-digit numbers without a separator, as its locale
    /// does, and groups from five digits on.
    func testCountsOfAThousandOrMoreGroupDigitsTheAppLanguagesWay() throws {
        let cases: [(language: AppLanguage, sidebar: String, under: String, queueLine: String, playlists: String)] = [
            (
                .english, "2,000 tracks", "999 tracks",
                "Added the first 500 songs of “Mix” to the queue (it has 2,000).",
                "Loaded 12,000 playlists"
            ),
            (
                .german, "2.000 Titel", "999 Titel",
                "Die ersten 500 Titel aus „Mix“ zur Warteschlange hinzugefügt (insgesamt 2.000).",
                "12.000 Playlists geladen"
            ),
            (
                .spanish, "2000 canciones", "999 canciones",
                "Se añadieron a la cola las primeras 500 canciones de «Mix» (tiene 2000).",
                "Se cargaron 12.000 listas"
            ),
        ]
        let playlist = PlaylistRowViewModel(
            MusicPlaylistSummary(
                id: "p.1", name: "Mix", ownerID: "me", ownerName: "Me",
                imageURL: nil, trackCount: 2000, snapshotID: "s1"
            ))
        for testCase in cases {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("l10n-\(UUID().uuidString).json")
            let store = SpotiglassSettingsStore(fileURL: url)
            try store.mutate { $0.appearance.language = testCase.language }
            SpotiglassL10n.settingsStore = store
            let locale = Locale(identifier: testCase.language.rawValue)

            // The sidebar row's track count, as the row renders it and through both overloads.
            XCTAssertEqual(playlist.localizedTrackCountText(locale: locale), testCase.sidebar)
            XCTAssertEqual(SpotiglassL10n.format("browser.trackCount", Int64(2000)), testCase.sidebar)
            // Counts under a thousand read as before.
            XCTAssertEqual(SpotiglassL10n.format("browser.trackCount", Int64(999)), testCase.under)

            // The Add to Queue line for a 2,000-song playlist.
            XCTAssertEqual(
                SpotiglassL10n.format("browser.collection.queue.firstOnly", Int64(500), "Mix", Int64(2000)),
                testCase.queueLine)
            XCTAssertEqual(SpotiglassL10n.format("palette.prefetch.loadedAll", Int64(12000)), testCase.playlists)
        }
    }

    /// Runs `body` on a thread of its own and waits for it. `DispatchQueue.global().sync` would
    /// run it inline on the main thread, where the old main-thread-only lookup already worked.
    private func onBackgroundThread<T: Sendable>(_ body: @escaping @Sendable () -> T) -> T {
        let result = OSAllocatedUnfairLock<(value: T, onMain: Bool)?>(initialState: nil)
        let done = expectation(description: "background lookup")
        Thread.detachNewThread {
            let value = body()
            result.withLock { $0 = (value, Thread.isMainThread) }
            done.fulfill()
        }
        wait(for: [done], timeout: mustHappenTimeout)
        let outcome = result.withLock { $0 }!
        XCTAssertFalse(outcome.onMain)
        return outcome.value
    }

    /// Providers build "You" and "Untitled Playlist" on background tasks. Off the main thread
    /// the language used to fall back to English whatever the user picked (#398).
    func testLocaleFollowsTheStoreOffTheMainThread() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("l10n-\(UUID().uuidString).json")
        let store = SpotiglassSettingsStore(fileURL: url)
        try store.mutate { $0.appearance.language = .german }
        SpotiglassL10n.settingsStore = store

        XCTAssertEqual(onBackgroundThread { SpotiglassL10n.locale }.identifier, "de")
        XCTAssertEqual(
            onBackgroundThread { SpotiglassL10n.string("appleMusic.library.owner") },
            "Du"
        )

        // A language switch reaches background lookups too.
        try store.mutate { $0.appearance.language = .spanish }
        XCTAssertEqual(onBackgroundThread { SpotiglassL10n.locale }.identifier, "es")

        SpotiglassL10n.settingsStore = nil
        XCTAssertEqual(onBackgroundThread { SpotiglassL10n.locale }.identifier, "en")
    }

    /// Naming the service in these sentences kept the German Spotify text as it was
    /// ("Spotify-Mediathek"), and Apple Music reads the way Apple writes it in German.
    func testGermanLibrarySentencesKeepTheSpotifyWording() {
        let german = Locale(identifier: "de")
        XCTAssertEqual(
            SpotiglassL10n.format("browser.empty.noPlaylists", locale: german, "Spotify"),
            "Ihre Spotify-Mediathek enthält noch keine Playlists."
        )
        XCTAssertEqual(
            SpotiglassL10n.format("playlist.detail.newPlaylist.empty", locale: german, "Spotify"),
            "Eine leere Playlist in Ihrer Spotify-Mediathek erstellen."
        )
        XCTAssertEqual(
            SpotiglassL10n.format("browser.empty.noPlaylists", locale: german, "Apple Music"),
            "Ihre Apple Music-Mediathek enthält noch keine Playlists."
        )
        XCTAssertEqual(
            SpotiglassL10n.string("error.playback.appleMusic.subscription.title", locale: german),
            "Apple Music-Abo erforderlich"
        )
    }

    /// The Spanish "Like" menu item read "(1 cancion)" (#398).
    func testSpanishSingleTrackLabelSpellsCancion() {
        let spanish = Locale(identifier: "es")
        XCTAssertEqual(SpotiglassL10n.format("playlist.mutation.trackLabel", locale: spanish, Int64(1)), "1 canción")
        XCTAssertEqual(SpotiglassL10n.format("playlist.mutation.trackLabel", locale: spanish, Int64(2)), "2 canciones")
    }

    /// Settings › Keyboard showed "Space" in English in every language (#398).
    func testSpaceKeyIsNamedInTheAppLanguage() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("l10n-\(UUID().uuidString).json")
        let store = SpotiglassSettingsStore(fileURL: url)
        SpotiglassL10n.settingsStore = store
        let shortcut = try CommandShortcut(keystroke: "space")

        XCTAssertEqual(shortcut.displayChips, ["Space"])
        try store.mutate { $0.appearance.language = .german }
        XCTAssertEqual(shortcut.displayChips, ["Leertaste"])
        try store.mutate { $0.appearance.language = .spanish }
        XCTAssertEqual(shortcut.displayChips, ["Espacio"])
    }

    /// The panel lists at most 20 upcoming tracks. A full list must not claim that only 20
    /// are queued (a 37-song playlist read "20 tracks up next", #400).
    func testQueueCountLineSaysNextWhenTheListIsFull() {
        SpotiglassL10n.settingsStore = nil
        XCTAssertEqual(QueuePanelView.upcomingCountLine(count: 3, limit: 20), "3 tracks up next")
        XCTAssertEqual(QueuePanelView.upcomingCountLine(count: 19, limit: 20), "19 tracks up next")
        XCTAssertEqual(QueuePanelView.upcomingCountLine(count: 20, limit: 20), "Next 20 tracks")
    }
}
