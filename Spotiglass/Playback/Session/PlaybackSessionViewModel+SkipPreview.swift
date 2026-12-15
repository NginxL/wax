import Foundation

/// Next and previous name the new song at once (#687). Spotify's page lists the songs before and
/// after the current one, so the player bar shows the song a skip goes to as soon as it is
/// pressed, and settles on what Spotify reports once it answers. Before, nothing on screen
/// changed for a whole round trip to Spotify.
@MainActor
extension PlaybackSessionViewModel {
    /// The song a skip put on the player bar before Spotify reported it.
    struct SkipPreview {
        let hostGeneration: PlaybackHostGeneration
        /// What the bar shows: the song the skips went to.
        let shownURI: String
        /// Songs the skips moved past. Spotify keeps reporting the one it is on until it has
        /// the skip; those reports are held back instead of putting the old song back.
        let leftURIs: Set<String>
        /// The songs after and before the one shown (`previous` oldest first), for a next skip
        /// pressed before Spotify answered this one.
        let upcoming: [PlaybackNowPlaying]
        let previous: [PlaybackNowPlaying]
        /// How many songs the bar is ahead of the one Spotify was on when the skips started: a
        /// next adds one, a previous to the song before takes one away (#708). Spotify's lists
        /// start after its song, so only that many songs at their front were moved past.
        let songsAhead: Int
        /// The song Spotify was last heard on, for telling its reports of the skip apart.
        var reportedURI: String?
        /// What Spotify showed before the first skip, at its position then: the bar goes back to
        /// it when a skip fails and nothing came from Spotify since.
        let stateBefore: PlaybackConnectionState
        /// How long the bar has shown playing since the first skip, up to ``playingSince``: how
        /// far Spotify's own song has moved on meanwhile (#709). Timed by the clock, not read off
        /// the bar's position, which a seek or a press going back to another song changes.
        var played: Duration
        /// Since when the bar shows playing, nil while it shows paused.
        var playingSince: ContinuousClock.Instant?
        /// The last play / pause press when the first skip was pressed: a later one was made while
        /// the preview showed, and going back keeps it (#709).
        let playPauseSerial: UInt64
        /// Spotify's latest report held back, shown when the preview ends without an answer.
        var heldReport: MusicPlaybackEventEnvelope?
        /// How long the bar had played the preview when ``heldReport`` arrived, for moving its
        /// position on by the time it waited (#709).
        var heldPlayed: Duration?
        /// A previous a few seconds into a song shows that song again from its start, as
        /// Spotify's own app does: its reports still at the old position are held back.
        let restartsSong: Bool

        /// How long the bar has shown playing since the first skip, at `now`.
        func played(until now: ContinuousClock.Instant) -> Duration {
            played + (playingSince.map { now - $0 } ?? .zero)
        }
    }

    /// How long the bar shows a skipped-to song Spotify hasn't reported. After that, Spotify's
    /// own latest report is what's shown.
    static let skipPreviewTimeout: Duration = .seconds(5)

    /// How far into a song a previous starts it again rather than going back a song.
    static let previousRestartsAfterMilliseconds = 3_000

    /// Shows the song a skip goes to, from the songs Spotify's page listed around the current
    /// one; a previous more than a few seconds into a song shows it from its start. Only for
    /// Spotify's in-app player, whose reports confirm it. Nothing changes when the song isn't
    /// known (the start of the list, a list Spotify didn't send).
    func showSkipPreview(_ kind: SkipCommandDispatch.Kind) {
        guard !isPlayerStateRead, let shown = currentNowPlaying, let shownURI = shown.uri else { return }
        let preview = skipPreview.flatMap { ownsPlaybackHostGeneration($0.hostGeneration) ? $0 : nil }
        var upcoming = preview?.upcoming ?? sdkNextTracks
        var previous = preview?.previous ?? sdkPreviousTracks
        let target: PlaybackNowPlaying
        var restartsSong = false
        var step = 0
        switch kind {
        case .next:
            guard let first = upcoming.first else { return }
            target = first
            step = 1
            upcoming.removeFirst()
            previous.append(shown)
        case .previous:
            let position = currentPositionMilliseconds ?? shown.positionMilliseconds
            if position > Self.previousRestartsAfterMilliseconds {
                target = shown
                restartsSong = true
            } else {
                guard let last = previous.last else { return }
                target = last
                step = -1
                previous.removeLast()
                upcoming.insert(shown, at: 0)
            }
        }
        guard let targetURI = target.uri, restartsSong || targetURI != shownURI else { return }
        var leftURIs = preview?.leftURIs ?? []
        if !restartsSong {
            leftURIs.insert(shownURI)
        }
        leftURIs.remove(targetURI)
        skipPreview = SkipPreview(
            hostGeneration: playbackHostGeneration,
            shownURI: targetURI,
            leftURIs: leftURIs,
            upcoming: upcoming,
            previous: previous,
            songsAhead: (preview?.songsAhead ?? 0) + step,
            reportedURI: preview?.reportedURI ?? shownURI,
            stateBefore: preview?.stateBefore ?? stateAtCurrentPosition,
            played: preview?.played ?? .zero,
            playingSince: preview.map(\.playingSince) ?? (Self.isPlaying(connectionState) ? clock.now : nil),
            playPauseSerial: preview?.playPauseSerial ?? playPauseRequestSerial,
            heldReport: preview?.heldReport,
            heldPlayed: preview?.heldPlayed,
            restartsSong: restartsSong
        )
        let song = target.with(positionMilliseconds: 0)
        if case .paused = connectionState {
            setConnectionState(.paused(song))
        } else {
            setConnectionState(.playing(song))
        }
        scheduleSkipPreviewTimeout()
    }

    /// The song a skip is sent away from, as Spotify knows it: while the bar shows a song
    /// Spotify hasn't reported, the one Spotify was last on.
    var skipLeavesURI: String? {
        guard let skipPreview, ownsPlaybackHostGeneration(skipPreview.hostGeneration) else {
            return currentNowPlayingURI
        }
        return skipPreview.reportedURI
    }

    /// Whether a report from Spotify's page is held back for the song on the bar: it still names
    /// a song the skips left, or (after a previous that starts the song again) the song still at
    /// its old position. A report of the song shown, of any other song, or without a song ends
    /// the preview and goes through.
    func holdsReportForSkipPreview(_ nowPlaying: PlaybackNowPlaying?, event: MusicPlaybackEvent) -> Bool {
        guard var preview = skipPreview else { return false }
        guard ownsPlaybackHostGeneration(preview.hostGeneration),
            let nowPlaying,
            let uri = nowPlaying.uri,
            uri == preview.shownURI
                ? preview.restartsSong && nowPlaying.positionMilliseconds >= Self.previousRestartsAfterMilliseconds
                : preview.leftURIs.contains(uri)
        else {
            endSkipPreview()
            return false
        }
        preview.reportedURI = uri
        preview.heldReport = MusicPlaybackEventEnvelope(event: event, hostGeneration: playbackHostGeneration)
        preview.heldPlayed = preview.played(until: clock.now)
        skipPreview = preview
        SpotiglassLog.info(
            .playback, "Holding SDK state_changed uri=\(uri) while a skip to \(preview.shownURI) is on its way")
        return true
    }

    /// The skip didn't go out or failed: the bar goes back to what Spotify last reported, moved
    /// on by the time it waited while playing, and with the play or pause pressed while the
    /// preview showed (#709). Before, a pause pressed meanwhile was undone on screen and the
    /// progress bar jumped back up to the length of the wait.
    func revertSkipPreview() {
        guard let preview = skipPreview else { return }
        // The bar shows the press: the preview keeps the play state, only the song changes.
        let pausedMeanwhile: Bool? =
            playPauseRequestSerial == preview.playPauseSerial ? nil : Self.isPaused(connectionState)
        // Spotify's song played on as long as the bar played the preview: up to a pause pressed
        // meanwhile, from a play pressed meanwhile.
        let played = preview.played(until: clock.now)
        endSkipPreview()
        // A player whose state is only read (another device took over) decides the bar itself.
        guard ownsPlaybackHostGeneration(preview.hostGeneration), !isPlayerStateRead else { return }
        guard let held = preview.heldReport else {
            let restored = Self.state(preview.stateBefore, movedOnBy: played, paused: pausedMeanwhile)
            // What the page has, on the song it really has: a press it answered meanwhile left
            // the preview song there, which a refused press later would put on the bar.
            if let pageReported = pageReportedPlayState {
                pageReportedPlayState = Self.state(restored, movedOnBy: .zero, paused: Self.isPaused(pageReported))
            }
            setConnectionState(restored)
            return
        }
        guard case .stateChanged(let nowPlaying, let isPaused, let nextTracks, let previousTracks) = held.event else {
            handle(held)
            return
        }
        // A report of a pause I didn't press: Spotify's song stood still whatever the bar showed.
        let waited = isPaused && pausedMeanwhile == nil ? .zero : played - (preview.heldPlayed ?? played)
        let movedOn = nowPlaying.map { Self.song($0, movedOnBy: waited) }
        let report = MusicPlaybackEventEnvelope(
            event: .stateChanged(
                movedOn, isPaused: isPaused, nextTracks: nextTracks, previousTracks: previousTracks),
            hostGeneration: held.hostGeneration
        )
        // The report doesn't have the press (Spotify reports a press it took on the old song, and
        // that report would be the one held): the bar shows its song in the state I chose. A press
        // Spotify never answers still goes back to what it last reported, as without a skip.
        if let pausedMeanwhile, pausedMeanwhile != isPaused, let movedOn {
            takeReportedNeighbours(next: nextTracks, previous: previousTracks)
            // What the page has, moved on: a refused press later goes back to it. A press the
            // page answered since the report is newer than the report, and keeps its play state.
            let pageIsPaused = pageReportedPlayState.map(Self.isPaused) ?? isPaused
            pageReportedPlayState = pageIsPaused ? .paused(movedOn) : .playing(movedOn)
            setConnectionState(pausedMeanwhile ? .paused(movedOn) : .playing(movedOn))
        } else {
            handle(report)
        }
    }

    /// Starts or stops the preview's play time when the bar changes between playing and paused.
    func noteSkipPreviewPlayState() {
        guard var preview = skipPreview else { return }
        let playing = Self.isPlaying(connectionState)
        guard playing != (preview.playingSince != nil) else { return }
        let now = clock.now
        if let since = preview.playingSince {
            preview.played += now - since
            preview.playingSince = nil
        } else {
            preview.playingSince = now
        }
        skipPreview = preview
    }

    /// What the bar shows now, with a playing song at the position it has reached.
    private var stateAtCurrentPosition: PlaybackConnectionState {
        guard case .playing(let nowPlaying) = connectionState, let position = currentPositionMilliseconds else {
            return connectionState
        }
        return .playing(nowPlaying.with(positionMilliseconds: position))
    }

    private static func isPaused(_ state: PlaybackConnectionState) -> Bool {
        if case .paused = state { true } else { false }
    }

    private static func isPlaying(_ state: PlaybackConnectionState) -> Bool {
        if case .playing = state { true } else { false }
    }

    /// A playing or paused state `waited` later (its song moved on by that time), playing or
    /// paused as `paused` says when set.
    private static func state(
        _ state: PlaybackConnectionState, movedOnBy waited: Duration, paused: Bool?
    ) -> PlaybackConnectionState {
        let nowPlaying: PlaybackNowPlaying?
        switch state {
        case .playing(let song): nowPlaying = song
        case .paused(let song): nowPlaying = song
        default: return state
        }
        let movedOn = nowPlaying.map { song($0, movedOnBy: waited) }
        if paused ?? isPaused(state) {
            return .paused(movedOn)
        }
        return movedOn.map { .playing($0) } ?? state
    }

    /// A song's position `waited` later, not past its end.
    private static func song(_ song: PlaybackNowPlaying, movedOnBy waited: Duration) -> PlaybackNowPlaying {
        guard waited > .zero else { return song }
        var position = song.positionMilliseconds + Int(waited / .milliseconds(1))
        if song.durationMilliseconds > 0 {
            position = min(position, song.durationMilliseconds)
        }
        return song.with(positionMilliseconds: position)
    }

    func endSkipPreview() {
        skipPreviewTimeoutTask?.cancel()
        skipPreviewTimeoutTask = nil
        skipPreview = nil
    }

    private func scheduleSkipPreviewTimeout() {
        skipPreviewTimeoutTask?.cancel()
        let deadline = clock.now.advanced(by: Self.skipPreviewTimeout)
        skipPreviewTimeoutTask = Task { @MainActor [weak self, clock] in
            // try?: a cancelled wait is a newer skip or the end of the preview; the guard below sees it.
            try? await clock.sleep(until: deadline, tolerance: nil)
            guard !Task.isCancelled, let self else { return }
            SpotiglassLog.info(
                .playback, "\(self.service.logName) didn't report the skipped-to song; showing its latest report")
            // An error since then (sign in again, Premium) says what to do: it stays.
            if case .error = self.connectionState {
                self.endSkipPreview()
                return
            }
            self.revertSkipPreview()
        }
    }
}
