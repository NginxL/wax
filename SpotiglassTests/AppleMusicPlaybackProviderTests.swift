import Combine
import MusicKit
import XCTest

@testable import Spotiglass

/// Apple Music playback: the provider's mapping onto MusicKit's `ApplicationMusicPlayer`
/// (through a scripted player), the session against the lag measured on a real Mac, the
/// neutral playback errors and the service-neutral lyrics key.
@MainActor
final class AppleMusicPlaybackProviderTests: XCTestCase {
    // MARK: - Provider

    func testProviderIsOneLocalPlayerWithoutPushedStateTransferOrVolume() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        var events: [MusicPlaybackEvent] = []
        provider.eventHandler = { events.append($0.event) }

        XCTAssertEqual(provider.capabilities, [])
        XCTAssertNil(provider.deviceTransfer)
        try await provider.connectPlayer(generation: .initial)
        try await provider.connectPlayer(generation: .initial.advanced())
        XCTAssertEqual(
            events,
            [
                .ready(deviceID: AppleMusicPlaybackProvider.deviceID),
                .ready(deviceID: AppleMusicPlaybackProvider.deviceID),
            ])

        let session = PlaybackSessionViewModel(provider: provider)
        XCTAssertFalse(session.supportsPlayerVolume)
        XCTAssertTrue(session.isPlayerStateRead)
        XCTAssertFalse(session.supportsDeviceTransfer)
    }

    /// A press that knows the state it wants pauses or plays, whatever the player shows (#437).
    func testSetInAppPlayerPlayingPausesAndResumes() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: AppleMusicPlaybackProvider.deviceID)
        try await provider.setInAppPlayerPlaying(false, commandID: nil)
        try await provider.setInAppPlayerPlaying(true, commandID: nil)
        XCTAssertEqual(player.commands.filter { $0 == "pause" || $0 == "resume" }, ["pause", "resume"])
    }

    func testConnectWithoutAppleMusicAccessFailsWithAnAppleMusicError() async {
        let player = ScriptedAppleMusicPlayer()
        player.authorized = false
        let provider = AppleMusicPlaybackProvider(player: player)
        do {
            try await provider.connectPlayer(generation: .initial)
            XCTFail("Expected a permission error")
        } catch {
            XCTAssertEqual(MusicPlaybackError.from(error)?.service, .appleMusic)
            XCTAssertEqual(MusicPlaybackError.from(error)?.reason, .missingPermission)
        }
    }

    func testPlayRequestsBecomeMusicKitQueues() throws {
        XCTAssertEqual(
            try AppleMusicPlaybackProvider.queueRequest(for: .item(uri: "applemusic:song:1")),
            .items(uris: ["applemusic:song:1"], startURI: "applemusic:song:1")
        )
        XCTAssertEqual(
            try AppleMusicPlaybackProvider.queueRequest(
                for: .items(
                    uris: ["applemusic:song:1", "spotify:track:x", "applemusic:song:-2"], startURI: "applemusic:song:-2"
                )
            ),
            .items(uris: ["applemusic:song:1", "applemusic:song:-2"], startURI: "applemusic:song:-2")
        )
        XCTAssertEqual(
            try AppleMusicPlaybackProvider.queueRequest(for: .context(uri: "applemusic:album:1440857781")),
            .album(id: "1440857781"))
        XCTAssertEqual(
            try AppleMusicPlaybackProvider.queueRequest(for: .context(uri: "applemusic:playlist:p.abc")),
            .playlist(id: "p.abc"))
        XCTAssertEqual(
            try AppleMusicPlaybackProvider.queueRequest(for: .context(uri: "applemusic:artist:42")), .artist(id: "42"))
        XCTAssertThrowsError(try AppleMusicPlaybackProvider.queueRequest(for: .context(uri: "spotify:album:abc"))) {
            error in
            XCTAssertEqual(MusicPlaybackError.from(error)?.service, .appleMusic)
            XCTAssertEqual(MusicPlaybackError.from(error)?.reason, .notFound)
        }
    }

    func testReadsMapThePlayerStateAndTheQueue() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let noState = try await provider.fetchPlaybackState()
        XCTAssertNil(noState, "an empty queue reads as nothing active")

        try await provider.play(
            .items(uris: Self.uris, startURI: Self.uris[1]), deviceID: AppleMusicPlaybackProvider.deviceID)
        player.advance(by: 1)
        try await provider.setShuffle(enabled: true, deviceID: "x")
        try await provider.setRepeat(mode: .context, deviceID: "x")
        try await provider.seek(to: 61_500, deviceID: "x")

        let read = try await provider.fetchPlaybackState()
        let snapshot = try XCTUnwrap(read)
        XCTAssertTrue(snapshot.isPlaying)
        XCTAssertEqual(snapshot.playbackNowPlaying?.uri, Self.uris[1])
        XCTAssertEqual(snapshot.progressMilliseconds, 61_500)
        XCTAssertEqual(snapshot.transport, MusicPlaybackTransport(shuffle: true, repeatMode: .context))
        XCTAssertNil(snapshot.activeDevice)

        let queue = try await provider.fetchQueue()
        XCTAssertEqual(queue.queue.compactMap(Self.uri), Array(Self.uris[2...]))
    }

    private enum FailureLog: AppleMusicFailureConfirming {
        case confirmed, outsideSkips, unreadable

        func confirms(_ query: AppleMusicFailureQuery) async throws -> Bool {
            switch self {
            case .confirmed:
                return query.confirms([query.firstID: query.firstChange, query.secondID: query.secondChange])
            case .outsideSkips: return false
            case .unreadable: throw CocoaError(.fileReadNoPermission)
            }
        }
    }

    /// #1187: one play, then five advances. The first new entry still reports
    /// the old position and the next arrives before a second read of that entry.
    func testFailedSongsStopAtThePressedEntryAndPlayRetriesIt() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(
            player: player, failureLog: FailureLog.confirmed, uptime: { player.now })
        let session = PlaybackSessionViewModel(provider: provider, clock: ManualPlaybackClock())
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        player.delaysReturn = true
        let list = (1...27).map { "applemusic:song:\($0)" }
        await session.playFromPlaylist(clickedURI: list[16], playableURIs: list)
        player.advance(by: 2.7)
        await session.syncTransportFromSpotify()
        XCTAssertEqual(session.currentNowPlayingURI, list[16])

        for (step, delay) in [1.027, 0.675, 0.779, 0.641, 0.649].enumerated() {
            player.advance(by: delay)
            player.advanceOnFailure(carryingPosition: step == 0)
            await session.syncTransportFromSpotify()
            await provider.failureCheck?.value
            await session.syncTransportFromSpotify()
            if step == 0 {
                XCTAssertNil(session.refusedPlayPause)
                XCTAssertTrue(Self.isPlaying(session))
            } else {
                XCTAssertTrue(Self.isPaused(session))
                XCTAssertEqual(session.currentNowPlayingURI, list[16])
                XCTAssertEqual(session.currentNowPlaying?.positionMilliseconds, 0)
                XCTAssertEqual(session.refusedPlayPause?.title, SpotiglassL10n.string("playback.refused.play"))
            }
        }
        XCTAssertEqual(player.commands, ["play", "pause and return"])
        // MusicKit has not acknowledged the pause yet. Up Next must already
        // be relative to the song shown, through the three trailing reports.
        let remaining = try await provider.fetchQueue().queue.compactMap(Self.uri)
        XCTAssertEqual(remaining, Array(list.dropFirst(17)))

        player.finishReturn()
        await session.syncTransportFromSpotify()
        XCTAssertEqual(player.readState().current?.uri, list[16])
        XCTAssertNotNil(session.refusedPlayPause)
        await session.requestTogglePlayPause()?.value
        try await Self.read(session, player, at: 1)
        XCTAssertEqual(player.commands.last, "resume")
        XCTAssertTrue(Self.isPlaying(session))
        XCTAssertEqual(session.currentNowPlayingURI, list[16])
        XCTAssertNil(session.refusedPlayPause)
    }

    func testPlayingAnotherSongClearsTheFailureLine() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(
            player: player, failureLog: FailureLog.confirmed, uptime: { player.now })
        let session = PlaybackSessionViewModel(provider: provider, clock: ManualPlaybackClock())
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        await session.playFromPlaylist(clickedURI: Self.uris[0], playableURIs: Self.uris)
        await session.syncTransportFromSpotify()
        for _ in 0..<2 {
            player.advance(by: 0.6)
            player.advanceOnFailure()
            await session.syncTransportFromSpotify()
        }
        await provider.failureCheck?.value
        await session.syncTransportFromSpotify()
        XCTAssertNotNil(session.refusedPlayPause)
        await session.play(uri: Self.uris[1])
        await session.syncTransportFromSpotify()
        XCTAssertTrue(Self.isPlaying(session))
        XCTAssertEqual(session.currentNowPlayingURI, Self.uris[1])
        XCTAssertNil(session.refusedPlayPause)
    }

    func testFastOutsideSkipsAndUnreadableLogLeaveThePlayerAlone() async throws {
        for evidence in [FailureLog.outsideSkips, .unreadable] {
            let player = ScriptedAppleMusicPlayer()
            let provider = AppleMusicPlaybackProvider(player: player, failureLog: evidence, uptime: { player.now })
            try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
            _ = try await provider.fetchPlaybackState()
            for gap in [0.675, 0.779] {
                player.advance(by: gap)
                player.advanceOnFailure()
                _ = try await provider.fetchPlaybackState()
            }
            let lookup = try XCTUnwrap(provider.failureCheck)
            await lookup.value
            let state = try await provider.fetchPlaybackState()
            XCTAssertEqual(state?.playbackNowPlaying?.uri, Self.uris[2])
            XCTAssertEqual(state?.isPlaying, true)
            XCTAssertEqual(state?.failedToPlay, false)
            XCTAssertEqual(player.commands, ["play"])
        }
    }

    func testConfirmationAfterTimeoutOrNewCommandDoesNothing() async throws {
        struct DelayedLog: AppleMusicFailureConfirming {
            let replies: AsyncStream<Bool>
            func confirms(_ query: AppleMusicFailureQuery) async throws -> Bool {
                var answers = replies.makeAsyncIterator()
                return await answers.next() ?? false
            }
        }
        for timeout in [true, false] {
            let player = ScriptedAppleMusicPlayer()
            let (replies, reply) = AsyncStream<Bool>.makeStream()
            let provider = AppleMusicPlaybackProvider(
                player: player, failureLog: DelayedLog(replies: replies), uptime: { player.now })
            try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
            _ = try await provider.fetchPlaybackState()
            for _ in 0..<2 {
                player.advance(by: 0.65)
                player.advanceOnFailure()
                _ = try await provider.fetchPlaybackState()
            }
            let lookup = try XCTUnwrap(provider.failureCheck)
            if timeout {
                player.advance(by: 4)
            } else {
                try await provider.skipToNext(deviceID: "x")
                player.advance(by: 0.4)
            }
            reply.yield(true)
            reply.finish()
            await lookup.value
            XCTAssertEqual(player.readState().current?.uri, Self.uris[timeout ? 2 : 3])
            XCTAssertFalse(player.commands.contains("pause and return"))
        }
    }

    func testOnlyMatchingFailuresForBothQueueEntriesCount() {
        let first = Date(timeIntervalSinceReferenceDate: 100)
        let second = first.addingTimeInterval(0.675)
        let pair = AppleMusicFailureQuery(firstID: "Q::A", secondID: "Q::B", firstChange: first, secondChange: second)
        let event =
            "itemDidFailToPlayToEnd: - error:Error Domain=MPCEnginePlayerError Code=17 "
            + "UserInfo={contentItemID=Q::A, NSDebugDescription=Player item failed to play to end}"
        XCTAssertEqual(AppleMusicFailureLog.failedEntry(in: event), "Q::A")
        XCTAssertNil(
            AppleMusicFailureLog.failedEntry(in: event.replacingOccurrences(of: "Code=17 ", with: "Code=171 ")))
        XCTAssertNil(
            AppleMusicFailureLog.failedEntry(
                in: "CurrentItemDidChange [ReasonForCurrentItemDidChange = ReasonAdvanceAtEnd]"))
        XCTAssertFalse(pair.confirms(["Q::A": first]))
        XCTAssertFalse(pair.confirms(["Q::A": first, "Q::BB": second]))
        XCTAssertFalse(pair.confirms(["Q::A": first.addingTimeInterval(-6), "Q::B": second]))
        XCTAssertTrue(
            pair.confirms(["Q::A": first.addingTimeInterval(0.051), "Q::B": second.addingTimeInterval(0.052)]))
    }

    func testEndsSkipsAndNewPlaysBreakARunOfEarlyChanges() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(
            player: player, failureLog: FailureLog.confirmed, uptime: { player.now })
        let list = (1...12).map { "applemusic:song:\($0)" }
        try await provider.play(.items(uris: list, startURI: nil), deviceID: "x")
        func read() async throws {
            let state = try await provider.fetchPlaybackState()
            XCTAssertEqual(state?.failedToPlay, false)
            XCTAssertEqual(state?.isPlaying, true)
        }
        try await read()
        player.advance(by: 240)  // the last read was at zero, in the background
        player.advanceOnFailure()
        try await read()
        player.advanceOnFailure()
        try await read()
        try await provider.skipToNext(deviceID: "x")
        try await read()  // the player still reports the song we skipped
        player.advance(by: 0.4)
        try await read()
        player.advanceOnFailure()
        try await read()
        try await provider.play(.items(uris: list, startURI: list[5]), deviceID: "x")
        try await read()
        player.advanceOnFailure()
        try await read()
        player.advance(by: 10)
        player.advanceOnFailure()
        try await read()
        try await provider.seek(to: 239_000, deviceID: "x")
        try await read()
        player.advanceOnFailure()
        try await read()
        player.advanceOnFailure()
        try await read()
        XCTAssertFalse(player.commands.contains("pause and return"))
    }

    func testAddToQueuePlaysInTheOrderAdded() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        let queue = QueueViewModel(provider: provider, playbackSession: session)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")

        await queue.addToQueue(uris: ["applemusic:song:a", "applemusic:song:b"])

        let upcoming = try await provider.fetchQueue().queue.compactMap(Self.uri)
        XCTAssertEqual(Array(upcoming.prefix(3)), ["applemusic:song:a", "applemusic:song:b", Self.uris[1]])
    }

    // MARK: - Queue panel (#413)

    /// The case seen in the app: Liked Songs (2,543 songs) started playing, the queue panel
    /// was opened while Spotiglass was not the active app, and it said "0 tracks up next"
    /// until the app was activated. Opening the panel reads the queue in the background too.
    func testOpeningThePanelInTheBackgroundShowsALongListAtOnce() async throws {
        let likedSongs = (1...2_543).map { "applemusic:song:\($0)" }
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: likedSongs, startURI: nil), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        XCTAssertEqual(session.currentNowPlaying?.uri, likedSongs[0])

        let queue = QueueViewModel(provider: provider, playbackSession: session)
        queue.setAppActive(false)
        await Self.openPanel(queue)

        XCTAssertEqual(queue.upcomingItems.map(\.uri), Array(likedSongs[1...20]))
        XCTAssertNil(queue.pollTask, "the timed poll still waits for the app to be active")
    }

    /// Opened while the play is still looking up its songs, the panel used to read the queue
    /// the player had before (none here) and keep it until the next poll. The read now waits
    /// for that play and shows the list it started.
    func testOpeningThePanelWhileALongListStartsShowsThatList() async throws {
        let likedSongs = (1...2_543).map { "applemusic:song:\($0)" }
        let player = ScriptedAppleMusicPlayer()
        player.holdLookups = true
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        session.handle(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))
        let queue = QueueViewModel(provider: provider, playbackSession: session)

        let play = Task { try await provider.play(.items(uris: likedSongs, startURI: nil), deviceID: "x") }
        await waitUntil("the play looking up its songs", changes: player.changes) { !player.waitingLookups.isEmpty }
        let open = Task { await Self.openPanel(queue) }
        // The panel's read is loading, so it waits for the play: released earlier, the play
        // would be in before the read and the test would pass without testing its case.
        await waitUntil("the panel's read waiting for the play", changes: queue.isLoadingChanges) { queue.isLoading }
        player.releaseLookups()
        try await play.value
        await open.value

        XCTAssertEqual(queue.upcomingItems.map(\.uri), Array(likedSongs[1...20]))
    }

    /// On a busy machine a play can reach its lookup long after the test starts waiting for
    /// it: here later than the whole budget the old waits had (40 × 25 ms, or 20 turns). The
    /// wait lasts until the lookup is waiting, not for a fixed number of turns (#535).
    func testWaitingForALookupOutlastsAPlayThatReachesThePlayerLate() async throws {
        let player = ScriptedAppleMusicPlayer()
        player.holdLookups = true
        let provider = AppleMusicPlaybackProvider(player: player)
        let late = Task {
            // What the busy machine did: the play is scheduled, then runs much later.
            try await Task.sleep(for: .milliseconds(1_500))
            try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        }
        await Self.waitForLookups(1, on: player)
        XCTAssertEqual(player.waitingLookups, ["play \(Self.uris[0])"])
        player.releaseLookups()
        try await late.value
        XCTAssertEqual(player.commands, ["play"])
    }

    /// A slow play is replaced by a quick one while the panel is reading the queue. The read
    /// shows the newer play's list as soon as that play is in, without waiting for the
    /// replaced play's lookup to end.
    func testAReadDuringAReplacedPlayShowsTheNewerPlay() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        player.holdLookups = true
        let slow = Task { try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x") }
        await Self.waitForLookups(1, on: player)

        var upcoming: [String]?
        let read = await Self.startRead { upcoming = try await provider.fetchQueue().queue.compactMap(Self.uri) }
        XCTAssertNil(upcoming, "the read waits for the play that is still looking up its songs")

        player.holdLookups = false
        let newer = ["applemusic:song:n1", "applemusic:song:n2", "applemusic:song:n3"]
        try await provider.play(.items(uris: newer, startURI: nil), deviceID: "x")
        try await read.value
        XCTAssertEqual(upcoming, Array(newer.dropFirst()))
        XCTAssertEqual(player.waitingLookups.count, 1, "the replaced play is still looking up")

        player.releaseLookups()
        _ = try? await slow.value
        let after = try await provider.fetchQueue().queue.compactMap(Self.uri)
        XCTAssertEqual(after, Array(newer.dropFirst()), "the replaced play finishing late changes nothing")
    }

    /// A play whose lookup never finishes doesn't hold the read for good: disconnecting lets it
    /// go, and so does the wait limit.
    func testAReadDoesNotWaitForAStalledPlayForever() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player, queueReadWaitLimit: .milliseconds(50))
        player.holdLookups = true
        let stalled = Task { try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x") }
        await Self.waitForLookups(1, on: player)

        // The wait limit passes while the lookup still hangs.
        _ = try await provider.fetchQueue()
        XCTAssertEqual(player.waitingLookups.count, 1, "the read came back while the play still looks up")

        // Disconnecting releases a waiting read at once.
        let patient = AppleMusicPlaybackProvider(player: player, queueReadWaitLimit: .seconds(600))
        let slow = Task { try await patient.play(.items(uris: Self.uris, startURI: nil), deviceID: "x") }
        await Self.waitForLookups(2, on: player)
        var returned = false
        let read = await Self.startRead {
            _ = try await patient.fetchQueue()
            returned = true
        }
        XCTAssertFalse(returned)
        try await patient.disconnectPlayer(generation: .initial)
        try await read.value
        XCTAssertTrue(returned)

        // A cancelled read lets go too.
        let again = Task { try await patient.play(.items(uris: Self.uris, startURI: nil), deviceID: "x") }
        await Self.waitForLookups(3, on: player)
        let cancelled = await Self.startRead { _ = try await patient.fetchQueue() }
        cancelled.cancel()
        _ = try? await cancelled.value

        player.releaseLookups()
        _ = try? await stalled.value
        _ = try? await slow.value
        _ = try? await again.value
    }

    /// The play outlasts the read's wait: the panel shows the queue from before, and the list
    /// the play started as soon as the play is in, without another trigger (the app is in the
    /// background, so there's no poll).
    func testAPlayThatOutlastsTheWaitShowsItsListOnceItIsIn() async throws {
        let likedSongs = (1...2_543).map { "applemusic:song:\($0)" }
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player, queueReadWaitLimit: .milliseconds(50))
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        session.handle(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))
        let queue = QueueViewModel(provider: provider, playbackSession: session)
        queue.setAppActive(false)

        player.holdLookups = true
        let play = Task { try await provider.play(.items(uris: likedSongs, startURI: nil), deviceID: "x") }
        await waitUntil("the play looking up its songs", changes: player.changes) { !player.waitingLookups.isEmpty }
        await Self.openPanel(queue)
        XCTAssertTrue(queue.upcomingItems.isEmpty, "the wait ran out while the play still looks up")

        player.releaseLookups()
        try await play.value
        await waitUntil("the started list in the panel", changes: queue.$upcomingItems) { !queue.upcomingItems.isEmpty }
        XCTAssertEqual(queue.upcomingItems.map(\.uri), Array(likedSongs[1...20]))
    }

    /// What showing the panel does (``QueueViewModel/setPanelVisible(_:)``), awaited.
    private static func openPanel(_ queue: QueueViewModel) async {
        queue.isPanelVisible = true
        await queue.requestQueueRefresh(trigger: .event, allowsHiddenPanel: false)
    }

    // MARK: - Queue book (the live player's queue rules)

    private typealias Book = AppleMusicQueueBook

    private static func row(_ name: String, title: String? = nil) -> Book.Row {
        Book.Row(uri: "applemusic:song:\(name)", title: title ?? name)
    }

    /// Runs one add through the book as the live player does: plan, insert at the planned
    /// position (or right after the current entry), record.
    private static func add(_ row: Book.Row, to queue: inout [Book.Row], current: Int?, book: inout Book) {
        let plan = book.planAdd(row, currentIndex: current, entryCount: queue.count)
        queue.insert(row, at: plan.index ?? (current.map { $0 + 1 } ?? queue.count))
        book.finishAdd(plan)
    }

    /// Spotify keeps added songs ahead of the rest in the order they were added, also once
    /// the first of them plays: adding a, b, playing a, then adding c plays b before c.
    func testAddedSongsStayInOrderAfterTheFirstOneStarts() {
        var queue = ["0", "1", "2"].map { Self.row($0) }
        var book = Book()
        book.replace(with: queue)
        XCTAssertTrue(
            book.planAdd(Self.row("a"), currentIndex: 0, entryCount: 3).isAfterCurrent,
            "the first add uses MusicKit's own insert after the current song")
        Self.add(Self.row("a"), to: &queue, current: 0, book: &book)
        Self.add(Self.row("b"), to: &queue, current: 0, book: &book)
        XCTAssertFalse(
            book.planAdd(Self.row("x"), currentIndex: 0, entryCount: 5).isAfterCurrent,
            "the next goes to a position past the first")
        XCTAssertEqual(queue.map(\.title), ["0", "a", "b", "1", "2"])
        // a plays.
        Self.add(Self.row("c"), to: &queue, current: 1, book: &book)
        XCTAssertEqual(queue.map(\.title), ["0", "a", "b", "c", "1", "2"], "with a playing, c goes after b")
        // c plays: no added song is ahead any more.
        Self.add(Self.row("d"), to: &queue, current: 3, book: &book)
        XCTAssertEqual(queue.map(\.title), ["0", "a", "b", "c", "d", "1", "2"])
        // The book followed every insert, so each position still names its row.
        for (index, row) in queue.enumerated() {
            XCTAssertEqual(book.rowURI(at: index, title: row.title), row.uri)
        }
    }

    /// Spotify keeps added songs that haven't played when something else starts: they play
    /// right after the new first song, and a later add still goes after them.
    func testAddedSongsSurviveANewPlay() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        try await provider.enqueue(uri: "applemusic:song:a", deviceID: "x")
        try await provider.enqueue(uri: "applemusic:song:b", deviceID: "x")
        try await provider.skipToNext(deviceID: "x")
        player.advance(by: 1)  // a plays now; b is still ahead

        try await provider.play(
            .items(uris: ["applemusic:song:n1", "applemusic:song:n2"], startURI: nil), deviceID: "x")
        try await provider.enqueue(uri: "applemusic:song:c", deviceID: "x")

        let state = try await provider.fetchPlaybackState()
        XCTAssertEqual(state?.item.flatMap(Self.uri), "applemusic:song:n1")
        let upcoming = try await provider.fetchQueue().queue.compactMap(Self.uri)
        XCTAssertEqual(upcoming, ["applemusic:song:b", "applemusic:song:c", "applemusic:song:n2"])
    }

    func testTheBookCarriesOnlyTheAddedSongsStillAhead() {
        var book = Book()
        var queue = ["0", "1", "2"].map { Self.row($0) }
        book.replace(with: queue)
        XCTAssertNil(book.addedAhead(of: 0))
        Self.add(Self.row("a"), to: &queue, current: 0, book: &book)
        Self.add(Self.row("b"), to: &queue, current: 0, book: &book)
        XCTAssertEqual(book.addedAhead(of: 0), 1..<3)
        XCTAssertEqual(book.addedAhead(of: 1), 2..<3, "a is playing")
        XCTAssertNil(book.addedAhead(of: 2), "b is playing: nothing added is ahead")
        XCTAssertNil(book.addedAhead(of: nil))
        XCTAssertNil(book.addedAhead(of: 3), "playback moved past the added songs")
        XCTAssertNil(book.addedAhead(of: 40))

        // With shuffle on the carried songs go in after the reshuffle: the run is marked then.
        var shuffled = Book()
        shuffled.replace(with: [])
        shuffled.forgetPositions()
        shuffled.markAdded(start: 3, count: 2)
        XCTAssertEqual(
            shuffled.planAdd(Self.row("c"), currentIndex: 2, entryCount: 8).index, 5,
            "a later add goes after the carried songs")
        shuffled.markAdded(start: 3, count: 0)
        XCTAssertNil(shuffled.added)

        book.replace(with: ["n0", "b", "n1"].map { Self.row($0) }, carryingAdded: 1, after: 0)
        XCTAssertEqual(book.added, Book.AddedRun(start: 1, count: 1))
        XCTAssertEqual(book.planAdd(Self.row("c"), currentIndex: 0, entryCount: 3).index, 2)
    }

    /// Nothing is current: MusicKit's own insert starts a queue, and the book knows that one
    /// row only if the queue was empty.
    func testAnAddWithNothingCurrentStartsAQueue() {
        var book = Book()
        let first = book.planAdd(Self.row("a"), currentIndex: nil, entryCount: 0)
        XCTAssertNil(first.index)
        XCTAssertTrue(first.isAfterCurrent)
        book.finishAdd(first)
        XCTAssertEqual(book.rowURI(at: 0, title: "a"), "applemusic:song:a")

        var unknown = Book()
        unknown.finishAdd(unknown.planAdd(Self.row("b"), currentIndex: nil, entryCount: 3))
        XCTAssertNil(unknown.rowURI(at: 0, title: "b"), "a queue the book didn't build: no positions")
    }

    /// Shuffle reorders what plays next, so after turning it on an add goes right after the
    /// current song and no position is trusted any more.
    func testShuffleForgetsThePositions() {
        var queue = ["0", "1", "2"].map { Self.row($0) }
        var book = Book()
        book.replace(with: queue)
        Self.add(Self.row("a"), to: &queue, current: 0, book: &book)
        Self.add(Self.row("b"), to: &queue, current: 0, book: &book)
        book.forgetPositions()
        let plan = book.planAdd(Self.row("c"), currentIndex: 0, entryCount: queue.count)
        XCTAssertEqual(plan.index, 1)
        XCTAssertTrue(plan.isAfterCurrent)
        XCTAssertNil(book.rowURI(at: 1, title: "a"))
    }

    /// A play that replaces the queue while an add waits for MusicKit wins: the add's stale
    /// positions are dropped.
    func testAnAddFinishingAfterANewPlayKeepsTheNewQueuesBook() {
        var book = Book()
        book.replace(with: ["0", "1", "2"].map { Self.row($0) })
        let plan = book.planAdd(Self.row("a"), currentIndex: 0, entryCount: 3)
        let newQueue = ["n0", "n1"].map { Self.row($0) }
        book.replace(with: newQueue)
        book.finishAdd(plan)
        XCTAssertNil(book.added)
        XCTAssertEqual(book.rows, newQueue)
        XCTAssertEqual(book.planAdd(Self.row("b"), currentIndex: 0, entryCount: 2).index, 1)
    }

    /// #920, as `stop()` runs it: an add made in a session that ended (sign-out, switching
    /// services) finishes after the next session's book has had as many plays as the old one.
    /// The late add must not be recorded in the new queue's book.
    func testAnAddFinishingAfterAStopAndANewPlayKeepsTheNewSessionsBook() {
        var book = Book()
        book.replace(with: ["0", "1", "2"].map { Self.row($0) })
        let plan = book.planAdd(Self.row("old"), currentIndex: 0, entryCount: 3)

        book = Book()  // stop()
        let newQueue = ["n0", "n1", "n2"].map { Self.row($0) }
        book.replace(with: newQueue)
        let newSession = book

        XCTAssertFalse(book.finishAdd(plan))
        XCTAssertEqual(book, newSession)
        XCTAssertNil(book.added)
        XCTAssertEqual(book.rows, newQueue)
        XCTAssertNil(book.rowURI(at: 1, title: "old"))
        XCTAssertEqual(book.planAdd(Self.row("b"), currentIndex: 0, entryCount: 3).index, 1)
    }

    /// A refused start gives back the book it replaced: an add planned against the started
    /// queue, finishing after that, must not be taken by the book given back, however many
    /// times either one was changed.
    func testAnAddPlannedAgainstARefusedStartIsNotTakenByTheBookGivenBack() {
        var book = Book()
        book.replace(with: ["0", "1", "2"].map { Self.row($0) })
        let previous = book
        book.replace(with: ["s0", "s1"].map { Self.row($0) })
        let plan = book.planAdd(Self.row("late"), currentIndex: 0, entryCount: 2)

        book = previous
        book.forgetPendingAdds()
        let givenBack = book

        XCTAssertFalse(book.finishAdd(plan))
        XCTAssertEqual(book, givenBack)
    }

    /// #743, as `play` runs it with shuffle off: an Add to Queue finishes while the start runs,
    /// MusicKit refuses the queue and the start sets it again from the pressed song, so the
    /// book goes back to the album's own, moved up. My song still sits right after the pressed
    /// one, and the book counts it as added again: the next add goes behind it and its row
    /// stays where it is.
    func testASongAddedWhileARefusedStartRanStaysInTheAddedRun() {
        let album = (1...20).map { Self.row("t\($0)") }
        var book = Book()
        book.replace(with: album, carryingAdded: 0, after: 12)
        let startedBook = book
        var queue = album
        Self.add(Self.row("added"), to: &queue, current: 12, book: &book)
        book = startedBook
        book.dropFirst(12)
        let titles = ["t13", "added"] + (14...20).map { "t\($0)" }

        book.noteOwnAhead(titles: titles, currentIndex: 0, own: ["added"]) { $0 == 1 ? Self.row("added") : nil }

        XCTAssertEqual(book.addedAhead(of: 0), 1..<2)
        XCTAssertEqual(book.rows.map(\.title), titles)
        XCTAssertEqual(book.rowURI(at: 1, title: "added"), Self.row("added").uri)
        XCTAssertEqual(book.planAdd(Self.row("b"), currentIndex: 0, entryCount: titles.count).index, 2)
    }

    /// When the book already holds the add (MusicKit took the queue at once), counting again
    /// changes nothing.
    func testCountingSongsAddedDuringAStartTwiceChangesNothing() {
        var book = Book()
        book.replace(with: ["p", "1", "2"].map { Self.row($0) })
        var queue = ["p", "1", "2"].map { Self.row($0) }
        Self.add(Self.row("added"), to: &queue, current: 0, book: &book)
        let recorded = book

        book.noteOwnAhead(titles: queue.map(\.title), currentIndex: 0, own: ["added"]) { _ in nil }

        XCTAssertEqual(book, recorded)
    }

    /// Songs carried into the new queue lead the run; a song added during the start sits behind
    /// them and joins the same run.
    func testASongAddedDuringAStartJoinsTheCarriedSongsRun() {
        var book = Book()
        book.replace(with: ["p", "c1", "c2", "1"].map { Self.row($0) }, carryingAdded: 2, after: 0)

        book.noteOwnAhead(titles: ["p", "c1", "c2", "added", "1"], currentIndex: 0, own: ["added"]) {
            $0 == 3 ? Self.row("added") : nil
        }

        XCTAssertEqual(book.addedAhead(of: 0), 1..<4)
        XCTAssertEqual(book.rows.map(\.title), ["p", "c1", "c2", "added", "1"])
    }

    /// #743, as the player runs an Add to Queue that MusicKit takes long over: the session
    /// ends (sign-out, switching services) while it waits, and MusicKit keeps its old queue
    /// after a stop, so the song still sits next there. The add finishes into the new session's
    /// empty book: it isn't noted, nothing is counted as added, and the next play carries none
    /// of the ended session's songs.
    func testAnAddFinishingAfterAStopStaysOutOfTheAddedRun() {
        var own = AppleMusicOwnAdds()
        var book = Book()
        book.replace(with: ["p", "1", "2"].map { Self.row($0) })
        own.startBegan()
        let ticket = own.ticket
        let plan = book.planAdd(Self.row("late"), currentIndex: 0, entryCount: 3)

        own.stopped()
        book = Book()
        let recorded = book.finishAdd(plan)
        let counts = own.added("late", ticket: ticket)
        if counts, !recorded {
            book.noteOwnAhead(titles: ["p", "late", "1", "2"], currentIndex: 0, own: own.titles) { _ in nil }
        }

        XCTAssertFalse(counts)
        XCTAssertEqual(own.titles, [])
        XCTAssertNil(book.added)
        XCTAssertNil(book.addedAhead(of: 0), "the next play carries nothing")
    }

    /// A start in between doesn't end the session: an add that finishes after it is still mine.
    func testAnAddFinishingAfterANewStartStillCounts() {
        var own = AppleMusicOwnAdds()
        own.startBegan()
        let ticket = own.ticket
        own.startBegan()
        XCTAssertTrue(own.added("added", ticket: ticket))
        XCTAssertEqual(own.titles, ["added"])
    }

    /// A song I added that no longer sits right after the current one (it went into the queue
    /// the start replaced) isn't counted: an album song with another title is next.
    func testASongAddedDuringAStartThatIsGoneIsNotCounted() {
        var book = Book()
        book.replace(with: ["p", "1", "2"].map { Self.row($0) })
        let before = book

        book.noteOwnAhead(titles: ["p", "1", "2"], currentIndex: 0, own: ["added"]) { _ in nil }

        XCTAssertEqual(book, before)
    }

    /// A slow play (a long playlist's lookup) that finishes after a newer play must not take
    /// the queue back.
    func testAnOlderPlayFinishingLateDoesNotReplaceTheNewerOne() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        player.holdLookups = true
        let slow = Task { try await provider.play(.items(uris: Self.uris, startURI: Self.uris[0]), deviceID: "x") }
        await Self.waitForLookups(1, on: player)
        XCTAssertEqual(player.waitingLookups, ["play \(Self.uris[0])"])

        player.holdLookups = false
        try await provider.play(.items(uris: ["applemusic:song:new"], startURI: nil), deviceID: "x")
        player.releaseLookups()
        do {
            try await slow.value
            XCTFail("the overtaken play should give up")
        } catch is CancellationError {}

        let state = try await provider.fetchPlaybackState()
        XCTAssertEqual(state?.item.flatMap(Self.uri), "applemusic:song:new")
    }

    /// Two adds made back to back land in that order even when the first waits for its lookup.
    func testAddsLandInOrderWhenTheFirstWaitsForItsLookup() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.holdLookups = true
        let first = Task { try await provider.enqueue(uri: "applemusic:song:a", deviceID: "x") }
        let second = Task { try await provider.enqueue(uri: "applemusic:song:b", deviceID: "x") }
        await Self.waitForLookups(1, on: player)
        await Self.settle()
        XCTAssertEqual(player.waitingLookups, ["enqueue applemusic:song:a"], "b waits until a is in")

        player.releaseLookups()
        await waitUntil("b looking up its song", changes: player.changes) {
            player.waitingLookups == ["enqueue applemusic:song:b"]
        }
        player.releaseLookups()
        try await first.value
        try await second.value

        let upcoming = try await provider.fetchQueue().queue.compactMap(Self.uri)
        XCTAssertEqual(Array(upcoming.prefix(3)), ["applemusic:song:a", "applemusic:song:b", Self.uris[1]])
    }

    /// An add made while a play still looks its songs up goes into the queue that play starts,
    /// not into the old one it is about to replace.
    func testAnAddDuringAPendingPlayLandsInTheNewQueue() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.holdLookups = true
        let newPlaylist = ["applemusic:song:b1", "applemusic:song:b2"]
        let play = Task { try await provider.play(.items(uris: newPlaylist, startURI: nil), deviceID: "x") }
        await Self.waitForLookups(1, on: player)
        let add = Task { try await provider.enqueue(uri: "applemusic:song:x", deviceID: "x") }
        await Self.settle()
        XCTAssertEqual(player.waitingLookups, ["play applemusic:song:b1"], "the add waits for the play")

        player.releaseLookups()
        try await play.value
        await waitUntil("the add looking up its song", changes: player.changes) {
            player.waitingLookups == ["enqueue applemusic:song:x"]
        }
        player.releaseLookups()
        try await add.value

        let state = try await provider.fetchPlaybackState()
        XCTAssertEqual(state?.item.flatMap(Self.uri), "applemusic:song:b1")
        let upcoming = try await provider.fetchQueue().queue.compactMap(Self.uri)
        XCTAssertEqual(upcoming, ["applemusic:song:x", "applemusic:song:b2"])
    }

    /// Two entries that look the same (title, artist and length) keep the rows they were queued
    /// from: the queue position decides, as long as the entry there still shows that title.
    func testLookAlikeEntriesKeepTheRowsTheyWereQueuedFrom() {
        var book = Book()
        book.replace(with: [Self.row("standard", title: "Halo"), Self.row("deluxe", title: "Halo")])
        XCTAssertEqual(book.rowURI(at: 0, title: "Halo"), "applemusic:song:standard")
        XCTAssertEqual(book.rowURI(at: 1, title: "Halo"), "applemusic:song:deluxe")
        XCTAssertNil(book.rowURI(at: 1, title: "Single Ladies"), "the queue changed under us: fall back to the keys")
        XCTAssertNil(book.rowURI(at: 2, title: "Halo"))
        XCTAssertNil(book.rowURI(at: nil, title: "Halo"))
    }

    /// Shuffle reorders the queue, so positions stop counting, but the entries keep their ids:
    /// noted before the shuffle, the id still finds the right one of two look-alike rows.
    func testLookAlikeEntriesKeepTheirRowsThroughShuffle() {
        var book = Book()
        book.replace(with: [Self.row("standard", title: "Halo"), Self.row("deluxe", title: "Halo")])
        book.noteEntries(ids: ["e1", "e2"], titles: ["Halo", "Halo"])
        book.forgetPositions()
        // Shuffled: e2 now sits first.
        XCTAssertEqual(book.rowURI(entryID: "e2", at: 0, title: "Halo"), "applemusic:song:deluxe")
        XCTAssertEqual(book.rowURI(entryID: "e1", at: 1, title: "Halo"), "applemusic:song:standard")
        XCTAssertNil(book.rowURI(entryID: "e9", at: 0, title: "Halo"), "unknown id, no positions: the keys decide")
        book.replace(with: [])
        XCTAssertNil(book.rowURI(entryID: "e1", at: nil, title: "Halo"), "a new play forgets the old ids")
    }

    /// After shuffle the ids give the positions back, so a look-alike song added then still
    /// gets its own row.
    func testALookAlikeAddedAfterShuffleKeepsItsRow() {
        var book = Book()
        book.replace(with: [Self.row("standard", title: "Halo"), Self.row("x"), Self.row("y")])
        book.noteEntries(ids: ["e1", "e2", "e3"], titles: ["Halo", "x", "y"])
        book.forgetPositions()
        // Shuffled: [y, Halo, x], Halo (e1) plays.
        book.noteEntries(ids: ["e3", "e1", "e2"], titles: ["y", "Halo", "x"])
        let plan = book.planAdd(Self.row("deluxe", title: "Halo"), currentIndex: 1, entryCount: 3)
        XCTAssertEqual(plan.index, 2)
        book.finishAdd(plan)
        // The added entry still has MusicKit's temporary id: its position decides.
        XCTAssertEqual(book.rowURI(entryID: "temp", at: 2, title: "Halo"), "applemusic:song:deluxe")
        XCTAssertEqual(book.rowURI(entryID: "e1", at: 1, title: "Halo"), "applemusic:song:standard")
        // Its final id is noted by position on the next read and finds it from then on.
        book.noteEntries(ids: ["e3", "e1", "final", "e2"], titles: ["y", "Halo", "Halo", "x"])
        XCTAssertEqual(book.rowURI(entryID: "final", at: nil, title: "Halo"), "applemusic:song:deluxe")
    }

    /// Two recordings with the same title and artist are told apart by their length; one
    /// recording whose length reads slightly differently still matches on title and artist.
    func testQueuedEntriesWithTheSameTitleAndArtistKeepTheirOwnRows() {
        let keys = MusicKitApplicationPlayer.entryKeys
        let standard = keys("Halo", "Beyoncé", 261)
        let deluxe = keys("Halo", "Beyoncé", 284)
        XCTAssertNotEqual(standard.first, deluxe.first)
        XCTAssertEqual(standard.last, deluxe.last)
        XCTAssertEqual(keys("Halo", "Beyoncé", nil), [standard.last!])
    }

    /// Only for showing that something did *not* happen: a few turns for it to go wrong in.
    private static func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    /// Waits until `count` lookups wait in the scripted player, however late they start.
    private static func waitForLookups(
        _ count: Int,
        on player: ScriptedAppleMusicPlayer,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        await waitUntil("\(count) lookups waiting", changes: player.changes, file: file, line: line) {
            player.waitingLookups.count >= count
        }
        XCTAssertEqual(player.waitingLookups.count, count, file: file, line: line)
    }

    /// Starts a queue read and returns once it waits for the play. The read registers its wait
    /// in its first turn on the main actor, before it suspends, and only then does this resume.
    private static func startRead(_ read: @escaping @MainActor () async throws -> Void) async -> Task<Void, Error> {
        let asked = AsyncSignal()
        let task = Task { @MainActor in
            asked.signal()
            try await read()
        }
        await asked.wait()
        return task
    }

    func testMusicKitFailuresSurfaceAsAppleMusicErrors() async {
        let player = ScriptedAppleMusicPlayer()
        player.failure = URLError(.notConnectedToInternet)
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        session.setConnectionState(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))

        await session.play(uri: Self.uris[0])

        guard case .error(let displayError) = session.connectionState else {
            return XCTFail("Expected an error, got \(session.connectionState)")
        }
        XCTAssertEqual(displayError.message, SpotiglassL10n.string("error.playback.appleMusic.failed"))
        XCTAssertFalse(displayError.message.contains("Spotify"))
    }

    /// A play that fails with a MusicKit request that printed its headers (#927): the
    /// "play(uri:) failed" and "playFromPlaylist failed" lines say what failed, without the user
    /// token or the developer token.
    func testAFailedPlayIsLoggedWithoutTheTokens() async throws {
        let userToken = "AmUserTok927\(UUID().uuidString.prefix(8))"
        let developerToken = "devTok927\(UUID().uuidString.prefix(8))"
        let player = ScriptedAppleMusicPlayer()
        // How MusicKitApplicationPlayer wraps a MusicKit failure: its print as the detail.
        player.failure = MusicPlaybackError(
            service: .appleMusic, reason: .failed,
            detail:
                #"request failed: GET https://api.music.apple.com/v1/me/library ["Music-User-Token": "\#(userToken)", "Authorization": "Bearer \#(developerToken)", "Accept": "application/json"]"#
        )
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        session.setConnectionState(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))
        let playBefore = try SpotiglassLogReader.lines(containing: "play(uri:) failed")
        let listBefore = try SpotiglassLogReader.lines(containing: "playFromPlaylist failed")

        await session.play(uri: Self.uris[0])
        session.setConnectionState(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))
        await session.playFromPlaylist(clickedURI: Self.uris[1], playableURIs: Self.uris)

        let playLine = try XCTUnwrap(
            SpotiglassLogReader.lines(containing: "play(uri:) failed").first { !playBefore.contains($0) },
            "the failed play is logged")
        let listLine = try XCTUnwrap(
            SpotiglassLogReader.lines(containing: "playFromPlaylist failed").first { !listBefore.contains($0) },
            "the failed list play is logged")
        for line in [playLine, listLine] {
            XCTAssertTrue(line.contains("request failed"), line)
            XCTAssertTrue(line.contains("api.music.apple.com"), line)
            XCTAssertTrue(line.contains("Accept"), line)
        }
        XCTAssertTrue(try SpotiglassLogReader.lines(containing: userToken).isEmpty, playLine + "\n" + listLine)
        XCTAssertTrue(try SpotiglassLogReader.lines(containing: developerToken).isEmpty, playLine + "\n" + listLine)
    }

    /// A cancelled MusicKit request (a newer queue edit replaced it) must not put up a banner.
    /// The queue's banner skips a cancelled request by its type, or, for a network failure, by
    /// the English word "cancelled" in its sentence, so with the app in German the sentence alone
    /// would not be enough (#365).
    func testACancelledMusicKitRequestStaysQuietInEveryLanguage() throws {
        let store = try ViewTestHost.makeSettingsStore()
        SpotiglassL10n.settingsStore = store
        defer { SpotiglassL10n.settingsStore = nil }
        for language in [AppLanguage.english, .german, .spanish] {
            try store.mutate { $0.appearance.language = language }
            let mapped = MusicKitApplicationPlayer.mappedError(URLError(.cancelled))
            XCTAssertTrue(mapped is CancellationError, "\(language): \(mapped)")
            XCTAssertNil(
                QueueViewModel.displayError(for: mapped, service: .appleMusic),
                "\(language): a cancelled request put up a banner")
        }
        // A real connection failure still reaches the listener, as an Apple Music error that
        // carries the app's own sentence in the app's language, not the system's.
        let timedOut = MusicKitApplicationPlayer.mappedError(URLError(.timedOut))
        XCTAssertEqual((timedOut as? MusicPlaybackError)?.service, .appleMusic)
        XCTAssertEqual(
            (timedOut as? MusicPlaybackError)?.reason,
            .network(SpotiglassL10n.string("appleMusic.error.network.message")))
        XCTAssertEqual(
            SpotiglassL10n.string("appleMusic.error.network.message"),
            SpotiglassL10n.string("appleMusic.error.network.message", locale: Locale(identifier: "es")),
            "the sentence should be in the app's last language, Spanish")
        XCTAssertNotNil(QueueViewModel.displayError(for: timedOut, service: .appleMusic))
    }

    // MARK: - Songs this Mac won't play (#429)

    /// The first songs of "Your top tracks" as they came from MusicKit when #429 was reported.
    /// On a Mac that only allows clean music, MusicKit refused the explicit one with
    /// `MPMusicPlayerControllerErrorDomain` code 6 and the whole list failed with "try again".
    private static func topTracks() throws -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        try [
            AppleMusicFixtures.song(id: "1712562731", title: "Slowww"),
            AppleMusicFixtures.song(id: "1772940995", title: "Poesia Acústica #12 Pra Sempre", explicit: true),
            AppleMusicFixtures.song(id: "1689834069", title: "Te Peço Pra Ficar"),
            AppleMusicFixtures.song(id: "1880570626", title: "7:44", explicit: true),
        ].map { (AppleMusicItemMapping.track($0).uri, MusicPlayer.Queue.Entry($0)) }
    }

    func testAMacThatOnlyAllowsCleanMusicPlaysTheCleanSongsOfAList() throws {
        let songs = try Self.topTracks()
        let kept = try MusicKitApplicationPlayer.leavingOutBlocked(
            songs, startURI: "applemusic:song:1712562731", explicitBlocked: true
        )
        XCTAssertEqual(kept.map(\.uri), ["applemusic:song:1712562731", "applemusic:song:1689834069"])
        // A list started from its header leaves them out too.
        XCTAssertEqual(
            try MusicKitApplicationPlayer.leavingOutBlocked(songs, startURI: nil, explicitBlocked: true).count, 2)
        // Without the restriction nothing changes.
        XCTAssertEqual(
            try MusicKitApplicationPlayer.leavingOutBlocked(songs, startURI: nil, explicitBlocked: false).map(\.uri),
            songs.map(\.uri)
        )
    }

    func testAnExplicitSongOnAMacThatOnlyAllowsCleanMusicSaysWhy() throws {
        let songs = try Self.topTracks()
        XCTAssertThrowsError(
            try MusicKitApplicationPlayer.leavingOutBlocked(
                songs, startURI: "applemusic:song:1772940995", explicitBlocked: true
            )
        ) { error in
            XCTAssertEqual((error as? MusicPlaybackError)?.reason, .explicitContentRestricted)
        }
        // A list of only explicit songs (an album) has nothing to play.
        XCTAssertThrowsError(
            try MusicKitApplicationPlayer.leavingOutBlocked(
                songs.filter { $0.uri.hasSuffix("0995") || $0.uri.hasSuffix("0626") }, startURI: nil,
                explicitBlocked: true
            )
        ) { error in
            XCTAssertEqual((error as? MusicPlaybackError)?.reason, .explicitContentRestricted)
        }

        let display = PlaybackSessionViewModel.displayError(
            for: MusicPlaybackError(service: .appleMusic, reason: .explicitContentRestricted)
        )
        XCTAssertEqual(display.title, SpotiglassL10n.string("error.playback.appleMusic.explicit.title"))
        XCTAssertEqual(display.message, SpotiglassL10n.string("error.playback.appleMusic.explicit.message"))
        XCTAssertNil(display.action, "Reconnecting doesn't change what this Mac allows")
    }

    /// Songs added with Add to queue before the Mac started blocking explicit music come along
    /// into the next queue; the explicit ones would stop it there, so they are dropped quietly.
    func testSongsAddedBeforeTheRestrictionLeaveOutTheExplicitOnes() throws {
        let added = try Self.topTracks()
        XCTAssertEqual(
            MusicKitApplicationPlayer.droppingBlocked(added, explicitBlocked: true).map(\.uri),
            ["applemusic:song:1712562731", "applemusic:song:1689834069"]
        )
        // Only explicit ones added: nothing comes along, and the new queue still plays.
        XCTAssertTrue(
            MusicKitApplicationPlayer.droppingBlocked(
                added.filter { $0.uri.hasSuffix("0995") || $0.uri.hasSuffix("0626") }, explicitBlocked: true
            ).isEmpty)
        XCTAssertEqual(MusicKitApplicationPlayer.droppingBlocked(added, explicitBlocked: false).count, added.count)
    }

    /// A saved explicit song has no rating of its own on macOS (#518). Once its catalog
    /// release's rating is known, the clean-only filter leaves it out like a catalog one; before
    /// the fix it got past and was queued.
    func testAMacThatOnlyAllowsCleanMusicLeavesOutSavedExplicitSongs() async throws {
        AppleMusicContentRatings.shared.resetSharedStateForTesting()
        let saved = try AppleMusicFixtures.song(id: "i.5180041", title: "Paper Lanterns", catalogID: "9518041")
        let clean = try AppleMusicFixtures.song(id: "i.5180042", title: "Low Tide", catalogID: "9518042")
        await AppleMusicContentRatings.shared.resolve(
            [saved, clean], lookup: { _ in ["9518041": .init(isExplicit: true), "9518042": .init(isExplicit: false)] },
            library: nil)
        let songs = [saved, clean].map { (AppleMusicItemMapping.track($0).uri, MusicPlayer.Queue.Entry($0)) }

        XCTAssertEqual(
            try MusicKitApplicationPlayer.leavingOutBlocked(songs, startURI: nil, explicitBlocked: true).map(\.uri),
            ["applemusic:song:i.5180042"]
        )
        XCTAssertThrowsError(
            try MusicKitApplicationPlayer.leavingOutBlocked(
                songs, startURI: "applemusic:song:i.5180041", explicitBlocked: true
            )
        ) { error in
            XCTAssertEqual((error as? MusicPlaybackError)?.reason, .explicitContentRestricted)
        }
        XCTAssertEqual(
            MusicKitApplicationPlayer.droppingBlocked(songs, explicitBlocked: true).map(\.uri),
            ["applemusic:song:i.5180042"])
    }

    /// With clean-only on, a saved song whose release's rating couldn't be read (offline, a
    /// catalog error) is left out like an explicit one: a failed lookup mustn't open up the
    /// restriction. An upload names no release, so it plays as before.
    func testAMacThatOnlyAllowsCleanMusicLeavesOutSavedSongsWhoseRatingIsUnknown() async throws {
        AppleMusicContentRatings.shared.resetSharedStateForTesting()
        let saved = try AppleMusicFixtures.song(id: "i.5180061", title: "Paper Lanterns", catalogID: "9518061")
        let upload = try AppleMusicFixtures.song(id: "i.5180062", title: "Voice Memo Demo")
        await AppleMusicContentRatings.shared.resolve(
            [saved, upload],
            lookup: { _ in throw URLError(.notConnectedToInternet) },
            library: nil
        )
        let songs = [saved, upload].map { (AppleMusicItemMapping.track($0).uri, MusicPlayer.Queue.Entry($0)) }

        XCTAssertEqual(
            MusicKitApplicationPlayer.droppingBlocked(songs, explicitBlocked: true).map(\.uri),
            ["applemusic:song:i.5180062"]
        )
        XCTAssertEqual(MusicKitApplicationPlayer.droppingBlocked(songs, explicitBlocked: false).count, 2)
        // The label reads as before: unknown isn't shown as explicit.
        XCTAssertFalse(AppleMusicItemMapping.track(saved).isExplicit)
    }

    /// With clean-only on, songs whose rating stays unknown after the lookups are left out too: a
    /// playlist row the library read didn't list (a library past the read's bound) and a release
    /// the catalog doesn't list. Neither shows a label. A playlist row of an upload has no release
    /// and plays.
    func testAMacThatOnlyAllowsCleanMusicLeavesOutRowsTheLookupsCouldNotRate() async throws {
        AppleMusicContentRatings.shared.resetSharedStateForTesting()
        let notListed = try AppleMusicFixtures.song(
            id: "5180000000000000071", title: "Paper Lanterns", persistentID: "5180000000000000071")
        let uploadRow = try AppleMusicFixtures.song(
            id: "5180000000000000072", title: "Voice Memo Demo", persistentID: "5180000000000000072")
        let goneFromCatalog = try AppleMusicFixtures.song(id: "i.5180073", title: "Low Tide", catalogID: "9518073")
        let library = [
            try AppleMusicFixtures.song(id: "i.5180072", title: "Voice Memo Demo", persistentID: "5180000000000000072")
        ]
        await AppleMusicContentRatings.shared.resolve(
            [notListed, uploadRow, goneFromCatalog],
            lookup: { _ in [:] },
            library: { _, offset in offset == 0 ? library : [] }
        )
        let songs = [notListed, uploadRow, goneFromCatalog].map {
            (AppleMusicItemMapping.track($0).uri, MusicPlayer.Queue.Entry($0))
        }

        XCTAssertEqual(
            MusicKitApplicationPlayer.droppingBlocked(songs, explicitBlocked: true).map(\.uri),
            ["applemusic:song:5180000000000000072"]
        )
        XCTAssertEqual(
            [notListed, uploadRow, goneFromCatalog].map { AppleMusicItemMapping.track($0).isExplicit },
            [false, false, false])
    }

    // MARK: - Starts MusicKit refuses (#476)

    /// The first songs of "Your top tracks" as MusicKit listed them when #476 was reported:
    /// catalog songs with play parameters. "oh yeah?" is the one that failed.
    private static func refusedTopTracks() throws -> [MusicPlayer.Queue.Entry] {
        try [
            AppleMusicFixtures.song(
                id: "1745213459", title: "ITTY BITTY", artist: "Mishaal Tamer", album: "ITTY BITTY - Single",
                durationMs: 143_000, explicit: true),
            AppleMusicFixtures.song(
                id: "1783862517", title: "Loca Playa", artist: "Santax", album: "Loca Playa", durationMs: 174_000),
            AppleMusicFixtures.song(
                id: "6773775282", title: "oh yeah?", artist: "Steve Lacy", album: "Oh yeah?", durationMs: 170_000,
                explicit: true),
            AppleMusicFixtures.song(
                id: "1838552993", title: "Where's Your Head At", artist: "Eurotripp", album: "Where's Your Head At",
                durationMs: 186_000),
        ].map { MusicPlayer.Queue.Entry($0) }
    }

    private typealias Starts = AppleMusicQueueStarts<String>

    /// One press through `starts`: the pressed queue's rows are `rows`, the rows of what the
    /// player holds now are `holding`.
    private static func press(
        _ starts: Starts,
        _ entries: [MusicPlayer.Queue.Entry],
        at index: Int = 0,
        rows: String,
        holding: String = "P"
    ) async throws -> Starts.Started {
        try await starts.start(entries, at: index, currentRows: holding, rowsPlayed: { _ in rows })
    }

    /// What a press left in the player: "plays" for a start MusicKit took, else what the refused
    /// start gave back.
    private static func outcome(_ work: () async throws -> Starts.Started) async -> String {
        do {
            let started = try await work()
            return "plays, \(started.leftOut) left out"
        } catch let refused as Starts.Refused {
            switch refused.left {
            case .previousQueue(let rows, let leftOutBefore): return "gave back \(rows), \(leftOutBefore) left out"
            case .nothing: return "nothing"
            case .replaced: return "replaced"
            }
        } catch {
            return "failed: \(error)"
        }
    }

    /// P: ITTY BITTY and Loca Playa, ITTY BITTY playing at 0:42.
    private static func playingP(_ player: RefusingQueueStarter) async throws {
        let songs = try refusedTopTracks()
        player.setQueue([songs[0], songs[1]], startingAt: nil)
        try await player.play()
        player.playbackTime = 42
    }

    /// #476: one song pressed on its own (a search result, the palette, a single row). MusicKit
    /// refused such a queue about half the time when it named the start song ("Prepare queue
    /// failed with unexpected start item"), and the bar went to "Paused" at 0:00. A start that is
    /// the first song isn't named, so it plays.
    func testASongPressedOnItsOwnPlays() async throws {
        let ohYeah = try Self.refusedTopTracks()[2]
        let player = RefusingQueueStarter(refusesNamedStart: true)
        let starts = Starts(player: player)

        let started = try await Self.press(starts, [ohYeah], rows: "oh yeah")

        XCTAssertEqual(started.leftOut, 0)
        XCTAssertTrue(starts.holdsQueue(started))
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.namedStarts, [nil], "the first song is never named as the start")
    }

    /// The same refusal with the pressed song further down a list: the start tries again with
    /// the list from the pressed song on, which MusicKit takes, so the song plays.
    func testAPressedRowPlaysWhenMusicKitRefusesTheNamedStart() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusesNamedStart: true)

        let started = try await Self.press(Starts(player: player), songs, at: 2, rows: "top tracks")

        XCTAssertEqual(started.leftOut, 2)
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertEqual(player.entries.map(\.title), ["oh yeah?", "Where's Your Head At"])
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.namedStarts, ["oh yeah?", nil])
    }

    private static func album(_ count: Int) throws -> [MusicPlayer.Queue.Entry] {
        try (1...count).map { number in
            MusicPlayer.Queue.Entry(
                try AppleMusicFixtures.song(
                    id: "\(1_700_000_000 + number)", title: "Track \(number)", artist: "Artist",
                    album: "Album", durationMs: 200_000
                ))
        }
    }

    /// #736, from the log: song 13 of a 20-song album pressed. MusicKit refused the named start,
    /// the retry set the 8 songs from the pressed one on, and MusicKit played it holding only
    /// that one song, so Autoplay followed instead of the rest of the album. The 7 songs it
    /// dropped are added back at the end, in one add, and the fill says what the player holds.
    func testARetriedStartThatKeepsOnlyThePressedSongGetsTheRestOfTheAlbumBack() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        XCTAssertEqual(player.entries.map(\.title), ["Track 13"], "what MusicKit held in the log")
        let fill = await starts.fillIn(started)

        XCTAssertEqual(
            player.namedStarts, ["Track 13", nil], "refused named start, then the retry from the pressed song")
        XCTAssertEqual(player.currentEntry?.title, "Track 13")
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(
            player.entries.map(\.title), (13...20).map { "Track \($0)" },
            "the rest of the album follows the pressed song")
        XCTAssertEqual(player.commands.filter { $0.hasPrefix("add") }, ["add 7 at the end"])
        XCTAssertEqual(started.leftOut, 12)
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// Measured on macOS 27 (#736): right after a start MusicKit takes plays, its queue shows
    /// only the pressed song, and the rest of the album 200 to 500 ms later. Nothing is added:
    /// an add read off that moment would have queued the rest of the album twice.
    func testAStartMusicKitFillsInLaterGetsNothingAdded() async throws {
        let player = RefusingQueueStarter()
        player.showsOnlyThePressedSongUntilSettled = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(17), at: 12, rows: "album")
        XCTAssertEqual(player.entries.map(\.title), ["Track 13"], "what MusicKit showed right after play")
        let fill = await starts.fillIn(started)

        XCTAssertEqual(player.entries.map(\.title), (1...17).map { "Track \($0)" })
        XCTAssertFalse(player.commands.contains { $0.hasPrefix("add") })
        XCTAssertEqual(fill, Starts.Fill(holds: 5, asked: 5))
    }

    /// The same start when adding the dropped songs fails: it still plays, and reports the one
    /// song the player holds instead of the 3 asked for.
    func testARetriedStartReportsWhatThePlayerHoldsWhenTheRestCantBeAdded() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        player.refusesAdds = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.refusedTopTracks(), at: 1, rows: "top tracks")
        let fill = await starts.fillIn(started)

        XCTAssertEqual(player.currentEntry?.title, "Loca Playa")
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(fill, Starts.Fill(holds: 1, asked: 3))
    }

    private static func otherSong(_ title: String) throws -> MusicPlayer.Queue.Entry {
        MusicPlayer.Queue.Entry(
            try AppleMusicFixtures.song(
                id: "\(1_799_000_000 + title.count)", title: title, artist: "Someone", album: "Other",
                durationMs: 180_000
            ))
    }

    /// #736's second click (`entries=9`): Autoplay fills the one-song queue before it settles.
    /// The rest of the album goes right after the pressed song, ahead of Autoplay's songs, so
    /// the album still plays first.
    func testSongsAddedMeanwhileStayBehindTheRestOfTheAlbum() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        try await player.insertEntries(
            [try Self.otherSong("Autoplay A"), try Self.otherSong("Autoplay BB")], afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started)

        XCTAssertEqual(player.entries.map(\.title), (13...20).map { "Track \($0)" } + ["Autoplay A", "Autoplay BB"])
        XCTAssertEqual(player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 7 after current"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// #743: shuffle on, and two songs I had added with Add to Queue are carried into the new
    /// queue: they go in right after the pressed song once it plays. MusicKit kept only the
    /// pressed song, so the rest of the album is put back, behind my two songs and ahead of
    /// Autoplay's, so mine still play next, right after the current song where the added run
    /// starts.
    func testSongsCarriedIntoAShuffledQueueStayAheadOfTheMissingSongs() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)
        let album = try Self.album(20)

        let started = try await starts.start(
            album, at: 12, shuffles: true, currentRows: "P", rowsPlayed: { _ in "album" })
        let carried = [try Self.otherSong("Mine A"), try Self.otherSong("Mine BB")]
        let held = try await starts.insertCarried(carried, into: started)
        XCTAssertTrue(held)
        try await player.insertEntries([try Self.otherSong("Autoplay CCC")], afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started) { ["Mine A", "Mine BB"] }

        XCTAssertEqual(
            player.entries.map(\.title),
            ["Track 13", "Mine A", "Mine BB"] + (14...20).map { "Track \($0)" } + ["Autoplay CCC"])
        XCTAssertEqual(
            player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 7 after current and 2 more"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// Starts `body` and returns once it has run up to where it waits: the test runs on the main
    /// actor too, so it only goes on once the task has stopped running.
    private static func running<T>(_ body: @escaping @MainActor () async throws -> T) async -> Task<T, Error> {
        let running = AsyncSignal()
        let task = Task { @MainActor in
            running.signal()
            return try await body()
        }
        await running.wait()
        return task
    }

    /// #872: Autoplay fills the one-song queue while the start settles, and adds again while
    /// MusicKit takes the album's missing songs in. The fill-in waits in the same line as
    /// Autoplay's adds: it goes in only once MusicKit took Autoplay's song in, and is placed then,
    /// right after the pressed song; Autoplay's next song waits until the album was taken in and
    /// goes behind it. No insert lands right next to another, so the song keeps playing (#613),
    /// and the album plays before both Autoplay songs.
    func testAnAutoplayAddDuringTheFillInNeitherLandsNextToItNorAheadOfTheAlbum() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        player.takesInAddsWhenTold = true
        let starts = Starts(player: player)
        let adds = AppleMusicQueueAdds(changes: player.changes(clock: ManualPlaybackClock()))
        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        XCTAssertEqual(player.entries.map(\.title), ["Track 13"], "what MusicKit held in #736's log")
        let sentBefore = player.commands.count
        let addsSent = { player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") } }

        // Autoplay adds while the start settles; MusicKit hasn't taken its song in yet.
        let autoplayA = await Self.running {
            try await adds.add(waitingForIt: true) {
                try await player.insertEntries([try Self.otherSong("Autoplay A")], afterCurrent: false)
            }
        }
        let filledIn = AsyncSignal()
        let fillIn = await Self.running {
            await starts.fillIn(
                started,
                line: { insert in
                    try await adds.add(waitingForIt: false) {
                        try await insert()
                        filledIn.signal()
                    }
                })
        }
        XCTAssertEqual(addsSent(), ["add 1 at the end"], "the album went in while Autoplay's song was being taken in")

        player.takeInAdds()
        await filledIn.wait()
        try await autoplayA.value
        XCTAssertEqual(addsSent(), ["add 1 at the end", "add 7 after current"])
        XCTAssertEqual(player.entries.map(\.title), (13...20).map { "Track \($0)" } + ["Autoplay A"])

        // Autoplay adds again while MusicKit takes the album in.
        var queueWhenBWentIn: [String]?
        let bWentIn = AsyncSignal()
        let autoplayB = await Self.running {
            try await adds.add(waitingForIt: true) {
                queueWhenBWentIn = player.entries.map(\.title)
                try await player.insertEntries([try Self.otherSong("Autoplay BB")], afterCurrent: false)
                bWentIn.signal()
            }
        }
        XCTAssertNil(queueWhenBWentIn, "went in while the album's songs were still being taken in")

        player.takeInAdds()
        let fill = try await fillIn.value
        await bWentIn.wait()
        XCTAssertEqual(queueWhenBWentIn, (13...20).map { "Track \($0)" } + ["Autoplay A"])
        player.takeInAdds()
        try await autoplayB.value

        XCTAssertEqual(
            player.entries.map(\.title), (13...20).map { "Track \($0)" } + ["Autoplay A", "Autoplay BB"],
            "the album plays before both Autoplay songs")
        XCTAssertEqual(addsSent(), ["add 1 at the end", "add 7 after current", "add 1 at the end"])
        XCTAssertTrue(player.isPlaying, "no insert landed right next to another")
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// #847: shuffle on, an album starts while three songs I added with Add to Queue haven't
    /// played. They go in right after the pressed song as one insert, in the order I added
    /// them, and the pressed song keeps playing. Sent one by one, back to back, the second
    /// insert stopped it (#613).
    func testSongsCarriedIntoAShuffledQueueGoInAsOneInsertAndTheSongKeepsPlaying() async throws {
        let player = RefusingQueueStarter()
        player.stopsOnBackToBackInserts = true
        let starts = Starts(player: player)
        let album = try Self.album(10)

        let started = try await starts.start(
            album, at: 3, shuffles: true, currentRows: "P", rowsPlayed: { _ in "album" })
        XCTAssertTrue(player.isPlaying)
        let carried = [try Self.otherSong("Mine A"), try Self.otherSong("Mine BB"), try Self.otherSong("Mine CCC")]
        let sentBefore = player.commands.count

        let held = try await starts.insertCarried(carried, into: started)
        XCTAssertTrue(held)

        XCTAssertEqual(player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 3 after current"])
        XCTAssertEqual(player.currentEntry?.title, "Track 4")
        XCTAssertTrue(player.isPlaying, "the started song keeps playing")
        let current = try XCTUnwrap(player.entries.firstIndex { $0.title == "Track 4" })
        XCTAssertEqual(player.entries[(current + 1)...(current + 3)].map(\.title), ["Mine A", "Mine BB", "Mine CCC"])
    }

    /// #956: shuffle on, and the songs I added with Add to Queue are carried into the new queue.
    /// They go in through the same line as Autoplay's adds: Autoplay adding while MusicKit still
    /// takes them in waits until it took them in, instead of landing right next to them and
    /// stopping the playing song (#613). An Autoplay add still being taken in when the start
    /// plays holds the carried songs back the same way.
    func testAnAutoplayAddDuringTheCarriedInsertDoesNotLandNextToIt() async throws {
        let player = RefusingQueueStarter()
        player.takesInAddsWhenTold = true
        let starts = Starts(player: player)
        let adds = AppleMusicQueueAdds(changes: player.changes(clock: ManualPlaybackClock()))
        let started = try await starts.start(
            try Self.album(10), at: 3, shuffles: true, currentRows: "P", rowsPlayed: { _ in "album" })
        XCTAssertTrue(player.isPlaying)
        let sentBefore = player.commands.count
        let addsSent = { player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") } }
        let line = { (insert: @MainActor () async throws -> Void) in
            try await adds.add(waitingForIt: false, insert)
        }

        // Autoplay added just before; MusicKit hasn't taken its song in yet.
        let autoplayA = await Self.running {
            try await adds.add(waitingForIt: true) {
                try await player.insertEntries([try Self.otherSong("Autoplay A")], afterCurrent: false)
            }
        }
        let carried = [try Self.otherSong("Mine A"), try Self.otherSong("Mine BB")]
        let carriedWentIn = AsyncSignal()
        let insert = await Self.running {
            try await starts.insertCarried(carried, into: started) { insert in
                try await line {
                    try await insert()
                    carriedWentIn.signal()
                }
            }
        }
        XCTAssertEqual(addsSent(), ["add 1 at the end"], "my songs went in while Autoplay's was being taken in")

        player.takeInAdds()
        await carriedWentIn.wait()
        try await autoplayA.value
        XCTAssertEqual(addsSent(), ["add 1 at the end", "add 2 after current"])

        // Autoplay adds again while MusicKit takes my songs in.
        let bWentIn = AsyncSignal()
        let autoplayB = await Self.running {
            try await adds.add(waitingForIt: true) {
                try await player.insertEntries([try Self.otherSong("Autoplay BB")], afterCurrent: false)
                bWentIn.signal()
            }
        }
        let held = try await insert.value
        XCTAssertTrue(held)
        XCTAssertEqual(
            addsSent(), ["add 1 at the end", "add 2 after current"],
            "Autoplay's song went in while my songs were still being taken in")

        player.takeInAdds()
        await bWentIn.wait()
        player.takeInAdds()
        try await autoplayB.value

        XCTAssertEqual(addsSent(), ["add 1 at the end", "add 2 after current", "add 1 at the end"])
        XCTAssertTrue(player.isPlaying, "no insert landed right next to another")
        let current = try XCTUnwrap(player.entries.firstIndex { $0.title == "Track 4" })
        XCTAssertEqual(player.entries[(current + 1)...(current + 2)].map(\.title), ["Mine A", "Mine BB"])
    }

    /// #956: a stop replaced the shuffled queue while its carried songs waited in the line:
    /// they stay out of the queue, and the start reports it no longer holds the player.
    func testCarriedSongsWaitingInTheLineStayOutOnceAStopReplacedTheirQueue() async throws {
        let player = RefusingQueueStarter()
        player.takesInAddsWhenTold = true
        let starts = Starts(player: player)
        let adds = AppleMusicQueueAdds(changes: player.changes(clock: ManualPlaybackClock()))
        let started = try await starts.start(
            try Self.album(5), at: 0, shuffles: true, currentRows: "P", rowsPlayed: { _ in "album" })
        let autoplay = await Self.running {
            try await adds.add(waitingForIt: true) {
                try await player.insertEntries([try Self.otherSong("Autoplay A")], afterCurrent: false)
            }
        }
        let insert = await Self.running {
            try await starts.insertCarried([try Self.otherSong("Mine A")], into: started) { insert in
                try await adds.add(waitingForIt: false, insert)
            }
        }
        let sentBefore = player.commands.count

        starts.stop()
        player.takeInAdds()
        try await autoplay.value
        let held = try await insert.value

        XCTAssertFalse(held)
        XCTAssertTrue(player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }.isEmpty)
    }

    /// #847: a newer play or a stop replaced the shuffled queue before its carried songs went in:
    /// they stay out of the queue that replaced it.
    func testCarriedSongsStayOutOfAQueueThatReplacedTheirs() async throws {
        let player = RefusingQueueStarter()
        let starts = Starts(player: player)

        let started = try await starts.start(
            try Self.album(5), at: 0, shuffles: true, currentRows: "P", rowsPlayed: { _ in "album" })
        starts.stop()
        let sentBefore = player.commands.count

        let held = try await starts.insertCarried([try Self.otherSong("Mine A")], into: started)
        XCTAssertFalse(held)
        XCTAssertTrue(player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }.isEmpty)
    }

    /// #743: a song I add with Add to Queue while the start still waits for MusicKit goes right
    /// after the pressed song, before the check begins. The album's missing songs go behind it,
    /// so it still plays next.
    func testASongAddedWhileTheStartRunsStaysAheadOfTheMissingSongs() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        try await player.insertEntries([try Self.otherSong("Added")], afterCurrent: true)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started) { ["Added"] }

        XCTAssertEqual(player.entries.map(\.title), ["Track 13", "Added"] + (14...20).map { "Track \($0)" })
        XCTAssertEqual(
            player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 7 at the end"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// #743, shuffle off: a song I add while the start runs sits right after the pressed song,
    /// and Autoplay appends one behind it during the wait. The album goes between the two, so
    /// my song still plays next and Autoplay's waits until the album is done.
    func testASongAddedWhileTheStartRunsStaysAheadOfTheMissingSongsWithAutoplayBehindIt() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        try await player.insertEntries([try Self.otherSong("Added")], afterCurrent: true)
        try await player.insertEntries([try Self.otherSong("Autoplay CCC")], afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started) { ["Added"] }

        XCTAssertEqual(
            player.entries.map(\.title),
            ["Track 13", "Added"] + (14...20).map { "Track \($0)" } + ["Autoplay CCC"])
        XCTAssertEqual(
            player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 7 after current and 1 more"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// #742: Autoplay adds songs that share a title with album songs before the queue settles,
    /// a live version by someone else and another edition by the same artist with a different
    /// length. Matched by title alone they counted as the album's songs 14 and 15, so those two
    /// stayed missing. They are other songs: the whole rest of the album goes back in right
    /// after the pressed song, ahead of them.
    func testAnAutoplaySongWithAnAlbumSongsTitleDoesNotCountAsThatSong() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        let live = MusicPlayer.Queue.Entry(
            try AppleMusicFixtures.song(
                id: "1799100014", title: "Track 14", artist: "Someone", album: "Live", durationMs: 200_000))
        let edition = MusicPlayer.Queue.Entry(
            try AppleMusicFixtures.song(
                id: "1799100015", title: "Track 15", artist: "Artist", album: "Album (Deluxe)", durationMs: 236_000))
        try await player.insertEntries([live, edition], afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started)

        XCTAssertEqual(player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 7 after current"])
        XCTAssertEqual(
            player.entries.map { "\($0.title) by \($0.subtitle ?? "?")" },
            (13...20).map { "Track \($0) by Artist" } + ["Track 14 by Someone", "Track 15 by Artist"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// Two versions of one song by the same artist, two seconds apart, follow the pressed song in
    /// a shuffled queue. MusicKit holds both, shuffled, and reports one of them a second off, so
    /// the 201-second one could be either. Both are held: nothing goes in a second time.
    func testTwoCloseVersionsOfASongHeldShuffledAreBothHeld() async throws {
        let player = RefusingQueueStarter()
        player.shuffles = true
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)
        func song(_ id: Int, _ title: String, _ durationMs: Int) throws -> MusicPlayer.Queue.Entry {
            MusicPlayer.Queue.Entry(
                try AppleMusicFixtures.song(
                    id: "\(1_799_400_000 + id)", title: title, artist: "Artist", album: "Album", durationMs: durationMs)
            )
        }
        let asked = [try song(1, "Intro", 90_000), try song(2, "Song", 200_000), try song(3, "Song", 202_000)]

        let started = try await starts.start(
            asked, at: 0, shuffles: true, currentRows: "P", rowsPlayed: { _ in "playlist" })
        try await player.insertEntries(
            [try song(4, "Song", 201_000), try song(5, "Song", 200_000)], afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started)

        XCTAssertFalse(player.commands.dropFirst(sentBefore).contains { $0.hasPrefix("add") })
        XCTAssertEqual(player.entries.count, 3)
        XCTAssertEqual(fill, Starts.Fill(holds: 3, asked: 3))
    }

    /// A shuffled queue of 999 songs with one title and artist whose lengths alternate two seconds
    /// apart, held a second off. Telling which are held can take more steps than the main actor
    /// gets; then the queue is left alone instead of guessed at. Either way nothing that is held
    /// goes in a second time.
    func testAQueueOfManyLookAlikeSongsGetsNoSecondCopies() async throws {
        let player = RefusingQueueStarter()
        player.shuffles = true
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)
        func song(_ id: Int, _ title: String, _ durationMs: Int) throws -> MusicPlayer.Queue.Entry {
            MusicPlayer.Queue.Entry(
                try AppleMusicFixtures.song(
                    id: "\(1_799_500_000 + id)", title: title, artist: "Artist", album: "Album", durationMs: durationMs)
            )
        }
        let lookAlikes = try (1...999).map { try song($0, "Same", $0.isMultiple(of: 2) ? 202_000 : 200_000) }
        let asked = [try song(0, "Intro", 90_000)] + lookAlikes
        var order = SeededOrder(seed: 742)
        let held = try (1...999).map { try song(1_000 + $0, "Same", $0.isMultiple(of: 2) ? 200_000 : 201_000) }
            .shuffled(using: &order)

        let started = try await starts.start(
            asked, at: 0, shuffles: true, currentRows: "P", rowsPlayed: { _ in "playlist" })
        try await player.insertEntries(held, afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started)

        XCTAssertTrue(fill == nil || fill == Starts.Fill(holds: 1_000, asked: 1_000), "\(String(describing: fill))")
        XCTAssertFalse(player.commands.dropFirst(sentBefore).contains { $0.hasPrefix("add") })
        XCTAssertEqual(player.entries.count, 1_000)
    }

    /// The same title, artist and length is the same song even when MusicKit reports the
    /// length a second off, and a different artist or length makes it another song.
    func testQueueEntriesAreTheSameSongByTitleArtistAndLength() throws {
        func entry(_ title: String, _ artist: String, _ durationMs: Int) throws -> MusicPlayer.Queue.Entry {
            MusicPlayer.Queue.Entry(
                try AppleMusicFixtures.song(
                    id: "\(1_799_200_000 + durationMs)", title: title, artist: artist, album: "Album",
                    durationMs: durationMs))
        }
        let song = try entry("Track 1", "Artist", 200_000)
        XCTAssertTrue(Starts.sameSong(song, try entry("Track 1", "Artist", 201_000)))
        XCTAssertFalse(Starts.sameSong(song, try entry("Track 2", "Artist", 200_000)))
        XCTAssertFalse(Starts.sameSong(song, try entry("Track 1", "Someone", 200_000)))
        XCTAssertFalse(Starts.sameSong(song, try entry("Track 1", "Artist", 236_000)))
        let noArtist = MusicPlayer.Queue.Entry(
            try AppleMusicFixtures.song(
                id: "1799200001", title: "Track 1", artist: nil, album: "Album", durationMs: 236_000))
        XCTAssertEqual(noArtist.subtitle ?? "", "")
        XCTAssertFalse(Starts.sameSong(song, noArtist), "a length that differs still counts without an artist")
        XCTAssertTrue(
            Starts.sameSong(
                song,
                MusicPlayer.Queue.Entry(
                    try AppleMusicFixtures.song(
                        id: "1799200002", title: "Track 1", artist: nil, album: "Album", durationMs: 200_000))),
            "an artist one side doesn't report doesn't count against a match")
    }

    /// A player that holds the asked-for songs out of order is left alone: putting the rest
    /// anywhere would play them out of order.
    func testAQueueHoldingTheAskedForSongsOutOfOrderIsLeftAlone() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)
        let album = try Self.album(20)

        let started = try await Self.press(starts, album, at: 12, rows: "album")
        try await player.insertEntries(Starts.fresh([album[14]]), afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started)

        XCTAssertEqual(player.entries.map(\.title), ["Track 13", "Track 15"])
        XCTAssertFalse(player.commands.dropFirst(sentBefore).contains { $0.hasPrefix("add") })
        XCTAssertEqual(fill, Starts.Fill(holds: 2, asked: 8))
    }

    /// The player holds the start of the album in order and Autoplay added a song behind it: the
    /// rest of the album goes right behind the album songs it holds, ahead of Autoplay's song.
    func testASongAddedBehindPartOfTheAlbumStaysBehindTheRestOfIt() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)
        let album = try Self.album(20)

        let started = try await Self.press(starts, album, at: 12, rows: "album")
        try await player.insertEntries(
            Starts.fresh([album[13]]) + [try Self.otherSong("Autoplay A")], afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(started)

        XCTAssertEqual(player.entries.map(\.title), (13...20).map { "Track \($0)" } + ["Autoplay A"])
        XCTAssertEqual(
            player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") }, ["add 6 after current and 1 more"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// #872: the player holds the start of the album in order, so the rest belongs at the end,
    /// but an Autoplay add waits in the line ahead of the fill-in and goes in first. Placed once
    /// its turn came, the rest of the album goes right behind the album songs, ahead of
    /// Autoplay's song, instead of being left out.
    func testAnAutoplayAddAheadOfTheFillInDoesNotLeaveTheRestOfTheAlbumOut() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)
        let album = try Self.album(20)

        let started = try await Self.press(starts, album, at: 12, rows: "album")
        try await player.insertEntries(Starts.fresh([album[13]]), afterCurrent: false)
        let sentBefore = player.commands.count
        let fill = await starts.fillIn(
            started,
            line: { insert in
                // Autoplay's add, ahead in the line, goes in before the fill-in's turn.
                try await player.insertEntries([try Self.otherSong("Autoplay A")], afterCurrent: false)
                try await insert()
            })

        XCTAssertEqual(player.entries.map(\.title), (13...20).map { "Track \($0)" } + ["Autoplay A"])
        XCTAssertEqual(
            player.commands.dropFirst(sentBefore).filter { $0.hasPrefix("add") },
            ["add 1 at the end", "add 6 after current and 1 more"])
        XCTAssertEqual(fill, Starts.Fill(holds: 8, asked: 8))
    }

    /// A newer start replaced the queue before it was checked: the newer one is left alone.
    func testAReplacedStartIsNotFilledIn() async throws {
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1
        player.keepsOnlyTheFirstSongOfARetriedQueue = true
        let starts = Starts(player: player)

        let started = try await Self.press(starts, try Self.album(20), at: 12, rows: "album")
        _ = try await Self.press(starts, try Self.refusedTopTracks(), at: 0, rows: "top tracks")
        let fill = await starts.fillIn(started)

        XCTAssertNil(fill)
        XCTAssertFalse(player.commands.contains { $0.hasPrefix("add") })
    }

    /// A refusal goes into the log with its domain, code and description (#736).
    func testARefusalIsDescribedWithItsDomainCodeAndDescription() {
        let refusal = NSError(
            domain: "MPMusicPlayerControllerErrorDomain", code: 6,
            userInfo: [NSDebugDescriptionErrorKey: "Prepare queue failed with unexpected start item"]
        )
        XCTAssertEqual(
            SpotiglassLog.describe(refusal),
            "MPMusicPlayerControllerErrorDomain 6 debug=Prepare queue failed with unexpected start item"
        )
    }

    /// A start MusicKit takes is set once, with the songs before the pressed one kept.
    func testAPressedRowKeepsTheSongsBeforeItWhenMusicKitTakesIt() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter()

        let started = try await Self.press(Starts(player: player), songs, at: 2, rows: "top tracks")

        XCTAssertEqual(started.leftOut, 0)
        XCTAssertEqual(player.entries.count, 4)
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertEqual(player.namedStarts, ["oh yeah?"])
    }

    /// A song MusicKit won't play at all, pressed while ITTY BITTY was playing. MusicKit took
    /// the new queue, refused it, and was left on "oh yeah?" paused at 0:00. The start gives
    /// back ITTY BITTY, where it was, still playing, with its rows.
    func testASongThatCantPlayGivesBackWhatWasPlaying() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        try await Self.playingP(player)
        let starts = Starts(player: player)

        let outcome = await Self.outcome { try await Self.press(starts, songs, at: 2, rows: "top tracks") }

        XCTAssertEqual(outcome, "gave back P, 0 left out")
        XCTAssertEqual(player.currentEntry?.title, "ITTY BITTY")
        XCTAssertEqual(player.entries.map(\.title), ["ITTY BITTY", "Loca Playa"])
        XCTAssertTrue(player.isPlaying, "it was playing, so it plays on")
        XCTAssertEqual(player.playbackTime, 42)
        XCTAssertFalse(starts.hidesRefusedQueue)
    }

    /// A paused song comes back paused at its position: loaded, not played. MusicKit also refuses
    /// to name it as the start, so it comes back with the songs from it on.
    func testASongThatCantPlayLeavesAPausedSongPaused() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        player.setQueue([songs[0], songs[1], songs[3]], startingAt: songs[1])
        player.playbackTime = 95
        player.refusesNamedStart = true

        let outcome = await Self.outcome { try await Self.press(Starts(player: player), [songs[2]], rows: "oh yeah") }

        XCTAssertEqual(outcome, "gave back P, 1 left out")
        XCTAssertEqual(player.currentEntry?.title, "Loca Playa")
        XCTAssertEqual(player.entries.map(\.title), ["Loca Playa", "Where's Your Head At"])
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.playbackTime, 95)
        XCTAssertEqual(player.commands.filter { $0 == "play" }.count, 1, "only the refused start played")
    }

    /// The refused song was the first thing played: there is nothing to give back, so the
    /// player is stopped and the bar shows nothing loaded, never the song as "Paused". The
    /// refused song MusicKit still holds is then nothing to give back either, and a start that
    /// plays shows again.
    func testASongThatCantPlayFirstLeavesNothingLoaded() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282", "1838552993"])
        let starts = Starts(player: player)

        let first = await Self.outcome {
            try await Self.press(starts, songs, at: 2, rows: "top tracks", holding: "none")
        }
        XCTAssertEqual(first, "nothing")
        XCTAssertEqual(player.commands.last, "stop")
        XCTAssertTrue(starts.hidesRefusedQueue)

        let second = await Self.outcome {
            try await Self.press(starts, [songs[3]], rows: "Where's Your Head At", holding: "hidden")
        }
        XCTAssertEqual(second, "nothing", "the hidden refused song doesn't come back as Paused")
        XCTAssertTrue(starts.hidesRefusedQueue)
        starts.playerPlays()  // a media key started it after all
        XCTAssertFalse(starts.hidesRefusedQueue, "what plays shows")
        _ = await Self.outcome {
            try await Self.press(starts, [songs[3]], rows: "Where's Your Head At", holding: "hidden")
        }
        XCTAssertTrue(starts.hidesRefusedQueue)

        _ = try await Self.press(starts, [songs[1]], rows: "Loca Playa", holding: "hidden")
        XCTAssertFalse(starts.hidesRefusedQueue)
    }

    /// The old song is refused too when it comes back: nothing could be given back, so the
    /// player stops instead of showing what it last took as "Paused".
    func testAGiveBackMusicKitRefusesTooLeavesNothingLoaded() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282", "1783862517"])
        player.setQueue([songs[0], songs[1]], startingAt: songs[1])
        player.playbackTime = 95
        let starts = Starts(player: player)

        let outcome = await Self.outcome { try await Self.press(starts, [songs[2]], rows: "oh yeah") }

        XCTAssertEqual(outcome, "nothing")
        XCTAssertEqual(player.commands.last, "stop")
        XCTAssertTrue(starts.hidesRefusedQueue)
    }

    /// I press another song while the refused one's old queue is being given back (the press
    /// failed, so I press again). The newer play owns the queue: it keeps its song at 0:00, and
    /// the old song's position isn't written onto it.
    func testAPlayPressedWhileTheOldQueueIsGivenBackKeepsItsSong() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        try await Self.playingP(player)
        let starts = Starts(player: player)
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, songs, at: 2, rows: "X") } }
        await player.waitForHeldPlays(1)
        player.releasePlay()  // refused at its named start
        await player.waitForHeldPlays(1)
        player.releasePlay()  // refused from the pressed song on
        await player.waitForHeldPlays(1)  // P going back
        XCTAssertEqual(player.currentEntry?.title, "ITTY BITTY")
        let y = Task { try await Self.press(starts, [songs[3]], rows: "Y", holding: "X") }
        await player.waitForHeldPlays(2)
        player.releasePlay()
        player.releasePlay()

        let xOutcome = await x.value
        let yStarted = try await y.value
        XCTAssertEqual(xOutcome, "replaced")
        XCTAssertTrue(starts.holdsQueue(yStarted))
        XCTAssertEqual(player.currentEntry?.title, "Where's Your Head At")
        XCTAssertEqual(player.playbackTime, 0, "the old song's 0:42 stays with the old song")
    }

    /// P plays at 0:42. I press X, and press Y while MusicKit still works on X (it already holds
    /// X's queue). Both are refused. Y gives back P, playing at 0:42, not X, which never played.
    func testOverlappingRefusedPressesGiveBackWhatLastPlayed() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282", "1838552993"])
        try await Self.playingP(player)
        let starts = Starts(player: player)
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, [songs[2]], rows: "X") } }
        await player.waitForHeldPlays(1)
        let y = Task { await Self.outcome { try await Self.press(starts, [songs[3]], rows: "Y", holding: "X") } }
        await player.waitForHeldPlays(2)
        player.releasePlay()  // X refused
        player.releasePlay()  // Y refused
        await player.waitForHeldPlays(1)  // P going back
        player.releasePlay()

        let xOutcome = await x.value
        let yOutcome = await y.value
        XCTAssertEqual(xOutcome, "replaced")
        XCTAssertEqual(yOutcome, "gave back P, 0 left out")
        XCTAssertEqual(player.currentEntry?.title, "ITTY BITTY")
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.playbackTime, 42)
    }

    /// The same, when MusicKit plays X while Y still waits: X is what Y gives back. And when the
    /// first press of the session had left nothing loaded, X now shows.
    func testARefusedPressGivesBackAnEarlierPressThatPlayedMeanwhile() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["1838552993", "1745213459"])
        let starts = Starts(player: player)
        let first = await Self.outcome { try await Self.press(starts, [songs[0]], rows: "ITTY BITTY", holding: "none") }
        XCTAssertEqual(first, "nothing")
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, [songs[2]], rows: "X", holding: "hidden") } }
        await player.waitForHeldPlays(1)
        let y = Task { await Self.outcome { try await Self.press(starts, [songs[3]], rows: "Y", holding: "X") } }
        await player.waitForHeldPlays(2)
        player.releasePlay()  // X plays
        // X's answer is handled before Y's. Released back to back, each press resumes on its own
        // task, and on a busy machine Y's refusal could come first: then nothing had played yet
        // and Y stopped the player (#517).
        let xOutcome = await x.value
        player.releasePlay()  // Y refused
        await player.waitForHeldPlays(1)  // X going back
        player.releasePlay()

        let yOutcome = await y.value
        XCTAssertEqual(xOutcome, "plays, 0 left out")
        XCTAssertEqual(yOutcome, "gave back X, 0 left out")
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertTrue(player.isPlaying)
        XCTAssertFalse(starts.hidesRefusedQueue, "what plays shows")
    }

    /// On a busy machine a press can reach the player long after the test starts waiting for it.
    /// The wait lasts until the play is held, not for a fixed number of turns (#517).
    func testWaitingForAHeldPlayOutlastsAPressThatReachesThePlayerLate() async throws {
        let player = RefusingQueueStarter()
        player.holdsPlays = true
        let late = Task { @MainActor in
            // What the busy machine did: the press is scheduled, then runs much later.
            try? await Task.sleep(for: .milliseconds(500))
            try await player.play()
        }
        await player.waitForHeldPlays(1)
        player.releasePlay()
        try await late.value
        XCTAssertEqual(player.commands, ["play"])
    }

    /// A sign-out stops the player while a start waits for MusicKit: the start leaves the
    /// stopped player alone, whatever MusicKit then answers.
    func testAStopWhileAStartWaitsLeavesThePlayerStopped() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        try await Self.playingP(player)
        let starts = Starts(player: player)
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, songs, at: 2, rows: "X") } }
        await player.waitForHeldPlays(1)
        starts.stop()
        let commandsAtStop = player.commands.count
        player.releasePlay()

        let xOutcome = await x.value
        XCTAssertEqual(xOutcome, "replaced")
        XCTAssertEqual(Array(player.commands.dropFirst(commandsAtStop)), [], "no queue is set after the stop")
        XCTAssertFalse(player.isPlaying)
    }

    /// The same when MusicKit starts the song anyway once the stop went out: it is stopped
    /// again, so nothing plays after a sign-out.
    func testAStartMusicKitPlaysAfterAStopIsStoppedAgain() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter()
        try await Self.playingP(player)
        let starts = Starts(player: player)
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, [songs[2]], rows: "X") } }
        await player.waitForHeldPlays(1)
        starts.stop()
        player.releasePlay()

        let xOutcome = await x.value
        XCTAssertEqual(xOutcome, "plays, 0 left out")
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(
            player.commands.suffix(3), ["play", "stop", "stop"],
            "the sign-out's stop, then the stop after MusicKit started it")
    }

    /// MusicKit keeps its queue after a stop (a sign-out). A refused press after that gives
    /// back nothing, not the ended session's song.
    func testARefusedPressAfterAStopGivesBackNothing() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        try await Self.playingP(player)
        let starts = Starts(player: player)
        starts.stop()

        let outcome = await Self.outcome {
            try await Self.press(starts, [songs[2]], rows: "X", holding: "ended session")
        }

        XCTAssertEqual(outcome, "nothing")
        XCTAssertNotEqual(player.currentEntry?.title, "ITTY BITTY")
    }

    /// P plays. I press X and pause while MusicKit still works on it. X is refused for good:
    /// P comes back paused at its position, since pause was the last thing I asked for.
    func testAPauseWhileAStartWaitsKeepsTheGiveBackPaused() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        try await Self.playingP(player)
        let starts = Starts(player: player)
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, [songs[2]], rows: "X") } }
        await player.waitForHeldPlays(1)
        starts.paused()
        player.releasePlay()  // X refused
        await player.waitForHeldPlays(1)  // P going back
        player.releasePlay()

        let xOutcome = await x.value
        XCTAssertEqual(xOutcome, "gave back P, 0 left out")
        XCTAssertEqual(player.currentEntry?.title, "ITTY BITTY")
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.playbackTime, 42)
        XCTAssertEqual(player.commands.last, "prepare", "loaded, not played")
    }

    /// Right after a refusal hides the refused song, MusicKit can still report the music it
    /// played before for a moment. That doesn't show the refused song as Paused; a report once
    /// that has settled (a media key started it) does show it.
    func testAPlayingReportRightAfterHidingKeepsItHidden() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusing: ["6773775282"])
        let starts = Starts(player: player)
        _ = await Self.outcome { try await Self.press(starts, [songs[2]], rows: "X", holding: "none") }
        XCTAssertTrue(starts.hidesRefusedQueue)

        starts.playerReportsPlaying(now: Date())
        XCTAssertTrue(starts.hidesRefusedQueue, "MusicKit's state trailing the stop")

        starts.playerReportsPlaying(now: Date().addingTimeInterval(Starts.reportSettle + 0.5))
        XCTAssertFalse(starts.hidesRefusedQueue)
    }

    /// I press a row further down a short list and pause while MusicKit works on it. MusicKit
    /// refuses the named start and the retry plays the song: it is paused again, since pause
    /// was the last thing I asked for.
    func testAPauseBeforeTheRetryKeepsTheSongPaused() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter(refusesNamedStart: true)
        let starts = Starts(player: player)
        player.holdsPlays = true

        let x = Task { await Self.outcome { try await Self.press(starts, songs, at: 2, rows: "X") } }
        await player.waitForHeldPlays(1)
        starts.paused()
        player.releasePlay()  // the named start refused
        await player.waitForHeldPlays(1)  // the retry from the pressed song
        player.releasePlay()

        let xOutcome = await x.value
        XCTAssertEqual(xOutcome, "plays, 2 left out")
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.commands.last, "pause")
    }

    /// A refused start gave back the queue the book held before. An add planned against that
    /// queue before the press went into another queue in MusicKit, so it isn't recorded.
    func testAnAddPlannedBeforeAGiveBackIsIgnored() {
        var book = Book()
        book.replace(with: ["a", "b", "c"].map { Self.row($0) })
        let plan = book.planAdd(Self.row("z"), currentIndex: 0, entryCount: 3)

        book.forgetPendingAdds()
        book.finishAdd(plan)

        XCTAssertNil(book.addedAhead(of: 0))
        XCTAssertEqual(book.rowURI(at: 1, title: "b"), Self.row("b").uri)
    }

    /// With shuffle on, MusicKit starts a queue that doesn't name its start on a random song: I
    /// pressed the first of Your top tracks and the twelfth played. With shuffle on the first
    /// row's start is named, so it plays. A single song needn't be named.
    func testWithShuffleOnTheFirstRowPlaysFirst() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter()
        player.shuffles = true
        let starts = Starts(player: player)

        _ = try await starts.start(songs, at: 0, shuffles: true, currentRows: "P", rowsPlayed: { _ in "top tracks" })
        XCTAssertEqual(player.currentEntry?.title, "ITTY BITTY")
        XCTAssertEqual(player.namedStarts, ["ITTY BITTY"])

        _ = try await starts.start([songs[2]], at: 0, shuffles: true, currentRows: "P", rowsPlayed: { _ in "oh yeah" })
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertEqual(player.namedStarts.last, .some(nil))
    }

    /// With shuffle on, a refused named start tries once more named, with fresh entries: the
    /// queue starting at the pressed song unnamed would start anywhere. All songs stay queued.
    func testWithShuffleOnARefusedStartTriesAgainNamed() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter()
        player.shuffles = true
        player.namedStartRefusalsLeft = 1

        let started = try await Starts(player: player).start(
            songs, at: 2, shuffles: true, currentRows: "P", rowsPlayed: { _ in "top tracks" })

        XCTAssertEqual(started.leftOut, 0)
        XCTAssertEqual(player.currentEntry?.title, "oh yeah?")
        XCTAssertEqual(player.entries.count, 4)
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.namedStarts, ["oh yeah?", "oh yeah?"])
    }

    /// Without shuffle the same refusal still retries from the pressed song, unnamed.
    func testWithoutShuffleARefusedStartRetriesFromThePressedSong() async throws {
        let songs = try Self.refusedTopTracks()
        let player = RefusingQueueStarter()
        player.namedStartRefusalsLeft = 1

        let started = try await Starts(player: player).start(
            songs, at: 2, currentRows: "P", rowsPlayed: { _ in "top tracks" })

        XCTAssertEqual(started.leftOut, 2)
        XCTAssertEqual(player.namedStarts, ["oh yeah?", nil])
    }

    /// A refused start can only put the old queue back from its current song on ([A, B, X, Y, C]
    /// with B playing and X, Y added comes back as [B, X, Y, C]). The added songs keep their
    /// place: a later add goes after them, and the next play still carries them.
    func testAQueuePutBackWithoutItsFirstSongsKeepsTheAddedSongs() {
        var book = Book()
        var queue = ["a", "b", "c"].map { Self.row($0) }
        book.replace(with: queue)
        Self.add(Self.row("x"), to: &queue, current: 1, book: &book)
        Self.add(Self.row("y"), to: &queue, current: 1, book: &book)
        XCTAssertEqual(queue.map(\.title), ["a", "b", "x", "y", "c"])

        book.dropFirst(1)

        XCTAssertEqual(book.addedAhead(of: 0), 1..<3, "x and y are still the added songs")
        XCTAssertEqual(book.planAdd(Self.row("z"), currentIndex: 0, entryCount: 4).index, 3, "z goes after x and y")
        XCTAssertEqual(book.rowURI(at: 0, title: "b"), Self.row("b").uri)
        XCTAssertEqual(book.rowURI(at: 3, title: "c"), Self.row("c").uri)

        var past = Book()
        past.replace(with: ["a", "b", "c"].map { Self.row($0) }, carryingAdded: 1, after: 0)
        past.dropFirst(2)
        XCTAssertNil(past.addedAhead(of: 0), "the added song was before the song that plays on")
    }

    /// What Screen Time ("Music: Clean") and a restrictions profile set, and the same keys saved
    /// as ordinary preferences, which don't stop MusicKit from playing anything.
    func testOnlyAnEnforcedRestrictionBlocksExplicitSongs() {
        func lookup(_ values: [String: (Any, Bool)]) -> AppleMusicContentRestrictions.Lookup {
            { key, _ in values[key].map { ($0.0, $0.1) } ?? (nil, false) }
        }
        XCTAssertTrue(
            AppleMusicContentRestrictions.isExplicitMusicBlocked(
                lookup: lookup(["restrictExplicit": (true, true)])
            ), "Screen Time's Clean")
        XCTAssertTrue(
            AppleMusicContentRestrictions.isExplicitMusicBlocked(
                lookup: lookup(["allowExplicitContent": (false, true)])
            ), "A restrictions profile")
        XCTAssertFalse(
            AppleMusicContentRestrictions.isExplicitMusicBlocked(
                lookup: lookup(["restrictExplicit": (true, false), "allowExplicitContent": (false, false)])
            ), "Saved but not enforced")
        XCTAssertFalse(
            AppleMusicContentRestrictions.isExplicitMusicBlocked(
                lookup: lookup(["restrictExplicit": (false, true), "allowExplicitContent": (true, true)])
            ), "Enforced, but explicit allowed")
        XCTAssertFalse(AppleMusicContentRestrictions.isExplicitMusicBlocked(lookup: lookup([:])))
    }

    /// The error MusicKit gave for the explicit top track. Trying again gives the same answer,
    /// so the message says the song can't play instead of "try again in a moment".
    func testMusicKitRefusingASongSaysItCantPlay() async {
        let refused = NSError(
            domain: "MPMusicPlayerControllerErrorDomain",
            code: 6,
            userInfo: [NSDebugDescriptionErrorKey: "Failed to prepare to play"]
        )
        XCTAssertEqual(MusicKitApplicationPlayer.playerError(refused).reason, .notFound)
        XCTAssertEqual(MusicKitApplicationPlayer.playerError(NSError(domain: "Other", code: 6)).reason, .failed)

        let player = ScriptedAppleMusicPlayer()
        player.failure = MusicKitApplicationPlayer.playerError(refused)
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        session.setConnectionState(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))

        await session.playFromPlaylist(clickedURI: Self.uris[1], playableURIs: Self.uris)

        guard case .error(let displayError) = session.connectionState else {
            return XCTFail("Expected an error, got \(session.connectionState)")
        }
        XCTAssertEqual(displayError.message, SpotiglassL10n.string("error.playback.appleMusic.notPlayable"))
        XCTAssertNil(displayError.action)
    }

    /// #430: a play that MusicKit refused put "Reconnect playback / Connects Spotiglass to
    /// Apple Music again" in the bar. Apple Music's player is this Mac, so there is nothing to
    /// reconnect, and no Spotify device to retry: every error it shows offers no button.
    /// Spotify keeps Reconnect for a web player that really dropped, and a failed command
    /// there offers Retry, never Reconnect.
    func testPlayerBarOffersReconnectOnlyForASpotifyPlayerThatLostItsConnection() async {
        let player = ScriptedAppleMusicPlayer()
        player.failure = NSError(domain: "MPMusicPlayerControllerErrorDomain", code: 6)
        let appleMusic = PlaybackSessionViewModel(provider: AppleMusicPlaybackProvider(player: player))
        appleMusic.deviceID = AppleMusicPlaybackProvider.deviceID
        appleMusic.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        appleMusic.setConnectionState(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))
        XCTAssertFalse(appleMusic.canReconnectPlayer)

        await appleMusic.play(uri: Self.uris[0])
        guard case .error(let failedPlay) = appleMusic.connectionState else {
            return XCTFail("Expected an error, got \(appleMusic.connectionState)")
        }
        XCTAssertEqual(failedPlay.message, SpotiglassL10n.string("error.playback.appleMusic.failed"))
        XCTAssertNil(failedPlay.action, "Apple Music has no connection to reconnect")

        // The errors the session raises for any player (no device yet, a connect that timed
        // out, a raw error from a command) offer nothing either.
        for error in [
            PlaybackSessionViewModel.playbackDeviceNotReadyError(),
            PlaybackSessionViewModel.playbackDeviceReconnectRequiredError(),
            PlaybackSessionViewModel.playbackHostConnectionTimedOutError(),
            PlaybackSessionViewModel.displayError(for: CocoaError(.fileReadUnknown)),
        ] {
            appleMusic.setConnectionState(.error(.reported(error)))
            guard case .error(let shown) = appleMusic.connectionState else { return XCTFail("Expected an error") }
            XCTAssertNil(shown.action, error.message)
            XCTAssertFalse(shown.message.contains("Reconnect"), shown.message)
            XCTAssertFalse(shown.message.contains("Spotify"), shown.message)
        }

        // The bar's text before Apple Music starts doesn't point at Reconnect either.
        let disconnected = PlaybackControlsView.serviceString(
            "playback.controls.state.disconnected.subtitle",
            appleMusic: "playback.controls.state.disconnected.subtitle.appleMusic",
            service: .appleMusic
        )
        XCTAssertFalse(disconnected.contains("Reconnect"), disconnected)

        let spotify = PlaybackSessionViewModel(
            provider: SpotifyPlaybackProvider(playbackAPI: MockPlaybackAPI(), webCommander: MockWebPlaybackCommander())
        )
        XCTAssertTrue(spotify.canReconnectPlayer)
        // Play before the web player reported its device: the player isn't connected.
        await spotify.play(uri: "spotify:track:1")
        guard case .error(let notConnected) = spotify.connectionState else {
            return XCTFail("Expected an error, got \(spotify.connectionState)")
        }
        XCTAssertEqual(notConnected.action, .reconnect)
        spotify.setConnectionState(.error(.reported(PlaybackSessionViewModel.playbackHostConnectionTimedOutError())))
        guard case .error(let timedOut) = spotify.connectionState else { return XCTFail("Expected an error") }
        XCTAssertEqual(timedOut.action, .reconnect)
        // A command Spotify refused leaves the player connected: Retry, not Reconnect.
        let failedCommand = PlaybackSessionViewModel.displayError(for: SpotifyAPIError.network("offline"))
        spotify.setConnectionState(.error(.reported(failedCommand)))
        guard case .error(let retry) = spotify.connectionState else { return XCTFail("Expected an error") }
        XCTAssertEqual(retry.action, .retryTransfer)
    }

    /// #430, the other half: on main the failed command's Reconnect was the only way out of
    /// the error, because it restarted the player. Without the button, a Next that MusicKit
    /// refused while a song kept playing left the bar on the error with Play, Previous and
    /// Next off and polling stopped, until another song was started from the library. The
    /// bar shows the message, then reads the player again and gives the song and its
    /// controls back by itself.
    func testAppleMusicBarComesBackToThePlayingSongAfterACommandFails() async throws {
        // A refused Next, and a Next to songs this Mac blocks (only clean music allowed, #429).
        let failures: [(MusicPlaybackError.Reason, String)] = [
            (.failed, "error.playback.appleMusic.failed"),
            (.explicitContentRestricted, "error.playback.appleMusic.explicit.message"),
        ]
        for (reason, messageKey) in failures {
            let (player, session) = try await Self.playingSession(passingErrorRecoveryDelay: .milliseconds(20))
            try await Self.read(session, player, at: 30)
            XCTAssertTrue(Self.isPlaying(session))

            player.skipFailure = MusicPlaybackError(
                service: .appleMusic, reason: reason, detail: "MPMusicPlayerControllerErrorDomain 6")
            await session.next()
            guard case .error(let failed) = session.connectionState else {
                return XCTFail("Expected the failed Next to show, got \(session.connectionState)")
            }
            XCTAssertNil(failed.action)
            XCTAssertEqual(failed.message, SpotiglassL10n.string(messageKey))
            XCTAssertFalse(session.isTransportMutationReady, "the error is on screen for a moment")

            player.advance(by: 1)
            await session.passingErrorRecoveryTask?.value
            XCTAssertTrue(Self.isPlaying(session), "\(reason): the bar stayed on the error: \(session.connectionState)")
            XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0])
            XCTAssertTrue(session.isTransportMutationReady, "\(reason): Play, Previous and Next work again")
        }
    }

    /// A song that can't play, double-clicked while the bar still shows the failed Next,
    /// replaces that error. The player is still the one that worked, so the bar comes back
    /// from the second error too instead of staying on it.
    func testAppleMusicBarComesBackWhenASecondFailureReplacesTheFirst() async throws {
        let (player, session) = try await Self.playingSession(passingErrorRecoveryDelay: .milliseconds(300))
        try await Self.read(session, player, at: 30)
        player.skipFailure = MusicPlaybackError(service: .appleMusic, reason: .notFound)
        await session.next()
        XCTAssertNotNil(session.passingErrorRecoveryTask)

        player.failure = NSError(domain: "MPMusicPlayerControllerErrorDomain", code: 6)
        await session.play(uri: Self.uris[3])
        guard case .error(let second) = session.connectionState else {
            return XCTFail("Expected the failed play to show, got \(session.connectionState)")
        }
        XCTAssertEqual(second.message, SpotiglassL10n.string("error.playback.appleMusic.failed"))

        await session.passingErrorRecoveryTask?.value
        XCTAssertTrue(Self.isPlaying(session), "the bar stayed on the second error: \(session.connectionState)")
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0])
    }

    /// A subscription message stays, but once the subscription is back, a song that then
    /// fails for a moment recovers like any other: the bar doesn't stay on that error.
    func testAppleMusicMomentaryFailureAfterAPersistentErrorStillRecovers() async throws {
        let (player, session) = try await Self.playingSession(passingErrorRecoveryDelay: .milliseconds(20))
        try await Self.read(session, player, at: 30)
        player.skipFailure = MusicPlaybackError(service: .appleMusic, reason: .subscriptionRequired(message: nil))
        await session.next()
        XCTAssertNil(session.passingErrorRecoveryTask)

        player.failure = NSError(domain: "MPMusicPlayerControllerErrorDomain", code: 6)
        await session.play(uri: Self.uris[3])
        XCTAssertNotNil(session.passingErrorRecoveryTask, "the momentary failure that followed must recover")
        await session.passingErrorRecoveryTask?.value
        XCTAssertTrue(Self.isPlaying(session), "the bar stayed on the error: \(session.connectionState)")
    }

    /// A play chosen while the failed Next still shows, and still looking up its songs when
    /// the recovery is due: the recovery waits for it instead of putting the old song (or
    /// "Ready") back under it, and once the play is through, the next read shows its song.
    func testAppleMusicRecoveryWaitsForAPlayStillRunning() async throws {
        // The session's clock is stepped: the recovery is due exactly when the test says, while
        // the play is held, however busy the machine is (#510).
        let clock = ManualPlaybackClock()
        let (player, session) = try await Self.playingSession(clock: clock)
        try await Self.read(session, player, at: 30)
        player.skipFailure = MusicPlaybackError(service: .appleMusic, reason: .failed, detail: "refused")
        await session.next()
        guard case .error(let failed) = session.connectionState else { return XCTFail("Expected the failed Next") }
        XCTAssertNotNil(session.passingErrorRecoveryTask)

        player.holdLookups = true
        let play = Task { await session.play(uri: Self.uris[3]) }
        await waitUntil("the play looking up its song", changes: player.changes) { !player.waitingLookups.isEmpty }
        clock.advance(by: session.passingErrorRecoveryDelay)
        // Due: the recovery sees the play still running and waits once more instead of reading.
        let waitsAgain = await clock.waitForSleeper(dueAt: clock.now.advanced(by: session.passingErrorRecoveryDelay))
        XCTAssertTrue(waitsAgain, "the recovery didn't go back to waiting for the running play")
        XCTAssertEqual(session.connectionState, .error(failed), "the recovery ran under the running play")

        player.releaseLookups()
        await play.value
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        XCTAssertTrue(Self.isPlaying(session), "\(session.connectionState)")
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[3])
    }

    /// #1038: I press Play on Liked Songs (and start a song while another one is paused). MusicKit
    /// sets the new queue paused at 0:00, its play returns, and only 85 ms later it reports
    /// playing. The bar goes from the spinner straight to Pause, never Play in between, and the
    /// trailing "paused" reads don't flip it back.
    func testStartingASongGoesFromTheSpinnerStraightToPause() async throws {
        enum Start { case likedSongs, songWhileAnotherIsPaused, albumHeaderPlay }
        for start in [Start.likedSongs, .songWhileAnotherIsPaused, .albumHeaderPlay] {
            let player = ScriptedAppleMusicPlayer()
            let provider = AppleMusicPlaybackProvider(player: player)
            let session = PlaybackSessionViewModel(provider: provider)
            try await provider.connectPlayer(generation: session.playbackHostGeneration)
            session.deviceID = AppleMusicPlaybackProvider.deviceID
            session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
            player.albums["7"] = Array(Self.uris.prefix(3))
            switch start {
            case .likedSongs:
                // Just launched: nothing loaded, the bar shows Play.
                session.setConnectionState(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))
            case .songWhileAnotherIsPaused, .albumHeaderPlay:
                try await provider.play(.items(uris: Self.uris, startURI: Self.uris[4]), deviceID: "x")
                player.pause()
                player.advance(by: 1)
                await session.syncTransportFromSpotify()
                XCTAssertEqual(session.connectionState, .paused(session.currentNowPlaying), "\(start)")
                XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[4], "\(start)")
            }
            session.transportPollTask?.cancel()

            var logged: [String] = []
            let trace = PlaybackTrace(
                write: { logged.append($0) }, afterDrawing: { drawn in MainActor.assumeIsolated { drawn() } })
            let controller = ViewTestHost.host(
                PlaybackControlsView(
                    viewModel: session, isLyricsPresented: .constant(false), openArtist: { _ in }, trace: trace),
                size: CGSize(width: 900, height: 120)
            )
            func barLines() -> [String] {
                logged.filter { $0.hasPrefix("bar updated to") }.map {
                    $0.components(separatedBy: " ").prefix(4).joined(separator: " ")
                }
            }
            func playButtonLabels() -> [String] {
                func buttons(_ view: NSView) -> [NSButton] {
                    ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
                }
                let labels = [
                    SpotiglassL10n.string("playback.controls.starting"), SpotiglassL10n.string("playback.pause"),
                    SpotiglassL10n.string("playback.play"),
                ]
                return buttons(controller.view).compactMap { $0.accessibilityLabel() }.filter(labels.contains)
            }
            let starting = [SpotiglassL10n.string("playback.controls.starting")]
            let pause = [SpotiglassL10n.string("playback.pause")]
            XCTAssertTrue(
                AppKitTestSupport.pumpRunLoop(until: { playButtonLabels() == [SpotiglassL10n.string("playback.play")] }
                ),
                "\(start): \(playButtonLabels())")

            player.startsPausedAtZero = true
            player.holdAfterQueueSet = true
            let play = Task {
                if start == .albumHeaderPlay {
                    // The album's header Play names no song: the bar shows the one the player holds.
                    await session.play(contextURI: "applemusic:album:7")
                } else {
                    await session.playFromPlaylist(clickedURI: Self.uris[0], playableURIs: Self.uris, playlistID: nil)
                }
            }
            await waitUntil("the queue set, paused at 0:00", changes: player.changes) {
                !player.waitingLookups.isEmpty
            }
            XCTAssertEqual(player.readState().status, .paused, "\(start)")
            XCTAssertTrue(
                AppKitTestSupport.pumpRunLoop(until: { playButtonLabels() == starting }),
                "\(start): the bar didn't show the song starting: \(playButtonLabels())")

            // MusicKit's play returns; the player still reports paused at 0:00.
            player.releaseLookups()
            await play.value
            XCTAssertFalse(session.isStartingPlay, "\(start)")
            XCTAssertEqual(player.readState().status, .paused, "\(start): the player hasn't reported playing yet")
            XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0], "\(start)")
            XCTAssertTrue(Self.isPlaying(session), "\(start): \(session.connectionState)")
            XCTAssertTrue(
                AppKitTestSupport.pumpRunLoop(until: { playButtonLabels() == pause }),
                "\(start): the bar showed \(playButtonLabels()) after the spinner")
            // A read before the player reports playing doesn't bring Play back.
            await session.syncTransportFromSpotify()
            XCTAssertTrue(Self.isPlaying(session), "\(start): \(session.connectionState)")

            // 85 ms later the player reports playing.
            player.advance(by: 0.085)
            XCTAssertEqual(player.readState().status, .playing, "\(start)")
            await session.syncTransportFromSpotify()
            session.transportPollTask?.cancel()
            XCTAssertTrue(Self.isPlaying(session), "\(start): \(session.connectionState)")
            XCTAssertTrue(
                AppKitTestSupport.pumpRunLoop(until: {
                    barLines() == ["bar updated to starting", "bar updated to playing"]
                }),
                "\(start): the log's bar lines: \(barLines())")
            ViewTestHost.tearDownAll()
        }
    }

    /// Starting a song MusicKit still has to look up took 1.4 s on a Mac mini before anything
    /// changed on screen (#679). The bar's Play shows "Starting" from the press, before the
    /// lookup returns, and goes back once the song plays, or once the play fails.
    func testTheBarShowsAStartingSongAtOnceUntilItPlaysOrFails() async throws {
        let (player, session) = try await Self.playingSession()
        var logged: [String] = []
        let trace = PlaybackTrace(
            write: { logged.append($0) }, afterDrawing: { drawn in MainActor.assumeIsolated { drawn() } })
        let controller = ViewTestHost.host(
            PlaybackControlsView(
                viewModel: session, isLyricsPresented: .constant(false), openArtist: { _ in }, trace: trace),
            size: CGSize(width: 900, height: 120)
        )
        func barLines() -> [String] {
            logged.filter { $0.hasPrefix("bar updated to") }.map {
                $0.components(separatedBy: " ").prefix(4).joined(separator: " ")
            }
        }
        defer { ViewTestHost.tearDownAll() }
        func playButtonLabels() -> [String] {
            func buttons(_ view: NSView) -> [NSButton] {
                ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
            }
            let labels = [
                SpotiglassL10n.string("playback.controls.starting"), SpotiglassL10n.string("playback.pause"),
                SpotiglassL10n.string("playback.play"),
            ]
            return buttons(controller.view).compactMap { $0.accessibilityLabel() }.filter(labels.contains)
        }
        let starting = SpotiglassL10n.string("playback.controls.starting")

        player.holdLookups = true
        let play = Task { await session.play(uri: Self.uris[3]) }
        await waitUntil("the play looking up its song", changes: player.changes) { !player.waitingLookups.isEmpty }
        XCTAssertTrue(session.isStartingPlay)
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { playButtonLabels() == [starting] }),
            "the bar didn't show the song starting: \(playButtonLabels())"
        )

        player.releaseLookups()
        await play.value
        XCTAssertFalse(session.isStartingPlay)
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { playButtonLabels() == [SpotiglassL10n.string("playback.pause")] }),
            "the bar kept showing the song starting: \(playButtonLabels())"
        )
        // The log says when the bar showed each: the spinner, and Pause again once it plays
        // (the icon that comes back after the spinner is a new view, #645's line went missing).
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: {
                barLines() == ["bar updated to starting", "bar updated to playing"]
            }),
            "the log's bar lines: \(barLines())"
        )

        // A play MusicKit refuses doesn't leave the bar saying it is starting.
        player.failure = MusicPlaybackError(service: .appleMusic, reason: .failed, detail: "refused")
        await session.play(uri: Self.uris[1])
        XCTAssertFalse(session.isStartingPlay)
        XCTAssertTrue(
            AppKitTestSupport.pumpRunLoop(until: { !playButtonLabels().contains(starting) }),
            "the bar kept showing the refused song starting: \(playButtonLabels())"
        )
    }

    /// Access turned off in System Settings or a lapsed subscription is not a passing
    /// failure: the bar keeps saying so instead of going back to controls that fail again.
    func testAppleMusicAccessAndSubscriptionErrorsStayOnScreen() async throws {
        for reason in [MusicPlaybackError.Reason.missingPermission, .subscriptionRequired(message: nil)] {
            let clock = ManualPlaybackClock()
            let (player, session) = try await Self.playingSession(
                passingErrorRecoveryDelay: .milliseconds(20), clock: clock)
            player.skipFailure = MusicPlaybackError(service: .appleMusic, reason: reason)
            await session.next()
            guard case .error = session.connectionState else {
                return XCTFail("Expected \(reason) to show, got \(session.connectionState)")
            }
            XCTAssertNil(session.passingErrorRecoveryTask, "\(reason) must stay on screen")
            clock.advance(by: session.passingErrorRecoveryDelay)
            await Task.yield()
            guard case .error = session.connectionState else {
                return XCTFail("\(reason) went away: \(session.connectionState)")
            }
        }
    }

    // MARK: - Relaunch

    /// #586, as seen on 0.8.44: after a relaunch MusicKit hands back the last launch's queue,
    /// its library song under a persistent id (`applemusic:song:-1993878998138392367`), paused
    /// at 0:00. Its `play()` returns without an error and plays nothing, so three presses of
    /// Play stayed paused without a word. The leftover song isn't offered, a resume says it
    /// failed, and the next play starts.
    func testTheQueueLeftFromTheLastLaunchIsNotOfferedAndAPlayAfterItStarts() async throws {
        let leftover = "applemusic:song:-1993878998138392367"
        let player = ScriptedAppleMusicPlayer()
        player.restoreLastLaunchQueue([leftover])
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        session.handle(.ready(deviceID: AppleMusicPlaybackProvider.deviceID))

        try await Self.read(session, player, at: 1)
        let restored = try await provider.fetchPlaybackState()
        XCTAssertNil(restored, "the leftover song must not show in the player bar")
        XCTAssertNil(session.currentNowPlaying)
        XCTAssertTrue(session.hasNothingLoaded, "Play must be off with nothing playable loaded")

        // A resume that still reaches the provider (media keys, Control Center) fails out loud
        // instead of asking MusicKit to play a queue it won't.
        do {
            try await provider.resume(deviceID: AppleMusicPlaybackProvider.deviceID)
            XCTFail("resuming the leftover queue must fail")
        } catch {
            XCTAssertEqual(MusicPlaybackError.from(error)?.reason, .notFound)
        }
        do {
            try await provider.setInAppPlayerPlaying(true, commandID: nil)
            XCTFail("resuming the leftover queue must fail")
        } catch {
            XCTAssertEqual(MusicPlaybackError.from(error)?.reason, .notFound)
        }
        XCTAssertFalse(player.commands.contains("resume"))
        // Space or the palette still send the press: the bar says it couldn't play.
        await session.togglePlayPause()
        XCTAssertNotNil(session.refusedPlayPause, "a press that can't play must say so")
        XCTAssertFalse(player.commands.contains("resume"))

        // Playing a song starts it, and pause then play resumes it.
        try await provider.play(
            .items(uris: Self.uris, startURI: Self.uris[0]), deviceID: AppleMusicPlaybackProvider.deviceID)
        try await Self.read(session, player, at: 1)
        XCTAssertTrue(Self.isPlaying(session))
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0])
        await session.togglePlayPause()
        try await Self.read(session, player, at: 1)
        await session.togglePlayPause()
        XCTAssertEqual(player.commands.last, "resume")
        try await Self.read(session, player, at: 1)
        XCTAssertTrue(Self.isPlaying(session))
    }

    // MARK: - Measured MusicKit lag

    /// Replays the lag measured on a Mac mini M4 (macOS 27, 2026-11-06): how long
    /// `ApplicationMusicPlayer` kept reporting the old state after each command returned.
    /// Pause up to 333 ms, play 297 ms, next 305 ms (old item at position 0), previous
    /// 189 ms. The session reads once right after a command and then every second, so
    /// its 2-read settle window has to hide the first, stale read and apply the second.
    func testSettleWindowCoversMeasuredPauseAndResumeLag() async throws {
        let (player, session) = try await Self.playingSession()

        await session.togglePlayPause()
        XCTAssertEqual(player.commands.last, "pause")
        try await Self.read(session, player, at: 0.07)
        XCTAssertTrue(Self.isPaused(session), "a read 70 ms after pause still says playing and must not undo it")
        try await Self.read(session, player, at: 1.07)
        XCTAssertTrue(Self.isPaused(session))
        XCTAssertEqual(session.localMutationSettleTicksRemaining, 0, "two reads end the window")
        try await Self.read(session, player, at: 2.07)
        XCTAssertTrue(Self.isPaused(session))

        await session.togglePlayPause()
        XCTAssertEqual(player.commands.last, "resume")
        try await Self.read(session, player, at: 0.07)
        XCTAssertTrue(Self.isPlaying(session), "a read 70 ms after play still says paused and must not undo it")
        try await Self.read(session, player, at: 1.07)
        XCTAssertTrue(Self.isPlaying(session))
        XCTAssertEqual(session.localMutationSettleTicksRemaining, 0)
    }

    /// Without the skip fence the first read after "next" put the old song back on screen
    /// at 0:00 for a second (seen on the real player). It must keep the old position until
    /// MusicKit reports the next song.
    func testStaleReadAfterNextDoesNotJumpTheOldSongToZero() async throws {
        let (player, session) = try await Self.playingSession()
        try await Self.read(session, player, at: 40)
        let before = try XCTUnwrap(session.currentNowPlaying)
        XCTAssertEqual(before.uri, Self.uris[0])

        await session.next()
        XCTAssertEqual(player.commands.last, "next")
        try await Self.read(session, player, at: 0.07)
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0])
        XCTAssertGreaterThan(
            session.currentNowPlaying?.positionMilliseconds ?? 0, 30_000, "the stale position-0 read was applied")

        try await Self.read(session, player, at: 1.07)
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[1])
        XCTAssertTrue(Self.isPlaying(session))
    }

    func testStaleReadAfterPreviousIsIgnoredToo() async throws {
        let (player, session) = try await Self.playingSession(startIndex: 2)
        try await Self.read(session, player, at: 10)

        await session.previous()
        try await Self.read(session, player, at: 0.07)
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[2])
        try await Self.read(session, player, at: 1.07)
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[1])
    }

    /// Previous on the first song restarts it: the same item comes back, and once the settle
    /// window is over it is shown again.
    func testRestartOfTheSameSongIsShownAfterTheWindow() async throws {
        let (player, session) = try await Self.playingSession()
        try await Self.read(session, player, at: 20)
        await session.previous()
        try await Self.read(session, player, at: 0.07)
        try await Self.read(session, player, at: 1.07)
        try await Self.read(session, player, at: 1.0)
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0])
        XCTAssertLessThan(session.currentNowPlaying?.positionMilliseconds ?? .max, 5_000)
    }

    // MARK: - Changes the player makes by itself (#645)

    /// Replays what the log showed on a Mac mini with Wax 0.8.59 and Apple Music (2026-11-23):
    /// a playlist playing, then the play/pause key on the keyboard. MusicKit paused at once
    /// ("player status playing -> paused", no request before it), and the bar went on showing
    /// "playing" until the session's next read of the player, 2.2 s later; the key that started
    /// the music again showed after 2.3 s. The session reads every 2 s while playing, every 8 s
    /// while paused and every 20 s when it has nothing read yet, so the wait could be 20 s.
    /// No poll runs here: only MusicKit's change notice can bring the change on screen.
    func testTheMediaKeyShowsWithinFiftyMillisecondsWithoutWaitingForTheNextRead() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        XCTAssertTrue(Self.isPlaying(session))
        session.transportPollTask?.cancel()
        let readsBefore = player.reads

        for (expectPaused, what) in [(true, "a pause"), (false, "a play")] {
            let pressed = ContinuousClock.now
            player.pressMediaKey()
            await waitUntil(
                "\(what) from the media key shown", changes: session.objectWillChange, deadline: .seconds(1)
            ) {
                Self.isPaused(session) == expectPaused
            }
            let shownAfter = pressed.duration(to: .now)
            XCTAssertLessThanOrEqual(
                shownAfter, .milliseconds(50), "\(what) from the media key showed after \(shownAfter)")
        }
        XCTAssertEqual(player.reads - readsBefore, 2, "one read per change, not a poll")
        XCTAssertEqual(
            player.commands.filter { $0 == "pause" || $0 == "resume" }, [], "the app sent nothing: MusicKit did it")
    }

    /// #1034 with Apple Music: I pause, play and pause again with the bar's button, each press as
    /// soon as the bar shows the one before, inside the play/pause icon's 0.18 s swap. Every
    /// change the bar shows gets its `bar updated to` line.
    func testQuickPlayStateChangesOnAppleMusicEachGetTheirBarLine() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        session.transportPollTask?.cancel()
        XCTAssertTrue(Self.isPlaying(session))

        var logged: [String] = []
        let trace = PlaybackTrace(
            write: { logged.append($0) }, afterDrawing: { drawn in MainActor.assumeIsolated { drawn() } })
        let controller = ViewTestHost.host(
            PlaybackControlsView(
                viewModel: session, isLyricsPresented: .constant(false), openArtist: { _ in }, trace: trace),
            size: CGSize(width: 900, height: 120)
        )
        defer { ViewTestHost.tearDownAll() }
        func playPauseLabels() -> [String] {
            func buttons(_ view: NSView) -> [NSButton] {
                ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
            }
            let labels = [SpotiglassL10n.string("playback.pause"), SpotiglassL10n.string("playback.play")]
            return buttons(controller.view).compactMap { $0.accessibilityLabel() }.filter(labels.contains)
        }
        func barLines() -> [String] { logged.filter { $0.hasPrefix("bar updated to") } }
        let pause = [SpotiglassL10n.string("playback.pause")]
        let play = [SpotiglassL10n.string("playback.play")]
        let shownInitially = await AppKitTestSupport.settle(until: { playPauseLabels() == pause })
        XCTAssertTrue(shownInitially, "\(playPauseLabels())")

        // Pause, play, pause, each press as soon as the bar shows the one before.
        var last: Task<Void, Never>?
        for (shows, word) in [(play, "paused"), (pause, "playing"), (play, "paused")] {
            last = session.requestTogglePlayPause()
            let shown = await AppKitTestSupport.settle(until: { playPauseLabels() == shows })
            XCTAssertTrue(shown, "the bar didn't show \(word): \(playPauseLabels())")
        }
        let expected = ["bar updated to paused", "bar updated to playing", "bar updated to paused"]
        let allLogged = await AppKitTestSupport.settle(until: {
            barLines().map { $0.components(separatedBy: " ").prefix(4).joined(separator: " ") } == expected
        })
        XCTAssertTrue(allLogged, "a change the bar showed has no line in the log: \(barLines())")
        await last?.value
    }

    /// A change notice that arrives while a press is still on its way to the player reads a
    /// player that hasn't applied the press yet. That read must not undo the press (#645: "a
    /// late or stale status from the service never flips the UI back").
    func testAChangeNoticeBeforeThePlayerHasThePressDoesNotUndoIt() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        session.transportPollTask?.cancel()

        await session.requestTogglePlayPause()?.value
        XCTAssertTrue(Self.isPaused(session))
        // MusicKit announces something (the pause is still 333 ms away): the read says playing.
        player.onPlayerChange?()
        await session.transportSyncSchedulerTask?.value
        XCTAssertTrue(Self.isPaused(session), "a read from before the player paused flipped the bar back")

        player.advance(by: 0.4)
        player.onPlayerChange?()
        await session.transportSyncSchedulerTask?.value
        XCTAssertTrue(Self.isPaused(session))
    }

    /// Play in Wax, the player confirms it, then the media key pauses: the settle window that
    /// hides reads trailing the press must not hide the key's pause until the next poll.
    func testAMediaKeyRightAfterAConfirmedPressShowsAtOnce() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        session.transportPollTask?.cancel()

        // A play in Wax that the player applied before the first read after it: that read
        // confirms it, and the window still has a read to go.
        session.noteLocalPlaybackMutation(shouldSyncTransportImmediately: false, playExpectation: .playing)
        session.transportPollTask?.cancel()
        await session.syncTransportFromSpotify()
        XCTAssertTrue(Self.isPlaying(session))
        XCTAssertEqual(session.localMutationSettleTicksRemaining, 1, "the case needs the settle window still open")

        player.pressMediaKey()
        await waitUntil("the media key's pause shown", changes: session.objectWillChange, deadline: .seconds(1)) {
            Self.isPaused(session)
        }
        XCTAssertTrue(Self.isPaused(session), "the settle window hid the media key's pause")
    }

    /// The poll reads the media key's pause before MusicKit's notice of it arrives: that read is
    /// left out (the window after a confirmed play is still open), and the notice that follows
    /// must still bring the pause on screen.
    func testAMediaKeyPauseThePollReadFirstStillShowsWithTheNotice() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        session.noteLocalPlaybackMutation(shouldSyncTransportImmediately: false, playExpectation: .playing)
        session.transportPollTask?.cancel()
        await session.syncTransportFromSpotify()
        XCTAssertEqual(session.localMutationSettleTicksRemaining, 1)

        // The key pauses; the poll gets there before the notice.
        let notice = player.onPlayerChange
        player.onPlayerChange = nil
        player.pressMediaKey()
        player.onPlayerChange = notice
        await session.syncTransportFromSpotify()
        notice?()
        await waitUntil("the pause shown", changes: session.objectWillChange, deadline: .seconds(1)) {
            Self.isPaused(session)
        }
        XCTAssertTrue(Self.isPaused(session), "the bar kept showing playing after the notice")
    }

    /// A press the player confirmed, then "next": MusicKit announces the skip while it still
    /// reports the old song at 0:00. That read must stay hidden like any read after a skip, and
    /// the earlier press's confirmation must not open the window for it.
    func testAChangeNoticeDuringASkipAfterAConfirmedPressKeepsTheOldSongsPosition() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        try await provider.connectPlayer(generation: session.playbackHostGeneration)
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: Self.uris, startURI: nil), deviceID: "x")
        player.advance(by: 40)
        await session.syncTransportFromSpotify()
        session.transportPollTask?.cancel()
        // A play the player confirmed at the first read after it.
        session.noteLocalPlaybackMutation(shouldSyncTransportImmediately: false, playExpectation: .playing)
        session.transportPollTask?.cancel()
        await session.syncTransportFromSpotify()
        XCTAssertTrue(session.localCommandConfirmedByRead)

        await session.next()
        XCTAssertEqual(player.commands.last, "next")
        session.transportPollTask?.cancel()
        await session.transportSyncSchedulerTask?.value
        player.advance(by: 0.07)
        player.onPlayerChange?()
        await session.transportSyncSchedulerTask?.value
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[0])
        XCTAssertGreaterThan(
            session.currentNowPlaying?.positionMilliseconds ?? 0, 30_000, "the old song jumped to 0:00")

        player.advance(by: 1)
        player.onPlayerChange?()
        await session.transportSyncSchedulerTask?.value
        XCTAssertEqual(session.currentNowPlaying?.uri, Self.uris[1], "the next song shows once the player has it")
    }

    // MARK: - Errors name the service

    func testSpotifyErrorsKeepTheirMessages() {
        let premium = PlaybackSessionViewModel.displayError(for: SpotifyAPIError.forbidden(message: nil, details: nil))
        XCTAssertEqual(premium.title, SpotiglassL10n.string("error.playback.premium.title"))
        let expired = PlaybackSessionViewModel.displayError(for: SpotifyAPIError.unauthorized)
        XCTAssertEqual(expired.action, .reauthenticate)
        let failed = PlaybackSessionViewModel.displayError(
            for: SpotifyAPIError.server(statusCode: 502, message: nil, details: nil))
        // The sentence, not the error's debug text (#470).
        XCTAssertEqual(failed.message, SpotiglassL10n.string("error.spotify.serverProblem"))
    }

    func testAppleMusicErrorsNameAppleMusic() {
        let subscription = PlaybackSessionViewModel.displayError(
            for: MusicPlaybackError(service: .appleMusic, reason: .subscriptionRequired(message: nil))
        )
        XCTAssertEqual(subscription.title, SpotiglassL10n.string("error.playback.appleMusic.subscription.title"))
        XCTAssertNil(subscription.action)
        let permission = PlaybackSessionViewModel.displayError(
            for: MusicPlaybackError(service: .appleMusic, reason: .missingPermission)
        )
        XCTAssertEqual(permission.message, SpotiglassL10n.string("error.playback.appleMusic.permission.message"))
        XCTAssertNotEqual(permission.action, .reauthenticate, "Apple Music has no Spotify sign-in to repeat")
        let queue = QueueViewModel.displayError(
            for: MusicPlaybackError(service: .appleMusic, reason: .missingPermission))
        XCTAssertEqual(queue?.message, SpotiglassL10n.string("error.playback.appleMusic.permission.message"))
    }

    // MARK: - Lyrics

    func testLyricsKeyCoversAppleMusicSongsAndKeepsSpotifyKeys() {
        XCTAssertEqual(
            Self.nowPlaying(uri: "spotify:track:4uLU6hMCjMI75M1A2tKUQC").lyricsTrackKey, "4uLU6hMCjMI75M1A2tKUQC")
        XCTAssertEqual(Self.nowPlaying(uri: "applemusic:song:1440857781").lyricsTrackKey, "applemusic-song-1440857781")
        XCTAssertEqual(
            Self.nowPlaying(uri: "applemusic:song:i.B0VNYlBtxzX7aak").lyricsTrackKey,
            "applemusic-song-i-B0VNYlBtxzX7aak")
        XCTAssertNil(Self.nowPlaying(uri: "applemusic:music-video:1").lyricsTrackKey)
        XCTAssertNil(Self.nowPlaying(uri: "spotify:episode:1").lyricsTrackKey)
    }

    func testAppleMusicTracksGetLyrics() async {
        let track = Self.nowPlaying(uri: "applemusic:song:1440857781")
        XCTAssertEqual(PlaybackConnectionState.playing(track).currentLyricTrack, track)

        let queued = QueueItem.from(playback: track)
        XCTAssertEqual(queued.playbackNowPlayingForLyricsPrefetch()?.uri, track.uri)

        var fetched: [String] = []
        let lyrics = ImmersiveLyricsViewModel { track in
            fetched.append(track.name)
            return .instrumental
        }
        await lyrics.load(track: track)
        XCTAssertEqual(fetched, ["Can't Hold Us"])
        XCTAssertEqual(lyrics.phase, .ready(.instrumental))
    }

    /// A queued song credited "Tyler, The Creator & Kali Uchis" is prefetched with the credit as
    /// it plays, not cut at its comma into "Tyler" and "The Creator & Kali Uchis" (#790).
    func testLyricsPrefetchOfAQueuedSongSearchesWithTheArtistsItPlaysWith() async {
        let track = MusicTrack(
            id: "1790000001",
            name: "See You Again",
            artists: ["Tyler, The Creator & Kali Uchis"],
            albumArtworkURL: nil,
            albumName: "Flower Boy",
            albumID: nil,
            durationMilliseconds: 180_000,
            isExplicit: true,
            isPlayable: true,
            linkedFromID: nil,
            uri: "applemusic:song:1790000001"
        )
        guard
            let playing = MusicPlaybackSnapshot(
                transport: MusicPlaybackTransport(shuffle: false, repeatMode: .off),
                activeDevice: nil,
                isPlaying: true,
                item: .track(track)
            ).playbackNowPlaying
        else { return XCTFail("the song should be playing") }

        var fetched: [PlaybackNowPlaying] = []
        let lyrics = ImmersiveLyricsViewModel { track in
            fetched.append(track)
            return .instrumental
        }
        // Queued from the service's queue, and re-queued from what was playing.
        for queued in [QueueItem.from(queueItem: .track(track)), QueueItem.from(playback: playing)] {
            guard let prefetch = queued.playbackNowPlayingForLyricsPrefetch() else {
                return XCTFail("a queued song should prefetch its lyrics")
            }
            XCTAssertEqual(prefetch.lyricsTrackKey, playing.lyricsTrackKey)
            XCTAssertEqual(prefetch.artists, ["Tyler, The Creator & Kali Uchis"])
            XCTAssertEqual(prefetch.artists, playing.artists)
            XCTAssertEqual(prefetch.lrcLibArtistQuery, playing.lrcLibArtistQuery)
            XCTAssertEqual(prefetch.name, playing.name)
        }

        guard let prefetch = QueueItem.from(queueItem: .track(track)).playbackNowPlayingForLyricsPrefetch() else {
            return XCTFail("a queued song should prefetch its lyrics")
        }
        await lyrics.preload(track: prefetch)
        XCTAssertEqual(fetched.map(\.artists), [["Tyler, The Creator & Kali Uchis"]])
        XCTAssertEqual(fetched.map(\.lyricsTrackKey), [playing.lyricsTrackKey])
    }

    /// The transport bar's hints and connecting text name Apple Music in Apple Music mode, and
    /// Spotify keeps its own text.
    func testTransportTextNamesTheSelectedService() {
        let pairs = [
            ("playback.controls.previous.hint", "playback.controls.previous.appleMusic.hint"),
            ("playback.controls.playPause.hint", "playback.controls.playPause.appleMusic.hint"),
            ("playback.controls.next.hint", "playback.controls.next.appleMusic.hint"),
            ("playback.controls.state.connecting.title", "playback.controls.state.connecting.title.appleMusic"),
            ("playback.controls.state.connecting.subtitle", "playback.controls.state.connecting.subtitle.appleMusic"),
            ("playback.fallbackName", "playback.fallbackName.appleMusic"),
            ("playback.controls.device.hint", "playback.controls.device.appleMusic.hint"),
            ("queue.shuffle.hint", "queue.shuffle.appleMusic.hint"),
        ]
        for (spotifyKey, appleMusicKey) in pairs {
            let spotify = PlaybackControlsView.serviceString(spotifyKey, appleMusic: appleMusicKey, service: .spotify)
            let appleMusic = PlaybackControlsView.serviceString(
                spotifyKey, appleMusic: appleMusicKey, service: .appleMusic)
            XCTAssertEqual(spotify, SpotiglassL10n.string(spotifyKey), spotifyKey)
            XCTAssertTrue(spotify.contains("Spotify"), "\(spotifyKey): \(spotify)")
            XCTAssertFalse(appleMusic.contains("Spotify"), "\(appleMusicKey): \(appleMusic)")
            XCTAssertTrue(appleMusic.contains("Apple Music"), "\(appleMusicKey): \(appleMusic)")
        }
    }

    // MARK: - Playable registry

    func testMappingASongRemembersItForPlayback() throws {
        let song = try AppleMusicFixtures.song(id: "-7726707972698117572", title: "Can't Hold Us")
        let track = AppleMusicItemMapping.track(song)
        XCTAssertEqual(track.uri, "applemusic:song:-7726707972698117572")
        XCTAssertEqual(AppleMusicPlayableRegistry.shared.song(for: track.uri)?.id, song.id)
    }

    /// A saved song whose list hasn't loaded isn't in the registry, and is looked up by its ID
    /// (#1116). When that lookup fails (offline, say) its artists can't be read yet. It used to be
    /// left out of the answer, which means "nothing to say", and the menus remembered that: the
    /// song's menu kept offering only its whole credit. It answers incomplete now, so it's read
    /// again later (#1051).
    func testASongMissingFromTheRegistryIsNotReadableYetRatherThanEmpty() async throws {
        let uri = "applemusic:song:i.not-loaded-1051"
        XCTAssertNil(AppleMusicPlayableRegistry.shared.song(for: uri))
        struct Offline: Error {}
        var provider = AppleMusicBrowsingProvider()
        provider.songByID = { _ in throw Offline() }
        let links = try await provider.songLinks(uris: [uri])
        XCTAssertEqual(links[uri], MusicSongLinks(artists: [], album: nil, isComplete: false))
    }

    /// The songs of the list viewed first (Liked Songs) must not be evicted first just because
    /// they were registered first: viewing the list again makes them recent, and only songs
    /// nobody touched in a long time go (#400).
    func testRegistryEvictsTheLeastRecentlyUsedSongs() throws {
        let registry = AppleMusicPlayableRegistry(capacity: 4)
        let songs = try (1...6).map { try AppleMusicFixtures.song(id: "\($0)", title: "Song \($0)") }
        func uri(_ n: Int) -> String { "applemusic:song:\(n)" }
        for n in 1...4 { registry.register(songs[n - 1], for: uri(n)) }
        // Song 1 is mapped again (its list was reopened) and song 2 is looked up for playback.
        registry.register(songs[0], for: uri(1))
        XCTAssertEqual(registry.song(for: uri(2))?.id, songs[1].id)
        // A fifth song goes past the capacity and one batch is evicted down to 90 % (3 songs):
        // the least recently used ones (3, 4) go, not the first ones registered.
        registry.register(songs[4], for: uri(5))
        for dropped in [3, 4] { XCTAssertNil(registry.song(for: uri(dropped)), "song \(dropped)") }
        for kept in [1, 2, 5] { XCTAssertEqual(registry.song(for: uri(kept))?.id, songs[kept - 1].id, "song \(kept)") }
        // Registering a URI again doesn't count as a new entry.
        registry.register(songs[4], for: uri(5))
        registry.register(songs[0], for: uri(1))
        for kept in [1, 2, 5] { XCTAssertNotNil(registry.song(for: uri(kept)), "song \(kept)") }
    }

    // MARK: - Header play

    /// Right after launch the Apple Music player has no queue and reports nothing, so the
    /// session doesn't know its transport yet. The header's Shuffle must still shuffle.
    func testHeaderShuffleOnAFreshPlayerTurnsShuffleOn() async throws {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(provider: provider)
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        XCTAssertFalse(session.isTransportStateKnown)

        await DetailHeaderPlayback.shuffleAndPlay(target: .tracks(uris: Self.uris, playlistID: "p"), using: session)

        XCTAssertTrue(player.commands.contains("play"))
        let state = try await provider.fetchPlaybackState()
        XCTAssertEqual(state?.transport.shuffle, true)
    }

    /// Access turned off while the app runs: connecting fails with Apple Music's own
    /// permission text, not the raw diagnostic, and offers no Reconnect that can't help.
    func testAFailedAppleMusicConnectSaysToTurnAccessBackOn() async {
        let player = ScriptedAppleMusicPlayer()
        player.authorized = false
        let provider = AppleMusicPlaybackProvider(player: player)
        do {
            try await provider.connectPlayer(generation: .initial)
            XCTFail("Expected a permission error")
        } catch {
            let shown = PlaybackSessionViewModel.playbackHostConnectionFailedError(for: error)
            XCTAssertEqual(shown.message, SpotiglassL10n.string("error.playback.appleMusic.permission.message"))
            XCTAssertNil(shown.action)
        }
        let spotify = PlaybackSessionViewModel.playbackHostConnectionFailedError(for: URLError(.timedOut))
        XCTAssertEqual(spotify.title, SpotiglassL10n.string("error.playback.couldNotStart.title"))
        XCTAssertEqual(spotify.action, .reconnect)
    }

    /// The header's Shuffle starts at a random song. MusicKit only shuffles what comes after
    /// the first song, so that song moves to the front and every other song still plays.
    func testShuffleStartKeepsEverySongAhead() {
        let songs = Array(1...10)
        let order = MusicKitApplicationPlayer.movingToFront(songs, index: 9)
        XCTAssertEqual(order.first, 10)
        XCTAssertEqual(Array(order.dropFirst()), Array(1...9), "songs 1-9 still come after it")
        XCTAssertEqual(MusicKitApplicationPlayer.movingToFront(songs, index: 0), songs)
        XCTAssertEqual(MusicKitApplicationPlayer.movingToFront(songs, index: 99), songs)
    }

    func testDetailHeaderPlaysTheAppleMusicContext() {
        let album = PlaylistDetailViewModel(
            playlist: PlaylistRowViewModel(
                albumDisplayName: "Album", artistsDisplay: "A", totalTrackCount: 1, artworkURL: nil,
                albumID: "1440857781"),
            tracks: []
        )
        XCTAssertEqual(
            DetailHeaderPlayback.target(for: album, service: .appleMusic),
            .context(uri: "applemusic:album:1440857781", playlistID: "1440857781"))
        XCTAssertEqual(
            DetailHeaderPlayback.target(for: album, service: .spotify),
            .context(uri: "spotify:album:1440857781", playlistID: "1440857781"))
    }

    // MARK: - Fixtures

    static let uris = (1...6).map { "applemusic:song:\($0)" }

    private static func uri(_ item: MusicPlaybackItem) -> String? {
        if case .track(let track) = item { return track.uri }
        return nil
    }

    private static func nowPlaying(uri: String) -> PlaybackNowPlaying {
        PlaybackNowPlaying(
            name: "Can't Hold Us",
            artists: ["Macklemore & Ryan Lewis"],
            albumName: "The Heist",
            albumID: nil,
            albumArtURL: nil,
            durationMilliseconds: 258_000,
            positionMilliseconds: 0,
            uri: uri
        )
    }

    private static func playingSession(
        startIndex: Int = 0,
        passingErrorRecoveryDelay: Duration = .seconds(5),
        clock: any PlaybackClock = ContinuousClock()
    ) async throws -> (ScriptedAppleMusicPlayer, PlaybackSessionViewModel) {
        let player = ScriptedAppleMusicPlayer()
        let provider = AppleMusicPlaybackProvider(player: player)
        let session = PlaybackSessionViewModel(
            provider: provider,
            clock: clock,
            passingErrorRecoveryDelay: passingErrorRecoveryDelay
        )
        session.deviceID = AppleMusicPlaybackProvider.deviceID
        session.setActivePlaybackDeviceID(AppleMusicPlaybackProvider.deviceID)
        try await provider.play(.items(uris: uris, startURI: uris[startIndex]), deviceID: "x")
        player.advance(by: 1)
        await session.syncTransportFromSpotify()
        XCTAssertEqual(session.currentNowPlaying?.uri, uris[startIndex])
        return (player, session)
    }

    /// Moves the scripted player's clock forward and reads, like the session's poll does.
    private static func read(
        _ session: PlaybackSessionViewModel, _ player: ScriptedAppleMusicPlayer, at seconds: Double
    ) async throws {
        player.advance(by: seconds)
        await session.syncTransportFromSpotify()
    }

    private static func isPaused(_ session: PlaybackSessionViewModel) -> Bool {
        if case .paused = session.connectionState { return true }
        return false
    }

    private static func isPlaying(_ session: PlaybackSessionViewModel) -> Bool {
        if case .playing = session.connectionState { return true }
        return false
    }
}

/// MusicKit's `ApplicationMusicPlayer` with the measured lag: a command takes effect only
/// after `lag` seconds of scripted time; until then reads still show the old state (and a
/// skip already reports position 0 for the old item, as the real player does).
@MainActor
final class ScriptedAppleMusicPlayer: AppleMusicPlayerControlling {
    static let lag: [String: Double] = [
        "pause": 0.333, "resume": 0.297, "next": 0.305, "previous": 0.189, "stop": 0.074,
    ]

    var authorized = true
    var failure: Error?
    /// Songs the player refuses to add (not in the storefront).
    var refusedURIs: Set<String> = []
    /// Songs whose add fails with a plain failure every time, no reason given (#626).
    var failingURIs: Set<String> = []
    /// Thrown by every add at the end while set, like a network outage.
    var appendError: Error?
    private(set) var appendAttempts = 0
    /// Like MusicKit in #735 (macOS 27, a long library playlist): each add at the end is followed
    /// by the player moving to the next song by itself, no skip sent.
    var jumpsAfterAppend = false
    /// A skip MusicKit refuses; the song that was playing keeps playing.
    var skipFailure: MusicPlaybackError?
    /// Sends whenever a command is recorded, a lookup starts or stops waiting, or the repeat
    /// changes: what tests wait on.
    let changes = TestChanges()
    private(set) var commands: [String] = [] { didSet { changes.send() } }
    /// While true, play and enqueue wait in their lookup (like a slow MusicKit request) until
    /// ``releaseLookups()``. ``waitingLookups`` names who waits.
    var holdLookups = false
    /// While true, play waits after it set its queue (like MusicKit's own `play()` finishing)
    /// until ``releaseLookups()``; it waits as "started <uri>".
    var holdAfterQueueSet = false
    /// Like MusicKit on a Mac mini (#1038): a play sets its queue paused at 0:00 and announces
    /// it, and the player reports playing only 85 ms after its play returned.
    var startsPausedAtZero = false
    /// The songs of each album a play can start by its id, like an album's header Play.
    var albums: [String: [String]] = [:]
    private var lookupWaiters: [(name: String, resume: CheckedContinuation<Void, Never>)] = [] {
        didSet { changes.send() }
    }
    var waitingLookups: [String] { lookupWaiters.map(\.name) }

    func releaseLookups() {
        let waiting = lookupWaiters
        lookupWaiters.removeAll()
        for waiter in waiting { waiter.resume.resume() }
    }

    private func lookup(_ name: String) async {
        guard holdLookups else { return }
        await withCheckedContinuation { lookupWaiters.append((name, $0)) }
    }

    private(set) var now = 0.0
    private var queue: [String] = []
    private var index = 0
    private var playing = false
    private var positionBase = 0.0
    private var positionAnchor = 0.0
    private var shuffle = false
    private var repeatMode: MusicRepeatMode = .off { didSet { changes.send() } }
    /// The live player's queue rules, on this queue.
    private var book = AppleMusicQueueBook()
    private var pending: [(at: Double, apply: () -> Void)] = []

    func advance(by seconds: Double) {
        now += seconds
        let due = pending.filter { $0.at <= now }
        pending.removeAll { $0.at <= now }
        for entry in due { entry.apply() }
    }

    private func position() -> Double {
        playing ? positionBase + (now - positionAnchor) : positionBase
    }

    private func later(_ command: String, _ apply: @escaping () -> Void) {
        commands.append(command)
        pending.append((now + (Self.lag[command] ?? 0), apply))
    }

    func isAuthorized() -> Bool { authorized }

    func play(_ request: AppleMusicQueueRequest, isCurrent: @escaping @MainActor () -> Bool) async throws {
        if let failure = failure as? MusicPlaybackError { throw failure }
        if let failure { throw MusicPlaybackError(service: .appleMusic, reason: .failed, detail: "\(failure)") }
        let uris: [String]
        let start: String?
        switch request {
        case .items(let items, let startURI): (uris, start) = (items, startURI)
        case .album(let id): (uris, start) = (albums[id] ?? [], nil)
        case .playlist, .artist:
            uris = []
            start = nil
        }
        guard !uris.isEmpty else { throw MusicPlaybackError(service: .appleMusic, reason: .notFound) }
        await lookup("play \(start ?? uris.first ?? "")")
        // The live player's contract: a play overtaken during its lookup leaves the queue alone.
        guard isCurrent() else { throw CancellationError() }
        commands.append("play")
        queueIsFromLastLaunch = false
        // Like the live player: added songs not played yet go right after the new first song.
        let carried = (book.addedAhead(of: queue.indices.contains(index) ? index : nil) ?? 0..<0)
            .filter(queue.indices.contains)
            .map { queue[$0] }
        let startIndex = start.flatMap { uris.firstIndex(of: $0) } ?? 0
        var newQueue = uris
        newQueue.insert(contentsOf: carried, at: startIndex + 1)
        queue = newQueue
        index = startIndex
        playing = true
        positionBase = 0
        positionAnchor = now
        book.replace(
            with: newQueue.map { AppleMusicQueueBook.Row(uri: $0, title: $0) },
            carryingAdded: carried.count,
            after: startIndex
        )
        if startsPausedAtZero {
            playing = false
            onPlayerChange?()
        }
        if holdAfterQueueSet {
            await withCheckedContinuation { lookupWaiters.append(("started \(newQueue[startIndex])", $0)) }
        }
        if startsPausedAtZero {
            pending.append(
                (
                    now + 0.085,
                    { [self] in
                        positionAnchor = now
                        playing = true
                        onPlayerChange?()
                    }
                ))
        }
    }

    func pause() {
        later("pause") { [self] in
            positionBase = position()
            playing = false
        }
    }

    /// Called like MusicKit's own change notice, by ``pressMediaKey()``.
    var onPlayerChange: (@MainActor () -> Void)?

    /// The play/pause key on the keyboard, Control Center or AirPods: macOS hands it to MusicKit,
    /// which flips its player without the app and announces the change (#645).
    func pressMediaKey() {
        positionBase = position()
        positionAnchor = now
        playing.toggle()
        onPlayerChange?()
    }

    func advanceOnFailure(carryingPosition: Bool = false) {
        guard playing, index + 1 < queue.count else { return }
        index += 1
        positionBase = carryingPosition ? position() : 0
        positionAnchor = now
        onPlayerChange?()
    }

    var delaysReturn = false
    private var returningTo: Int?

    func pauseAndReturn(to entry: AppleMusicPlayerState.Entry) -> Bool {
        guard queue.indices.contains(entry.index), queue[entry.index] == entry.id else { return false }
        returningTo = entry.index
        commands.append("pause and return")
        if !delaysReturn { finishReturn() }
        return true
    }

    func finishReturn() {
        guard let returningTo else { return }
        index = returningTo
        self.returningTo = nil
        playing = false
        positionBase = 0
    }

    func resume() async throws {
        // Like MusicKit on the queue it restored from the last launch: `play()` returns and
        // nothing plays (#586).
        if queueIsFromLastLaunch {
            commands.append("resume")
            return
        }
        later("resume") { [self] in
            positionAnchor = now
            playing = true
        }
    }

    /// The queue MusicKit hands back after a relaunch: paused at 0:00, unplayable.
    private var queueIsFromLastLaunch = false

    func restoreLastLaunchQueue(_ uris: [String]) {
        queue = uris
        index = 0
        playing = false
        positionBase = 0
        queueIsFromLastLaunch = true
    }

    /// Like the live player: the queue stays, the songs added to it are forgotten.
    func stop() {
        book = AppleMusicQueueBook()
        later("stop") { [self] in
            positionBase = position()
            playing = false
        }
    }

    func seek(toMilliseconds milliseconds: Int) {
        commands.append("seek")
        positionBase = Double(milliseconds) / 1000
        positionAnchor = now
    }

    func skipToNext() async throws {
        if let skipFailure { throw skipFailure }
        positionBase = 0
        positionAnchor = now
        later("next") { [self] in
            index = min(index + 1, queue.count - 1)
            positionBase = 0
            positionAnchor = now
        }
    }

    func skipToPrevious() async throws {
        let restart = index == 0
        positionBase = 0
        positionAnchor = now
        later("previous") { [self] in
            if !restart { index -= 1 }
            positionBase = 0
            positionAnchor = now
        }
    }

    func setShuffle(_ enabled: Bool) {
        shuffle = enabled
        book.forgetPositions()
    }
    func setRepeat(_ mode: MusicRepeatMode) { repeatMode = mode }

    func enqueue(uri: String, isCurrent: @escaping @MainActor () -> Bool) async throws {
        await lookup("enqueue \(uri)")
        // The live player's contract: an add from a session that ended leaves the queue alone.
        guard isCurrent() else { throw CancellationError() }
        commands.append("enqueue \(uri)")
        let current = queue.indices.contains(index) ? index : nil
        let plan = book.planAdd(
            AppleMusicQueueBook.Row(uri: uri, title: uri), currentIndex: current, entryCount: queue.count)
        queue.insert(uri, at: min(plan.index ?? current.map { $0 + 1 } ?? queue.count, queue.count))
        book.finishAdd(plan)
    }

    func append(uri: String, isCurrent: @escaping @MainActor () -> Bool) async throws {
        appendAttempts += 1
        await lookup("append \(uri)")
        guard isCurrent() else { throw CancellationError() }
        // Not in the storefront: the live player's lookup finds no item.
        if refusedURIs.contains(uri) {
            throw MusicPlaybackError(service: .appleMusic, reason: .notFound, detail: "not available")
        }
        if let appendError { throw appendError }
        if failingURIs.contains(uri) {
            throw MusicPlaybackError(service: .appleMusic, reason: .failed, detail: "add failed")
        }
        commands.append("append \(uri)")
        let current = queue.indices.contains(index) ? index : nil
        let plan = book.planAppend(
            AppleMusicQueueBook.Row(uri: uri, title: uri), currentIndex: current, entryCount: queue.count)
        queue.insert(uri, at: min(plan.index ?? queue.count, queue.count))
        book.finishAdd(plan)
        if jumpsAfterAppend, index + 1 < queue.count {
            index += 1
            positionBase = 0
            positionAnchor = now
        }
    }

    /// How often the player was read.
    private(set) var reads = 0

    func readState() -> AppleMusicPlayerState {
        reads += 1
        guard queue.indices.contains(index) else {
            return AppleMusicPlayerState(
                status: .stopped, current: nil, positionMilliseconds: 0, shuffle: shuffle, repeatMode: repeatMode)
        }
        return AppleMusicPlayerState(
            status: playing ? .playing : .paused,
            current: track(queue[index]),
            positionMilliseconds: Int(position() * 1000),
            shuffle: shuffle,
            repeatMode: repeatMode,
            entry: .init(id: queue[index], index: index)
        )
    }

    func readUpcoming(after entry: AppleMusicPlayerState.Entry?) -> [MusicTrack] {
        let index = entry?.index ?? index
        guard queue.indices.contains(index) else { return [] }
        return queue[(index + 1)...].map(track)
    }

    /// The URIs queued after the current song, as the player holds them.
    var upcomingURIs: [String] {
        queue.indices.contains(index) ? Array(queue[(index + 1)...]) : []
    }

    private var removed: [UUID: (uris: [String], book: AppleMusicQueueBook.Removal)] = [:]

    /// The live player's removal, on this queue.
    func removeUpcoming(at positions: [Int]) -> QueueRemovalReceipt {
        guard queue.indices.contains(index) else { return QueueRemovalReceipt(positions: [], tracks: []) }
        let upcomingCount = queue.count - index - 1
        let chosen = Array(Set(positions)).sorted().filter { (0..<upcomingCount).contains($0) }
        let indices = chosen.map { index + 1 + $0 }
        let uris = indices.map { queue[$0] }
        commands.append("remove \(uris.joined(separator: ","))")
        let entryCount = queue.count
        for absolute in indices.reversed() { queue.remove(at: absolute) }
        let bookRemoval = book.remove(at: indices, entryCount: entryCount)
        let receipt = QueueRemovalReceipt(positions: chosen, tracks: uris.map(track))
        removed[receipt.id] = (uris, bookRemoval)
        return receipt
    }

    /// Undo puts this many songs back, then fails the way the live player does once nothing
    /// plays any more. Nil: every song goes back.
    var restoreFailsAfter: Int?

    func restoreUpcoming(_ receipt: QueueRemovalReceipt, isCurrent: @escaping @MainActor () -> Bool) async throws {
        guard let entry = removed.removeValue(forKey: receipt.id), queue.indices.contains(index) else {
            throw MusicPlaybackError(service: .appleMusic, reason: .notFound)
        }
        commands.append("restore \(entry.uris.joined(separator: ","))")
        var indices: [Int] = []
        // One song at a time, like the live player (#851).
        for (offset, (position, uri)) in zip(receipt.positions, entry.uris).enumerated() {
            if let restoreFailsAfter, offset >= restoreFailsAfter {
                throw MusicPlaybackError(
                    service: .appleMusic, reason: .notFound, detail: "Nothing plays to put the songs back after")
            }
            let absolute = min(index + 1 + position, queue.count)
            book.restore(entry.book.song(offset), at: [absolute], entryCount: queue.count)
            queue.insert(uri, at: absolute)
            indices.append(absolute)
        }
    }

    /// Each song of a move goes back in only once this is called for it (#1059), so a test can look
    /// at the panel while the player still has the songs out. Nil: they go straight back in.
    var moveGate: AsyncStream<Void>?

    /// The live player's move, on this queue: out at once, back in one at a time.
    func moveUpcoming(from sources: [Int], to targets: [Int], isCurrent: @escaping @MainActor () -> Bool)
        async throws
    {
        guard queue.indices.contains(index), sources.count == targets.count else { return }
        let upcomingCount = queue.count - index - 1
        guard sources.allSatisfy({ (0..<upcomingCount).contains($0) }) else { return }
        let indices = sources.map { index + 1 + $0 }
        let uris = indices.map { queue[$0] }
        commands.append("move \(uris.joined(separator: ",")) to \(targets.map(String.init).joined(separator: ","))")
        let entryCount = queue.count
        for absolute in indices.reversed() { queue.remove(at: absolute) }
        let taken = book.remove(at: indices, entryCount: entryCount)
        var gate = moveGate?.makeAsyncIterator()
        for (offset, (target, uri)) in zip(targets, uris).enumerated() {
            if gate != nil { _ = await gate?.next() }
            guard isCurrent() else { throw CancellationError() }
            let absolute = min(index + 1 + target, queue.count)
            book.restore(taken.song(offset), at: [absolute], entryCount: queue.count)
            queue.insert(uri, at: absolute)
        }
    }

    /// What the player reads back for a song, by URI: a song set here reads with its own title,
    /// artists and length, as MusicKit's does; any other is named after its URI.
    var songs: [String: MusicTrack] = [:]

    private func track(_ uri: String) -> MusicTrack {
        songs[uri] ?? Self.track(uri)
    }

    private static func track(_ uri: String) -> MusicTrack {
        MusicTrack(
            id: uri,
            name: uri,
            artists: ["Artist"],
            albumArtworkURL: nil,
            durationMilliseconds: 240_000,
            isExplicit: false,
            isPlayable: true,
            linkedFromID: nil,
            uri: uri
        )
    }
}

/// MusicKit's player as measured for #476: a new queue is taken at once; a queue that names its
/// start can be refused ("Prepare queue failed with unexpected start item"), and a song it won't
/// play is refused ("Failed to prepare to play"). Either way the refused queue stays current,
/// paused at 0:00.
@MainActor
final class RefusingQueueStarter: AppleMusicQueueStarting {
    let refusedIDs: Set<String>
    var refusesNamedStart: Bool
    /// Refuses this many named starts, then takes them (MusicKit's refusal is luck).
    var namedStartRefusalsLeft = 0
    /// Shuffle on in MusicKit's player.
    var shuffles = false
    private(set) var entries: [MusicPlayer.Queue.Entry] = []
    private(set) var currentEntry: MusicPlayer.Queue.Entry?
    private(set) var isPlaying = false
    private(set) var commands: [String] = []
    /// The start each queue named, by title (nil: none named).
    private(set) var namedStarts: [String?] = []
    private var startIsNamed = false
    var playbackTime: TimeInterval = 0

    init(refusing ids: Set<String> = [], refusesNamedStart: Bool = false) {
        refusedIDs = ids
        self.refusesNamedStart = refusesNamedStart
    }

    func setQueue(_ entries: [MusicPlayer.Queue.Entry], startingAt entry: MusicPlayer.Queue.Entry?) {
        commands.append("queue")
        namedStarts.append(entry?.title)
        self.entries = entries
        filledInLater = nil
        // With shuffle on MusicKit starts a queue that doesn't name its start on a random song;
        // here always the last, so a test can tell.
        currentEntry = entry ?? (shuffles && entries.count > 1 ? entries.last : entries.first)
        startIsNamed = entry != nil
        isPlaying = false
        playbackTime = 0
    }

    func play() async throws {
        commands.append("play")
        do {
            try await whileMusicKitWorks()
        } catch {
            lastPlayRefused = true
            throw error
        }
        if keepsOnlyTheFirstSongOfARetriedQueue, lastPlayRefused, let currentEntry {
            entries = [currentEntry]
        } else if showsOnlyThePressedSongUntilSettled, let currentEntry {
            filledInLater = entries
            entries = [currentEntry]
        }
        lastPlayRefused = false
        isPlaying = currentEntry != nil
    }

    func prepareToPlay() async throws {
        commands.append("prepare")
        try await whileMusicKitWorks()
    }

    /// MusicKit on #736: the queue set after a refused one is played holding only its first song.
    var keepsOnlyTheFirstSongOfARetriedQueue = false
    /// MusicKit on macOS 27 (#736): right after a queue plays it shows only its current song,
    /// and the rest once it settles.
    var showsOnlyThePressedSongUntilSettled = false
    private var filledInLater: [MusicPlayer.Queue.Entry]?
    /// Every add fails.
    var refusesAdds = false
    /// MusicKit on #613: an insert sent right behind another, before it took that one in (a
    /// settle), stops the playing song.
    var stopsOnBackToBackInserts = false
    private var insertsNotTakenIn = 0
    private var lastPlayRefused = false
    /// MusicKit on macOS 27 (#389): an added song keeps a stand-in id until MusicKit takes it in,
    /// here only on ``takeInAdds()``. An insert sent while one waits stops the playing song (#613).
    var takesInAddsWhenTold = false
    /// The stand-in id of each added entry MusicKit hasn't taken in yet.
    private var standIns: [String: String] = [:]
    private var queueObservers: [UUID: @MainActor () -> Void] = [:]

    /// MusicKit takes in every song added so far and announces the change.
    func takeInAdds() {
        standIns = [:]
        for observer in queueObservers.values { observer() }
    }

    /// The queue as ``AppleMusicQueueAdds`` sees it.
    func changes(clock: ManualPlaybackClock) -> AppleMusicQueueChanges {
        AppleMusicQueueChanges(
            entryIDs: { self.entries.map { self.standIns[$0.id] ?? "i.\($0.id)" } },
            queueNumber: { 0 },
            observe: { changed in
                let key = UUID()
                self.queueObservers[key] = changed
                return AnyCancellable { [weak self] in
                    MainActor.assumeIsolated { _ = self?.queueObservers.removeValue(forKey: key) }
                }
            },
            clock: clock
        )
    }

    private func added(_ entries: [MusicPlayer.Queue.Entry]) {
        guard takesInAddsWhenTold else { return }
        if !standIns.isEmpty { isPlaying = false }
        for entry in entries { standIns[entry.id] = UUID().uuidString }
    }

    func settle(until done: @escaping @MainActor () -> Bool) async {
        commands.append("settle")
        insertsNotTakenIn = 0
        if let filledInLater {
            entries = filledInLater
            self.filledInLater = nil
        }
    }

    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], afterCurrent: Bool, why: String) async throws {
        commands.append("add \(entries.count) \(afterCurrent ? "after current" : "at the end")")
        // MusicKit on #613: an insert sent before it has taken in the one before stops the
        // playing song.
        if stopsOnBackToBackInserts, insertsNotTakenIn > 0 { isPlaying = false }
        insertsNotTakenIn += 1
        if refusesAdds { throw NSError(domain: "MPMusicPlayerControllerErrorDomain", code: 1) }
        let index =
            afterCurrent
            ? currentEntry.flatMap { current in self.entries.firstIndex { $0.id == current.id } }.map { $0 + 1 } ?? 0
            : self.entries.count
        self.entries.insert(contentsOf: entries, at: index)
        added(entries)
    }

    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], after count: Int) {
        commands.append("add \(entries.count) after current and \(count) more")
        let currentIndex = currentEntry.flatMap { current in self.entries.firstIndex { $0.id == current.id } }
        self.entries.insert(contentsOf: entries, at: min((currentIndex ?? -1) + 1 + count, self.entries.count))
        added(entries)
    }

    /// Holds every play and prepare until ``releasePlay()``, like MusicKit working on it, so a
    /// test can press again meanwhile.
    var holdsPlays = false
    private var held: [CheckedContinuation<Void, Never>] = []

    /// Lets the play held longest go on.
    func releasePlay() {
        guard !held.isEmpty else { return XCTFail("no play is held") }
        held.removeFirst().resume()
    }

    /// Tests waiting for a number of held plays, resumed by the play that reaches it.
    private var heldWaiters: [(id: UUID, count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// Waits until `count` plays are held, however long the press takes to reach the player on a
    /// busy machine (#517). The deadline only keeps a press that never comes from hanging the run.
    func waitForHeldPlays(_ count: Int, deadline: Duration = testWaitDeadline) async {
        if held.count < count {
            let id = UUID()
            let guardTask = Task { @MainActor [weak self] in
                guard (try? await Task.sleep(for: deadline)) != nil else { return }
                self?.resumeHeldWaiter(id)
            }
            await withCheckedContinuation { heldWaiters.append((id, count, $0)) }
            guardTask.cancel()
        }
        XCTAssertEqual(held.count, count, "plays held")
    }

    private func resumeHeldWaiter(_ id: UUID) {
        guard let index = heldWaiters.firstIndex(where: { $0.id == id }) else { return }
        heldWaiters.remove(at: index).continuation.resume()
    }

    private func holdPlay(_ continuation: CheckedContinuation<Void, Never>) {
        held.append(continuation)
        let reached = heldWaiters.filter { $0.count <= held.count }
        heldWaiters.removeAll { $0.count <= held.count }
        for waiter in reached { waiter.continuation.resume() }
    }

    /// MusicKit decides on the queue it was handed; what happens while it works comes after.
    private func whileMusicKitWorks() async throws {
        let refusal = Result { try refuseIfNeeded() }
        if holdsPlays {
            await withCheckedContinuation { holdPlay($0) }
        }
        try refusal.get()
    }

    func pause() {
        commands.append("pause")
        isPlaying = false
    }

    func stop() {
        commands.append("stop")
        isPlaying = false
    }

    private func refuseIfNeeded() throws {
        if namedStartRefusalsLeft > 0, startIsNamed {
            namedStartRefusalsLeft -= 1
            isPlaying = false
            throw NSError(
                domain: "MPMusicPlayerControllerErrorDomain", code: 6,
                userInfo: [NSDebugDescriptionErrorKey: "Prepare queue failed with unexpected start item"])
        }
        if refusesNamedStart, startIsNamed {
            isPlaying = false
            throw NSError(
                domain: "MPMusicPlayerControllerErrorDomain", code: 6,
                userInfo: [NSDebugDescriptionErrorKey: "Prepare queue failed with unexpected start item"])
        }
        guard case .song(let song) = currentEntry?.item, refusedIDs.contains(song.id.rawValue) else { return }
        isPlaying = false
        playbackTime = 0
        throw NSError(
            domain: "MPMusicPlayerControllerErrorDomain", code: 6,
            userInfo: [NSDebugDescriptionErrorKey: "Failed to prepare to play"])
    }
}

/// The same shuffle on every run.
private struct SeededOrder: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
