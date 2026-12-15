import Foundation
import MusicKit

/// Screenshot mode's Apple Music stand-in (#805): a sample library, a permission that is always
/// granted and a player that plays nothing, next to the Spotify stand-in. It needs no Apple
/// Music account: its library, its access and its player never reach MusicKit, and its queue has
/// no Autoplay, which would ask Apple's catalog. So the service switcher lists both services and
/// the queue offers Remove on any Mac, CI's runner too, and `scripts/latency-test.sh` can time
/// ⌃1 / ⌃2 and Remove.
///
/// `scripts/screenshots.sh start --with-apple-music` runs the real Apple Music instead.
enum ScreenshotAppleMusic {
    /// Screenshot mode without `--with-apple-music`. A normal launch never sets screenshot mode,
    /// so it never gets here.
    static var isActive: Bool { ScreenshotMode.isActive && !ScreenshotMode.allowsAppleMusic }

    static let userID = "screenshot-apple-music"

    /// The playlist the latency probe plays to have a queue to remove from: 18 songs, so the 17
    /// after the first all fit in Up Next's 20 rows.
    static let radioPlaylistID = "p.screenshot-late-night-radio"

    /// Artist and title of every song in the sample library.
    private static let songs: [(artist: String, title: String)] = [
        ("Beach House", "Space Song"),
        ("Mazzy Star", "Fade Into You"),
        ("Cocteau Twins", "Heaven or Las Vegas"),
        ("Slowdive", "When the Sun Hits"),
        ("Washed Out", "Feel It All Around"),
        ("Toro y Moi", "So Many Details"),
        ("Men I Trust", "Show Me How"),
        ("Still Woozy", "Goodie Bag"),
        ("Clairo", "Bags"),
        ("Phoebe Bridgers", "Motion Sickness"),
        ("Big Thief", "Not"),
        ("Alvvays", "Archie, Marry Me"),
        ("Japanese Breakfast", "Be Sweet"),
        ("Wolf Alice", "Don't Delete the Kisses"),
        ("The xx", "Intro"),
        ("Sufjan Stevens", "Should Have Known Better"),
        ("Fleetwood Mac", "Dreams"),
        ("Talking Heads", "This Must Be the Place"),
        ("Radiohead", "Weird Fishes"),
        ("Portishead", "Glory Box"),
        ("Arctic Monkeys", "Do I Wanna Know?"),
        ("LCD Soundsystem", "All My Friends"),
        ("Vampire Weekend", "Harmony Hall"),
        ("The Strokes", "Someday"),
    ]

    /// Every song, under its `applemusic:song:<id>` URI.
    static let tracks: [MusicTrack] = songs.enumerated().map { index, song in
        let id = "i.screenshot\(index + 1)"
        return MusicTrack(
            id: id,
            name: song.title,
            artists: [song.artist],
            albumArtworkURL: nil,
            durationMilliseconds: 180_000 + (index % 7) * 17_000,
            isExplicit: false,
            isPlayable: true,
            linkedFromID: nil,
            uri: "\(AppleMusicItemMapping.uriScheme):song:\(id)"
        )
    }

    static let tracksByURI: [String: MusicTrack] = Dictionary(uniqueKeysWithValues: tracks.map { ($0.uri, $0) })

    struct Playlist {
        let id: String
        let name: String
        let tracks: [MusicTrack]
        var description: String? = nil
    }

    static let playlists: [Playlist] = [
        Playlist(id: radioPlaylistID, name: "Late Night Radio", tracks: Array(tracks[6..<24])),
        Playlist(
            id: "p.screenshot-dream-pop", name: "Dream Pop", tracks: Array(tracks[0..<8]),
            description: "Hazy guitars and soft voices for slow afternoons."),
        Playlist(id: "p.screenshot-indie-mornings", name: "Indie Mornings", tracks: Array(tracks[8..<16])),
        Playlist(id: "p.screenshot-classics", name: "Classics", tracks: Array(tracks[16...])),
    ]
}

/// Access is granted and the account can play: the stand-in's library shows at once.
struct ScreenshotAppleMusicAuthorization: AppleMusicAuthorizing {
    func currentStatus() -> MusicAuthorization.Status { .authorized }
    func requestAuthorization() async -> MusicAuthorization.Status { .authorized }
    func canPlayCatalogContent() async -> Bool? { true }
    func isSignedInToMusic() async -> Bool? { true }
}

/// The stand-in's library: its playlists and songs, read from memory.
struct ScreenshotAppleMusicLibrary: MusicBrowsingProvider {
    func currentUserProfile() async throws -> MusicUserProfile {
        MusicUserProfile(id: ScreenshotAppleMusic.userID, displayName: "Isaac", country: "CH")
    }

    func currentUserPlaylists(limit: Int) async throws -> [MusicPlaylistSummary] {
        ScreenshotAppleMusic.playlists.prefix(limit).map { playlist in
            MusicPlaylistSummary(
                id: playlist.id,
                name: playlist.name,
                ownerID: ScreenshotAppleMusic.userID,
                ownerName: "Isaac",
                imageURL: nil,
                trackCount: playlist.tracks.count,
                snapshotID: playlist.id
            )
        }
    }

    func playlistTracks(playlistID: String, limit: Int, maxPages: Int) async throws -> [MusicPlaylistTrackItem] {
        let tracks = ScreenshotAppleMusic.playlists.first { $0.id == playlistID }?.tracks ?? []
        return tracks.prefix(limit).map(Self.item)
    }

    func playlistDescription(playlistID: String) async throws -> String? {
        ScreenshotAppleMusic.playlists.first { $0.id == playlistID }?.description
    }

    func currentUserSavedTracks(limit: Int, maxPages: Int?) async throws -> MusicSavedTracksResult {
        let tracks = ScreenshotAppleMusic.tracks
        return MusicSavedTracksResult(tracks: tracks.prefix(limit).map(Self.item), totalAvailable: tracks.count)
    }

    func recentlyPlayedTracks(limit: Int, cacheMode: MusicRequestCacheMode) async throws -> [MusicTrack] {
        Array(ScreenshotAppleMusic.tracks.prefix(limit))
    }

    func search(query: String, limit: Int) async throws -> MusicSearchResults {
        let term = query.lowercased()
        let tracks = ScreenshotAppleMusic.tracks.filter {
            $0.name.lowercased().contains(term) || $0.artists.contains { $0.lowercased().contains(term) }
        }
        return MusicSearchResults(tracks: Array(tracks.prefix(limit)), artists: [], albums: [], playlists: [])
    }

    func artist(id: String, cacheMode: MusicRequestCacheMode) async throws -> MusicArtistDetail {
        throw MusicBrowsingError(unsupportedOperation: "Artist pages in the Apple Music stand-in")
    }

    func artistCached(id: String, cacheMode: MusicRequestCacheMode) async throws -> MusicCachedResponse<
        MusicArtistDetail
    > {
        MusicCachedResponse(value: try await artist(id: id, cacheMode: cacheMode), isStale: false)
    }

    func artistAlbumsCached(
        id: String,
        includeGroups: [MusicArtistAlbumGroup],
        limit: Int,
        cacheMode: MusicRequestCacheMode
    ) async throws -> MusicCachedResponse<[MusicArtistAlbum]> {
        MusicCachedResponse(value: [], isStale: false)
    }

    func artistAlbumsPage(
        id: String,
        includeGroups: [MusicArtistAlbumGroup],
        limit: Int,
        offset: Int,
        nextURL: URL?,
        cacheMode: MusicRequestCacheMode
    ) async throws -> MusicArtistAlbumsPage {
        MusicArtistAlbumsPage(items: [], next: nil)
    }

    func albumTracks(albumID: String, market: String?, limit: Int) async throws -> [MusicTrack] { [] }

    private static func item(_ track: MusicTrack) -> MusicPlaylistTrackItem {
        MusicPlaylistTrackItem(id: track.id, content: .track(track))
    }
}

/// The stand-in's player: MusicKit's queue rules without MusicKit, and without sound. Commands
/// take effect at once and the position follows the wall clock while playing.
@MainActor
final class ScreenshotAppleMusicPlayer: AppleMusicPlayerControlling {
    var onPlayerChange: (@MainActor () -> Void)?

    private var queue: [String] = []
    private var index = 0
    private var playing = false
    private var positionBase = 0.0
    private var positionAnchor: Date
    private var shuffle = false
    private var repeatMode: MusicRepeatMode = .off
    private var removed: [UUID: [String]] = [:]
    /// Tells the app when the song on now has played to its end, as MusicKit's player does.
    private var songEnd: Task<Void, Never>?

    /// The wall clock the position follows, and the wait until a song's end (a test steps them).
    private let now: () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    init(
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.sleep = sleep
        positionAnchor = now()
    }

    func isAuthorized() -> Bool { true }

    func play(_ request: AppleMusicQueueRequest, isCurrent: @escaping @MainActor () -> Bool) async throws {
        let uris: [String]
        let start: String?
        switch request {
        case .items(let items, let startURI):
            (uris, start) = (items, startURI)
        case .playlist(let id):
            uris = ScreenshotAppleMusic.playlists.first { $0.id == id }?.tracks.map(\.uri) ?? []
            start = nil
        case .album, .artist:
            uris = []
            start = nil
        }
        guard !uris.isEmpty else { throw MusicPlaybackError(service: .appleMusic, reason: .notFound) }
        guard isCurrent() else { throw CancellationError() }
        queue = uris
        index = start.flatMap { uris.firstIndex(of: $0) } ?? 0
        restart(playing: true)
    }

    func pause() {
        advancePastEndedSongs()
        positionBase = position()
        playing = false
        scheduleSongEnd()
    }

    func pauseAndReturn(to entry: AppleMusicPlayerState.Entry) -> Bool {
        guard queue.indices.contains(entry.index), queue[entry.index] == entry.id else { return false }
        index = entry.index
        restart(playing: false)
        return true
    }

    func resume() async throws {
        guard !playing else { return }
        positionAnchor = now()
        playing = true
        scheduleSongEnd()
    }

    func stop() {
        pause()
    }

    func seek(toMilliseconds milliseconds: Int) {
        positionBase = Double(milliseconds) / 1000
        positionAnchor = now()
        scheduleSongEnd()
    }

    func skipToNext() async throws {
        if index + 1 < queue.count { index += 1 }
        restart(playing: playing)
    }

    func skipToPrevious() async throws {
        if position() < 3, index > 0 { index -= 1 }
        restart(playing: playing)
    }

    func setShuffle(_ enabled: Bool) { shuffle = enabled }
    func setRepeat(_ mode: MusicRepeatMode) { repeatMode = mode }

    func enqueue(uri: String, isCurrent: @escaping @MainActor () -> Bool) async throws {
        guard isCurrent() else { throw CancellationError() }
        queue.insert(uri, at: queue.isEmpty ? 0 : min(index + 1, queue.count))
    }

    func append(uri: String, isCurrent: @escaping @MainActor () -> Bool) async throws {
        guard isCurrent() else { throw CancellationError() }
        queue.append(uri)
    }

    func readState() -> AppleMusicPlayerState {
        advancePastEndedSongs()
        guard queue.indices.contains(index) else {
            return AppleMusicPlayerState(
                status: .stopped, current: nil, positionMilliseconds: 0, shuffle: shuffle, repeatMode: repeatMode)
        }
        return AppleMusicPlayerState(
            status: playing ? .playing : .paused,
            current: Self.track(queue[index]),
            positionMilliseconds: Int(position() * 1000),
            shuffle: shuffle,
            repeatMode: repeatMode,
            entry: .init(id: queue[index], index: index)
        )
    }

    func readUpcoming(after entry: AppleMusicPlayerState.Entry?) -> [MusicTrack] {
        advancePastEndedSongs()
        let index = entry?.index ?? index
        guard queue.indices.contains(index) else { return [] }
        return queue[(index + 1)...].map(Self.track)
    }

    func removeUpcoming(at positions: [Int]) -> QueueRemovalReceipt {
        guard queue.indices.contains(index) else { return QueueRemovalReceipt(positions: [], tracks: []) }
        let upcoming = queue.count - index - 1
        let chosen = Set(positions).sorted().filter { (0..<upcoming).contains($0) }
        let uris = chosen.map { queue[index + 1 + $0] }
        for position in chosen.reversed() { queue.remove(at: index + 1 + position) }
        let receipt = QueueRemovalReceipt(positions: chosen, tracks: uris.map(Self.track))
        removed[receipt.id] = uris
        return receipt
    }

    func restoreUpcoming(_ receipt: QueueRemovalReceipt, isCurrent: @escaping @MainActor () -> Bool) async throws {
        guard let uris = removed.removeValue(forKey: receipt.id), queue.indices.contains(index) else {
            throw MusicPlaybackError(service: .appleMusic, reason: .notFound)
        }
        // One song at a time, like the live player (#851): once the session ended, the rest stay out.
        for (position, uri) in zip(receipt.positions, uris) {
            guard isCurrent() else { return }
            queue.insert(uri, at: min(index + 1 + position, queue.count))
        }
    }

    func moveUpcoming(from sources: [Int], to targets: [Int], isCurrent: @escaping @MainActor () -> Bool)
        async throws
    {
        guard queue.indices.contains(index), sources.count == targets.count else { return }
        let upcoming = queue.count - index - 1
        guard sources.allSatisfy({ (0..<upcoming).contains($0) }) else { return }
        let uris = sources.map { queue[index + 1 + $0] }
        for position in sources.reversed() { queue.remove(at: index + 1 + position) }
        for (target, uri) in zip(targets, uris) {
            guard isCurrent() else { return }
            queue.insert(uri, at: min(index + 1 + target, queue.count))
        }
    }

    private func position() -> Double {
        playing ? positionBase + now().timeIntervalSince(positionAnchor) : positionBase
    }

    /// A song that has played to its end gives way to the next one, as the real player does, so
    /// the player bar never runs past a song's length; the last one stops at its end.
    private func advancePastEndedSongs() {
        while playing, queue.indices.contains(index) {
            let length = Double(Self.track(queue[index]).durationMilliseconds) / 1000
            let elapsed = position()
            guard length > 0, elapsed >= length else { return }
            guard index + 1 < queue.count else {
                positionBase = length
                playing = false
                return
            }
            // The next song starts where the last one ended, with what has played of it since.
            index += 1
            positionBase = elapsed - length
            positionAnchor = now()
            scheduleSongEnd()
        }
    }

    private func scheduleSongEnd() {
        songEnd?.cancel()
        guard playing, queue.indices.contains(index) else { return }
        let left = Double(Self.track(queue[index]).durationMilliseconds) / 1000 - position()
        let sleep = sleep
        songEnd = Task { [weak self] in
            // try?: a cancelled wait is a pause, seek or skip that scheduled a new one.
            try? await sleep(.seconds(max(left, 0) + 0.05))
            guard !Task.isCancelled else { return }
            self?.onPlayerChange?()
        }
    }

    private func restart(playing: Bool) {
        self.playing = playing
        positionBase = 0
        positionAnchor = now()
        scheduleSongEnd()
    }

    private static func track(_ uri: String) -> MusicTrack {
        ScreenshotAppleMusic.tracksByURI[uri]
            ?? MusicTrack(
                id: uri,
                name: uri,
                artists: [],
                albumArtworkURL: nil,
                durationMilliseconds: 0,
                isExplicit: false,
                isPlayable: true,
                linkedFromID: nil,
                uri: uri
            )
    }
}
