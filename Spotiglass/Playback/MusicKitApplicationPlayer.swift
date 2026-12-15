import Combine
import Foundation
import MusicKit

/// The live ``AppleMusicPlayerControlling``: MusicKit's `ApplicationMusicPlayer.shared`, plus
/// the lookups that turn `applemusic:` URIs back into MusicKit items.
///
/// Songs come from ``AppleMusicPlayableRegistry`` (the items the browser mapped); anything
/// else is looked up in the library first, then in the catalog. Albums and playlists are
/// queued song by song, so the player can report each song under the URI its row has and the
/// browser can mark the playing row.
@MainActor
final class MusicKitApplicationPlayer: AppleMusicPlayerControlling {
    /// Songs that are not in ``AppleMusicPlayableRegistry`` are looked up one by one; a longer
    /// list than this plays the songs found so far.
    static let fallbackLookupLimit = 50
    /// An album or playlist plays this many songs at most.
    static let contextTrackLimit = 1_000
    /// An artist "context" plays this many songs at most.
    static let artistSongLimit = 100

    private let player = ApplicationMusicPlayer.shared
    /// Logs how long the player took to start or stop after each command (#679).
    private lazy var soundWatch = AppleMusicSoundWatch(read: { [player] in
        AppleMusicSoundWatch.Reading(
            positionSeconds: player.playbackTime,
            entryID: player.queue.currentEntry?.id,
            isPlaying: player.state.playbackStatus == .playing
        )
    })
    /// Starts queues and gives back what last played when MusicKit refuses one (#476).
    /// MusicKit's queue changes, followed across the new queue each start hands the player (#625).
    private lazy var queueWatch = MusicKitQueueWatch(player: player)
    private lazy var starts = AppleMusicQueueStarts<RestorePoint>(
        player: MusicKitQueueStarter(player: player, watch: queueWatch))
    /// Checks that the player took every song the last start asked for (#736).
    private var fillInTask: Task<Void, Never>?
    /// The songs I put right after the current one since the last start began (#743).
    private var ownAdds = AppleMusicOwnAdds()
    /// Holds each add to the queue until MusicKit has taken in the one before it (#613, #625).
    private lazy var adds = AppleMusicQueueAdds(changes: queueWatch.changes)

    /// What the player keeps about a queue, given back with it after a refused start.
    private struct RestorePoint {
        let book: AppleMusicQueueBook
        let uris: [String: String]
    }

    /// The row URI of each queued song. MusicKit hands queued entries back with new ids and
    /// with the song's catalog id instead of the library id the row was built with, so entries
    /// are matched on what they show: title, subtitle and length, then title and subtitle
    /// alone (``entryKeys(title:subtitle:durationSeconds:)``).
    private var uriByEntryKey: [String: String] = [:]
    /// Counts the queues ``uriByEntryKey`` was filled for, so a failed add only takes back keys
    /// from the queue it was added to.
    private var uriMapGeneration = 0
    /// The row at each queue position and where the added songs are (positions, because
    /// MusicKit's entry ids don't last); see ``AppleMusicQueueBook``.
    private var book = AppleMusicQueueBook()
    /// Shuffle as last asked for. MusicKit drops its shuffle mode when the queue is replaced
    /// (and before there is a queue), so every new queue gets it again.
    private lazy var shuffleWanted = player.state.shuffleMode == .songs
    /// Repeat as last asked for, set again on every new queue like shuffle.
    private var repeatWanted: MusicPlayer.RepeatMode?
    /// Notices the position jumping while it plays, for the log (#590).
    private var positionWatch = PlaybackPositionWatch()
    /// Logs what the player reports by itself: status, rate, the current entry (#590), and
    /// passes each change on (#645).
    private let stateObserver: AppleMusicPlayerStateObserver
    /// Queued songs come without their artists' IDs; these are read once per song (#637).
    private let songArtists = AppleMusicSongArtists()
    /// Upcoming songs whose artists are read ahead; the queue shows about this many.
    static let upcomingArtistLookahead = 25

    /// Called when the player's status, rate or current song changed by itself (#645).
    var onPlayerChange: (@MainActor () -> Void)? {
        get { stateObserver.onChange }
        set { stateObserver.onChange = newValue }
    }

    init() {
        stateObserver = AppleMusicPlayerStateObserver(player: ApplicationMusicPlayer.shared)
    }

    func isAuthorized() -> Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    func play(_ request: AppleMusicQueueRequest, isCurrent: @escaping @MainActor () -> Bool) async throws {
        try await requireSubscription()
        let resolved: [(uri: String, entry: MusicPlayer.Queue.Entry)]
        var startURI: String?
        switch request {
        case .items(let uris, let start):
            resolved = try await Self.resolveEntries(uris, lookingUpFirst: start)
            startURI = start
        case .album(let id):
            // The browser's reads, which follow long catalog albums and playlists without
            // MusicKit's batches (#465).
            let source = MusicKitContentSource()
            guard var album = try await Self.mapped("album \(id) for Play", { try await source.album(id: id) }) else {
                throw Self.notFound(id)
            }
            // A saved album's page shows its catalog album, so its Play plays that (#658): the
            // one the page matched, else the one the saved album names.
            if let catalogID = AppleMusicCatalogMatches.shared.catalogID(for: id)
                ?? AppleMusicBrowsingProvider.catalogID(of: album)
            {
                do {
                    if let catalog = try await source.album(id: catalogID) { album = catalog }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    SpotiglassLog.info(
                        .playback,
                        "Catalog album read for Play failed (\(MusicKitContentSource.describe(error))); playing the saved album"
                    )
                }
            }
            resolved = try await Self.entries(
                for: Self.mapped("album tracks for Play") {
                    try await source.tracks(of: album, limit: Self.contextTrackLimit)
                })
        case .playlist(let id):
            let source = MusicKitContentSource()
            guard
                let tracks = try await Self.mapped(
                    "playlist tracks for Play",
                    {
                        try await source.playlistTracks(playlistID: id, limit: Self.contextTrackLimit)
                    })
            else { throw Self.notFound(id) }
            resolved = Self.entries(for: tracks)
        case .artist(let id):
            resolved = Self.entries(for: try await Self.artistSongs(id: id))
        }
        guard isCurrent() else { throw CancellationError() }
        guard !resolved.isEmpty else { throw Self.notFound("\(request)") }
        // The row that was clicked must play; if it couldn't be found, say so instead of
        // quietly starting another song.
        if let startURI, !resolved.contains(where: { $0.uri == startURI }) { throw Self.notFound(startURI) }
        let explicitBlocked = AppleMusicContentRestrictions.isExplicitMusicBlocked()
        if explicitBlocked {
            await Self.lookUpRatings(resolved.map(\.entry) + carriedAddedSongs().map(\.entry))
            guard isCurrent() else { throw CancellationError() }
        }
        let queueable = try Self.leavingOutBlocked(resolved, startURI: startURI, explicitBlocked: explicitBlocked)
        // No row was picked (an album, playlist or artist from its header): with shuffle on it
        // starts at a random song, like Spotify. Shuffle only reorders what comes after the
        // song that plays first, so that song moves to the front and every other one stays
        // ahead of it.
        let ordered =
            startURI == nil && shuffleWanted
            ? Self.movingToFront(queueable, index: Int.random(in: queueable.indices))
            : queueable
        let startIndex = ordered.firstIndex { $0.uri == startURI } ?? 0
        // Songs added with Add to queue that haven't played yet stay queued, right after the
        // new first song, like Spotify's queue. With shuffle off they go into the new queue
        // as it is set; with shuffle on MusicKit reshuffles a new queue, so they are inserted
        // after that instead, or they'd end up anywhere in it.
        // Songs added before the Mac started blocking explicit music are left out too.
        let carried = Self.droppingBlocked(carriedAddedSongs(), explicitBlocked: explicitBlocked)
        let carriedInQueue = shuffleWanted ? [] : carried
        var queued = ordered
        queued.insert(contentsOf: carriedInQueue, at: startIndex + 1)
        let current = RestorePoint(book: book, uris: uriByEntryKey)
        uriByEntryKey = [:]
        uriMapGeneration += 1
        for item in queued + (shuffleWanted ? carried : []) {
            remember(item.uri, for: item.entry)
        }
        book.replace(
            with: queued.map { AppleMusicQueueBook.Row(uri: $0.uri, title: $0.entry.title) },
            carryingAdded: carriedInQueue.count,
            after: startIndex
        )
        let ownBook = book
        let ownURIs = uriByEntryKey
        // MusicKit may only take the queue from the pressed song on.
        let played = { (leftOut: Int) -> RestorePoint in
            var book = ownBook
            book.dropFirst(leftOut)
            return RestorePoint(book: book, uris: ownURIs)
        }
        let started: AppleMusicQueueStarts<RestorePoint>.Started
        ownAdds.startBegan()
        let requestedAt = PlaybackTrace.shared.recentRequestAt
        let sentAt = ContinuousClock.now
        let before = soundWatch.readNow()
        do {
            started = try await starts.start(
                queued.map(\.entry),
                at: startIndex,
                shuffles: shuffleWanted,
                currentRows: current,
                rowsPlayed: played
            )
        } catch let refused as AppleMusicQueueStarts<RestorePoint>.Refused {
            // MusicKit switched to the new queue before it refused to play it. What the player
            // holds now is what the start gave back (#476).
            switch refused.left {
            case .previousQueue(let rows, let leftOutBefore):
                // Given back without the songs before the current one, every position moves up.
                book = rows.book
                book.forgetPendingAdds()
                book.dropFirst(leftOutBefore)
                uriByEntryKey = rows.uris
                applyModesToNewQueue()
            case .nothing:
                book = AppleMusicQueueBook()
                uriByEntryKey = [:]
            case .replaced:
                break
            }
            throw Self.mappedError(refused.underlying)
        }
        // The player switches to a queue it was given only once it plays, so shuffle, repeat
        // and (with shuffle on) the carried songs go in now. A queue that replaced this one
        // meanwhile (a newer play, or a stop) owns the player, its book and its rows: leave
        // them alone.
        guard starts.holdsQueue(started) else { return }
        // After the modes and the carried songs, so its add never lands right next to theirs.
        defer { fillInLater(started) }
        soundWatch.watch("play", for: .movesOnAnotherSong, sentAt: sentAt, before: before, requestedAt: requestedAt)
        // The book is still this queue's when MusicKit took it at once (an add may have finished
        // meanwhile). When it only took it from the pressed song on, the queue was set again: an
        // add that went into the refused one is gone with it, so the book is this queue's own,
        // moved up.
        if started.leftOut > 0 {
            book = played(started.leftOut).book
        }
        applyModesToNewQueue()
        if shuffleWanted, !carried.isEmpty {
            // All in one insert right after the current song, in the order they were added
            // (#847).
            ownAdds.carried(carried.map(\.entry.title))
            let stillHeld: Bool
            do {
                // In the same line as Autoplay's and Add to Queue's adds (#956).
                stillHeld = try await starts.insertCarried(carried.map(\.entry), into: started) { [adds] insert in
                    try await adds.add(waitingForIt: false, insert)
                }
            } catch {
                throw Self.mappedError(error)
            }
            guard stillHeld else { return }
            let entries = player.queue.entries
            if let current = player.queue.currentEntry,
                let currentIndex = entries.firstIndex(where: { $0.id == current.id })
            {
                book.markAdded(start: currentIndex + 1, count: carried.count)
            }
        }
        // An Add to Queue that finished while the start ran went into a book the start then
        // replaced: the song stays next, so it stays in the added run too (#743).
        noteOwnAhead()
    }

    /// Counts the songs I put right after the current one since the start began, and that the
    /// book lost, as added again (#743).
    private func noteOwnAhead() {
        guard !ownAdds.titles.isEmpty else { return }
        let entries = Array(player.queue.entries)
        guard let current = player.queue.currentEntry,
            let currentIndex = entries.firstIndex(where: { $0.id == current.id })
        else { return }
        book.noteOwnAhead(titles: entries.map(\.title), currentIndex: currentIndex, own: ownAdds.titles) { index in
            let entry = entries[index]
            return Self.keys(entry).lazy.compactMap({ self.uriByEntryKey[$0] }).first.map {
                AppleMusicQueueBook.Row(uri: $0, title: entry.title)
            }
        }
    }

    /// MusicKit fills a started queue in after it plays (#736), so whether it took every song
    /// is checked in the background: the first sound and the bar don't wait for it.
    private func fillInLater(_ started: AppleMusicQueueStarts<RestorePoint>.Started) {
        fillInTask?.cancel()
        fillInTask = Task { [weak self] in
            let fill = await self?.starts.fillIn(
                started,
                own: { [weak self] in self?.ownAdds.titles ?? [] },
                // In the same line as Autoplay's and Add to Queue's adds (#872).
                line: { [weak self] insert in
                    guard let self else { throw CancellationError() }
                    try await adds.add(waitingForIt: false, insert)
                }
            )
            // Cancelled: a newer start or an Add to Queue took over, and owns `fillInTask`.
            guard let self, !Task.isCancelled else { return }
            fillInTask = nil
            guard let fill else { return }
            SpotiglassLog.info(
                .playback,
                "Apple Music queue started: the player holds \(fill.holds) of \(fill.asked) songs from the pressed one on"
            )
        }
    }

    func pause() {
        PlaybackTrace.shared.command("pause")
        let sentAt = ContinuousClock.now
        player.pause()
        starts.paused()
        soundWatch.watch("pause", for: .holdsStill, sentAt: sentAt, requestedAt: PlaybackTrace.shared.recentRequestAt)
    }

    func pauseAndReturn(to entry: AppleMusicPlayerState.Entry) -> Bool {
        let queue = player.queue
        guard let original = queue.entries.first(where: { $0.id == entry.id }) else { return false }
        pause()
        PlaybackTrace.shared.command("returnToEntry", "first song that failed")
        queue.currentEntry = original
        positionWatch.reset()
        return true
    }

    func resume() async throws {
        PlaybackTrace.shared.command("play", "(resume)")
        let requestedAt = PlaybackTrace.shared.recentRequestAt
        let sentAt = ContinuousClock.now
        let before = soundWatch.readNow()
        try await Self.mapped("player.play (resume)") { try await self.player.play() }
        starts.playerPlays()
        soundWatch.watch("resume", for: .moves, sentAt: sentAt, before: before, requestedAt: requestedAt)
    }

    func stop() {
        soundWatch.cancel()
        fillInTask?.cancel()
        fillInTask = nil
        ownAdds.stopped()
        starts.stop()
        book = AppleMusicQueueBook()
        uriByEntryKey = [:]
        uriMapGeneration += 1
        removals = []
    }

    func seek(toMilliseconds milliseconds: Int) {
        PlaybackTrace.shared.command("seek", "to \(PlaybackPositionWatch.time(milliseconds))")
        positionWatch.reset()
        player.playbackTime = TimeInterval(milliseconds) / 1000
    }

    func skipToNext() async throws {
        PlaybackTrace.shared.command("skipToNext")
        let requestedAt = PlaybackTrace.shared.recentRequestAt
        let sentAt = ContinuousClock.now
        let before = soundWatch.readNow()
        try await Self.mapped("player.skipToNextEntry") { try await self.player.skipToNextEntry() }
        starts.playerPlays()
        soundWatch.watch(
            "skipToNext", for: .movesOnAnotherSong, sentAt: sentAt, before: before, requestedAt: requestedAt)
    }

    func skipToPrevious() async throws {
        PlaybackTrace.shared.command("skipToPrevious")
        let requestedAt = PlaybackTrace.shared.recentRequestAt
        let sentAt = ContinuousClock.now
        let before = soundWatch.readNow()
        try await Self.mapped("player.skipToPreviousEntry") { try await self.player.skipToPreviousEntry() }
        starts.playerPlays()
        soundWatch.watch(
            "skipToPrevious", for: .movesOnAnotherSong, sentAt: sentAt, before: before, requestedAt: requestedAt)
    }

    func setShuffle(_ enabled: Bool) {
        // Compared with what was last asked for, not with what the player reports: its state
        // trails commands, so a quick on-then-off would otherwise be dropped.
        let changed = enabled != shuffleWanted
        shuffleWanted = enabled
        // Positions hold until shuffle reorders the queue: note each entry's row by id first.
        if changed { noteEntries() }
        PlaybackTrace.shared.command("shuffle", enabled ? "on" : "off")
        player.state.shuffleMode = enabled ? .songs : .off
        if changed { book.forgetPositions() }
    }

    /// Sets the shuffle and repeat last asked for on a queue just set, without trusting what
    /// the player reports right then (its state trails commands by up to a third of a second).
    private func applyModesToNewQueue() {
        PlaybackTrace.shared.command(
            "modes", "shuffle=\(shuffleWanted) repeat=\(repeatWanted.map { "\($0)" } ?? "unchanged") (new queue)")
        if shuffleWanted {
            noteEntries()
            player.state.shuffleMode = .songs
            book.forgetPositions()
        } else {
            player.state.shuffleMode = .off
        }
        if let repeatWanted {
            player.state.repeatMode = repeatWanted
        }
    }

    /// The added songs still ahead in the current queue, as new entries for the next queue.
    private func carriedAddedSongs() -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        let entries = Array(player.queue.entries)
        let currentIndex = player.queue.currentEntry.flatMap { current in
            entries.firstIndex { $0.id == current.id }
        }
        guard let range = book.addedAhead(of: currentIndex) else { return [] }
        return range.compactMap { index -> (uri: String, entry: MusicPlayer.Queue.Entry)? in
            guard entries.indices.contains(index), case .song(let song) = entries[index].item else { return nil }
            let entry = entries[index]
            let uri =
                book.rowURI(entryID: entry.id, at: index, title: entry.title)
                ?? Self.keys(entry).lazy.compactMap({ self.uriByEntryKey[$0] }).first
                ?? AppleMusicItemMapping.track(song).uri
            return (uri, MusicPlayer.Queue.Entry(song))
        }
    }

    func setRepeat(_ mode: MusicRepeatMode) {
        let wanted: MusicPlayer.RepeatMode
        switch mode {
        case .off: wanted = MusicPlayer.RepeatMode.none
        case .context: wanted = .all
        case .track: wanted = .one
        }
        repeatWanted = wanted
        PlaybackTrace.shared.command("repeat", "\(wanted)")
        player.state.repeatMode = wanted
    }

    func enqueue(uri: String, isCurrent: @escaping @MainActor () -> Bool) async throws {
        // A song I add plays next: the last start's fill-in would put the album's missing songs
        // ahead of it, so it stops checking (#736). Autoplay's adds go at the end and don't.
        if let fillInTask {
            fillInTask.cancel()
            self.fillInTask = nil
            SpotiglassLog.info(.playback, "Add to Queue before the started queue settled; not filling it in")
        }
        try await add(uri: uri, atEnd: false, isCurrent: isCurrent)
    }

    func append(uri: String, isCurrent: @escaping @MainActor () -> Bool) async throws {
        try await add(uri: uri, atEnd: true, isCurrent: isCurrent)
    }

    /// Add to Queue (`atEnd` false) goes after the current song and the songs added before it;
    /// Autoplay (`atEnd` true) goes after everything queued (#613).
    private func add(uri: String, atEnd: Bool, isCurrent: @escaping @MainActor () -> Bool) async throws {
        guard let resolved = try await Self.resolveEntries([uri]).first else { throw Self.notFound(uri) }
        let explicitBlocked = AppleMusicContentRestrictions.isExplicitMusicBlocked()
        if explicitBlocked { await Self.lookUpRatings([resolved.entry]) }
        _ = try Self.leavingOutBlocked([resolved], startURI: uri, explicitBlocked: explicitBlocked)
        // Signed out during the lookup: the queue belongs to the session that ended.
        guard isCurrent() else { throw CancellationError() }
        // Each add waits until MusicKit has taken in the one before it (#625). Autoplay waits for
        // its own too, so its next add finds the queue settled; an add made by hand returns at
        // once and the add after it waits instead.
        try await adds.add(waitingForIt: atEnd) {
            // Signed out while the add before this one settled.
            guard isCurrent() else { throw CancellationError() }
            try await insert(resolved.entry, uri: uri, atEnd: atEnd)
        }
    }

    /// Puts one resolved song into the queue and notes where it went.
    private func insert(_ entry: MusicPlayer.Queue.Entry, uri: String, atEnd: Bool) async throws {
        let ownAddsTicket = ownAdds.ticket
        let rememberedKeys = remember(uri, for: entry)
        let rememberedIn = uriMapGeneration
        // After a shuffle the ids give the positions back; the add is then placed and
        // recorded by position.
        noteEntries()
        let entries = player.queue.entries
        let currentIndex = player.queue.currentEntry.flatMap { current in
            entries.firstIndex { $0.id == current.id }
        }
        let row = AppleMusicQueueBook.Row(uri: uri, title: entry.title)
        let plan =
            atEnd
            ? book.planAppend(row, currentIndex: currentIndex, entryCount: entries.count)
            : book.planAdd(row, currentIndex: currentIndex, entryCount: entries.count)
        PlaybackTrace.shared.command(
            atEnd ? "appendToQueue" : "addToQueue", "at \(plan.index.map(String.init) ?? "after current")")
        if let index = plan.index, !plan.isAfterCurrent, !atEnd {
            player.queue.entries.insert(entry, at: index)
        } else {
            // Autoplay's songs go in through MusicKit's own end of the queue.
            let position: MusicPlayer.Queue.EntryInsertionPosition =
                atEnd && !plan.isAfterCurrent ? .tail : .afterCurrentEntry
            do {
                try await Self.mapped("player queue.insert at \(position == .tail ? "end" : "after current")") {
                    try await self.player.queue.insert(entry, position: position)
                }
            } catch {
                // The song never joined the queue, so a later song with the same keys must
                // not show this row. A queue that replaced this one meanwhile keeps its own.
                if uriMapGeneration == rememberedIn {
                    for key in rememberedKeys { uriByEntryKey[key] = nil }
                }
                throw error
            }
        }
        let recorded = book.finishAdd(plan)
        // A stop meanwhile ended the queue this add was made for.
        guard !atEnd, ownAdds.added(entry.title, ticket: ownAddsTicket) else { return }
        // Planned against a book a start replaced meanwhile: the song may still sit next (#743).
        if !recorded { noteOwnAhead() }
    }

    func readState() -> AppleMusicPlayerState {
        // Media keys and Control Center reach MusicKit without the app: a refused queue that
        // plays after all shows.
        if starts.hidesRefusedQueue, player.state.playbackStatus == .playing {
            starts.playerReportsPlaying()
        }
        guard !starts.hidesRefusedQueue else {
            return AppleMusicPlayerState(
                status: .stopped,
                current: nil,
                positionMilliseconds: 0,
                shuffle: shuffleWanted,
                repeatMode: Self.repeatMode(repeatWanted)
            )
        }
        let current = player.queue.currentEntry
        let currentIndex = current.flatMap { current in player.queue.entries.firstIndex { $0.id == current.id } }
        let status: AppleMusicPlayerState.Status
        switch player.state.playbackStatus {
        case .playing, .seekingForward, .seekingBackward: status = .playing
        case .paused: status = .paused
        case .stopped, .interrupted: status = .stopped
        @unknown default: status = .stopped
        }
        let seconds = player.playbackTime
        let positionMilliseconds = seconds.isFinite ? max(0, Int((seconds * 1000).rounded())) : 0
        let currentTrack = current.flatMap { entry in
            track(for: entry, at: currentIndex).map { withSongArtists($0, entry: entry) }
        }
        // A new queue is a new object MusicKit announces nothing on; the poll catches it.
        stateObserver.check()
        if let jump = positionWatch.observe(
            positionMilliseconds: positionMilliseconds,
            isPlaying: status == .playing,
            item: current?.id,
            durationMilliseconds: currentTrack?.durationMilliseconds,
            at: ContinuousClock.now
        ) {
            PlaybackTrace.shared.playerReported(jump)
        }
        return AppleMusicPlayerState(
            status: status,
            current: currentTrack,
            positionMilliseconds: positionMilliseconds,
            shuffle: player.state.shuffleMode == .songs,
            repeatMode: Self.repeatMode(player.state.repeatMode),
            entry: current.flatMap { song in currentIndex.map { .init(id: song.id, index: $0) } }
        )
    }

    func readUpcoming(after entry: AppleMusicPlayerState.Entry?) -> [MusicTrack] {
        guard !starts.hidesRefusedQueue else { return [] }
        noteEntries()
        let entries = Array(player.queue.entries)
        guard let currentID = entry?.id ?? player.queue.currentEntry?.id,
            let currentIndex = entries.firstIndex(where: { $0.id == currentID })
        else { return [] }
        let lookaheadEnd = currentIndex + 1 + Self.upcomingArtistLookahead
        return entries.indices.dropFirst(currentIndex + 1).compactMap { index in
            let track = track(for: entries[index], at: index)
            return index < lookaheadEnd ? track.map { withSongArtists($0, entry: entries[index]) } : track
        }
    }

    /// `track` with its song's own artists and their IDs, read once per song when MusicKit's
    /// entry came without them (#637). Read-only: `with([.artists])` only reads the song.
    private func withSongArtists(_ track: MusicTrack, entry: MusicPlayer.Queue.Entry) -> MusicTrack {
        guard track.artistRefs.isEmpty, case .song(let song) = entry.item else { return track }
        return songArtists.filling(track, songID: song.id.rawValue) {
            do {
                let detailed = try await song.with([.artists])
                return (detailed.artists ?? []).map { MusicArtistRef(id: $0.id.rawValue, name: $0.name) }
            } catch {
                if !(error is CancellationError) {
                    SpotiglassLog.error(
                        .api, "Apple Music song artists read failed: \(MusicKitContentSource.describe(error))")
                }
                return []
            }
        }
    }

    // MARK: - Removing (#628)

    /// What each removal took out, for Undo: the entries and what the book knew about them.
    /// Only the latest few are kept; an older one can't be undone.
    private var removals: [(receipt: UUID, entries: [MusicPlayer.Queue.Entry], book: AppleMusicQueueBook.Removal)] = []
    private static let removalUndoLimit = 10

    func removeUpcoming(at positions: [Int]) -> QueueRemovalReceipt {
        guard !starts.hidesRefusedQueue else { return QueueRemovalReceipt(positions: [], tracks: []) }
        noteEntries()
        let entries = Array(player.queue.entries)
        guard let currentID = player.queue.currentEntry?.id,
            let currentIndex = entries.firstIndex(where: { $0.id == currentID })
        else { return QueueRemovalReceipt(positions: [], tracks: []) }
        // The same places ``readUpcoming()`` counts: entries it shows, after the current one.
        let upcoming = entries.indices.dropFirst(currentIndex + 1).compactMap { index in
            track(for: entries[index], at: index).map { (index: index, track: $0) }
        }
        let chosen = Array(Set(positions)).sorted().filter(upcoming.indices.contains).map {
            (position: $0, entry: upcoming[$0])
        }
        guard !chosen.isEmpty else { return QueueRemovalReceipt(positions: [], tracks: []) }
        let indices = chosen.map(\.entry.index)
        PlaybackTrace.shared.command("removeFromQueue", "\(indices.count) at \(indices)")
        for index in indices.reversed() {
            player.queue.entries.remove(at: index)
        }
        let bookRemoval = book.remove(at: indices, entryCount: entries.count)
        let receipt = QueueRemovalReceipt(positions: chosen.map(\.position), tracks: chosen.map(\.entry.track))
        removals.append((receipt.id, indices.map { entries[$0] }, bookRemoval))
        if removals.count > Self.removalUndoLimit { removals.removeFirst(removals.count - Self.removalUndoLimit) }
        return receipt
    }

    func restoreUpcoming(_ receipt: QueueRemovalReceipt, isCurrent: @escaping @MainActor () -> Bool) async throws {
        guard let found = removals.firstIndex(where: { $0.receipt == receipt.id }) else {
            throw MusicPlaybackError(
                service: .appleMusic, reason: .notFound, detail: "That removal can no longer be undone")
        }
        let removal = removals.remove(at: found)
        let songs = Array(zip(receipt.positions, AppleMusicQueueStarts<RestorePoint>.fresh(removal.entries)))
        var indices: [Int] = []
        // Also when it stops partway: the songs already back are in the queue.
        defer { PlaybackTrace.shared.command("restoreToQueue", "\(indices.count) of \(songs.count) at \(indices)") }
        // Ascending, so each song lands where it was with the ones before it back in place. Each
        // one waits until MusicKit took in the one before it, like Add to Queue (#851).
        try await adds.addInTurn(songs.count) { offset in
            // Signed out while the song before this one settled.
            guard isCurrent() else { throw CancellationError() }
            noteEntries()
            let entries = Array(player.queue.entries)
            guard
                let currentIndex = player.queue.currentEntry.flatMap({ current in
                    entries.firstIndex { $0.id == current.id }
                })
            else {
                throw MusicPlaybackError(
                    service: .appleMusic, reason: .notFound, detail: "Nothing plays to put the songs back after")
            }
            let (position, entry) = songs[offset]
            let index = min(currentIndex + 1 + position, entries.count)
            player.queue.entries.insert(entry, at: index)
            book.restore(removal.book.song(offset), at: [index], entryCount: entries.count)
            indices.append(index)
        }
    }

    // MARK: - Moving (#1059)

    func moveUpcoming(from sources: [Int], to targets: [Int], isCurrent: @escaping @MainActor () -> Bool)
        async throws
    {
        guard !starts.hidesRefusedQueue, sources.count == targets.count, !sources.isEmpty else { return }
        noteEntries()
        let entries = Array(player.queue.entries)
        guard let currentID = player.queue.currentEntry?.id,
            let currentIndex = entries.firstIndex(where: { $0.id == currentID })
        else { return }
        // The same places ``readUpcoming()`` counts: entries it shows, after the current one.
        let upcoming = entries.indices.dropFirst(currentIndex + 1).filter { track(for: entries[$0], at: $0) != nil }
        guard sources.allSatisfy(upcoming.indices.contains) else { return }
        let indices = sources.map { upcoming[$0] }
        PlaybackTrace.shared.command("moveInQueue", "\(indices.count) from \(indices) to \(targets)")
        for index in indices.reversed() {
            player.queue.entries.remove(at: index)
        }
        let taken = book.remove(at: indices, entryCount: entries.count)
        let moving = AppleMusicQueueStarts<RestorePoint>.fresh(indices.map { entries[$0] })
        // Back in one at a time, each once MusicKit took in the one before it, like an undo of a
        // removal: songs inserted in a row without a wait stopped the playing song (#851).
        try await adds.addInTurn(moving.count) { offset in
            guard isCurrent() else { throw CancellationError() }
            noteEntries()
            let entries = Array(player.queue.entries)
            guard
                let currentIndex = player.queue.currentEntry.flatMap({ current in
                    entries.firstIndex { $0.id == current.id }
                })
            else {
                throw MusicPlaybackError(
                    service: .appleMusic, reason: .notFound, detail: "Nothing plays to move the songs after")
            }
            let index = min(currentIndex + 1 + targets[offset], entries.count)
            player.queue.entries.insert(moving[offset], at: index)
            book.restore(taken.song(offset), at: [index], entryCount: entries.count)
        }
    }

    // MARK: - Mapping

    private func noteEntries() {
        let entries = Array(player.queue.entries)
        book.noteEntries(ids: entries.map(\.id), titles: entries.map(\.title))
    }

    private func track(for entry: MusicPlayer.Queue.Entry, at index: Int?) -> MusicTrack? {
        let mapped: MusicTrack
        switch entry.item {
        case .song(let song):
            mapped = AppleMusicItemMapping.track(song)
        case .musicVideo(let video):
            mapped = AppleMusicItemMapping.track(.musicVideo(video))
        case nil:
            return nil
        @unknown default:
            return nil
        }
        let rowURI =
            book.rowURI(entryID: entry.id, at: index, title: entry.title)
            ?? Self.keys(entry).lazy.compactMap({ self.uriByEntryKey[$0] }).first
        guard let uri = rowURI, uri != mapped.uri else { return mapped }
        return MusicTrack(
            id: mapped.id,
            name: mapped.name,
            artists: mapped.artists,
            artistRefs: mapped.artistRefs,
            albumArtworkURL: mapped.albumArtworkURL,
            albumName: mapped.albumName,
            albumID: mapped.albumID,
            durationMilliseconds: mapped.durationMilliseconds,
            isExplicit: mapped.isExplicit,
            isPlayable: mapped.isPlayable,
            linkedFromID: mapped.linkedFromID,
            uri: uri
        )
    }

    private static func repeatMode(_ mode: MusicPlayer.RepeatMode?) -> MusicRepeatMode {
        switch mode {
        case .all: .context
        case .one: .track
        case .none, nil: .off
        @unknown default: .off
        }
    }

    /// `items` with the one at `index` first and the others after it in their order.
    static func movingToFront<Item>(_ items: [Item], index: Int) -> [Item] {
        guard items.indices.contains(index) else { return items }
        var reordered = items
        reordered.insert(reordered.remove(at: index), at: 0)
        return reordered
    }

    /// The first row URI queued under each of the entry's keys wins. Returns the keys it set.
    @discardableResult
    private func remember(_ uri: String, for entry: MusicPlayer.Queue.Entry) -> [String] {
        let added = Self.keys(entry).filter { uriByEntryKey[$0] == nil }
        for key in added {
            uriByEntryKey[key] = uri
        }
        return added
    }

    private static func keys(_ entry: MusicPlayer.Queue.Entry) -> [String] {
        entryKeys(title: entry.title, subtitle: entry.subtitle, durationSeconds: entry.durationSeconds)
    }

    /// The keys a queued entry is matched by, most precise first. Two recordings with the same
    /// title and artist (a standard and a deluxe edition) usually differ in length, so the
    /// first key tells them apart; the second still matches when the library and the catalog
    /// report slightly different lengths for one recording.
    static func entryKeys(title: String, subtitle: String?, durationSeconds: Int?) -> [String] {
        let base = "\(title)\u{1}\(subtitle ?? "")"
        guard let durationSeconds else { return [base] }
        return ["\(base)\u{1}\(durationSeconds)", base]
    }

    /// Songs of an album or playlist, under the URIs the browser gives their rows.
    private static func entries(for tracks: [Track]) -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        entries(
            for: tracks.compactMap { track -> Song? in
                if case .song(let song) = track { return song }
                return nil
            })
    }

    private static func entries(for songs: [Song]) -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        songs.map { (AppleMusicItemMapping.track($0).uri, MusicPlayer.Queue.Entry($0)) }
    }

    // MARK: - Lookups

    /// Songs for `uris`, in the given order: the item the row was built from when the
    /// registry still has it, otherwise a lookup. URIs that resolve to nothing are left out,
    /// and so are music videos: MusicKit's player can't queue them on macOS. `firstURI` (the
    /// row that was clicked) is looked up before the others, so it is never past the limit.
    static func resolveEntries(
        _ uris: [String],
        lookingUpFirst firstURI: String? = nil,
        registry: AppleMusicPlayableRegistry = .shared
    ) async throws -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        var byID: [String: Song] = [:]
        var lookupIDs: [String] = []
        for uri in uris {
            guard let (kind, id) = AppleMusicPlaybackProvider.reference(uri), kind != "music-video" else { continue }
            if let song = registry.song(for: uri) {
                byID[id] = song
            } else if uri == firstURI {
                lookupIDs.insert(id, at: 0)
            } else {
                lookupIDs.append(id)
            }
        }
        for id in lookupIDs.prefix(fallbackLookupLimit) where byID[id] == nil {
            byID[id] = try await song(id: id)
        }
        return uris.compactMap { uri in
            guard let (_, id) = AppleMusicPlaybackProvider.reference(uri), let song = byID[id] else { return nil }
            return (uri, MusicPlayer.Queue.Entry(song))
        }
    }

    /// One song by id: library first, then the catalog. One request per id, because a library
    /// request answers with songs whose ids differ from the ones asked for, so a batch's
    /// answers can't be matched back to its ids. The browser reads a song the registry let go of
    /// this way too (#1116).
    static func song(id: String) async throws -> Song? {
        let itemID = MusicItemID(id)
        var request = MusicLibraryRequest<Song>()
        request.filter(matching: \.id, equalTo: itemID)
        if let song = try await mapped("library song \(id)", { try await request.response().items.first }) {
            return song
        }
        return try await mapped("catalog song \(id)") {
            try await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: itemID).response().items.first
        }
    }

    /// A catalog artist plays their top songs, as their page shows them, also when songs of theirs
    /// are saved (#658); a saved artist Apple Music has no copy of plays their songs in the library.
    private static func artistSongs(id: String) async throws -> [Song] {
        let itemID = MusicItemID(id)
        if MusicKitLibraryLookup.isCatalogID(id) {
            let artist = try await mapped("catalog artist \(id)") {
                try await MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: itemID).response().items.first
            }
            let topSongs =
                try await mapped("catalog artist \(id) top songs", { try await artist?.with([.topSongs]) })?.topSongs
                ?? []
            if !topSongs.isEmpty { return Array(topSongs.prefix(artistSongLimit)) }
        }
        var artistRequest = MusicLibraryRequest<Artist>()
        artistRequest.filter(matching: \.id, equalTo: itemID)
        guard let artist = try await mapped("library artist \(id)", { try await artistRequest.response().items.first })
        else { return [] }
        var songRequest = MusicLibraryRequest<Song>()
        songRequest.filter(matching: \.artists, contains: artist)
        songRequest.limit = artistSongLimit
        let songs: MusicLibraryResponse<Song> = try await mapped("library songs of artist \(id)") {
            try await songRequest.response()
        }
        return Array(songs.items)
    }

    // MARK: - Restrictions

    /// `items` without the songs this Mac won't play. A Mac that only allows clean music (Screen
    /// Time's Content & Privacy, or a profile from whoever manages it) makes MusicKit refuse to
    /// start an explicit song with "Failed to prepare to play" (#429), so they are left out and
    /// the rest of a list plays. The picked song being one of them, or every song of a list,
    /// fails with the reason instead.
    static func leavingOutBlocked(
        _ items: [(uri: String, entry: MusicPlayer.Queue.Entry)],
        startURI: String?,
        explicitBlocked: Bool
    ) throws -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        let kept = droppingBlocked(items, explicitBlocked: explicitBlocked)
        if let startURI, items.contains(where: { $0.uri == startURI }), !kept.contains(where: { $0.uri == startURI }) {
            throw explicitRestricted(startURI)
        }
        if kept.isEmpty, let first = items.first { throw explicitRestricted(first.uri) }
        return kept
    }

    /// `items` without the songs this Mac won't play, never failing: for songs that only come
    /// along (added with Add to queue before the restriction was turned on).
    static func droppingBlocked(
        _ items: [(uri: String, entry: MusicPlayer.Queue.Entry)],
        explicitBlocked: Bool
    ) -> [(uri: String, entry: MusicPlayer.Queue.Entry)] {
        guard explicitBlocked else { return items }
        return items.filter { !isExplicit($0.entry) }
    }

    /// Saved songs have no rating of their own on macOS; their catalog release's counts, looked
    /// up by ``lookUpRatings(_:)`` (#518). One whose release's rating couldn't be read counts as
    /// explicit: a failed lookup mustn't open up the restriction.
    private static func isExplicit(_ entry: MusicPlayer.Queue.Entry) -> Bool {
        switch entry.item {
        case .song(let song): AppleMusicContentRatings.shared.rating(of: song) ?? true
        case .musicVideo(let video): video.contentRating == .explicit
        case nil: false
        @unknown default: false
        }
    }

    /// Looks up the catalog rating of the saved songs among `entries` that no list has shown yet.
    private static func lookUpRatings(_ entries: [MusicPlayer.Queue.Entry]) async {
        let songs = entries.compactMap { entry -> Song? in
            if case .song(let song) = entry.item { return song }
            return nil
        }
        await AppleMusicContentRatings.shared.resolve(
            songs,
            lookup: { try await MusicKitContentSource.catalogSongReleases(catalogIDs: $0) },
            library: { try await MusicKitContentSource().librarySongs(limit: $0, offset: $1) }
        )
    }

    private static func explicitRestricted(_ uri: String) -> MusicPlaybackError {
        MusicPlaybackError(
            service: .appleMusic,
            reason: .explicitContentRestricted,
            detail: "\(uri) is explicit and this Mac only allows clean music"
        )
    }

    // MARK: - Errors

    private func requireSubscription() async throws {
        let subscription = try await Self.mapped("subscription read") { try await MusicSubscription.current }
        guard subscription.canPlayCatalogContent else {
            throw MusicPlaybackError(
                service: .appleMusic, reason: .subscriptionRequired(message: nil),
                detail: "canPlayCatalogContent is false")
        }
    }

    private static func notFound(_ id: String) -> MusicPlaybackError {
        MusicPlaybackError(service: .appleMusic, reason: .notFound, detail: "No Apple Music item for \(id)")
    }

    /// Runs the MusicKit call `name`, logs it (#734) and turns its failure into a ``MusicPlaybackError``.
    private static func mapped<T>(_ name: @autoclosure () -> String, _ work: () async throws -> T) async throws -> T {
        do {
            return try await CallLog.run(.musicKit, name(), describe: MusicKitContentSource.describe, work)
        } catch {
            throw mappedError(error)
        }
    }

    /// A MusicKit failure as the ``MusicPlaybackError`` (or cancellation) the provider passes on.
    static func mappedError(_ error: Error) -> Error {
        switch error {
        case let error as MusicPlaybackError:
            return error
        case is CancellationError:
            return CancellationError()
        case let error as MusicTokenRequestError:
            switch error {
            case .permissionDenied, .userTokenRevoked, .userNotSignedIn:
                return MusicPlaybackError(
                    service: .appleMusic, reason: .missingPermission, detail: String(describing: error))
            default:
                return MusicPlaybackError(service: .appleMusic, reason: .failed, detail: String(describing: error))
            }
        case let error as URLError where error.code == .cancelled:
            // A cancelled request is a cancellation, whatever language the app speaks: callers
            // stay quiet about it by its type, not by reading its sentence.
            return CancellationError()
        case let error as URLError:
            return MusicPlaybackError(
                service: .appleMusic,
                reason: .network(MusicServiceErrorText.networkMessage(for: error, service: .appleMusic)),
                detail: String(describing: error))
        default:
            return playerError(error)
        }
    }

    /// The error domain of MusicKit's player. Its code 6, "Failed to prepare to play", means the
    /// player refused the song itself (not available here, or restricted): trying again gives
    /// the same answer, so it reads as "can't play this" rather than "try again".
    static let playerErrorDomain = "MPMusicPlayerControllerErrorDomain"
    static let prepareToPlayFailedCode = 6

    static func playerError(_ error: Error) -> MusicPlaybackError {
        let nsError = error as NSError
        let reason: MusicPlaybackError.Reason =
            nsError.domain == playerErrorDomain && nsError.code == prepareToPlayFailedCode
            ? .notFound
            : .failed
        return MusicPlaybackError(service: .appleMusic, reason: reason, detail: String(describing: error))
    }
}

/// The part of MusicKit's player that starting a queue uses. ``MusicKitQueueStarter`` is the
/// live one; tests use a player that refuses queues the way MusicKit does.
@MainActor
protocol AppleMusicQueueStarting: AnyObject {
    var entries: [MusicPlayer.Queue.Entry] { get }
    var currentEntry: MusicPlayer.Queue.Entry? { get }
    var isPlaying: Bool { get }
    var playbackTime: TimeInterval { get set }
    /// `startingAt` nil starts at the first entry without naming it.
    func setQueue(_ entries: [MusicPlayer.Queue.Entry], startingAt entry: MusicPlayer.Queue.Entry?)
    func play() async throws
    func prepareToPlay() async throws
    /// Adds `entries`, in their order, right after the current entry or after everything queued,
    /// in one insert. `why` names them in the logs.
    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], afterCurrent: Bool, why: String) async throws
    /// Adds `entries`, in their order, after the current entry and the `count` entries behind it.
    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], after count: Int)
    /// Waits until `done`, or until MusicKit has had long enough to fill a started queue in.
    func settle(until done: @escaping @MainActor () -> Bool) async
    func pause()
    func stop()
}

extension AppleMusicQueueStarting {
    /// Adds songs a started queue was missing (#736).
    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], afterCurrent: Bool) async throws {
        try await insertEntries(entries, afterCurrent: afterCurrent, why: "the started queue was missing")
    }
}

/// Starts a new queue at the pressed song, and gives back what was there when MusicKit refuses.
///
/// Two things MusicKit does on macOS (measured on macOS 27 for #476):
/// - A queue that names the song to start at is refused about half the time when it is short
///   (one or two songs: a search result, a single row), with `MPMusicPlayerControllerErrorDomain`
///   6, "Prepare queue failed with unexpected start item". The same songs queued without naming
///   a start (it then starts at the first) played every time, and a second try with fresh
///   entries played too. So the start is named only when the pressed song isn't first, and a
///   refused start tries once more with the queue beginning at the pressed song.
/// - With shuffle on, a queue of several songs that doesn't name its start starts on a random
///   one (seen in the app: the first row pressed played the twelfth). Then the start is always
///   named, and a refused one tries once more, named, with fresh entries.
/// - MusicKit takes the new queue before it tries to play it. When it refuses, the refused song
///   stays the current entry, paused at 0:00, and what was playing has stopped: the bar showed
///   the song the user had just pressed play on as "Paused". So a start that is refused for good
///   gives back what last played, at the same song and position, playing if it was playing,
///   and stops the player when there is nothing to give back.
///
/// Starts can overlap: a press made while MusicKit still works on the one before. A start owns
/// the player's queue until another queue replaces it (or the player is stopped), not until the
/// next press: a newer press may still be looking up its songs. A queue the player holds but
/// hasn't played is never given back. `Rows` is what the caller keeps about a queue (the rows
/// behind its songs); it comes back with the queue.
@MainActor
final class AppleMusicQueueStarts<Rows> {
    /// What the player holds after a refused start.
    enum Left {
        /// What last played, at the same song, with its `rows`. `leftOutBefore` is how many of
        /// its songs before that one had to be left out for MusicKit to take it back.
        case previousQueue(rows: Rows, leftOutBefore: Int)
        /// Nothing could be given back: the player is stopped and shows nothing loaded.
        case nothing
        /// Another queue replaced this one meanwhile (a newer play, or a stop): it was left alone.
        case replaced
    }

    struct Refused: Error, @unchecked Sendable {
        let underlying: Error
        let left: Left
    }

    /// A start MusicKit took. `leftOut` is how many songs before the pressed one were left out
    /// (0, or the pressed song's position when MusicKit only took the queue from it on).
    struct Started {
        let leftOut: Int
        fileprivate let queueSerial: Int
        /// The pressed song and the songs asked to follow it.
        fileprivate var pressed: MusicPlayer.Queue.Entry?
        fileprivate var following: [MusicPlayer.Queue.Entry] = []
        fileprivate var shuffles = false
    }

    /// How many songs the player holds from the pressed one on, of how many were asked for.
    struct Fill: Equatable {
        let holds: Int
        let asked: Int
    }

    /// Set when a start was refused with nothing to give back: MusicKit still holds the refused
    /// queue, stopped, but nothing played, so the bar shows nothing loaded instead of that song
    /// as "Paused". A queue that plays clears it.
    private(set) var hidesRefusedQueue = false
    /// When the refused queue was hidden. MusicKit's state trails commands by up to a third of a
    /// second, so for a moment it can still report the music it was playing before.
    private var hiddenAt: Date?
    /// How long a "playing" report right after hiding is taken for that trailing state.
    static var reportSettle: TimeInterval { 1 }

    private let player: any AppleMusicQueueStarting
    /// Bumped whenever the player's queue is replaced or the player is stopped.
    private var queueSerial = 0
    /// Whether shuffle is on: set by every start, since it decides how queues are set.
    private var shuffles = false
    /// The ``queueSerial`` of the last stop. A start that MusicKit plays after it stops again,
    /// and what a stopped player holds (an ended session's queue) is nothing to give back.
    private var stoppedAt: Int?
    /// What a refused start gives back, shared by the starts whose queue the player holds but
    /// hasn't played yet; `nil` once what the player holds played.
    private var pending: GiveBack?

    private final class GiveBack {
        var entries: [MusicPlayer.Queue.Entry]
        var index: Int?
        var wasPlaying: Bool
        var time: TimeInterval
        var rows: Rows
        /// I paused while the start waited: what it plays after that is paused again.
        var pausedMeanwhile = false

        init(entries: [MusicPlayer.Queue.Entry], index: Int?, wasPlaying: Bool, time: TimeInterval, rows: Rows) {
            self.entries = entries
            self.index = index
            self.wasPlaying = wasPlaying
            self.time = time
            self.rows = rows
        }
    }

    init(player: any AppleMusicQueueStarting) {
        self.player = player
    }

    /// Whether the queue of `started` is still the player's.
    func holdsQueue(_ started: Started) -> Bool {
        started.queueSerial == queueSerial
    }

    /// Puts the songs added with Add to Queue that a shuffled start carries over right after the
    /// song it started, in their order, once it plays. They go in as one insert: inserts sent
    /// back to back stopped the playing song (#613, #847). `false` when another queue or a stop
    /// replaced this one before or while they went in.
    ///
    /// The insert goes in through `line`, the line every other add to the queue waits in
    /// (``AppleMusicQueueAdds``, #956): an Autoplay add made meanwhile never lands right next to
    /// it, and waits until MusicKit took the carried songs in instead of counting them as waiting
    /// from before. The start already plays, so its first sound doesn't wait for this.
    func insertCarried(
        _ entries: [MusicPlayer.Queue.Entry],
        into started: Started,
        line: (_ insert: @MainActor () async throws -> Void) async throws -> Void = { try await $0() }
    ) async throws -> Bool {
        guard holdsQueue(started) else { return false }
        guard !entries.isEmpty else { return true }
        try await line { [self] in
            // A newer start or a stop took over while this waited in the line: nothing goes in.
            guard holdsQueue(started) else { return }
            try await player.insertEntries(entries, afterCurrent: true, why: "carried into a shuffled queue")
        }
        return holdsQueue(started)
    }

    /// The player plays what it holds (a resume, a skip, or a media key that went straight to
    /// MusicKit), so it shows again.
    func playerPlays() {
        hidesRefusedQueue = false
    }

    /// MusicKit reports playing while the refused queue is hidden: something started it without
    /// the app (a media key, Control Center). Right after hiding, that is only its state
    /// trailing the stop.
    func playerReportsPlaying(now: Date = Date()) {
        guard let hiddenAt, now.timeIntervalSince(hiddenAt) >= Self.reportSettle else { return }
        playerPlays()
    }

    /// I paused while a start waits for MusicKit: if it is refused, what it gives back stays
    /// paused.
    func paused() {
        pending?.wasPlaying = false
        pending?.pausedMeanwhile = true
    }

    /// Stops the player. A start still waiting for MusicKit then leaves the queue alone.
    func stop() {
        player.stop()
        queueSerial += 1
        stoppedAt = queueSerial
        pending = nil
    }

    /// Another queue or a stop replaced the start that just heard back from MusicKit. After a
    /// stop, what MusicKit started anyway is stopped again.
    private func replaced(playing: Bool) {
        if playing, stoppedAt == queueSerial {
            player.stop()
        }
    }

    /// Plays `entries` from `startIndex`. `currentRows` are the rows of what the player holds
    /// now; `rowsPlayed` gives this queue's rows once it is known how many songs were left out.
    func start(
        _ entries: [MusicPlayer.Queue.Entry],
        at startIndex: Int,
        shuffles: Bool = false,
        currentRows: Rows,
        rowsPlayed: (Int) -> Rows
    ) async throws -> Started {
        guard entries.indices.contains(startIndex) else {
            throw MusicPlaybackError(
                service: .appleMusic, reason: .notFound, detail: "No song at queue position \(startIndex)")
        }
        self.shuffles = shuffles
        let giveBack = pending ?? giveBackNow(rows: currentRows)
        pending = giveBack
        var refusal: Error
        var mine = setQueue(entries, at: startIndex)
        do {
            try await player.play()
            return played(
                Array(entries), at: startIndex, leftOut: 0, serial: mine, giveBack: giveBack, rowsPlayed: rowsPlayed)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            refusal = error
        }
        guard mine == queueSerial else {
            Self.logRefusal(refusal, of: entries.count, next: "a newer queue replaced it, leaving that one alone")
            throw Refused(underlying: refusal, left: .replaced)
        }
        if let retry = retry(entries, at: startIndex) {
            Self.logRefusal(
                refusal, of: entries.count, next: "trying again with \(retry.entries.count) songs from the pressed one")
            mine = setQueue(retry.entries, at: retry.index)
            do {
                try await player.play()
                if giveBack.pausedMeanwhile, mine == queueSerial { player.pause() }
                return played(
                    retry.entries, at: retry.index, leftOut: retry.leftOut, serial: mine, giveBack: giveBack,
                    rowsPlayed: rowsPlayed)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                refusal = error
            }
            guard mine == queueSerial else {
                Self.logRefusal(
                    refusal, of: retry.entries.count, next: "a newer queue replaced it, leaving that one alone")
                throw Refused(underlying: refusal, left: .replaced)
            }
            Self.logRefusal(
                refusal, of: retry.entries.count,
                next: giveBack.index == nil ? "stopping" : "giving back what played before")
        } else {
            Self.logRefusal(
                refusal, of: entries.count, next: giveBack.index == nil ? "stopping" : "giving back what played before")
        }
        try await giveBackOrStop(giveBack, refusal: refusal)
    }

    /// MusicKit refused a start: what it said and what comes next, for the log (#736).
    private static func logRefusal(_ error: Error, of count: Int, next: String) {
        SpotiglassLog.error(
            .playback,
            "Apple Music refused to start a queue of \(count) songs (\(SpotiglassLog.describe(error))); \(next)")
    }

    /// Makes sure the player holds the songs `started` asked to follow the pressed one, once
    /// MusicKit has filled the queue in. `nil` when another queue replaced it meanwhile, or the
    /// player moved on from the pressed song before it settled.
    ///
    /// Measured on macOS 27 for #736: right after `play()` returns, MusicKit can show a started
    /// queue holding only the pressed song, and take the rest in up to about half a second later.
    /// After a refused start it kept only that song (a retried 8-song queue played holding 1),
    /// so Autoplay followed instead of the album. So this waits until the player holds them all,
    /// then puts back the ones still missing, in their order: at the end, or right behind the
    /// asked-for songs it holds when something else was added behind those meanwhile (Autoplay
    /// fills a short queue within that wait), so the album still plays first. Songs I put right after the
    /// pressed one myself (`own`, by title: carried into a shuffled queue, or added with Add to
    /// Queue while it started) stay right after it, ahead of the missing ones (#743). Only when
    /// what the player holds from the asked-for songs is their start, in order: anything else (a
    /// song MusicKit left out in the middle) would put the rest out of order. With shuffle on,
    /// order doesn't count.
    ///
    /// The songs go in through `line`, the line every other add to the queue waits in
    /// (``AppleMusicQueueAdds``, #872): an Autoplay add made meanwhile never lands right next to
    /// them, and where they go is decided only once the add before them was taken in, so an
    /// Autoplay song added meanwhile is already in its place and stays behind the album.
    func fillIn(
        _ started: Started,
        own: @escaping @MainActor () -> [String] = { [] },
        line: (_ insert: @MainActor () async throws -> Void) async throws -> Void = { try await $0() }
    ) async -> Fill? {
        guard let pressed = started.pressed else { return nil }
        let asked = started.following.count + 1
        await player.settle { [self] in !holdsQueue(started) || Self.missing(started, from: player)?.isEmpty == true }
        guard holdsQueue(started), !Task.isCancelled else { return nil }
        if case .leave(let fill) = planFill(started, pressed: pressed, asked: asked, own: own) { return fill }
        var leftAlone: Fill??
        var holds = 0
        do {
            try await line { [self] in
                // A newer start, a stop or an Add to Queue took over while this waited.
                guard holdsQueue(started), !Task.isCancelled else { throw CancellationError() }
                switch planFill(started, pressed: pressed, asked: asked, own: own) {
                case .leave(let fill):
                    leftAlone = fill
                case .add(let missing, let after):
                    holds = asked - missing.count
                    SpotiglassLog.error(
                        .playback,
                        "Apple Music started the queue holding \(holds) of \(asked) songs from the pressed one; adding the \(missing.count) missing \(after.map { $0 > 0 ? "after the \($0) songs right after it" : "right after it" } ?? "at the end")"
                    )
                    if let after, after > 0 {
                        player.insertEntries(Self.fresh(missing), after: after)
                    } else {
                        try await player.insertEntries(Self.fresh(missing), afterCurrent: after == 0)
                    }
                }
            }
        } catch is CancellationError {
            return nil
        } catch {
            SpotiglassLog.error(.playback, "Adding the missing songs failed (\(SpotiglassLog.describe(error)))")
            return Fill(holds: holds, asked: asked)
        }
        if let leftAlone { return leftAlone }
        await player.settle { [self] in !holdsQueue(started) || Self.missing(started, from: player)?.isEmpty == true }
        guard holdsQueue(started) else { return nil }
        holds = Self.missing(started, from: player).map { asked - $0.count } ?? 0
        if holds < asked {
            SpotiglassLog.error(
                .playback, "Apple Music still holds only \(holds) of \(asked) songs from the pressed one")
        }
        return Fill(holds: holds, asked: asked)
    }

    /// What a fill-in does with the queue the player holds now.
    private enum FillPlan {
        /// Nothing goes in; the fill-in ends with this.
        case leave(Fill?)
        /// `missing` go back in: after the current song and the `after` songs behind it, or at
        /// the end when `after` is nil.
        case add(missing: [MusicPlayer.Queue.Entry], after: Int?)
    }

    private func planFill(
        _ started: Started, pressed: MusicPlayer.Queue.Entry, asked: Int, own: @MainActor () -> [String]
    ) -> FillPlan {
        guard let held = Self.following(in: player), let current = player.currentEntry,
            Self.sameSong(current, pressed)
        else {
            SpotiglassLog.info(
                .playback, "Apple Music moved on from the pressed song before its queue settled; leaving it alone")
            return .leave(nil)
        }
        guard let missing = Self.missing(started, from: player) else {
            SpotiglassLog.info(
                .playback,
                "Apple Music started a queue with too many look-alike songs to tell which it holds; leaving it alone")
            return .leave(nil)
        }
        let holds = asked - missing.count
        guard !missing.isEmpty else { return .leave(Fill(holds: holds, asked: asked)) }
        let ownAhead = AppleMusicQueueBook.ownAhead(held.map(\.title), own: own())
        let rest = held.dropFirst(ownAhead)
        guard let behind = Self.placeForMissing(started, held: rest) else {
            SpotiglassLog.error(
                .playback,
                "Apple Music started the queue holding \(holds) of \(asked) songs from the pressed one, in a shape the rest can't be added to in order; leaving it alone"
            )
            return .leave(Fill(holds: holds, asked: asked))
        }
        return .add(missing: missing, after: behind == rest.count ? nil : ownAhead + behind)
    }

    /// How many songs of `held` the songs `started` asked for that the player lacks go back in
    /// behind (`held.count`: at the end), `nil` nowhere. `held` is what the player holds after
    /// the current song. Without shuffle it must begin with the first asked-for songs in their
    /// order; the songs after those must be ones nobody asked for (added meanwhile, like an
    /// Autoplay song the fill-in waited for, #872). The missing songs go right behind the
    /// asked-for songs it holds, ahead of the ones added meanwhile. With shuffle on they go at
    /// the end, or right after the current song when something was added meanwhile.
    private static func placeForMissing(_ started: Started, held: ArraySlice<MusicPlayer.Queue.Entry>) -> Int? {
        let asked = started.following
        if started.shuffles {
            return unmatched(Array(held), against: asked).map { $0.isEmpty ? held.count : 0 }
        }
        let inOrder = zip(held, asked).prefix { sameSong($0, $1) }.count
        let rest = held.dropFirst(inOrder)
        var askedLeftByTitle: [String: [MusicPlayer.Queue.Entry]] = [:]
        for entry in asked.dropFirst(inOrder) { askedLeftByTitle[entry.title, default: []].append(entry) }
        var comparisonsLeft = matchStepLimit
        for entry in rest {
            for other in askedLeftByTitle[entry.title] ?? [] {
                comparisonsLeft -= 1
                // An asked-for song behind one nobody asked for, or too many look-alikes to tell.
                if comparisonsLeft < 0 || sameSong(entry, other) { return nil }
            }
        }
        return inOrder
    }

    /// Whether two queue entries are the same song. MusicKit gives the entries it takes new ids,
    /// so they are compared by title, artist and length (#742): a song Autoplay adds with the
    /// title of an album song (another edition, a live version) is told apart by its artist or
    /// its length. An artist or length either side doesn't report doesn't count against a match
    /// (a song without an artist is queued with an empty subtitle); lengths a second apart are
    /// taken as rounding.
    static func sameSong(_ lhs: MusicPlayer.Queue.Entry, _ rhs: MusicPlayer.Queue.Entry) -> Bool {
        guard lhs.title == rhs.title else { return false }
        if let left = lhs.subtitle, let right = rhs.subtitle, !left.isEmpty, !right.isEmpty, left != right {
            return false
        }
        if let left = lhs.durationSeconds, let right = rhs.durationSeconds, abs(left - right) > 1 { return false }
        return true
    }

    /// The entries of `entries` left over once each entry of `others` has taken one that is the
    /// same song, in their order. Each takes the first free one that fits; when only taken ones
    /// fit, one of their takers moves on to another that fits, if there is one. Because lengths a
    /// second apart count as the same song, first come first served isn't enough: asked-for
    /// lengths 200 and 202 held as 201 and 200 are both held, but 201 taking 200 would leave 202
    /// missing and put a second copy of it in. This runs on the main actor while a queue of up to
    /// ``MusicKitApplicationPlayer/contextTrackLimit`` songs settles, so only entries with the
    /// other's title are compared, a title's taken entries at its start are skipped, and a search
    /// for a taker to move on that failed isn't tried again until a match changes. `nil` when
    /// that still takes more than ``matchStepLimit`` steps: only hundreds of songs with one
    /// title and artist and lengths a second or two apart get there, and such a queue is left
    /// alone.
    private static func unmatched(
        _ entries: [MusicPlayer.Queue.Entry], against others: [MusicPlayer.Queue.Entry]
    ) -> [MusicPlayer.Queue.Entry]? {
        var byTitle: [String: [Int]] = [:]
        for index in entries.indices { byTitle[entries[index].title, default: []].append(index) }
        // The entry of `others` that took each entry. A taken entry stays taken.
        var takenBy = [Int?](repeating: nil, count: entries.count)
        // How many entries at the start of each title's list are taken.
        var takenAtStart: [String: Int] = [:]
        // Taken entries whose takers can't move on while the matches stay as they are.
        var tried = Set<Int>()
        var stepsLeft = matchStepLimit
        func step() -> Bool {
            stepsLeft -= 1
            return stepsLeft >= 0
        }
        func take(for other: Int) -> Bool {
            let title = others[other].title
            guard let group = byTitle[title] else { return false }
            var start = takenAtStart[title, default: 0]
            while start < group.count, takenBy[group[start]] != nil { start += 1 }
            takenAtStart[title] = start
            // Moving takers on ends at a free entry of this title: without one it can't work.
            guard start < group.count else { return false }
            for index in group[start...] {
                guard step() else { return false }
                if takenBy[index] == nil, sameSong(entries[index], others[other]) {
                    takenBy[index] = other
                    return true
                }
            }
            for index in group {
                guard step() else { return false }
                guard !tried.contains(index), sameSong(entries[index], others[other]) else { continue }
                tried.insert(index)
                if let taker = takenBy[index], take(for: taker) {
                    takenBy[index] = other
                    return true
                }
            }
            return false
        }
        for other in others.indices {
            if take(for: other) { tried.removeAll(keepingCapacity: true) }
            guard stepsLeft >= 0 else { return nil }
        }
        return entries.indices.filter { takenBy[$0] == nil }.map { entries[$0] }
    }

    /// How many songs ``unmatched(_:against:)`` looks at, at most, and the check for songs out
    /// of order in ``placeForMissing(_:held:)`` compares: a few milliseconds on the main actor. A
    /// queue of 999 songs takes about 1,000, also when they are copies of one song.
    private static var matchStepLimit: Int { 20_000 }

    /// What the player holds after its current entry; `nil` when it has none.
    private static func following(in player: any AppleMusicQueueStarting) -> ArraySlice<MusicPlayer.Queue.Entry>? {
        let held = player.entries
        guard let current = player.currentEntry, let index = held.firstIndex(where: { $0.id == current.id }) else {
            return nil
        }
        return held[(index + 1)...]
    }

    /// The songs `started` asked to follow the pressed one that the player doesn't hold after
    /// its current entry, in their order; `nil` when it has no current entry, or holds too many
    /// look-alike songs to tell (``unmatched(_:against:)``). Matched with
    /// ``sameSong(_:_:)``, since MusicKit gives the entries it takes new ids; shuffle may reorder
    /// what it holds.
    private static func missing(_ started: Started, from player: any AppleMusicQueueStarting) -> [MusicPlayer.Queue
        .Entry]?
    {
        guard let held = following(in: player) else { return nil }
        return unmatched(started.following, against: Array(held))
    }

    /// Gives back what last played: a song that was playing plays on, a paused one is loaded
    /// and stays paused, either at its position. Always throws ``Refused``.
    private func giveBackOrStop(_ giveBack: GiveBack, refusal: Error) async throws -> Never {
        guard let index = giveBack.index else { try stopRefused(refusal) }
        var mine = setQueue(Self.fresh(giveBack.entries), at: index)
        var leftOut = 0
        // A pause while it loads turns `wasPlaying` off: it is paused again once loaded.
        let loadsPlaying = giveBack.wasPlaying
        // Set before it plays too, so the song isn't heard from 0:00 first; set again once it
        // does, in case MusicKit only takes it then.
        player.playbackTime = giveBack.time
        do {
            try await load(playing: loadsPlaying)
        } catch {
            guard mine == queueSerial else { throw Refused(underlying: refusal, left: .replaced) }
            guard let retry = retry(giveBack.entries, at: index) else { try stopRefused(refusal) }
            mine = setQueue(retry.entries, at: retry.index)
            leftOut = retry.leftOut
            player.playbackTime = giveBack.time
            do {
                try await load(playing: loadsPlaying)
            } catch {
                guard mine == queueSerial else { throw Refused(underlying: refusal, left: .replaced) }
                try stopRefused(refusal)
            }
        }
        guard mine == queueSerial else {
            replaced(playing: giveBack.wasPlaying)
            throw Refused(underlying: refusal, left: .replaced)
        }
        player.playbackTime = giveBack.time
        if loadsPlaying, !giveBack.wasPlaying { player.pause() }
        pending = nil
        hidesRefusedQueue = false
        throw Refused(underlying: refusal, left: .previousQueue(rows: giveBack.rows, leftOutBefore: leftOut))
    }

    private func played(
        _ entries: [MusicPlayer.Queue.Entry],
        at index: Int,
        leftOut: Int,
        serial: Int,
        giveBack: GiveBack,
        rowsPlayed: (Int) -> Rows
    ) -> Started {
        if serial == queueSerial {
            pending = nil
            hidesRefusedQueue = false
        } else if stoppedAt == queueSerial {
            replaced(playing: true)
        } else {
            // A newer start replaced this queue while it was starting. This one played, so it
            // is what that start gives back if MusicKit refuses it.
            giveBack.entries = entries
            giveBack.index = index
            giveBack.wasPlaying = true
            giveBack.time = 0
            giveBack.rows = rowsPlayed(leftOut)
        }
        return Started(
            leftOut: leftOut, queueSerial: serial,
            pressed: entries[index], following: Array(entries[(index + 1)...]), shuffles: shuffles
        )
    }

    /// What the player holds now, as a give-back. A refused queue that is only hidden, or the
    /// queue of a stopped player, is nothing to give back.
    private func giveBackNow(rows: Rows) -> GiveBack {
        guard !hidesRefusedQueue, stoppedAt != queueSerial else {
            return GiveBack(entries: [], index: nil, wasPlaying: false, time: 0, rows: rows)
        }
        let entries = player.entries
        return GiveBack(
            entries: entries,
            index: player.currentEntry.flatMap { current in entries.firstIndex { $0.id == current.id } },
            wasPlaying: player.isPlaying,
            time: player.playbackTime,
            rows: rows
        )
    }

    /// Nothing could be given back: stops the refused queue and hides it.
    private func stopRefused(_ refusal: Error) throws -> Never {
        stop()
        hidesRefusedQueue = true
        hiddenAt = Date()
        throw Refused(underlying: refusal, left: .nothing)
    }

    /// The second try after MusicKit refused `entries` from `index`: with shuffle on the same
    /// songs, fresh and named again; else the songs from the pressed one on, so its start needn't
    /// be named. `nil` when there is nothing else to try.
    private func retry(
        _ entries: [MusicPlayer.Queue.Entry],
        at index: Int
    ) -> (entries: [MusicPlayer.Queue.Entry], index: Int, leftOut: Int)? {
        if shuffles, entries.count > 1 { return (Self.fresh(entries), index, 0) }
        guard index > 0 else { return nil }
        return (Self.fresh(Array(entries[index...])), 0, index)
    }

    /// Sets the queue, naming the start only when it isn't the first entry, or with shuffle on,
    /// when there is more than one.
    private func setQueue(_ entries: [MusicPlayer.Queue.Entry], at index: Int) -> Int {
        let names = index > 0 || (shuffles && entries.count > 1)
        player.setQueue(entries, startingAt: names ? entries[index] : nil)
        queueSerial += 1
        return queueSerial
    }

    private func load(playing: Bool) async throws {
        if playing {
            try await player.play()
        } else {
            try await player.prepareToPlay()
        }
    }

    /// New entries for the same items: MusicKit gives the entries of a queue it was handed new
    /// ids, so the ones it already had can't name a start again.
    static func fresh(_ entries: [MusicPlayer.Queue.Entry]) -> [MusicPlayer.Queue.Entry] {
        entries.map { entry in
            switch entry.item {
            case .song(let song): MusicPlayer.Queue.Entry(song)
            // The player never queues music videos on macOS (``resolveEntries``).
            default: entry
            }
        }
    }
}

/// ``AppleMusicQueueStarting`` on MusicKit's `ApplicationMusicPlayer`.
@MainActor
final class MusicKitQueueStarter: AppleMusicQueueStarting {
    private let player: ApplicationMusicPlayer
    private let watch: MusicKitQueueWatch

    init(player: ApplicationMusicPlayer, watch: MusicKitQueueWatch) {
        self.player = player
        self.watch = watch
    }

    var entries: [MusicPlayer.Queue.Entry] { Array(player.queue.entries) }
    var currentEntry: MusicPlayer.Queue.Entry? { player.queue.currentEntry }

    var isPlaying: Bool {
        switch player.state.playbackStatus {
        case .playing, .seekingForward, .seekingBackward: true
        default: false
        }
    }

    var playbackTime: TimeInterval {
        get { player.playbackTime }
        set {
            PlaybackTrace.shared.command(
                "seek", "to \(PlaybackPositionWatch.time(Int((newValue * 1000).rounded()))) (queue start)")
            player.playbackTime = newValue
        }
    }

    func setQueue(_ entries: [MusicPlayer.Queue.Entry], startingAt entry: MusicPlayer.Queue.Entry?) {
        PlaybackTrace.shared.command(
            "setQueue", "entries=\(entries.count) startingAt=\(entry.map { "entry \($0.id)" } ?? "first")")
        player.queue =
            entry.map { ApplicationMusicPlayer.Queue(entries, startingAt: $0) }
            ?? ApplicationMusicPlayer.Queue(entries)
        watch.queueReplaced()
    }

    func play() async throws {
        PlaybackTrace.shared.command("play", "(queue start)")
        try await CallLog.run(.musicKit, "player.play (queue start)", describe: MusicKitContentSource.describe) {
            try await player.play()
        }
    }

    func prepareToPlay() async throws {
        PlaybackTrace.shared.command("prepareToPlay", "(queue start)")
        try await CallLog.run(.musicKit, "player.prepareToPlay (queue start)", describe: MusicKitContentSource.describe)
        { try await player.prepareToPlay() }
    }

    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], afterCurrent: Bool, why: String) async throws {
        PlaybackTrace.shared.command(
            "addToQueue",
            "\(entries.count) songs \(why), \(afterCurrent ? "after current" : "at the end")"
        )
        try await CallLog.run(
            .musicKit,
            "player queue.insert \(afterCurrent ? "after current" : "at end") (\(entries.count) songs \(why))",
            describe: MusicKitContentSource.describe
        ) { try await player.queue.insert(entries, position: afterCurrent ? .afterCurrentEntry : .tail) }
    }

    func insertEntries(_ entries: [MusicPlayer.Queue.Entry], after count: Int) {
        let held = player.queue.entries
        let currentIndex = player.queue.currentEntry.flatMap { current in held.firstIndex { $0.id == current.id } }
        let index = min((currentIndex ?? -1) + 1 + count, held.count)
        PlaybackTrace.shared.command(
            "addToQueue", "\(entries.count) songs the started queue was missing, at \(index) after \(count) added songs"
        )
        player.queue.entries.insert(contentsOf: entries, at: index)
    }

    func settle(until done: @escaping @MainActor () -> Bool) async {
        let start = ContinuousClock.now
        let settled = await watch.changes.wait(until: done, limit: Self.settleLimit)
        PlaybackTrace.shared.command(
            "queue settled", "after \(ContinuousClock.now - start)\(settled ? "" : " (limit reached)")")
    }

    /// MusicKit took the rest of a started queue in within 500 ms (#736).
    private static let settleLimit: Duration = .milliseconds(1500)

    func pause() {
        PlaybackTrace.shared.command("pause", "(queue start)")
        player.pause()
    }

    func stop() {
        PlaybackTrace.shared.command("stop")
        player.stop()
    }
}

/// Whether this Mac only allows clean music. Screen Time's Content & Privacy ("Music, Podcasts,
/// Fitness: Clean") writes `restrictExplicit` into the managed `com.apple.iTunes` preferences;
/// a restrictions profile from whoever manages the Mac sets `allowExplicitContent` to false.
/// Only enforced (managed) values count: the same keys saved as ordinary preferences, say left
/// over from an old iTunes, don't stop MusicKit from playing anything.
enum AppleMusicContentRestrictions {
    /// A preference's value and whether Screen Time or a profile enforces it.
    typealias Lookup = @Sendable (_ key: String, _ domain: String) -> (value: Any?, isForced: Bool)

    static func isExplicitMusicBlocked(lookup: Lookup = live) -> Bool {
        let restrict = lookup("restrictExplicit", "com.apple.iTunes")
        if restrict.isForced, restrict.value as? Bool == true { return true }
        let allow = lookup("allowExplicitContent", "com.apple.applicationaccess")
        return allow.isForced && allow.value as? Bool == false
    }

    /// Read fresh on every call: the restriction can change while the app runs.
    static let live: Lookup = { key, domain in
        let domain = domain as CFString
        let key = key as CFString
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(key, domain), CFPreferencesAppValueIsForced(key, domain))
    }
}

/// Why the player is on another song (#735): a command Wax sent, the song before reaching its end,
/// or MusicKit moving on by itself part way through a song. MusicKit's player gives no reason of
/// its own, so the line says what the log can tell: how far the song before got.
enum AppleMusicSongChange {
    struct Seen: Equatable {
        let positionMilliseconds: Int
        let durationMilliseconds: Int?
        /// When it was read (`systemUptime`) and how fast the song moved then (0 when paused).
        /// The session stops reading the player while Wax is in the background, so the last read
        /// can be minutes old when the player moves on: the position is counted on from it (#734).
        var readAt: TimeInterval = 0
        var rate: Double = 0
    }

    /// A song command this recent is what moved the player.
    static let commandWindow: Duration = .seconds(2)
    /// The position is read about once a second, so a song this close to its end ended.
    static let endMargin = 3000

    static func reason(before: Seen?, command: String?, now: TimeInterval = ProcessInfo.processInfo.systemUptime)
        -> String?
    {
        if let command { return "after \(command)" }
        guard let before else { return nil }
        // Counted on from the read while the song moved, never past its end. A seek after that
        // read would make it wrong, so an old read is named.
        let readAgo = max(0, now - before.readAt)
        var position = before.positionMilliseconds + Int((readAgo * max(before.rate, 0) * 1000).rounded())
        if let duration = before.durationMilliseconds { position = min(position, duration) }
        let counted =
            before.rate > 0 && readAgo > 1.5
            ? ", counted on from a read \(PlaybackTrace.seconds(.milliseconds(Int(readAgo * 1000)))) before" : ""
        let at = PlaybackPositionWatch.time(position)
        guard let duration = before.durationMilliseconds else {
            return "no song command sent; the song before was last seen at \(at)\(counted)"
        }
        let of = PlaybackPositionWatch.time(duration)
        if position >= duration - endMargin {
            return "the song before ended (\(at) of \(of)\(counted))"
        }
        return "MusicKit moved on by itself, no song command sent: the song before stopped at \(at) of \(of)\(counted)"
    }
}

/// Logs what MusicKit's player reports by itself (#590): its status (playing, paused, stopped,
/// interrupted, seeking), its rate, and the entry it is on. MusicKit announces a change before it
/// makes it, so each change is read on the next turn of the main queue, and only lines that differ
/// from the last one are written.
///
/// Each change MusicKit announces is also passed on through ``onChange`` (#645): media keys,
/// Control Center, AirPods and the system reach MusicKit without the app, and the session only
/// read the player every 2 to 20 seconds, so a pause from the keyboard showed "playing" until then.
@MainActor
final class AppleMusicPlayerStateObserver {
    /// “Song” by “Artist” for the log: in its quotes, so the bug-report copy replaces both (#603).
    nonisolated static func songName(title: String, artist: String?) -> String {
        SpotiglassLog.personal(title) + (artist.map { " by \(SpotiglassLog.personal($0))" } ?? "")
    }

    private let player: ApplicationMusicPlayer
    private var subscriptions: [AnyCancellable] = []
    private var lastStatus: String?
    private var lastRate: Float?
    private var lastEntryID: String??
    /// What was last seen of the song playing: how far it got and how long it is, to say why the
    /// player is on another song when it moves on (#735).
    private var lastSeen: AppleMusicSongChange.Seen?
    private var justChanged = false
    private var lastAudioVariant: String?

    private var queueSubscription: AnyCancellable?
    private var subscribedQueue: ObjectIdentifier?
    /// Called after every change MusicKit announces (not after one only a read found).
    var onChange: (@MainActor () -> Void)?

    init(player: ApplicationMusicPlayer) {
        self.player = player
        subscriptions.append(player.state.objectWillChange.sink { [weak self] _ in self?.changed() })
        check()
    }

    /// Follows a queue MusicKit replaced (a new play sets a new queue object) and logs what
    /// changed since the last line. The session's once-a-second read calls this.
    func check() {
        let queue = player.queue
        if subscribedQueue != ObjectIdentifier(queue) {
            subscribedQueue = ObjectIdentifier(queue)
            queueSubscription = queue.objectWillChange.sink { [weak self] _ in self?.changed() }
        }
        report()
    }

    private nonisolated func changed() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.report()
                // Passed on even when a read logged the change first: that read may have come
                // while the session still waited for a press, and been left out (#645).
                self.onChange?()
            }
        }
    }

    /// Logs what differs from the last line. Returns whether anything did.
    @discardableResult
    private func report() -> Bool {
        var changed = false
        let status = Self.describe(player.state.playbackStatus)
        if status != lastStatus {
            PlaybackTrace.shared.playerReported("status \(lastStatus ?? "unknown") -> \(status) at \(position)")
            lastStatus = status
            changed = true
        }
        let rate = player.state.playbackRate
        if rate != lastRate {
            PlaybackTrace.shared.playerReported("rate \(lastRate.map { "\($0)" } ?? "unknown") -> \(rate)")
            lastRate = rate
            changed = true
        }
        let variant = player.state.audioVariant.map { "\($0)" } ?? "not reported"
        if variant != lastAudioVariant {
            // What MusicKit says it streams: lossless, hi-res, Dolby Atmos, or lossy stereo (#734).
            PlaybackTrace.shared.playerReported("audio variant \(lastAudioVariant ?? "unknown") -> \(variant)")
            lastAudioVariant = variant
            changed = true
        }
        let current = player.queue.currentEntry
        let entryID = current?.id
        if lastEntryID != .some(entryID) {
            let entries = player.queue.entries
            let index = entryID.flatMap { id in entries.firstIndex { $0.id == id } }
            let why = AppleMusicSongChange.reason(
                before: lastSeen,
                command: PlaybackTrace.shared.songCommand(within: AppleMusicSongChange.commandWindow)
            )
            // The song by name, so the log says which song came on (#734).
            let title = current.map { Self.songName(title: $0.title, artist: $0.subtitle) } ?? "nothing"
            PlaybackTrace.shared.playerReported(
                "current entry -> \(entryID ?? "none") \(title) (position \(index.map { "\($0 + 1)" } ?? "-") of \(entries.count))"
                    + (why.map { ": \($0)" } ?? "")
            )
            lastEntryID = .some(entryID)
            lastSeen = nil
            justChanged = true
            changed = true
        } else if let current {
            let seconds = player.playbackTime
            var duration: Int?
            if case .song(let song) = current.item, let length = song.duration { duration = Int(length * 1000) }
            let milliseconds = seconds.isFinite ? Int((seconds * 1000).rounded()) : nil
            // The first read after a change can still carry the song before's time.
            if let milliseconds, !justChanged || milliseconds < 1500 {
                lastSeen = AppleMusicSongChange.Seen(
                    positionMilliseconds: milliseconds,
                    durationMilliseconds: duration,
                    readAt: ProcessInfo.processInfo.systemUptime,
                    rate: player.state.playbackStatus == .playing ? Double(max(rate, 0)) : 0
                )
            }
            justChanged = false
        }
        return changed
    }

    private var position: String {
        let seconds = player.playbackTime
        return seconds.isFinite ? PlaybackPositionWatch.time(Int((seconds * 1000).rounded())) : "?"
    }

    private static func describe(_ status: MusicPlayer.PlaybackStatus) -> String {
        switch status {
        case .playing: "playing"
        case .paused: "paused"
        case .stopped: "stopped"
        case .interrupted: "interrupted"
        case .seekingForward: "seekingForward"
        case .seekingBackward: "seekingBackward"
        @unknown default: "unknown(\(status))"
        }
    }
}

extension MusicPlayer.Queue.Entry {
    /// The length of the song or video behind the entry, in whole seconds; `nil` when the entry
    /// doesn't carry one.
    fileprivate var durationSeconds: Int? {
        let duration: TimeInterval?
        switch item {
        case .song(let song): duration = song.duration
        case .musicVideo(let video): duration = video.duration
        case nil: duration = nil
        @unknown default: duration = nil
        }
        return duration.map { Int($0.rounded()) }
    }
}
