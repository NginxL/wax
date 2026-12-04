import AppKit
import SwiftUI
import XCTest

@testable import Spotiglass

/// Scrolling a playlist of a couple of thousand songs stuttered instead of following the
/// trackpad, and clicking in it lagged (#655). Every frame of a scroll, slow or a fast flick,
/// while the covers are still loading, and every click, selection, right-click and start of
/// playback has to show within 50 ms.
///
/// What made it slow is checked on every run: the table guessed most rows at 24 points and kept
/// growing while it scrolled, the first scroll and every click ran the body of all 2,000 rows,
/// a click ran the whole window again, and each row's menu searched the whole playlist. The
/// times themselves are checked in an optimized build (`make test-speed`), where they mean what
/// someone using the app sees; a Debug build only reports them.
@MainActor
final class LongListScrollCostTests: XCTestCase {
    private static let trackCount = 2_000
    private static let coverCount = 64
    nonisolated private static let budget: TimeInterval = 0.050
    /// Times only mean something in an optimized build; a Debug one takes several times as long.
    private static let checksTimes = !_isDebugAssertConfiguration()

    /// The id of song `index`. Its own prefix, so a row a window of this test leaves behind can't
    /// be counted as a row of another test's list (`PlayPauseRenderScopeTests` uses `t1`...).
    private static func songID(_ index: Int) -> String { "long-list-\(index)" }

    private var coverURLs: [URL] = []
    /// Whether a click posted on this machine selects the row it lands on. GitHub's runners hand
    /// posted clicks to the window and its views, but the list's own click doesn't select a row
    /// there (shift-clicks and keys, which the song list handles in its own code, do); CI says so
    /// with `TEST_RUNNER_WAX_POSTED_CLICKS_DONT_SELECT=1`, which xcodebuild hands the tests as
    /// `WAX_POSTED_CLICKS_DONT_SELECT`. Everywhere else a click that didn't select fails (#748).
    private let postedClicksSelectRows = ProcessInfo.processInfo.environment["WAX_POSTED_CLICKS_DONT_SELECT"] != "1"

    override func tearDown() {
        ViewBodyTally.counts = nil
        SpotiglassL10n.settingsStore = nil
        ViewTestHost.tearDownAll()
        // The artwork store keeps a copy of each cover it loaded in the app's own cache.
        for url in coverURLs {
            try? FileManager.default.removeItem(
                at: ArtworkImageStore.cacheFileURL(for: url, diskDirectory: ArtworkImageStore.defaultDiskDirectory))
        }
        super.tearDown()
    }

    // MARK: - Scrolling

    func testScrollingABigPlaylistKeepsEveryFrameUnder50ms() async throws {
        let host = try await hostBigPlaylist()
        let table = host.table

        // The table knows every row's height before it scrolls: guessed at 24 points, a
        // 2,000-song playlist started at half its height and grew under the pointer.
        let rowHeight = table.rect(ofRow: 0).height
        XCTAssertEqual(
            table.rect(ofRow: Self.trackCount - 1).maxY, rowHeight * CGFloat(Self.trackCount), accuracy: rowHeight,
            "the table doesn't know where its last row is before scrolling")

        ViewBodyTally.counts = [:]
        let firstFrame = scrollFrame(host, by: 260)
        let rowsBuiltByFirstFrame = rowBodies()
        XCTAssertLessThan(rowsBuiltByFirstFrame, 50, "the first frame of a scroll built \(rowsBuiltByFirstFrame) rows")

        // The rows on screen have their menus prepared (whether a song is liked) once they stop
        // changing for a moment (#689). The answer for the rows shown so far comes in first.
        await prepareMenusOfTheRowsOnScreen(host)
        let lookupsBefore = host.api.savedTrackStatusesCalls.count
        ViewBodyTally.counts = [:]
        // Flicks through the first 1,000 songs: the whole list in a Debug build on CI comes close
        // to the two minutes a test may take there.
        let flick = scrollToBottom(host, flick: true, stoppingAt: rowHeight * 1_000)
        XCTAssertNil(ViewBodyTally.counts?["TrackListRows"], "scrolling walked all the rows again")
        XCTAssertNil(ViewBodyTally.counts?["PlaylistDetailContent"], "scrolling ran the playlist page again")
        // A scroll with the mouse wheel or the arrow keys: new rows come on screen in turn after turn
        // of the run loop. None of them sends a lookup while the rows keep changing; once they stop,
        // one lookup asks for the rows on screen.
        for _ in 0..<30 {
            _ = scrollFrame(host, by: 40)
            await AppKitTestSupport.settle(passes: 1)
        }
        XCTAssertEqual(
            host.api.savedTrackStatusesCalls.count, lookupsBefore, "a scroll looked up liked songs while it scrolled")
        await prepareMenusOfTheRowsOnScreen(host)
        XCTAssertEqual(
            host.api.savedTrackStatusesCalls.count, lookupsBefore + 1,
            "the end of the scroll didn't look up the rows on screen once")
        XCTAssertLessThan(
            host.api.savedTrackStatusesCalls.last?.count ?? 0, 50, "the lookup asked for rows that are off screen")
        XCTAssertEqual(
            table.rect(ofRow: Self.trackCount - 1).maxY, rowHeight * CGFloat(Self.trackCount), accuracy: rowHeight,
            "the table's height changed while it scrolled")

        // A slow scroll through 300 songs in the middle: all 2,000 at this pace is about 18,000
        // frames, longer than a Debug build on CI may take for one test.
        let slowStart = rowHeight * 800
        await scrollTo(host, y: slowStart)
        let slow = scrollToBottom(host, flick: false, stoppingAt: slowStart + rowHeight * 300)

        // The covers were real pictures that loaded, not placeholders for ones that failed.
        let cover = await ArtworkImageStore.shared.image(for: coverURLs[1])
        XCTAssertNotNil(cover, "the covers didn't load")

        let report = String(
            format: "first frame %.1f ms; flick: %@; slow: %@", firstFrame * 1000, flick.summary, slow.summary)
        XCTContext.runActivity(named: "LongListScroll \(report)") { _ in }
        print("LongListScroll \(report)")
        if Self.checksTimes {
            XCTAssertLessThanOrEqual(firstFrame, Self.budget, report)
            XCTAssertEqual(flick.over, 0, report)
            XCTAssertEqual(slow.over, 0, report)
        }
    }

    /// Apple Music lists a saved song with its artists as one credit text, and its row links each
    /// name once the pointer rests on it (#1060). Such a row costs no more to build than one with
    /// artist IDs: a scroll and a flick through a long Apple Music playlist keep every frame under
    /// 50 ms, build only the rows on screen, and no link until the pointer is on one.
    func testScrollingABigPlaylistOfCreditOnlySongsKeepsEveryFrameUnder50ms() async throws {
        let host = try await hostBigPlaylist(creditOnly: true)
        let rowHeight = host.table.rect(ofRow: 0).height

        ViewBodyTally.counts = [:]
        let firstFrame = scrollFrame(host, by: 260)
        XCTAssertLessThan(rowBodies(), 50, "the first frame of a scroll built \(rowBodies()) rows")
        ViewBodyTally.counts = [:]
        let flick = scrollToBottom(host, flick: true, stoppingAt: rowHeight * 1_000)
        XCTAssertNil(ViewBodyTally.counts?["TrackListRows"], "scrolling walked all the rows again")
        XCTAssertNil(
            ViewBodyTally.counts?["SpotiglassTextLink"],
            "scrolling built \(ViewBodyTally.counts?["SpotiglassTextLink"] ?? 0) artist links nobody pointed at")

        let report = String(format: "first frame %.1f ms; flick: %@", firstFrame * 1000, flick.summary)
        XCTContext.runActivity(named: "LongListScroll credit-only \(report)") { _ in }
        print("LongListScroll credit-only \(report)")
        if Self.checksTimes {
            XCTAssertLessThanOrEqual(firstFrame, Self.budget, report)
            XCTAssertEqual(flick.over, 0, report)
        }
    }

    /// A right-click on every song of a long Apple Music list once its songs were read (#1165):
    /// Go to Artist walks each song's credit against the artists read for it. The songs take
    /// turns between two credits of the same three artists, of which the read names only the
    /// first, so the walk never stops at the most artists the menu lists and no song has the
    /// credit of the one before it: each song is looked at. The menu, built in full, shows
    /// within 50 ms and lists each of the three.
    func testRightClickingEveryReadSongOfALongCreditOnlyListShowsWithin50ms() async throws {
        let host = try await hostBigPlaylist(sharedCredits: ["Artist A, Artist B & Artist C", "Artist A & Artist C"])
        host.api.songLinksHandler = { _ in
            MusicSongLinks(artists: [ArtistTapTarget(id: nil, name: "Artist A")], album: nil)
        }
        let rows = PlaylistBrowsingTestFixtures.playlistTracks(host.browser.detailState)
        await host.browser.readSongLinks(rows.compactMap(\.playableURI))
        XCTAssertNotNil(host.browser.knownSongLinks(for: rows.last?.playableURI), "the songs were never read")
        host.browser.selectedDetailTrackIDs = Set(rows.map(\.id))
        await AppKitTestSupport.settle()

        let table = host.table
        let visible = table.rows(in: table.visibleRect)
        let rowRect = table.rect(ofRow: visible.location + visible.length / 2)
        let point = table.convert(NSPoint(x: rowRect.midX, y: rowRect.midY), to: nil)
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: host.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        var menu: NSMenu?
        let time = timeToShow(host.window) {
            var view = host.window.contentView?.hitTest(point)
            while let current = view, menu == nil {
                menu = current.menu(for: event)
                view = current.superview
            }
            if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
        }
        let goToArtist = try XCTUnwrap(
            menu?.items.first { $0.title == SpotiglassL10n.string("browser.track.openArtist") },
            "the menu has no Go to Artist")
        goToArtist.submenu.map { $0.delegate?.menuNeedsUpdate?($0) }
        XCTAssertEqual(goToArtist.submenu?.items.map(\.title), ["Artist A", "Artist B", "Artist C"])

        let report = String(format: "right-click on %d read songs %.1f ms", rows.count, time * 1000)
        XCTContext.runActivity(named: "LongListMenu \(report)") { _ in }
        print("LongListMenu \(report)")
        if Self.checksTimes {
            XCTAssertLessThanOrEqual(time, Self.budget, report)
        }
    }

    // MARK: - Language

    /// The list keeps the rows whose song and selection didn't change instead of building them
    /// again. A language switch changes neither, so the rows have to follow it by themselves:
    /// each looks its text up while its body runs, which ties it to the app language (#548).
    func testALanguageSwitchRedrawsTheRowsTheListKeeps() async throws {
        let store = try ViewTestHost.makeSettingsStore()
        SpotiglassL10n.settingsStore = store
        try store.mutate { $0.appearance.language = .english }
        let host = try await hostBigPlaylist(language: store)
        let visible = host.table.rows(in: host.table.visibleRect)
        XCTAssertGreaterThan(visible.length, 5)

        ViewBodyTally.counts = [:]
        try store.mutate { $0.appearance.language = .german }
        await AppKitTestSupport.settle()

        XCTAssertNil(
            ViewBodyTally.counts?["TrackListRows"],
            "the list built its rows again, so this didn't test the rows it keeps")
        let stale = (visible.location..<(visible.location + visible.length)).filter {
            ViewBodyTally.counts?["TrackListRow:\(Self.songID($0))"] == nil
        }
        XCTAssertEqual(stale, [], "these rows on screen kept their English text")
    }

    /// The table's selection binding writes the selection again on every pass, often with the songs
    /// already selected. Each of those worked out the menu bar's Add to Queue and Pin items again
    /// over all 2,000 songs (#698): only a write that changes the songs may.
    func testWritingTheSameSelectionDoesNotRefreshTheMenuBarItems() async throws {
        let host = try await hostBigPlaylist()
        // The same binding the song table writes through (`DetailTrackSelectionReader`).
        let binding = ObservedObject(wrappedValue: host.browser.detailTrackSelection).projectedValue.ids
        binding.wrappedValue = [Self.songID(3), Self.songID(4)]
        await AppKitTestSupport.settle()

        ViewBodyTally.counts = [:]
        binding.wrappedValue = [Self.songID(4), Self.songID(3)]
        host.browser.selectedDetailTrackIDs = [Self.songID(3), Self.songID(4)]
        await AppKitTestSupport.settle()
        XCTAssertNil(
            ViewBodyTally.counts?["syncTrackSelectionMenuState"],
            "writing the songs already selected refreshed the menu bar's selection items")

        binding.wrappedValue = [Self.songID(5)]
        await AppKitTestSupport.settle()
        XCTAssertEqual(
            ViewBodyTally.counts?["syncTrackSelectionMenuState"], 1,
            "a new selection didn't refresh the menu bar's selection items exactly once")
    }

    // MARK: - Clicks, selection, menu, playback

    func testClickingSelectingRightClickingAndPlayingShowWithin50ms() async throws {
        let host = try await hostBigPlaylist()
        // Somewhere in the middle, as after a scroll.
        for _ in 0..<200 { _ = scrollFrame(host, by: 260) }
        await AppKitTestSupport.settle()
        let table = host.table
        let visible = table.rows(in: table.visibleRect)
        let middle = visible.location + visible.length / 2
        let browser = host.browser
        var times: [(String, TimeInterval)] = []

        func measure(
            _ name: String, showsInPlayerBar: Bool = false, _ change: () -> Void,
            file: StaticString = #filePath, line: UInt = #line
        ) {
            ViewBodyTally.counts = [:]
            times.append((name, timeToShow(host.window, change)))
            let counts = ViewBodyTally.counts ?? [:]
            // A click is the table's business: the window, the sidebar and the player bar ran
            // again on every one, and the table ran the body of every row.
            let outside =
                [
                    "PlaylistBrowserView", "PlaylistBrowserSidebar", "PlaylistBrowserMainDetailColumn",
                    "PlaylistDetailContent",
                ]
                + (showsInPlayerBar ? [] : ["BrowserTransportBar"])
            for outside in outside {
                XCTAssertNil(counts[outside], "\(name) ran \(outside) again", file: file, line: line)
            }
            XCTAssertLessThan(rowBodies(), 50, "\(name) built \(rowBodies()) rows", file: file, line: line)
            // The rows follow the selection by themselves. Building the list of rows again made the
            // table go through all 2,000 of them, the most of a first click's 55 ms (#689).
            XCTAssertNil(counts["TrackListRows"], "\(name) built the list of rows again", file: file, line: line)
        }

        // Clicks go through the app's event queue the way the mouse's do. In the app the table
        // doesn't have the keyboard before the first click (the sidebar does), so neither does
        // it here; that click selects the row and gives the table the keyboard (#628). It is the
        // one that was slow: about 55 ms against 20 for every later click (#689). The keyboard
        // goes to the sidebar's list, a view SwiftUI's focus follows: taking it away with
        // `makeFirstResponder(nil)` left SwiftUI's focus state saying the song list still had it,
        // and the click then sometimes didn't move it back (#748).
        try await giveSidebarTheKeyboard(host)
        measure("click") { click(host, row: middle) }
        XCTAssertEqual(browser.selectedDetailTrackIDs, [Self.songID(middle)], "the click didn't select its row")
        // The row's selection look follows it; the row itself isn't built again for it (#837).
        XCTAssertNotNil(
            ViewBodyTally.counts?["TrackRowSelectionLook:\(Self.songID(middle)):selected"],
            "the clicked row didn't show it is selected")
        // The keyboard comes with the click itself, so only a machine that hands the window its
        // clicks can tell.
        if postedClicksSelectRows {
            XCTAssertTrue(host.window.firstResponder === table, "the click left the keyboard in the sidebar")
            // And again, once SwiftUI has seen the list lose it and get it back. This click is on
            // the row already selected, which hands the table the keyboard a moment later (#689).
            try await giveSidebarTheKeyboard(host)
            click(host, row: middle)
            await AppKitTestSupport.settle()
            XCTAssertTrue(host.window.firstResponder === table, "the second click left the keyboard in the sidebar")
        }
        measure("click another") { click(host, row: middle + 1) }
        XCTAssertEqual(browser.selectedDetailTrackIDs, [Self.songID(middle + 1)])
        // Shift-click and ⌘A are caught on their way to the window, so they're only checked where
        // posted events reach it (not on GitHub's runners).
        if postedClicksSelectRows {
            // A shift-click 29 songs further down, scrolled to as someone would: the 30 songs from the
            // last one clicked. When the table made this selection, SwiftUI built every row it added,
            // on screen or not (#694).
            let start = middle + 1
            // A song clicked, then the song the range starts from ⌘-clicked: the shift-click keeps
            // the first one, as the table does. The list notes the ⌘-click on its way to the table;
            // the table reads ⌘ from the keyboard, which a test can't press, so where it took the
            // click as a plain one the selection is set as its ⌘-click leaves it.
            let picked = Self.songID(start - 3)
            click(host, row: start - 3)
            XCTAssertEqual(browser.selectedDetailTrackIDs, [picked])
            click(host, row: start, modifiers: .command)
            if browser.selectedDetailTrackIDs != [picked, Self.songID(start)] {
                browser.selectedDetailTrackIDs = [picked, Self.songID(start)]
            }
            await AppKitTestSupport.settle()
            await scrollTo(
                host,
                y: host.scrollView.contentView.bounds.origin.y + table.rect(ofRow: start + 29).minY
                    - table.rect(ofRow: start + 1).minY)
            measure("shift-click 30") { click(host, row: start + 29, modifiers: .shift) }
            XCTAssertEqual(
                browser.selectedDetailTrackIDs, Set((start...(start + 29)).map { Self.songID($0) } + [picked]),
                "shift-click didn't select the songs from the last clicked one, next to the ⌘-clicked one"
            )
            // Another shift-click extends from the same song, not from the end of the range, and
            // swaps only the range.
            click(host, row: start + 27, modifiers: .shift)
            XCTAssertEqual(
                browser.selectedDetailTrackIDs, Set((start...(start + 27)).map { Self.songID($0) } + [picked]))
            // A shift-click upwards, then the arrow keys: they go on from the clicked song, as a
            // plain table's do, not from the bottom of the range (#718).
            // Below the range: a posted click on a song already selected among others doesn't
            // reach the table as a click that selects it alone.
            let bottom = start + 28
            click(host, row: bottom)
            click(host, row: bottom - 7, modifiers: .shift)
            XCTAssertEqual(browser.selectedDetailTrackIDs, Set(((bottom - 7)...bottom).map { Self.songID($0) }))
            measure("shift-down") { press(host, arrow: .down, modifiers: .shift) }
            XCTAssertEqual(
                browser.selectedDetailTrackIDs, Set(((bottom - 6)...bottom).map { Self.songID($0) }),
                "shift-down after a shift-click upwards didn't shrink the range from the top"
            )
            press(host, arrow: .up, modifiers: .shift)
            press(host, arrow: .up, modifiers: .shift)
            XCTAssertEqual(browser.selectedDetailTrackIDs, Set(((bottom - 8)...bottom).map { Self.songID($0) }))
            measure("down") { press(host, arrow: .down) }
            XCTAssertEqual(
                browser.selectedDetailTrackIDs, [Self.songID(bottom - 7)],
                "down after a shift-click upwards didn't go to the song below the clicked one"
            )
            // Down again goes on from there, not from the table's own older state.
            press(host, arrow: .down)
            XCTAssertEqual(browser.selectedDetailTrackIDs, [Self.songID(bottom - 6)])
            // Held down, the key repeats faster than the page hands each selection back: every
            // repeat still goes on from the song the one before moved to.
            press(host, arrow: .down, modifiers: .shift, repeats: 4)
            XCTAssertEqual(
                browser.selectedDetailTrackIDs, Set(((bottom - 6)...(bottom - 2)).map { Self.songID($0) }),
                "a held shift-down went back to the table's arrow keys")
            press(host, arrow: .down, repeats: 4)
            XCTAssertEqual(
                browser.selectedDetailTrackIDs, [Self.songID(bottom + 2)],
                "a held down went back to the table's arrow keys")
            let back = host.scrollView.contentView.bounds.origin.y
            await scrollTo(host, y: back - (table.rect(ofRow: start + 29).minY - table.rect(ofRow: start + 1).minY))
        }
        measure("click one") { click(host, row: middle) }
        XCTAssertEqual(browser.selectedDetailTrackIDs, [Self.songID(middle)])

        // A right-click: the menu the table hands AppKit for the row, built in full.
        let rowRect = table.rect(ofRow: middle)
        let point = table.convert(NSPoint(x: rowRect.midX, y: rowRect.midY), to: nil)
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: host.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        var menu: NSMenu?
        measure("right-click") {
            // The view under the pointer, or the first one around it, that has a menu there.
            var view = host.window.contentView?.hitTest(point)
            while let current = view, menu == nil {
                menu = current.menu(for: event)
                view = current.superview
            }
            if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
        }
        XCTAssertGreaterThan(menu?.items.count ?? 0, 3, "the right-click built no menu")

        // Starting a song in the list: the row and the player bar show it.
        let nowPlaying = PlaybackNowPlaying(
            name: "Song", artists: ["Artist"], albumName: nil, albumID: nil, albumArtURL: nil,
            durationMilliseconds: 180_000, positionMilliseconds: 0, uri: "spotify:track:\(Self.songID(middle))"
        )
        measure("start playback", showsInPlayerBar: true) { host.playback.setConnectionState(.playing(nowPlaying)) }
        measure("pause", showsInPlayerBar: true) { host.playback.setConnectionState(.paused(nowPlaying)) }

        // ⌘A, pressed on the table. When the table selected them itself, SwiftUI built all
        // 2,000 rows and it took seconds (#694).
        if postedClicksSelectRows {
            XCTAssertTrue(host.window.firstResponder === table, "the table lost the keyboard")
            measure("select all") { press(host, "a", modifiers: .command) }
            XCTAssertEqual(browser.selectedDetailTrackIDs.count, Self.trackCount, "⌘A didn't select every song")
        }

        let report =
            times.map { String(format: "%@ %.1f ms", $0.0, $0.1 * 1000) }.joined(separator: ", ")
            + (postedClicksSelectRows
                ? ""
                : " (clicks made by the table, shift-click and ⌘A not checked: posted clicks don't select rows on this machine)")
        XCTContext.runActivity(named: "LongListInteractions \(report)") { _ in }
        print("LongListInteractions \(report)")
        if Self.checksTimes {
            for (name, time) in times {
                XCTAssertLessThanOrEqual(time, Self.budget, "\(name): \(report)")
            }
        }
    }

    /// A shift-click selects the songs from the last song clicked without shift to the clicked
    /// one, up or down, next to songs picked with ⌘-click before, and the song alone when there's
    /// no such song in the list (#694). Checked
    /// here too, without the window: GitHub's runners don't hand posted clicks to it.
    func testAShiftClickSelectsFromTheLastClickedSong() throws {
        let covers = [try XCTUnwrap(URL(string: "https://covers.invalid/cover.jpg"))]
        let tracks = TrackRowViewModel.numberedPlaylistRows((0..<10).map { track($0, covers: covers, id: "t\($0)") })
        let positions = TrackListSelectionShortcuts.positions(of: tracks)
        func extend(to row: Int, from anchor: Int?, keeping base: Set<String> = []) -> Set<String> {
            TrackListSelectionShortcuts.extend(
                to: "t\(row)", from: anchor.map { "t\($0)" }, keeping: base, positions: positions, tracks: tracks
            )
        }
        XCTAssertEqual(extend(to: 7, from: 3), ["t3", "t4", "t5", "t6", "t7"])
        XCTAssertEqual(extend(to: 1, from: 3), ["t1", "t2", "t3"])
        XCTAssertEqual(extend(to: 3, from: 3), ["t3"])
        XCTAssertEqual(extend(to: 5, from: nil), ["t5"])
        // Songs picked with ⌘-click before stay, as the table keeps them; one that left the list doesn't.
        XCTAssertEqual(extend(to: 7, from: 5, keeping: ["t1", "t5"]), ["t1", "t5", "t6", "t7"])
        XCTAssertEqual(extend(to: 6, from: 5, keeping: ["t1", "t5", "gone"]), ["t1", "t5", "t6"])
        XCTAssertEqual(
            TrackListSelectionShortcuts.extend(to: "t5", from: "gone", positions: positions, tracks: tracks), ["t5"],
            "an anchor that left the list still extended"
        )
    }

    /// Where a shift-click starts and what it keeps, against what a plain `NSTableView` does with
    /// the same clicks and keys posted through the event queue (#694). Runs everywhere: this is
    /// the bookkeeping the clicks go through on a Mac.
    func testShiftClicksKeepWhatTheTableKeeps() throws {
        let covers = [try XCTUnwrap(URL(string: "https://covers.invalid/cover.jpg"))]
        let tracks = TrackRowViewModel.numberedPlaylistRows((0..<20).map { track($0, covers: covers, id: "t\($0)") })
        let positions = TrackListSelectionShortcuts.positions(of: tracks)
        func ids(_ rows: [Int]) -> Set<String> { Set(rows.map { "t\($0)" }) }
        var selection: Set<String> = []
        var state = TrackListShiftClick()
        // A click the table makes: it changes the selection, then the list hears of it.
        func click(_ row: Int, command: Bool = false, shift: Bool = false) {
            state.clicked("t\(row)", command: command, shift: shift, selection: selection)
            selection =
                !command
                ? ["t\(row)"] : shift ? selection.union(["t\(row)"]) : selection.symmetricDifference(["t\(row)"])
            state.selectionChanged(to: selection)
        }
        func shiftClick(_ row: Int) {
            selection = state.shiftClicked("t\(row)", positions: positions, tracks: tracks)
            state.selectionChanged(to: selection)
        }
        func tableSelects(_ rows: [Int]) {
            selection = ids(rows)
            state.selectionChanged(to: selection)
        }

        // ⌘-clicked songs stay; a second shift-click swaps only the range.
        click(2)
        click(5, command: true)
        shiftClick(10)
        XCTAssertEqual(selection, ids([2] + Array(5...10)))
        shiftClick(8)
        XCTAssertEqual(selection, ids([2] + Array(5...8)))
        shiftClick(0)
        XCTAssertEqual(selection, ids(Array(0...5)))

        // After ⌘A a shift-click selects the range from the last clicked song alone.
        click(4)
        selection = ids(Array(0..<20))
        state.selectedAll(tracks: tracks)
        state.selectionChanged(to: selection)
        shiftClick(8)
        XCTAssertEqual(selection, ids(Array(4...8)), "a shift-click after ⌘A kept every song")

        // After shift-arrow the range replaces what the arrows selected.
        click(5)
        tableSelects(Array(5...8))
        shiftClick(2)
        XCTAssertEqual(selection, ids(Array(2...5)), "a shift-click after shift-arrow kept the arrows' songs")

        // A ⌘-click that takes a song out still moves where the next range starts.
        click(4)
        click(9, command: true)
        click(9, command: true)
        XCTAssertEqual(selection, ids([4]))
        shiftClick(12)
        XCTAssertEqual(selection, ids([4] + Array(9...12)))

        // A ⌘-shift-click adds its song alone and starts the next range there.
        click(2)
        click(5, command: true, shift: true)
        shiftClick(9)
        XCTAssertEqual(selection, ids([2] + Array(5...9)))

        // An arrow key moves the start.
        click(3)
        tableSelects([4])
        shiftClick(6)
        XCTAssertEqual(selection, ids(Array(4...6)))

        // After a click the table made, the arrow keys are the table's again (#718).
        click(7)
        XCTAssertNil(
            state.arrow(down: true, extending: false, positions: positions, tracks: tracks),
            "the arrow keys after a click the table made aren't the table's")

        // No start yet: the song alone, and the next shift-click extends from it.
        var fresh = TrackListShiftClick()
        XCTAssertEqual(fresh.shiftClicked("t7", positions: positions, tracks: tracks), ids([7]))
        fresh.selectionChanged(to: ids([7]))
        XCTAssertEqual(fresh.shiftClicked("t9", positions: positions, tracks: tracks), ids([7, 8, 9]))
    }

    /// After a shift-click upwards, down and shift-down go on from the clicked song, the way a
    /// plain `NSTableView` given the same clicks and keys does: click 10, shift-click 5, shift-down
    /// selects 6 to 10 and down selects 6. Before, the table went on from the bottom of the range
    /// it never saw: 5 to 11, and 11 (#718).
    func testArrowKeysAfterAShiftClickUpwardsGoOnFromTheClickedSong() throws {
        let covers = [try XCTUnwrap(URL(string: "https://covers.invalid/cover.jpg"))]
        let tracks = TrackRowViewModel.numberedPlaylistRows((0..<20).map { track($0, covers: covers, id: "t\($0)") })
        let positions = TrackListSelectionShortcuts.positions(of: tracks)
        func ids(_ rows: ClosedRange<Int>) -> Set<String> { Set(rows.map { "t\($0)" }) }
        var selection: Set<String> = []
        var state = TrackListShiftClick()
        func click(_ row: Int) {
            state.clicked("t\(row)", command: false, shift: false, selection: selection)
            selection = ["t\(row)"]
            state.selectionChanged(to: selection)
        }
        func shiftClick(_ row: Int) {
            selection = state.shiftClicked("t\(row)", positions: positions, tracks: tracks)
            state.selectionChanged(to: selection)
        }
        func press(down: Bool, shift: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
            guard let moved = state.arrow(down: down, extending: shift, positions: positions, tracks: tracks) else {
                return XCTFail("the arrow key went to the table", file: file, line: line)
            }
            selection = moved.selection
            state.selectionChanged(to: selection)
        }

        click(10)
        shiftClick(5)
        press(down: true, shift: true)
        XCTAssertEqual(selection, ids(6...10), "shift-down grew the range at the bottom")
        press(down: true, shift: true)
        XCTAssertEqual(selection, ids(7...10))
        press(down: false, shift: true)
        press(down: false, shift: true)
        press(down: false, shift: true)
        XCTAssertEqual(selection, ids(4...10), "shift-up didn't grow the range at the top")

        click(10)
        shiftClick(5)
        press(down: true)
        XCTAssertEqual(selection, ["t6"], "down jumped below the range's last song")
        press(down: true)
        XCTAssertEqual(selection, ["t7"])
        press(down: true, shift: true)
        XCTAssertEqual(selection, ids(7...8), "shift-down after down didn't start from the song it selected")
        press(down: false)
        XCTAssertEqual(selection, ["t7"])

        // Shift-clicking downwards, then shift-up: the range shrinks from the bottom.
        click(3)
        shiftClick(8)
        press(down: false, shift: true)
        XCTAssertEqual(selection, ids(3...7))
        press(down: false)
        XCTAssertEqual(selection, ["t6"])

        // The ends of the list hold.
        click(18)
        shiftClick(19)
        press(down: true)
        XCTAssertEqual(selection, ["t19"])
        click(1)
        shiftClick(0)
        press(down: false, shift: true)
        XCTAssertEqual(selection, ids(0...1))

        // After ⌘A they go on from the last song and shift-arrow extends from the first, as a
        // plain table's do after its own ⌘A: click 4, ⌘A, shift-up selects 0 to 18 there.
        func selectAll() {
            selection = Set(tracks.map(\.id))
            state.selectedAll(tracks: tracks)
            state.selectionChanged(to: selection)
        }
        click(4)
        selectAll()
        press(down: false, shift: true)
        XCTAssertEqual(selection, ids(0...18), "shift-up after ⌘A didn't extend from the first song")
        press(down: false, shift: true)
        XCTAssertEqual(selection, ids(0...17))
        click(4)
        selectAll()
        press(down: false)
        XCTAssertEqual(selection, ["t18"])
        // A shift-click after ⌘A still extends from the song last clicked, and shift-down then
        // from there too: 4 to 9 in a plain table.
        click(4)
        selectAll()
        shiftClick(8)
        press(down: true, shift: true)
        XCTAssertEqual(selection, ids(4...9))

        // A change made elsewhere (a song removed from the list) gives the keys back to the table.
        click(10)
        shiftClick(5)
        selection = ids(5...9)
        state.selectionChanged(to: selection)
        XCTAssertNil(state.arrow(down: true, extending: false, positions: positions, tracks: tracks))
    }

    /// Which song a row of the table is, with the rows that aren't songs above or below them: Home
    /// puts its greeting, quick access and shelves in one header row above its top tracks, and a
    /// playlist has its footer below the songs (#694).
    func testATableRowMapsToItsSongAroundHeaderAndFooterRows() {
        func index(_ row: Int, _ rowsAbove: TrackListSelectionShortcuts.RowsAboveTracks, rows: Int, tracks: Int) -> Int?
        {
            TrackListSelectionShortcuts.trackIndex(atRow: row, rowsAbove: rowsAbove, rowCount: rows, trackCount: tracks)
        }
        // No header: the songs are the table's first rows, a footer row after them is no song.
        XCTAssertEqual(index(0, .noRows, rows: 10, tracks: 10), 0)
        XCTAssertEqual(index(9, .noRows, rows: 10, tracks: 10), 9)
        XCTAssertNil(index(10, .noRows, rows: 11, tracks: 10), "a footer row was taken for a song")
        // A header row above the songs, as on Home.
        XCTAssertNil(index(0, .allOtherRows, rows: 11, tracks: 10), "the header row was taken for a song")
        XCTAssertEqual(index(1, .allOtherRows, rows: 11, tracks: 10), 0)
        XCTAssertEqual(index(10, .allOtherRows, rows: 11, tracks: 10), 9)
        // Rows the table doesn't have, and a table that doesn't hold all the songs yet.
        XCTAssertNil(index(-1, .noRows, rows: 10, tracks: 10))
        XCTAssertNil(index(11, .allOtherRows, rows: 11, tracks: 10))
        XCTAssertNil(index(0, .allOtherRows, rows: 5, tracks: 10))
        // And back: the row an arrow key scrolls to (#718).
        for (rowsAbove, rows) in [(TrackListSelectionShortcuts.RowsAboveTracks.noRows, 11), (.allOtherRows, 11)] {
            for track in 0..<10 {
                let row = TrackListSelectionShortcuts.row(
                    ofTrackAt: track, rowsAbove: rowsAbove, rowCount: rows, trackCount: 10)
                XCTAssertEqual(row.flatMap { index($0, rowsAbove, rows: rows, tracks: 10) }, track)
            }
        }
        XCTAssertNil(
            TrackListSelectionShortcuts.row(ofTrackAt: 0, rowsAbove: .allOtherRows, rowCount: 5, trackCount: 10))
    }

    // MARK: - An artist page's "In your library" songs

    /// An artist page put its whole "In your library" section into the list's footer, one block
    /// the list laid out and drew as a whole: every saved song's row was built when the page
    /// opened, and again with each selection and each start or pause of playback (#887). As rows of
    /// the list only the ones on screen are built. 250 saved songs open, scroll and show 50 more,
    /// and the 300 scroll, select, play and open again, each within 50 ms.
    func testAnArtistPageWith300SavedSongsBuildsOnlyTheSongsOnScreen() async throws {
        let covers = try makeCovers()
        let savedCount = 300
        func saved(_ count: Int) -> [MusicTrack] { (0..<count).map { musicTrack($0, covers: covers) } }
        func detail(saved count: Int) -> ArtistDetailViewModel {
            let artist = MusicArtistDetail(
                id: "artist-887", name: "Artist", imageURL: nil, followersTotal: nil, genres: [],
                uri: "spotify:artist:artist-887")
            let top = (0..<5).map {
                PlaylistBrowsingTestFixtures.fallbackTrack(id: "top-887-\($0)", name: "Top \($0)", artistId: artist.id)
            }
            return ArtistDetailViewModel(
                artist: artist, tracks: top, albums: [],
                extras: MusicArtistPageExtras(topTracks: top, libraryTracks: saved(count)))
        }
        let browser = PlaylistBrowserViewModel(
            api: MockBrowsingAPI(playlistResults: [], trackResults: [:]), cache: MockBrowsingCache())
        let playbackHost = SpotiglassPlaybackHost(
            provider: SpotifyPlaybackProvider(playbackAPI: MockPlaybackAPI(), webCommander: MockWebPlaybackCommander())
        )
        let page = ArtistPageModel()
        let store = PinnedItemsStore(cache: InMemoryPinnedItemsCache())
        store.bind(userID: "u1")
        var times: [(String, TimeInterval)] = []

        let controller = ViewTestHost.host(
            ArtistPageHost(model: page, browser: browser, playback: playbackHost.playbackViewModel)
                .pinnedItemsStore(store),
            size: CGSize(width: 1_100, height: 800), measuresLayout: true, takesClicks: true)
        let window = try XCTUnwrap(controller.view.window)
        window.orderFrontRegardless()
        await AppKitTestSupport.settle()

        // The first page this window shows also pays for drawing its kind of page for the first
        // time in the test run, one-time setup that put the timed open at 46.8 to 48.1 ms of its
        // 50 ms and failed it on a busy Mac (#901). The app pays that once per launch, not per
        // artist, so the window shows the same page once and closes it before the timed open.
        page.detail = detail(saved: savedCount - 50)
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { !AppKitTestSupport.tables(in: window.contentView).isEmpty }),
            "the artist page never showed")
        await AppKitTestSupport.settle()
        page.detail = nil
        // Else the timed open would only update a page already on screen.
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { AppKitTestSupport.tables(in: window.contentView).isEmpty }),
            "the artist page didn't close before the timed open")
        await AppKitTestSupport.settle()

        // Opening the page, with 250 saved songs shown.
        ViewBodyTally.counts = [:]
        times.append(("open", timeToShow(window) { page.detail = detail(saved: savedCount - 50) }))
        var table: NSTableView?
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: {
                table = AppKitTestSupport.tables(in: window.contentView).first
                return table != nil
            }), "the artist page never showed")
        // A row per saved song, besides the header, the top songs and the section's title.
        XCTAssertGreaterThan(
            table?.numberOfRows ?? 0, savedCount - 50, "the saved songs aren't rows of the page's list")
        let scrollView = try XCTUnwrap(table?.enclosingScrollView)
        await AppKitTestSupport.settle()
        XCTAssertGreaterThan(savedRowBodies(), 0, "the page built none of its saved songs")
        XCTAssertLessThan(savedRowBodies(), 50, "opening the page built \(savedRowBodies()) saved songs")
        // Artist names are links only under the pointer: two link buttons a song, each with its own
        // hover and pointer, were the most a row cost to build when it came on screen (#910).
        XCTAssertNil(
            ViewBodyTally.counts?["SpotiglassTextLink"],
            "opening the page built \(ViewBodyTally.counts?["SpotiglassTextLink"] ?? 0) artist links nobody pointed at")

        func measure(_ name: String, file: StaticString = #filePath, line: UInt = #line, _ change: () -> Void) {
            ViewBodyTally.counts = [:]
            times.append((name, timeToShow(window, change)))
            XCTAssertLessThan(
                savedRowBodies(), 50, "\(name) built \(savedRowBodies()) saved songs", file: file, line: line)
        }
        func scroll(to y: CGFloat) {
            let clip = scrollView.contentView
            let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
            clip.scroll(to: NSPoint(x: 0, y: min(max(0, y), maxY)))
            scrollView.reflectScrolledClipView(clip)
        }

        // Scrolling through all of them, a frame at a time, from the top.
        func scrollThrough(_ name: String) {
            scroll(to: 0)
            var frames: [TimeInterval] = []
            var mostRowsInAFrame = 0
            while true {
                let before = scrollView.contentView.bounds.origin.y
                ViewBodyTally.counts = [:]
                frames.append(timeToShow(window) { scroll(to: before + 120) })
                mostRowsInAFrame = max(mostRowsInAFrame, savedRowBodies())
                if scrollView.contentView.bounds.origin.y <= before { break }
            }
            XCTAssertLessThan(mostRowsInAFrame, 50, "a frame of the \(name) built \(mostRowsInAFrame) saved songs")
            times.append((name, frames.max() ?? 0))
        }
        scrollThrough("worst scroll frame")

        // Showing 50 more, as Show more does: only the new rows on screen are built.
        measure("show more") { page.detail = detail(saved: savedCount) }
        await AppKitTestSupport.settle()
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { (table?.numberOfRows ?? 0) > savedCount }),
            "the 50 more saved songs didn't come in as rows")
        // And through all 300 of them.
        scrollThrough("worst scroll frame of 300")

        // Selecting a saved song and starting it: its row shows both, the others aren't built again.
        // One on screen: the scroll ended at the last of them.
        let shown = savedSongID(savedCount - 3)
        measure("select") { browser.selectedDetailTrackIDs = [shown] }
        XCTAssertNotNil(
            ViewBodyTally.counts?["TrackRowSelectionLook:\(shown):selected"],
            "the saved song didn't show it is selected")
        let nowPlaying = PlaybackNowPlaying(
            name: "Song", artists: ["Artist"], albumName: nil, albumID: nil, albumArtURL: nil,
            durationMilliseconds: 180_000, positionMilliseconds: 0, uri: "spotify:track:\(shown)")
        measure("start playback") { playbackHost.playbackViewModel.setConnectionState(.playing(nowPlaying)) }
        XCTAssertNotNil(
            ViewBodyTally.counts?["TrackListRowMark:\(shown):playing"], "the saved song didn't show it is playing")
        measure("pause") { playbackHost.playbackViewModel.setConnectionState(.paused(nowPlaying)) }

        // Opening the page again with all 300 shown, as after Show more and coming back to it.
        page.detail = nil
        await AppKitTestSupport.settle()
        measure("open with 300") { page.detail = detail(saved: savedCount) }
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: {
                (AppKitTestSupport.tables(in: window.contentView).first?.numberOfRows ?? 0) > savedCount
            }), "the page didn't open again with its 300 saved songs as rows")

        let report = times.map { String(format: "%@ %.1f ms", $0.0, $0.1 * 1000) }.joined(separator: ", ")
        XCTContext.runActivity(named: "ArtistLibrarySection \(report)") { _ in }
        print("ArtistLibrarySection \(report)")
        if Self.checksTimes {
            for (name, time) in times {
                XCTAssertLessThanOrEqual(time, Self.budget, "\(name): \(report)")
            }
        }
    }

    private static let savedSongPrefix = "artist-library-887-"
    private func savedSongID(_ index: Int) -> String { "\(Self.savedSongPrefix)\(index)" }

    private func savedRowBodies() -> Int {
        (ViewBodyTally.counts ?? [:]).keys.filter { $0.hasPrefix("TrackListRow:\(Self.savedSongPrefix)") }.count
    }

    private func musicTrack(_ index: Int, covers: [URL]) -> MusicTrack {
        let id = savedSongID(index)
        return MusicTrack(
            id: id,
            name: "Saved song \(index) with a longer title",
            artists: ["Artist", "Featured \(index % 13)"],
            artistRefs: [
                MusicArtistRef(id: "artist-887", name: "Artist"),
                MusicArtistRef(id: "f\(index % 13)", name: "Featured \(index % 13)"),
            ],
            albumArtworkURL: covers[index % covers.count],
            durationMilliseconds: 180_000 + index,
            isExplicit: index % 5 == 0,
            isPlayable: true,
            linkedFromID: nil,
            uri: "spotify:track:\(id)"
        )
    }

    // MARK: - Hosting

    private struct Host {
        let window: NSWindow
        let scrollView: NSScrollView
        let table: NSTableView
        let browser: PlaylistBrowserViewModel
        let playback: PlaybackSessionViewModel
        let api: MockBrowsingAPI
        /// The clock menu preparation waits on for the rows on screen to settle.
        let menuClock: ManualPlaybackClock
    }

    /// Lets the rows on screen settle on the menu clock and waits for their lookup.
    private func prepareMenusOfTheRowsOnScreen(_ host: Host) async {
        await AppKitTestSupport.settle()
        let armed = await host.menuClock.waitForSleepers(1)
        XCTAssertTrue(armed, "the rows on screen never waited to have their menus prepared")
        let before = host.api.savedTrackStatusesCalls.count
        host.menuClock.advance(by: PlaylistBrowserViewModel.menuPreparationSettle)
        let lookedUp = await AppKitTestSupport.settle(until: { host.api.savedTrackStatusesCalls.count > before })
        XCTAssertTrue(lookedUp, "the rows on screen weren't looked up")
        await AppKitTestSupport.settle()
    }

    /// Covers the size Spotify sends (640 px), each its own picture so none decodes for free.
    /// They sit in the artwork store's disk cache under addresses no earlier run used, so every
    /// row loads and decodes its cover for real, off the network.
    private func makeCovers() throws -> [URL] {
        let run = UUID().uuidString
        var urls: [URL] = []
        for index in 0..<Self.coverCount {
            let rep = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 640, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                ))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)?.cgContext)
            var generator = SystemRandomNumberGenerator()
            for _ in 0..<200 {
                context.setFillColor(
                    CGColor(
                        red: .random(in: 0...1, using: &generator),
                        green: .random(in: 0...1, using: &generator),
                        blue: .random(in: 0...1, using: &generator),
                        alpha: 1
                    ))
                context.fillEllipse(
                    in: CGRect(
                        x: .random(in: -100...640, using: &generator), y: .random(in: -100...640, using: &generator),
                        width: .random(in: 20...200, using: &generator),
                        height: .random(in: 20...200, using: &generator)
                    ))
            }
            let data = try XCTUnwrap(rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]))
            let url = try XCTUnwrap(URL(string: "https://covers.invalid/\(run)/cover-\(index).jpg"))
            let cached = ArtworkImageStore.cacheFileURL(for: url, diskDirectory: ArtworkImageStore.defaultDiskDirectory)
            try FileManager.default.createDirectory(
                at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cached)
            urls.append(url)
        }
        coverURLs = urls
        return urls
    }

    /// Song `index`; `id` is for lists that never reach a window (the selection checks above).
    /// With `creditOnly`, as Apple Music lists a saved song: its artists as one credit text, with
    /// no IDs, which its row links once the pointer rests on it (#1060).
    /// `sharedCredits`: the songs credited to these in turn, with no artist IDs.
    private func track(
        _ index: Int, covers: [URL], id: String? = nil, creditOnly: Bool = false, sharedCredits: [String] = []
    ) -> MusicPlaylistTrackItem {
        let id = id ?? Self.songID(index)
        let sharedCredit = sharedCredits.isEmpty ? nil : sharedCredits[index % sharedCredits.count]
        let creditOnly = creditOnly || sharedCredit != nil
        return MusicPlaylistTrackItem(
            id: id,
            content: .track(
                MusicTrack(
                    id: id,
                    name: "Song number \(index) with a longer title",
                    artists: creditOnly
                        ? [sharedCredit ?? "Artist \(index % 97) & Featured \(index % 13)"]
                        : ["Artist \(index % 97)", "Featured \(index % 13)"],
                    artistRefs: creditOnly
                        ? []
                        : [
                            MusicArtistRef(id: "a\(index % 97)", name: "Artist \(index % 97)"),
                            MusicArtistRef(id: "f\(index % 13)", name: "Featured \(index % 13)"),
                        ],
                    albumArtworkURL: covers[index % covers.count],
                    durationMilliseconds: 180_000 + index,
                    isExplicit: index % 5 == 0,
                    isPlayable: true,
                    linkedFromID: nil,
                    uri: "spotify:track:\(id)"
                ))
        )
    }

    /// The real browser with a 2,000-song playlist open and its first rows drawn.
    private func hostBigPlaylist(
        language: SpotiglassSettingsStore? = nil, creditOnly: Bool = false, sharedCredits: [String] = []
    ) async throws -> Host {
        let covers = try makeCovers()
        let tracks = (0..<Self.trackCount).map {
            track($0, covers: covers, creditOnly: creditOnly, sharedCredits: sharedCredits)
        }
        let api = MockBrowsingAPI(
            playlistResults: [
                .success([
                    PlaylistBrowsingTestFixtures.playlist(id: "p1", name: "Liked"),
                    PlaylistBrowsingTestFixtures.playlist(id: "p2", name: "Daily"),
                ])
            ],
            trackResults: ["p1": [.success(tracks)]]
        )
        let menuClock = ManualPlaybackClock()
        let browserVM = PlaylistBrowserViewModel(api: api, cache: MockBrowsingCache(), menuPreparationClock: menuClock)
        await browserVM.loadIfNeeded()
        await browserVM.selectPlaylist(id: "p1")
        XCTAssertEqual(PlaylistBrowsingTestFixtures.playlistTracks(browserVM.detailState).count, Self.trackCount)

        let store = PinnedItemsStore(cache: InMemoryPinnedItemsCache())
        store.bind(userID: "u1")
        // A stand-in Spotify player: no web page and no network.
        let playbackHost = SpotiglassPlaybackHost(
            provider: SpotifyPlaybackProvider(playbackAPI: MockPlaybackAPI(), webCommander: MockWebPlaybackCommander())
        )
        let view = PlaylistBrowserView(
            viewModel: browserVM,
            playbackHost: playbackHost,
            catalogProvider: api,
            commandPaletteManager: CommandPaletteManager(),
            signOut: {}
        )
        .pinnedItemsStore(store)
        .environmentObject(LyricsOverlayController())
        .modifier(OptionalLanguage(store: language))
        ViewBodyTally.counts = [:]
        let controller = ViewTestHost.host(view, size: CGSize(width: 1_400, height: 900), takesClicks: true)
        let window = try XCTUnwrap(controller.view.window)
        // In the window list, off screen, so the app hands it the clicks it is sent.
        window.orderFrontRegardless()
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { ViewBodyTally.counts?["PlaybackControlsView"] != nil }),
            "the browser never rendered"
        )
        // The browser starts at a width of zero and collapses the sidebar; a widening brings it
        // back, as it does when a real window opens.
        window.setContentSize(NSSize(width: 1_450, height: 900))
        var table: NSTableView?
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: {
                table = AppKitTestSupport.tables(in: window.contentView).first { $0.numberOfRows >= Self.trackCount }
                return table != nil
            }), "the playlist's table never showed all \(Self.trackCount) songs")
        let found = try XCTUnwrap(table)
        let scrollView = try XCTUnwrap(found.enclosingScrollView)
        await AppKitTestSupport.settle()
        return Host(
            window: window, scrollView: scrollView, table: found, browser: browserVM,
            playback: playbackHost.playbackViewModel, api: api, menuClock: menuClock)
    }

    /// A click on `row`, posted to the app's event queue and handed out from it as the app's own
    /// event loop does, so the app sees it as the current event. Where posted clicks don't select
    /// rows (GitHub's runners, see ``postedClicksSelectRows``) the table selects the row itself, as
    /// its own click does, and the report says so. Everywhere else a plain click that didn't select
    /// its row fails the test (#748).
    private func click(
        _ host: Host, row: Int, modifiers: NSEvent.ModifierFlags = [],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let rect = host.table.rect(ofRow: row)
        // On the title, clear of the cover and the hover play button.
        post(
            click: host.table.convert(NSPoint(x: rect.minX + rect.width * 0.4, y: rect.midY), to: nil),
            in: host.window, modifiers: modifiers)
        guard modifiers.isEmpty else { return }
        if postedClicksSelectRows {
            XCTAssertEqual(
                host.browser.selectedDetailTrackIDs, [Self.songID(row)],
                "the click didn't select its row (on a Mac that never selects rows on posted clicks, set "
                    + "TEST_RUNNER_WAX_POSTED_CLICKS_DONT_SELECT=1)", file: file, line: line)
        } else if host.browser.selectedDetailTrackIDs != [Self.songID(row)] {
            host.table.selectRowIndexes([row], byExtendingSelection: false)
        }
    }

    /// Puts the keyboard in the sidebar's list, where it is when the window opens. A click posted
    /// on the sidebar's open playlist leaves it where it was in this window, so the list takes it
    /// directly; it is a SwiftUI list, so SwiftUI's focus moves with it. What the last click on a
    /// song set off lands first: it hands the table the keyboard a moment after the click, as it
    /// would before someone reaches for the sidebar (#689).
    private func giveSidebarTheKeyboard(_ host: Host) async throws {
        // The list left of the songs, not whichever other list (the queue's) comes first.
        let songsLeftEdge = host.table.convert(host.table.bounds, to: nil).minX
        let sidebar = try XCTUnwrap(
            AppKitTestSupport.tables(in: host.window.contentView).first {
                $0 !== host.table && $0.convert($0.bounds, to: nil).maxX <= songsLeftEdge
            },
            "the window has no sidebar list left of the songs")
        await AppKitTestSupport.settle()
        XCTAssertTrue(host.window.makeFirstResponder(sidebar), "the sidebar's list didn't take the keyboard")
        await AppKitTestSupport.settle()
        XCTAssertTrue(host.window.firstResponder === sidebar, "the keyboard didn't stay in the sidebar")
    }

    /// Posts a click at `point` (in `window`) and hands the app's queue out as its event loop does.
    /// Both halves are queued before either is handed out, as a click arrives: a song row can be
    /// dragged, so the table waits in the mouse-down for the mouse to move or come up (#1134), and
    /// a mouse-up posted only after that would never come.
    private func post(click point: NSPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                )
            else { return XCTFail("no \(type) event") }
            NSApp.postEvent(event, atStart: false)
        }
        while let next = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(next)
        }
    }

    enum Arrow {
        case up, down
    }

    /// An arrow key, as the keyboard sends it: with its function-key character and key code.
    private func press(_ host: Host, arrow: Arrow, modifiers: NSEvent.ModifierFlags = [], repeats: Int = 1) {
        let key = arrow == .down ? NSDownArrowFunctionKey : NSUpArrowFunctionKey
        press(
            host, String(Character(UnicodeScalar(UInt16(key))!)),
            modifiers: modifiers.union([.numericPad, .function]), keyCode: arrow == .down ? 125 : 126,
            repeats: repeats)
    }

    /// A key press posted to the app's event queue and handed out from it, like `click`.
    /// With `repeats` above 1, the key is held: its repeats are all in the queue before the
    /// first is handed out, as when they come faster than the app handles them.
    private func press(
        _ host: Host, _ key: String, modifiers: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0, repeats: Int = 1
    ) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            for repeated in 0..<(type == .keyDown ? max(repeats, 1) : 1) {
                guard
                    let event = NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: modifiers,
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: host.window.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key,
                        isARepeat: repeated > 0, keyCode: keyCode
                    )
                else { return XCTFail("no \(type) event") }
                NSApp.postEvent(event, atStart: false)
            }
            while let next = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
                NSApp.sendEvent(next)
            }
        }
    }

    private func rowBodies() -> Int {
        (ViewBodyTally.counts ?? [:]).keys.filter { $0.hasPrefix("TrackListRow:") }.count
    }

    // MARK: - Measuring

    /// How long `change` takes to show: the change, then the window laying out and drawing,
    /// committing it, and whatever that set off on the main thread.
    private func timeToShow(_ window: NSWindow, _ change: () -> Void) -> TimeInterval {
        let start = CACurrentMediaTime()
        change()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        RunLoop.current.run(mode: .default, before: Date())
        return CACurrentMediaTime() - start
    }

    private func maxScrollY(_ host: Host) -> CGFloat {
        max(0, (host.scrollView.documentView?.frame.height ?? 0) - host.scrollView.contentView.bounds.height)
    }

    private func scrollTo(_ host: Host, y: CGFloat) async {
        host.scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        host.scrollView.reflectScrolledClipView(host.scrollView.contentView)
        await AppKitTestSupport.settle()
    }

    /// One frame of a scroll as the trackpad makes it: the content moves by `delta`, then the
    /// window shows it. Returns how long the frame took.
    private func scrollFrame(_ host: Host, by delta: CGFloat) -> TimeInterval {
        let clip = host.scrollView.contentView
        return timeToShow(host.window) {
            var origin = clip.bounds.origin
            origin.y = min(max(0, origin.y + delta), maxScrollY(host))
            clip.scroll(to: origin)
            host.scrollView.reflectScrolledClipView(clip)
        }
    }

    private struct ScrollResult {
        var frames: [TimeInterval] = []
        var over: Int { frames.filter { $0 > LongListScrollCostTests.budget }.count }
        var summary: String {
            let sorted = frames.sorted()
            guard !sorted.isEmpty else { return "no frames" }
            return String(
                format: "%d frames, median %.1f ms, p95 %.1f ms, worst %.1f ms, %d over 50 ms",
                frames.count, sorted[sorted.count / 2] * 1000,
                sorted[min(sorted.count - 1, sorted.count * 95 / 100)] * 1000,
                (sorted.last ?? 0) * 1000, over
            )
        }
    }

    /// Scrolls from where it is to the bottom, or to `stoppingAt`: 6 points a frame, or flicks
    /// that start at 260 points a frame and slow down the way the trackpad's momentum does.
    private func scrollToBottom(_ host: Host, flick: Bool, stoppingAt end: CGFloat = .greatestFiniteMagnitude)
        -> ScrollResult
    {
        var result = ScrollResult()
        var velocity: CGFloat = flick ? 260 : 6
        let end = min(end, maxScrollY(host))
        while host.scrollView.contentView.bounds.origin.y < end - 1, result.frames.count < 20_000 {
            result.frames.append(scrollFrame(host, by: velocity))
            if flick {
                // Momentum keeps 95 % of the speed each frame; a new flick when it runs out.
                velocity *= 0.95
                if velocity < 20 { velocity = 260 }
            }
        }
        return result
    }
}

/// The app language over the hosted browser, as the main window puts it there, when a test gives one.
private struct OptionalLanguage: ViewModifier {
    let store: SpotiglassSettingsStore?

    func body(content: Content) -> some View {
        if let store { content.spotiglassLanguage(store) } else { content }
    }
}

/// The artist page a test changes, as the browser hands it a new detail (#887).
@MainActor
private final class ArtistPageModel: ObservableObject {
    /// `nil` before the page opens.
    @Published var detail: ArtistDetailViewModel?
}

private struct ArtistPageHost: View {
    @ObservedObject var model: ArtistPageModel
    let browser: PlaylistBrowserViewModel
    let playback: PlaybackSessionViewModel

    var body: some View {
        // The window's size whether the page is open or not, as the browser's detail column has.
        ZStack {
            if let detail = model.detail {
                page(detail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func page(_ detail: ArtistDetailViewModel) -> some View {
        ArtistDetailContent(
            detail: detail,
            browserViewModel: browser,
            playTrack: { _ in },
            openAlbum: { _ in },
            playAlbumContext: { _ in },
            playback: TrackRowPlaybackSource(session: playback),
            togglePlayPause: {},
            hasPlaybackDevice: true,
            addToQueue: { _ in },
            openArtist: { _ in },
            loadMoreAlbums: {}
        )
    }
}
