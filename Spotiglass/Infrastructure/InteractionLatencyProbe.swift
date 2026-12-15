import AppKit
import QuartzCore

/// Drives the real app through every interaction in ``InteractionLatencyProbe/steps`` and times
/// each one from the input to the first frame that shows it (#656). It runs only in screenshot
/// mode with ``InteractionLatency/environmentKey`` set (`scripts/latency-test.sh` does both), writes
/// an ``InteractionLatency/Report`` and quits the app.
///
/// Inputs are real events: keys and clicks are posted to the app's own event queue, so they go
/// through the same local key monitors, menu key equivalents and hit testing as a press on the
/// keyboard or trackpad. The window server step before that is left out. Keys are made from a
/// Core Graphics event, as the keyboard's are: SwiftUI's menu bar items ignore a key made with
/// `NSEvent.keyEvent` (#677).
///
/// The end of an interaction is the first Core Animation commit after which the state the screen
/// draws from has changed (the player says playing, the palette is open, the list has scrolled).
/// SwiftUI updates the views from that state before the commit, so the commit carries the new
/// frame; it reaches the display at the next refresh, which is added to every time. A main thread
/// that is busy after the input (#645: 50-610 ms rebuilding track rows) delays that commit, so it
/// counts in full.
@MainActor
final class InteractionLatencyProbe {
    private static var running: InteractionLatencyProbe?

    /// Starts the probe once, for the first main window, when the run asked for it.
    static func startIfRequested(
        scene: SpotiglassSceneHost,
        playbackHosts: SpotiglassPlaybackHosts,
        pinnedStore: PinnedItemsStore,
        serviceStore: MusicServiceStore
    ) {
        guard running == nil,
            let reportURL = InteractionLatency.reportURL(
                in: ProcessInfo.processInfo.environment,
                screenshotModeActive: ScreenshotMode.isActive
            )
        else { return }
        let probe = InteractionLatencyProbe(
            reportURL: reportURL,
            scene: scene,
            playbackHosts: playbackHosts,
            pinnedStore: pinnedStore,
            serviceStore: serviceStore
        )
        running = probe
        Task { await probe.run() }
    }

    /// Set by `scripts/latency-test.sh --only <ids>`: comma-separated step ids to run.
    private static let onlyEnvironmentKey = "WAX_LATENCY_ONLY"
    /// How many times each interaction is tried. Even, so a toggle (sidebar, queue, lyrics,
    /// play/pause) ends the way it started and the next interaction finds the window as it was.
    private static let tries = 8
    /// How long a try may take before it counts as never shown.
    private static let timeoutSeconds = 3.0
    /// Quiet time before each try, so one try's follow-up work (an animation, a reply from the
    /// player) doesn't land in the next one's time.
    private static let settleSeconds = 0.35

    private let reportURL: URL
    private let scene: SpotiglassSceneHost
    private let playbackHosts: SpotiglassPlaybackHosts
    private let pinnedStore: PinnedItemsStore
    private let serviceStore: MusicServiceStore
    private var pending: PendingFrame?
    /// When the current try's first input event went out. The clock starts there, not before the
    /// probe looks for what to press, so its own search isn't timed.
    private var inputSentAt: CFTimeInterval?
    private var nextPendingID = 0
    /// The shortcut `settings.shortcut` found before its try, put back after it, and the store
    /// its field saves to.
    private var shortcutBeforeStep: CommandShortcut?
    private var shortcutStore: CommandPaletteKeymapStore?

    /// The context menu on screen, if any, and whether one opened since the current try's input
    /// went out. The menu bar's own menus don't count.
    private var openMenu: NSMenu?
    private var menuOpenedSinceInput = false
    /// When the current try's menu started showing. A menu runs its own loop while it's open, in
    /// which neither the probe nor its frame observer run, so the menu ends its try itself.
    private var menuOpenedAt: CFTimeInterval?

    private init(
        reportURL: URL,
        scene: SpotiglassSceneHost,
        playbackHosts: SpotiglassPlaybackHosts,
        pinnedStore: PinnedItemsStore,
        serviceStore: MusicServiceStore
    ) {
        self.reportURL = reportURL
        self.scene = scene
        self.playbackHosts = playbackHosts
        self.pinnedStore = pinnedStore
        self.serviceStore = serviceStore
    }

    // MARK: - What the app shows

    private var playback: PlaybackSessionViewModel { playbackHosts.spotify.playbackViewModel }
    private var palette: CommandPaletteViewModel { scene.commandPaletteManager.viewModel }
    private var browser: PlaylistBrowserViewModel? { scene.existingBrowserViewModel(for: .spotify) }
    private var window: NSWindow? { scene.window }

    private var isPlaying: Bool {
        if case .playing = playback.connectionState { return true }
        return false
    }

    /// The album page's Add / In Library button's state, when an album page is shown (#1069).
    private var shownAlbumLibraryState: TrackSelectionLikedState? {
        guard let detail = browser?.shownPlaylistDetail, detail.playlist.isAlbumDetail else { return nil }
        return browser?.albumLibraryState(for: detail.playlist.id)
    }

    /// The app's Liked Songs state, which the player bar's heart shows (#1003).
    private var likedSongs: LikedSongsHub? { browser?.likedSongsHub }
    /// The song the player bar's heart is for.
    private var likeKey: LikedSongsHub.Key? { LikedSongsHub.Key(service: .spotify, uri: nowPlayingURI) }

    private var nowPlayingURI: String? {
        switch playback.connectionState {
        case .playing(let song): song.uri
        case .paused(let song): song?.uri
        default: nil
        }
    }

    // MARK: - The interactions

    /// One interaction: what to do and how to tell that it showed. `start` runs before each try
    /// and returns the check for that try, so a toggle checks for the opposite of what it found.
    private struct Step {
        let id: String
        let title: String
        /// Runs untimed before each try; `false` skips the try (the app isn't where it must be).
        var prepare: (InteractionLatencyProbe) async -> Bool = { _ in true }
        /// Sends the input and returns the check that turns true once the result is on screen.
        let start: (InteractionLatencyProbe) -> (() -> Bool)?
        /// Runs untimed after each try, to put the app back.
        var finish: (InteractionLatencyProbe) async -> Void = { _ in }
        /// Runs untimed after the last try, for what an even number of tries doesn't put back.
        var done: (InteractionLatencyProbe) async -> Void = { _ in }
        /// For an interaction that starts an animation in its first frame: how long the animation
        /// runs, and the check that what the interaction leaves for later frames is on screen by
        /// its end. The main thread's work in every display refresh of the animation is timed as
        /// `<id>.frames` (#937), the slowest one counting, and held to one refresh: work that takes
        /// longer makes the animation skip a step (#752).
        var followUp: ((InteractionLatencyProbe) -> (seconds: Double, settled: () -> Bool))? = nil
        /// Timed on one try only: for the first time something happens after launch, which the
        /// tries after it can't show again (#862).
        var once = false
        /// Whether the app offers the interaction at all: one it doesn't is left out of the run.
        var available: (InteractionLatencyProbe) -> Bool = { _ in true }
    }

    private static var steps: [Step] {
        [
            // First, before any other key: the first menu bar shortcut after launch took 70-110 ms
            // while every later one took 8-40 ms (#862). Every other step's slowest try is dropped,
            // which hid it. It's Seek Forward (⌘→): the menu bar finds that item with its own key
            // lookup, where #862 was slow, and the bar shows the jump without waiting for the
            // player. ⌥⌘S, which this step pressed before, is one the key monitor runs itself
            // (`MenuOnlyShortcuts`), so it never reached that lookup (#962).
            Step(
                id: "menu.firstShortcut",
                title: "⌘→ jumps ahead in the song, the first menu bar shortcut after launch",
                start: { $0.seekAhead() },
                once: true
            ),
            Step(id: "playback.toggle.key", title: "Space pauses or resumes") { probe in
                let wasPlaying = probe.isPlaying
                probe.press(.space)
                return { probe.isPlaying != wasPlaying }
            },
            Step(id: "playback.toggle.click", title: "Click the play/pause button") { probe in
                let wasPlaying = probe.isPlaying
                guard
                    probe.click(label: [
                        SpotiglassL10n.string("playback.pause"), SpotiglassL10n.string("playback.play"),
                    ])
                else { return nil }
                return { probe.isPlaying != wasPlaying }
            },
            // A media key, Control Center or AirPods pause Spotify's player in its page, which
            // reports the change to the app (#651). Here screenshot mode's stand-in player pauses
            // or resumes itself the same way: the time runs from the page until the bar shows it.
            Step(id: "playback.toggle.mediaKey", title: "A media key pauses or resumes (Spotify)") { probe in
                let wasPlaying = probe.isPlaying
                probe.inputSentAt = CACurrentMediaTime()
                probe.playbackHosts.spotify.commander.runInPage(
                    "window.__standInPlayer && window.__standInPlayer.togglePlay()")
                return { probe.isPlaying != wasPlaying }
            },
            Step(
                id: "playback.next",
                title: "⇧⌘→ skips to the next song",
                prepare: { await $0.waitUntil { !$0.playback.isSkipCommandPending } },
                // Shown once the player bar names another song. The skip buttons stay as they look
                // while the skip is on its way, so nothing else on screen says it was heard.
                start: { probe in
                    let uri = probe.nowPlayingURI
                    probe.press(.rightArrow, [.command, .shift])
                    return { probe.nowPlayingURI != uri }
                },
                finish: { await $0.endSkipWait() },
                done: { await $0.endSkipPreview() }
            ),
            Step(
                id: "playback.previous",
                title: "⇧⌘← goes back a song",
                prepare: { await $0.waitUntil { !$0.playback.isSkipCommandPending } },
                // Shown once the bar names another song or, a few seconds into a song, shows it
                // again from its start (#687).
                start: { probe in
                    let uri = probe.nowPlayingURI
                    let restartsBelow = min(
                        probe.playback.currentNowPlaying?.positionMilliseconds ?? 0,
                        PlaybackSessionViewModel.previousRestartsAfterMilliseconds
                    )
                    probe.press(.leftArrow, [.command, .shift])
                    return {
                        probe.nowPlayingURI != uri
                            || (probe.playback.currentNowPlaying?.positionMilliseconds ?? .max) < restartsBelow
                    }
                },
                finish: { await $0.endSkipWait() },
                done: { await $0.endSkipPreview() }
            ),
            Step(id: "playback.seek", title: "⌘→ jumps ahead in the song") { $0.seekAhead() },
            Step(id: "playback.shuffle", title: "⌥⌘S turns shuffle on or off") { probe in
                let was = probe.playback.shuffleEnabled
                probe.press(.s, [.command, .option])
                return { probe.playback.shuffleEnabled != was }
            },
            Step(
                id: "playback.repeat",
                title: "⌥⌘R changes repeat",
                start: { probe in
                    let was = probe.playback.repeatMode
                    probe.press(.r, [.command, .option])
                    return { probe.playback.repeatMode != was }
                },
                // Repeat has three settings, so 8 presses end on repeating the song, and the
                // queue shows nothing under Up Next for the steps after this one (#680).
                done: { probe in
                    for _ in 0..<3 where probe.playback.repeatMode != .off {
                        let was = probe.playback.repeatMode
                        probe.press(.r, [.command, .option])
                        _ = await probe.waitUntil { $0.playback.repeatMode != was }
                    }
                }
            ),
            Step(
                id: "playback.like",
                title: "Click the heart in the player bar",
                // Ready once the heart knows whether the song is liked: it is off until then.
                prepare: { probe in
                    await probe.waitUntil { probe in
                        probe.likeKey.map { probe.likedSongs?.isLiked($0) != nil } ?? false
                    }
                },
                // Shown once the heart turns: it does before the service answers (#976).
                start: { probe in
                    guard let hub = probe.likedSongs, let key = probe.likeKey else { return nil }
                    let was = hub.isLiked(key) == true
                    guard
                        probe.click(label: [
                            NowPlayingLikeButton.accessibilityLabel(isLiked: false),
                            NowPlayingLikeButton.accessibilityLabel(isLiked: true),
                        ])
                    else { return nil }
                    return { (hub.isLiked(key) == true) != was }
                },
                // The service's answer comes in before the next try, so each try starts settled.
                finish: { probe in
                    _ = await probe.waitUntil { probe in
                        probe.likeKey.map { probe.likedSongs?.isEditing($0) == false } ?? true
                    }
                }
            ),
            Step(
                id: "playback.like.key",
                title: "⌥⇧B likes the playing song",
                prepare: { probe in
                    await probe.waitUntil { probe in
                        probe.likeKey.map { probe.likedSongs?.isLiked($0) != nil } ?? false
                    }
                },
                // The heart in the bar turns, as from a click on it (#1064).
                start: { probe in
                    guard let hub = probe.likedSongs, let key = probe.likeKey else { return nil }
                    let was = hub.isLiked(key) == true
                    probe.press(.b, [.option, .shift])
                    return { (hub.isLiked(key) == true) != was }
                },
                finish: { probe in
                    _ = await probe.waitUntil { probe in
                        probe.likeKey.map { probe.likedSongs?.isEditing($0) == false } ?? true
                    }
                }
            ),
            Step(
                id: "palette.open",
                title: "⌘K opens the command palette",
                start: { probe in
                    probe.press(.k, [.command])
                    return { probe.palette.isPresented }
                },
                finish: { probe in
                    probe.press(.escape)
                    _ = await probe.waitUntil { !$0.palette.isPresented }
                }
            ),
            Step(
                id: "palette.type",
                title: "Typing a letter in the palette",
                prepare: { probe in
                    if !probe.palette.isPresented { probe.press(.k, [.command]) }
                    guard await probe.waitUntil({ $0.palette.isPresented }) else { return false }
                    // Untimed: the last try's letter goes, so this one types into an empty field.
                    if !probe.palette.query.isEmpty { probe.palette.query = "" }
                    return await probe.waitUntil { $0.palette.query.isEmpty }
                },
                start: { probe in
                    // Any change counts: the field can still show the last try's letter after
                    // the query was emptied under it, and then the letter makes "mm".
                    let before = probe.palette.query
                    probe.press(.m)
                    return { probe.palette.query != before }
                }
            ),
            Step(
                id: "palette.close",
                title: "Esc closes the command palette",
                prepare: { probe in
                    if !probe.palette.isPresented { probe.press(.k, [.command]) }
                    return await probe.waitUntil { $0.palette.isPresented }
                },
                start: { probe in
                    probe.press(.escape)
                    return { !probe.palette.isPresented }
                }
            ),
            Step(id: "sidebar.toggle", title: "⌘S hides or shows the sidebar") { probe in
                guard let browser = probe.browser else { return nil }
                let was = browser.isSidebarShown
                probe.press(.s, [.command])
                return { browser.isSidebarShown != was }
            },
            Step(id: "queue.toggle", title: "⌥⌘Q opens or closes the queue") { probe in
                let was = StoredFlag.queuePanelVisible.isOn
                probe.press(.q, [.command, .option])
                return { StoredFlag.queuePanelVisible.isOn != was }
            },
            Step(
                id: "lyrics.toggle",
                title: "⌥⌘L opens or closes the lyrics",
                start: { probe in
                    let lyrics = probe.scene.lyricsOverlayController
                    let was = lyrics.isPresented
                    probe.press(.l, [.command, .option])
                    return { lyrics.isPresented != was }
                },
                // The toolbar, the window's name, the player bar's Lyrics buttons and the menus
                // follow the lyrics in the frames after (#674), while the lyrics fade (#752).
                followUp: { probe in
                    let lyrics = probe.scene.lyricsOverlayController
                    return (LyricsOverlayController.fadeSeconds, { lyrics.duringFadeIsSettled })
                }
            ),
            Step(
                id: "page.search",
                title: "⌘F opens Search",
                prepare: { await $0.showPage(.home) },
                start: { probe in
                    probe.press(.f, [.command])
                    return { probe.browser?.sidebarSelection == .search }
                }
            ),
            Step(
                id: "page.back",
                title: "⌘[ goes back a page",
                prepare: { probe in
                    guard await probe.showPage(.home) else { return false }
                    probe.press(.f, [.command])
                    return await probe.waitUntil {
                        $0.browser?.sidebarSelection == .search && $0.browser?.canNavigateBack == true
                    }
                },
                start: { probe in
                    guard probe.pressMenuShortcut(titled: SpotiglassL10n.string("menu.view.back")) else { return nil }
                    return { probe.browser?.sidebarSelection != .search }
                }
            ),
            Step(
                id: "page.currentSong",
                title: "⌘L goes to the song that's playing",
                // The sample song plays from no list in Wax, so its album opens (#1062).
                prepare: { await $0.showPage(.home) },
                start: { probe in
                    guard let browser = probe.browser else { return nil }
                    probe.press(.l, [.command])
                    return { browser.detailState != .loaded(.home) }
                }
            ),
            Step(
                id: "album.libraryButton",
                title: "Click Add / In Library on an album page",
                // The playing song's album, which ⌘L opens (#1062), once the button knows whether
                // the album is saved: it is off until then.
                prepare: { probe in
                    guard let browser = probe.browser else { return false }
                    if browser.shownPlaylistDetail?.playlist.isAlbumDetail != true {
                        guard await probe.showPage(.home) else { return false }
                        probe.press(.l, [.command])
                    }
                    let known = await probe.waitUntil(timeout: 10) { probe in
                        probe.shownAlbumLibraryState.map { $0 != .unavailable } ?? false
                    }
                    browser.trackMutationToast = nil
                    return known
                },
                // Shown once the button turns: it does before the service answers (#1069). The page's
                // header is a row of a SwiftUI list, which isn't in the in-app accessibility tree, so
                // the try runs the button's action, as `list.sort` runs the sort picker's.
                start: { probe in
                    guard let browser = probe.browser, let album = browser.shownPlaylistDetail?.playlist,
                        let was = browser.albumLibraryState(for: album.id)
                    else { return nil }
                    probe.inputSentAt = CACurrentMediaTime()
                    Task { await browser.toggleAlbumInLibrary(albumID: album.id, albumName: album.title) }
                    return { browser.albumLibraryState(for: album.id) != was }
                },
                // The service's answer (its note) comes in before the next try, so each try starts
                // settled; an even number of tries leaves the album as it was.
                finish: { probe in
                    _ = await probe.waitUntil { $0.browser?.trackMutationToast != nil }
                    probe.browser?.trackMutationToast = nil
                }
            ),
            Step(
                id: "page.sidebarClick",
                title: "Click a playlist in the sidebar",
                prepare: { probe in
                    guard await probe.showPage(.home), await probe.showSidebar(),
                        let row = probe.sidebarPlaylistRow()
                    else { return false }
                    row.list.scrollRowToVisible(row.index)
                    return true
                },
                start: { probe in
                    guard let browser = probe.browser, let row = probe.sidebarPlaylistRow() else { return nil }
                    let rect = row.list.rect(ofRow: row.index)
                    probe.click(at: row.list.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
                    return {
                        if case .playlist = browser.sidebarSelection { return true }
                        return false
                    }
                }
            ),
            Step(
                id: "playback.toggle.longList",
                title: "Space with the 1000-song playlist open",
                // The page #645 was slow on: every row of a long list redrew on play and pause.
                prepare: { await $0.showLongPlaylist() },
                start: { probe in
                    let wasPlaying = probe.isPlaying
                    probe.press(.space)
                    return { probe.isPlaying != wasPlaying }
                }
            ),
            Step(
                id: "list.scroll",
                title: "Scrolling a long playlist",
                prepare: { await $0.showLongPlaylist() },
                start: { probe in probe.scrollTrackList() }
            ),
            // The rest of a long list's interactions, as `LongListScrollCostTests` makes them
            // (#655, #683), so CI holds them too (#749). Its right-click is `menu.song`.
            Step(
                id: "list.flick",
                title: "A fast flick down a long playlist",
                prepare: { await $0.showLongPlaylist() },
                // As fast as the long-list test's flicks: 260 points in one frame.
                start: { probe in probe.scrollTrackList(pixels: 260) }
            ),
            Step(
                id: "list.firstClick",
                title: "First click in a long playlist (the sidebar has the keyboard)",
                // In the app the sidebar has the keyboard until a song is clicked, and that click
                // also hands it to the list (#689).
                prepare: { await $0.prepareListClick(keyboard: .sidebar) },
                start: { probe in probe.clickSong(row: probe.middleSongRow(), expecting: 1) }
            ),
            Step(
                id: "list.click",
                title: "Click a song in a long playlist",
                prepare: { await $0.prepareListClick(keyboard: .list) },
                start: { probe in probe.clickSong(row: probe.middleSongRow(), expecting: 1) }
            ),
            Step(
                id: "list.shiftClick",
                title: "Shift-click 30 songs down a long playlist",
                prepare: { probe in
                    probe.shiftClickRows = nil
                    guard await probe.prepareListClick(keyboard: .list),
                        let first = probe.visibleSongRows()?.lowerBound,
                        let table = probe.trackList(), first + 29 < table.numberOfRows - 1
                    else { return false }
                    let rows = first...(first + 29)
                    // Untimed: a plain click on the song the range starts from, once the cleared
                    // selection has reached the table (a click before that is undone by it).
                    try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
                    guard let clicked = probe.clickSong(row: rows.lowerBound, expecting: 1),
                        await probe.waitUntil({ _ in clicked() })
                    else { return false }
                    // Scrolled to as someone would, the song it started from off screen: SwiftUI
                    // once built every row a range added, on screen or not (#694).
                    probe.scrollTrackList(centering: rows.upperBound)
                    guard await probe.waitUntil({ $0.visibleSongRows()?.contains(rows.upperBound) == true }) else {
                        return false
                    }
                    probe.shiftClickRows = rows
                    return true
                },
                start: { probe in
                    guard let rows = probe.shiftClickRows else { return nil }
                    return probe.clickSong(row: rows.upperBound, modifiers: .shift, expecting: rows.count)
                }
            ),
            // After a shift-click upwards, as the long-list test presses them (#718).
            Step(
                id: "list.shiftDown",
                title: "Shift-↓ after a shift-click in a long playlist",
                prepare: { await $0.prepareUpwardRange() },
                // It shrinks the range from the top, as a plain table does (#718).
                start: { probe in
                    probe.pressInTrackList(.downArrow, [.shift], expecting: (probe.shiftClickRows?.count ?? 0) - 1)
                }
            ),
            Step(
                id: "list.down",
                title: "↓ after a shift-click in a long playlist",
                prepare: { await $0.prepareUpwardRange() },
                // It selects the song below the clicked one alone (#718).
                start: { probe in probe.pressInTrackList(.downArrow, expecting: 1) }
            ),
            Step(
                id: "list.clickAfterRange",
                title: "Click one song after a range in a long playlist",
                prepare: { await $0.prepareUpwardRange() },
                // Below the range: a posted click on a song already selected among others doesn't
                // select it alone.
                start: { probe in
                    guard let range = probe.shiftClickRows, let shown = probe.visibleSongRows() else { return nil }
                    return probe.clickSong(row: min(range.upperBound + 2, shown.upperBound - 1), expecting: 1)
                }
            ),
            Step(
                id: "list.selectAll",
                title: "⌘A in a long playlist",
                prepare: { await $0.prepareListClick(keyboard: .list) },
                start: { probe in
                    guard let table = probe.trackList() else { return nil }
                    probe.press(.a, [.command])
                    return { (probe.browser?.selectedDetailTrackIDs.count ?? 0) >= table.numberOfRows - 2 }
                },
                // `menu.song` right-clicks this playlist next: inside a whole-list selection its
                // menu would be the one for every song.
                done: { probe in
                    probe.browser?.selectedDetailTrackIDs = []
                    await probe.waitUntil { $0.browser?.selectedDetailTrackIDs.isEmpty != false }
                }
            ),
            // A pick in a playlist's sort menu lists the long playlist's songs by another column,
            // or in the playlist's own order again (#1052). A menu runs its own loop, in which the
            // probe doesn't run, so the try makes the pick the menu item makes.
            Step(
                id: "list.sort",
                title: "Sort a long playlist by another column",
                prepare: { await $0.showLongPlaylist() },
                start: { probe in probe.pickNextSort() },
                // The steps after it click songs in the playlist's own order.
                done: { probe in
                    guard let browser = probe.browser, let id = probe.longPlaylistID else { return }
                    browser.setTrackSort(.playlistOrder, forPlaylist: id)
                }
            ),
            // Selecting a song turns Pin and Add to Queue on in the menu bar, and SwiftUI changes
            // those items about 50 ms later. The first shortcut after that brought the menu bar up
            // to date itself: 53-75 ms for ⌥⌘P where it otherwise took 30-44 (#997). Each try clicks
            // a song first, untimed, and presses the key the usual quiet time after that click.
            Step(
                id: "menu.pinAfterClick",
                title: "⌥⌘P right after a click selected a song",
                prepare: { await $0.selectSongByClick() },
                start: { probe in
                    guard let id = probe.browser?.selectedTrackRows.first?.pinnedTrackItem()?.id,
                        !probe.pinnedStore.isPinned(id: id),
                        probe.pressMenuShortcut(titled: SpotiglassL10n.string("browser.pin"))
                    else { return nil }
                    return { probe.pinnedStore.isPinned(id: id) }
                },
                // Untimed: the pin goes again, so the next try's song starts unpinned.
                finish: { probe in
                    guard let id = probe.browser?.selectedTrackRows.first?.pinnedTrackItem()?.id else { return }
                    _ = await probe.waitUntil { $0.pinnedStore.isPinned(id: id) }
                    probe.pinnedStore.unpin(id: id)
                },
                done: { probe in
                    probe.browser?.selectedDetailTrackIDs = []
                    await probe.waitUntil { $0.browser?.selectedDetailTrackIDs.isEmpty != false }
                }
            ),
            // Add to Queue shows nothing until the player has the song, which is the player's time,
            // not the key's: a try ends when the command runs.
            Step(
                id: "menu.enqueueAfterClick",
                title: "⌥⌘E right after a click selected a song (until the command runs)",
                prepare: { await $0.selectSongByClick() },
                start: { probe in
                    let manager = probe.scene.commandPaletteManager
                    guard let enqueue = manager.enqueueTrackSelection,
                        probe.pressMenuShortcut(titled: SpotiglassL10n.string("browser.addToQueue"))
                    else { return nil }
                    var ran = false
                    manager.enqueueTrackSelection = {
                        ran = true
                        await enqueue()
                    }
                    probe.enqueueBeforeTry = enqueue
                    return { ran }
                },
                finish: { probe in
                    if let enqueue = probe.enqueueBeforeTry {
                        probe.scene.commandPaletteManager.enqueueTrackSelection = enqueue
                    }
                    probe.enqueueBeforeTry = nil
                },
                done: { probe in
                    probe.browser?.selectedDetailTrackIDs = []
                    await probe.waitUntil { $0.browser?.selectedDetailTrackIDs.isEmpty != false }
                }
            ),
            Step(
                id: "settings.open",
                title: "⌘, opens Settings",
                start: { probe in
                    probe.press(.comma, [.command])
                    // Settings is on screen. It takes key a turn of the run loop later (#676).
                    return { NSApp.windows.contains { Self.isSettingsWindow($0) && $0.isVisible } }
                },
                finish: { probe in
                    if let settings = NSApp.windows.first(where: { Self.isSettingsWindow($0) && $0.isVisible }) {
                        _ = await probe.waitUntil { _ in NSApp.keyWindow === settings }
                        settings.close()
                    }
                    probe.window?.makeKeyAndOrderFront(nil)
                    _ = await probe.waitUntil { NSApp.keyWindow === $0.window }
                }
            ),
        ] + pointerSteps + paletteResultSteps + settingsSteps + popOutSteps + dockSteps + lyricsHoldSteps
            + removalSteps + appleMusicSteps
    }

    /// A drop that moves a song in the long playlist (#543), and Delete on a song of it (#1121):
    /// both show at once, before the service answers. Each Delete takes one song out, so these run
    /// after every other step on that playlist. Only where the service can reorder or remove songs.
    private static var removalSteps: [Step] {
        [
            Step(
                id: "list.moveSong",
                title: "Drop a song one place up in a long playlist",
                prepare: { probe in
                    guard await probe.showLongPlaylist() else { return false }
                    return await probe.waitUntil { $0.browser?.holdsEdits(of: $0.longPlaylistID ?? "") == false }
                },
                start: { probe in
                    guard let shown = probe.visibleSongRows(), let table = probe.trackList(),
                        let list = TrackListTableFocus.owning(table)
                    else { return nil }
                    // The second song row on screen goes one row up.
                    let row = shown.lowerBound + 1
                    let place = row - list.rowsAboveTracks
                    // The list's drop once the table took it (#543): moving a row with the pointer
                    // runs only with the real mouse, which the probe leaves alone. The time is the
                    // list's and the page's, not the table's drag.
                    let rows = table.numberOfRows
                    let before = table.rowView(atRow: row, makeIfNecessary: false)
                    probe.inputSentAt = CACurrentMediaTime()
                    list.move(IndexSet([place]), to: place - 1)
                    // The moved song's row is one place up: the table moved it, or the page did.
                    return {
                        let above = table.rowView(atRow: row - 1, makeIfNecessary: false)
                        return before != nil && above === before && table.numberOfRows == rows
                    }
                },
                // Untimed: the service's answer, so the next drop isn't refused while it saves.
                finish: { probe in _ = await probe.waitUntil { $0.browser?.reorderingPlaylistID == nil } },
                available: { probe in probe.browser?.canReorderTracks(inPlaylist: probe.longPlaylistID) == true }
            ),
            Step(
                id: "list.removeSong",
                title: "Delete on a selected song in a long playlist",
                prepare: { await $0.selectSongByClick() },
                start: { probe in
                    guard let table = probe.trackList(), probe.window?.firstResponder === table else { return nil }
                    let rows = table.numberOfRows
                    let selected = table.selectedRowIndexes.first
                    let row = selected.flatMap { table.rowView(atRow: $0, makeIfNecessary: false) }
                    let below = selected.flatMap { table.rowView(atRow: $0 + 1, makeIfNecessary: false) }
                    let top = row?.frame.minY
                    probe.press(.delete)
                    // The list hides the song's row and moves the rows under it up in the key's
                    // frame, and the page takes the song out in the next (#1127).
                    return {
                        guard let table = probe.trackList() else { return false }
                        let closedUp = row?.isHidden == true && below?.frame.minY == top
                        return table.numberOfRows < rows || closedUp
                    }
                },
                // Untimed: the service's answer, so the next try's Delete isn't held back by it.
                finish: { probe in _ = await probe.waitUntil { $0.browser?.playlistsSavingRemoval.isEmpty ?? true } },
                available: { probe in probe.browser?.canRemoveRows(fromPlaylist: probe.longPlaylistID) == true }
            ),
        ]
    }

    /// Right-click menus, the player bar's sliders and links, the queue and the service switcher
    /// (#680).
    private static var pointerSteps: [Step] {
        [
            Step(
                id: "menu.song",
                title: "Right-click a song",
                prepare: { probe in
                    guard await probe.showLongPlaylist(), let list = probe.trackList() else { return false }
                    list.scrollRowToVisible(min(20, list.numberOfRows - 1))
                    return await probe.waitUntil { $0.visibleSongRow() != nil }
                },
                start: { probe in
                    guard let list = probe.trackList(), let row = probe.visibleSongRow() else { return nil }
                    return probe.rightClick(row: row, of: list)
                },
                finish: { await $0.closeMenu() }
            ),
            Step(
                id: "menu.playlist",
                title: "Right-click a playlist in the sidebar",
                prepare: { probe in
                    guard await probe.showPage(.home), await probe.showSidebar(),
                        let row = probe.sidebarPlaylistRow()
                    else { return false }
                    row.list.scrollRowToVisible(row.index)
                    return true
                },
                start: { probe in
                    guard let row = probe.sidebarPlaylistRow() else { return nil }
                    return probe.rightClick(row: row.index, of: row.list)
                },
                finish: { await $0.closeMenu() }
            ),
            Step(
                id: "menu.album",
                title: "Right-click an album on Home",
                prepare: { probe in
                    guard await probe.showPage(.home) else { return false }
                    // Home's first row holds the shelf; the list builds only the rows it shows.
                    probe.pageList()?.scrollRowToVisible(0)
                    return await probe.waitUntil(timeout: 10) { $0.homeAlbumCardPoint() != nil }
                },
                start: { probe in
                    guard let point = probe.homeAlbumCardPoint() else { return nil }
                    return probe.rightClick(at: point)
                },
                finish: { await $0.closeMenu() }
            ),
            Step(
                id: "player.scrub",
                title: "Click in the scrubber",
                // A pointer reaches the scrubber before it presses there. Pressed where the pointer
                // had never been, the scrubber's drag started on the press and was cancelled before
                // the release on CI's runner, so the first try never seeked (#936). The move goes
                // through the app's event queue, as a real one does, and untimed.
                prepare: { probe in
                    guard let point = probe.scrubPoint() else { return false }
                    probe.movePointer(to: point.inWindow)
                    return true
                },
                start: { probe in
                    guard let point = probe.scrubPoint() else { return nil }
                    probe.click(at: point.inWindow)
                    return {
                        guard let now = probe.playback.progressAnchor else { return false }
                        return abs(now.interpolatedPositionMs(at: Date()) - point.target) < point.duration / 10
                    }
                }
            ),
            Step(
                id: "player.volume",
                title: "Click in the volume slider",
                start: { probe in
                    guard let slider = probe.volumeSliderEnds() else { return nil }
                    // Near its right end turns it up; 90 points in from there (every width the
                    // slider has is 100-140 points) turns it down to under a third.
                    let up = probe.playback.playbackVolume < 0.6
                    probe.click(at: NSPoint(x: slider.right - (up ? 4 : 90), y: slider.y))
                    return { up ? probe.playback.playbackVolume > 0.85 : probe.playback.playbackVolume < 0.4 }
                }
            ),
            Step(
                id: "player.volumeKey",
                title: "⌘↑ or ⌘↓ turns the volume up or down",
                // Down from the upper half, up from the lower, so every try moves the slider (#1063).
                start: { probe in
                    let before = probe.playback.playbackVolume
                    let down = before >= 0.5
                    probe.press(down ? .downArrow : .upArrow, [.command])
                    return {
                        abs(probe.playback.playbackVolume - before) >= PlaybackVolumeStep.fraction / 2
                    }
                }
            ),
            Step(
                id: "page.artistFromSong",
                title: "Click the artist under the song in the player bar",
                prepare: { await $0.showPage(.home) },
                start: { probe in
                    guard let point = probe.playerBarArtistPoint() else { return nil }
                    probe.click(at: point)
                    return {
                        if case .artist = probe.browser?.currentNavigationTarget { return true }
                        return false
                    }
                }
            ),
            Step(
                id: "queue.playNow",
                title: "Play Now on a song in the queue",
                prepare: { probe in
                    guard await probe.showPage(.home) else { return false }
                    _ = await probe.waitUntil { !$0.playback.isStartingPlay }
                    if !StoredFlag.queuePanelVisible.isOn { probe.press(.q, [.command, .option]) }
                    // The rows' menus come with the rows, a moment after the queue opens.
                    return await probe.waitUntil(timeout: 5) { $0.queuePlayNow() != nil }
                },
                start: { probe in
                    guard let (menu, item) = probe.queuePlayNow() else { return nil }
                    let uri = probe.nowPlayingURI
                    probe.inputSentAt = CACurrentMediaTime()
                    menu.performActionForItem(at: item)
                    // The bar shows the song starting at once (#679), then the song itself.
                    return { probe.playback.isStartingPlay || probe.nowPlayingURI != uri }
                },
                finish: { probe in
                    _ = await probe.waitUntil(timeout: 8) { !$0.playback.isStartingPlay }
                    if StoredFlag.queuePanelVisible.isOn { probe.press(.q, [.command, .option]) }
                    _ = await probe.waitUntil { _ in !StoredFlag.queuePanelVisible.isOn }
                }
            ),
            Step(
                id: "switcher.open",
                title: "Click the service switcher",
                // The switcher sits at the top of the sidebar, which the queue's Play Now step can
                // leave folded away in a narrow window (#688).
                prepare: { await $0.showSidebar() },
                start: { probe in
                    guard let switcher = probe.serviceSwitcher() else { return nil }
                    probe.menuOpenedSinceInput = false
                    probe.click(
                        at: switcher.convert(NSPoint(x: switcher.bounds.midX, y: switcher.bounds.midY), to: nil))
                    return { probe.menuOpenedSinceInput }
                },
                finish: { await $0.closeMenu() }
            ),
        ]
    }

    /// Picking a palette result with Return and pinning it with ⌘↩ (#680).
    private static var paletteResultSteps: [Step] {
        [
            Step(
                id: "palette.pick",
                title: "Return opens the palette's highlighted result",
                prepare: { probe in
                    guard await probe.showPage(.home) else { return false }
                    return await probe.showLongPlaylistInPalette()
                },
                start: { probe in
                    guard let id = probe.longPlaylistID else { return nil }
                    probe.press(.return)
                    return { !probe.palette.isPresented && probe.browser?.sidebarSelection == .playlist(id) }
                }
            ),
            Step(
                id: "palette.pin",
                title: "⌘↩ pins the palette's highlighted result",
                prepare: { probe in
                    guard await probe.showLongPlaylistInPalette() else { return false }
                    return probe.palette.canPinSelectedItem
                },
                start: { probe in
                    let before = probe.pinnedStore.items.map(\.id)
                    probe.press(.return, [.command])
                    return { probe.pinnedStore.items.map(\.id) != before }
                },
                finish: { probe in
                    // Untimed: the pin goes again, so every try pins the same playlist.
                    guard let id = probe.longPlaylistID else { return }
                    let pinned: (PinnedItem) -> Bool = { PinnedItem.itemID(ofPinID: $0.id) == id }
                    _ = await probe.waitUntil { $0.pinnedStore.items.contains(where: pinned) }
                    for item in probe.pinnedStore.items where pinned(item) {
                        probe.pinnedStore.unpin(id: item.id)
                    }
                    probe.press(.escape)
                    _ = await probe.waitUntil { !$0.palette.isPresented }
                }
            ),
        ]
    }

    /// Changing the appearance and the language in Settings (#680), and a shortcut (#800).
    private static var settingsSteps: [Step] {
        [
            Step(
                id: "settings.colorScheme",
                title: "Click Light or Dark in Settings",
                prepare: { await $0.showAppearanceSettings() },
                start: { probe in
                    guard let window = probe.window, let control = probe.settingsSegments(colorScheme: true) else {
                        return nil
                    }
                    let wasDark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    let target = wasDark ? AppearanceColorScheme.light : .dark
                    guard let index = AppearanceColorScheme.allCases.firstIndex(of: target) else { return nil }
                    probe.click(segment: index, of: control)
                    // Shown once the main window has turned light or dark, not when the switch moved.
                    return { (window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) != wasDark }
                },
                finish: { $0.showMainWindowAgain() }
            ),
            Step(
                id: "settings.language",
                title: "Click another language in Settings",
                prepare: { await $0.showAppearanceSettings() },
                start: { probe in
                    guard let control = probe.settingsSegments(colorScheme: false) else { return nil }
                    // A word every page shows, in the app's language.
                    let before = SpotiglassL10n.string("browser.library")
                    let isEnglish =
                        SpotiglassL10n.locale.language.languageCode?.identifier == AppLanguage.english.rawValue
                    let target: AppLanguage = isEnglish ? .german : .english
                    guard let index = AppLanguage.allCases.firstIndex(of: target) else { return nil }
                    probe.click(segment: index, of: control)
                    return { SpotiglassL10n.string("browser.library") != before }
                },
                finish: { $0.showMainWindowAgain() }
            ),
            Step(
                id: "settings.shortcut",
                title: "Press a new shortcut in Settings' Keyboard page",
                // Untimed: the field is clicked and records, as when you click it to change it.
                prepare: { probe in
                    guard await probe.showSettings(.keyboard, isShown: { $0.shortcutField() != nil }),
                        let field = probe.shortcutField(), let settings = field.window
                    else { return false }
                    // Read once: a try that never got to put it back mustn't become the one kept.
                    if probe.shortcutStore == nil, let store = field.coordinator?.parent.keymapStore {
                        probe.shortcutStore = store
                        probe.shortcutBeforeStep = store.primaryShortcut(for: Self.shortcutStepCommandID)
                    }
                    if !field.isRecording {
                        probe.click(
                            at: field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil),
                            in: settings)
                    }
                    probe.inputSentAt = nil
                    return await probe.waitUntil { $0.shortcutField()?.isRecording == true }
                },
                // Shown once the field has stopped recording and shows the new keys as key caps.
                start: { probe in
                    guard let field = probe.shortcutField(), let expected = Self.shortcutStepShortcut?.displayChips
                    else { return nil }
                    let chord = Self.shortcutStepChord
                    probe.press(code: chord.code, chord.modifiers, arrow: false)
                    return { !field.isRecording && field.content == .keys(expected) }
                },
                finish: { probe in
                    // The field saves the chord right after the frame that shows it (#815): put
                    // the old one back only once it is saved, or the save would undo that.
                    await probe.waitUntil(timeout: 1) {
                        $0.shortcutStore?.primaryShortcut(for: Self.shortcutStepCommandID)
                            == Self.shortcutStepShortcut
                    }
                    probe.putShortcutBack()
                    probe.showMainWindowAgain()
                },
                done: { $0.putShortcutBack() }
            ),
        ]
    }

    /// The pop-out player (#977): its Play/Pause, and the two-finger swipe that grows or shrinks it
    /// a size. The swipe counts once the glass starts to move; every frame of its resize is timed
    /// too, so a resize that skips frames fails.
    private static var popOutSteps: [Step] {
        [
            Step(
                id: "popOut.toggle.click",
                title: "Click Play/Pause in the pop-out",
                // In front, as after the first click on it: that click also brings the window
                // forward, which is the window server's work, not the button's.
                prepare: { probe in
                    guard await probe.showPopOut(.medium), let popOut = probe.popOutWindow else { return false }
                    popOut.makeKeyAndOrderFront(nil)
                    return await probe.waitUntil { $0.popOutWindow?.isKeyWindow == true }
                },
                start: { probe in
                    guard let popOut = probe.popOutWindow,
                        let frame = accessibilityFrames(
                            under: popOut.contentView,
                            labelledAnyOf: [
                                SpotiglassL10n.string("playback.pause"), SpotiglassL10n.string("playback.play"),
                            ]
                        ).first
                    else { return nil }
                    let wasPlaying = probe.isPlaying
                    probe.click(at: popOut.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)), in: popOut)
                    return { probe.isPlaying != wasPlaying }
                },
                done: { await $0.closePopOut() }
            ),
            Step(
                id: "popOut.resize",
                title: "A two-finger swipe grows or shrinks the pop-out",
                // The glass's last resize has ended by the time the try starts (the settle wait
                // is longer than the animation).
                prepare: { await $0.showPopOut(nil) },
                // Shown once the size the glass is drawn at has changed: its animation starts in
                // that frame.
                start: { probe in
                    guard let popOut = probe.popOutWindow else { return nil }
                    let sizes = LyricsPopOutSizeStore.shared
                    let before = sizes.size
                    // Every step both ways (#993): from the lyrics down to slim, and back up.
                    let grows =
                        switch before {
                        case .slim: true
                        case .lyrics: false
                        case .medium: probe.popOutResizeGrows
                        }
                    probe.popOutResizeGrows = grows
                    guard probe.swipe(in: popOut, fingersDown: grows) else { return nil }
                    return { sizes.size != before }
                },
                done: { await $0.closePopOut() },
                // Settled once the window, whose height never changes (#993), still holds the whole
                // glass.
                followUp: { probe in
                    (
                        LyricsPopOutSize.resizeDuration,
                        {
                            guard let popOut = probe.popOutWindow, let visible = popOut.screen?.visibleFrame,
                                let bounds = popOut.contentView?.bounds
                            else { return false }
                            let glass = popOut.convertToScreen(
                                LyricsPopOutWindow.glassRect(for: LyricsPopOutSizeStore.shared.size, in: bounds))
                            return popOut.frame.height == LyricsPopOutWindow.roomSize.height && visible.contains(glass)
                        }
                    )
                }
            ),
            // Dragging the glass's right edge (#1131): the glass gets wider or narrower inside its
            // window with every move of the pointer, and the lyrics wrap to the new width.
            Step(
                id: "popOut.widen",
                title: "Drag the pop-out's right edge to make it wider or narrower",
                prepare: { await $0.showPopOut(.lyrics) },
                start: { probe in
                    guard let popOut = probe.popOutWindow else { return nil }
                    let sizes = LyricsPopOutSizeStore.shared
                    let before = sizes.width
                    probe.popOutWidenGrows.toggle()
                    guard probe.dragPopOutRightEdge(in: popOut, by: probe.popOutWidenGrows ? 160 : -160) else {
                        return nil
                    }
                    return { sizes.width != before }
                },
                done: { await $0.closePopOut() },
                followUp: { probe in
                    (Self.popOutEdgeDragSeconds + 0.15, { probe.popOutEdgeDrag == nil })
                }
            ),
        ]
    }

    /// The Dock menu's Play/Pause and Next (#1057). The Dock draws the menu and takes the click,
    /// out of the app's reach, so the clock starts where the app gets the click: before the menu is
    /// built (the Dock asks for it when it opens) and the chosen item runs.
    private static var dockSteps: [Step] {
        [
            Step(id: "dock.toggle", title: "Choose Play/Pause in the Dock menu") { probe in
                let wasPlaying = probe.isPlaying
                probe.inputSentAt = CACurrentMediaTime()
                guard probe.chooseInDockMenu(CommandPaletteCommandID.togglePlayback) else { return nil }
                return { probe.isPlaying != wasPlaying }
            },
            Step(
                id: "dock.next",
                title: "Choose Next Track in the Dock menu",
                prepare: { await $0.waitUntil { !$0.playback.isSkipCommandPending } },
                // Shown once the player bar names another song, as for ⇧⌘→.
                start: { probe in
                    let uri = probe.nowPlayingURI
                    probe.inputSentAt = CACurrentMediaTime()
                    guard probe.chooseInDockMenu(CommandPaletteCommandID.nextTrack) else { return nil }
                    return { probe.nowPlayingURI != uri }
                },
                finish: { await $0.endSkipWait() },
                // The lyrics hold steps come next: they hold the song on the bar.
                done: { await $0.endSkipPreview() }
            ),
        ]
    }

    /// Builds the Dock menu as the Dock asks for it and runs its item for `commandID`.
    private func chooseInDockMenu(_ commandID: String) -> Bool {
        guard let menu = NSApp.delegate?.applicationDockMenu?(NSApp),
            let index = menu.items.firstIndex(where: {
                ($0.representedObject as? DockPlaybackMenu.Command)?.id == commandID
            }),
            menu.items[index].isEnabled
        else {
            inputSentAt = nil
            return false
        }
        menu.performActionForItem(at: index)
        return true
    }

    /// Holding the lyrics to fix their timing (#640, #858), in the lyrics view, the full pop-out
    /// and the pop-out's one-line strip (#643): a line step while dragging, and letting go.
    ///
    /// The hold starts untimed before each try. A right press starts it 400 ms later on purpose,
    /// so a short right-click still opens the menu; the probe moves the pointer sideways past the
    /// drag slop instead, which starts it at once without moving the lyrics. What is timed is
    /// what comes after that delay: one drag of a line's height, from the right-drag event to the
    /// first frame that shows the next held line, and the release, to the first frame that shows
    /// the hold ended with its timing saved.
    private static var lyricsHoldSteps: [Step] {
        LyricsHoldPlace.allCases.flatMap { place in
            [
                Step(
                    id: "\(place.rawValue).holdLine",
                    title: "Drag a held line one line further (\(place.title))",
                    prepare: { await $0.startLyricsHold(place) },
                    start: { $0.dragLyricsHoldOneLine() },
                    finish: { $0.endLyricsHold() },
                    done: { await $0.closeLyrics(place) }
                ),
                Step(
                    id: "\(place.rawValue).holdRelease",
                    title: "Let go of the held lyrics (\(place.title))",
                    prepare: { probe in
                        // Untimed: a line further, so letting go saves a shift of its own.
                        guard await probe.startLyricsHold(place), let moved = probe.dragLyricsHoldOneLine() else {
                            return false
                        }
                        probe.inputSentAt = nil
                        return await probe.waitUntil { _ in moved() }
                    },
                    start: { $0.releaseLyricsHold() },
                    finish: { $0.endLyricsHold() },
                    done: { await $0.closeLyrics(place) }
                ),
            ]
        }
    }

    /// Switching services and Remove in the queue, on screenshot mode's Apple Music stand-in (#805).
    /// They run last: they leave Apple Music's player with a queue, and every step before them
    /// works on Spotify's.
    private static var appleMusicSteps: [Step] {
        [
            Step(
                id: "service.switch",
                title: "⌃1 / ⌃2 switches between Apple Music and Spotify",
                prepare: { probe in
                    guard probe.serviceStore.orderedServices.count == 2, let active = probe.serviceStore.active
                    else { return false }
                    // The first switch of a run builds Apple Music's space (190-240 ms); built once
                    // here, untimed, so the try the check drops is left for real noise. The cold
                    // switch is #939's too.
                    guard probe.scene.existingBrowserViewModel(for: .appleMusic) == nil else { return true }
                    for service in [MusicService.appleMusic, active] {
                        _ = probe.serviceStore.activate(service)
                        guard await probe.waitUntil(timeout: 5, { $0.showsLoadedSpace(of: service) }) else {
                            return false
                        }
                    }
                    return true
                },
                start: { probe in
                    // ⌃1 and ⌃2 follow the switcher's order; each try goes to the other service, so
                    // an even number of tries ends on Spotify, where it started.
                    let order = MusicService.switcherOrder
                    guard let active = probe.serviceStore.active,
                        let target = order.first(where: { $0 != active }),
                        let index = order.firstIndex(of: target)
                    else { return nil }
                    probe.press(index == 0 ? .one : .two, [.control])
                    // Shown once the other service is on screen with its sidebar's playlists.
                    return { probe.showsLoadedSpace(of: target) }
                }
            ),
            Step(
                id: "queue.remove",
                title: "Remove a song in the queue (Apple Music)",
                prepare: { probe in
                    guard await probe.showAppleMusicQueue() else { return false }
                    // The first time, the rows come with the queue's first read after the play.
                    return await probe.waitUntil(timeout: 10) { $0.queueRemove() != nil }
                },
                start: { probe in
                    guard let (list, menu, item) = probe.queueRemove() else { return nil }
                    let rows = list.numberOfRows
                    probe.inputSentAt = CACurrentMediaTime()
                    menu.performActionForItem(at: item)
                    // Shown once the song's row has left the panel.
                    return { (probe.queueList()?.numberOfRows ?? rows) < rows }
                },
                done: { probe in
                    if StoredFlag.queuePanelVisible.isOn { probe.press(.q, [.command, .option]) }
                    _ = await probe.waitUntil { _ in !StoredFlag.queuePanelVisible.isOn }
                    _ = probe.serviceStore.activate(.spotify)
                    _ = await probe.waitUntil(timeout: 5) { $0.showsLoadedSpace(of: .spotify) }
                }
            ),
        ]
    }

    /// Whether `service` is on screen with its library's playlists loaded.
    private func showsLoadedSpace(of service: MusicService) -> Bool {
        guard serviceStore.active == service, let browser = scene.existingBrowserViewModel(for: service),
            case .loaded = browser.playlistState
        else { return false }
        return true
    }

    /// Untimed: Apple Music on screen, playing the stand-in's radio playlist, and the queue open.
    private func showAppleMusicQueue() async -> Bool {
        if serviceStore.active != .appleMusic { _ = serviceStore.activate(.appleMusic) }
        guard await waitUntil(timeout: 5, { $0.showsLoadedSpace(of: .appleMusic) }) else { return false }
        let appleMusic = playbackHosts.appleMusic.playbackViewModel
        // The player connects, and takes plays, once its space is on screen; a play sent before
        // that is refused.
        _ = await waitUntil(timeout: 5) { _ in
            guard !appleMusic.refusesNewPlayback else { return false }
            if case .ready = appleMusic.connectionState { return true }
            return !appleMusic.hasNothingLoaded && appleMusic.deviceID != nil
        }
        // Played once: its 17 songs after the first are fewer than the 20 Up Next shows, so each
        // removal shows as a row less, and more than the tries take out.
        if appleMusic.hasNothingLoaded {
            let id = ScreenshotAppleMusic.radioPlaylistID
            await appleMusic.play(contextURI: "\(AppleMusicItemMapping.uriScheme):playlist:\(id)", playlistID: id)
            guard await waitUntil(timeout: 5, { _ in !appleMusic.hasNothingLoaded }) else { return false }
        }
        if !StoredFlag.queuePanelVisible.isOn { press(.q, [.command, .option]) }
        return await waitUntil { _ in StoredFlag.queuePanelVisible.isOn }
    }

    /// The menu of the first song under Up Next that offers Remove, and where Remove is in it.
    private func queueRemove() -> (list: NSTableView, menu: NSMenu, item: Int)? {
        guard let list = queueList() else { return nil }
        let remove = SpotiglassL10n.format("queue.remove.selection", Int64(1))
        for row in 0..<list.numberOfRows {
            if let menu = menu(forRow: row, of: list), let item = menu.items.firstIndex(where: { $0.title == remove }) {
                return (list, menu, item)
            }
        }
        return nil
    }

    /// The app holds further skips until the player confirms the last one. Screenshot mode's
    /// player never hears a skip sent through the Web API, so it never confirms one: the probe ends
    /// the wait the confirmation would end, or only the first try could skip.
    private func endSkipWait() async {
        _ = await waitUntil { !$0.playback.isSkipCommandPending }
        playback.clearPendingSkipCommand()
    }

    /// Untimed, after a skip step's last try: the bar goes back to the song the player plays. That
    /// player never takes a skip, so the bar showed the skipped-to song until the preview ran out
    /// 5 s later and the song changed under whatever step ran then. The lyrics hold steps after
    /// the Dock's Next held the previewed song's lyrics, and the hold ended with that song (#1093).
    private func endSkipPreview() async {
        playback.revertSkipPreview()
        _ = await waitUntil { $0.playback.skipPreview == nil }
    }

    /// The playlist `mock_spotify.py --long-playlist` adds, for scrolling.
    private static let longPlaylist = "Long Mix"

    private static func isSettingsWindow(_ window: NSWindow?) -> Bool {
        SettingsWindowController.isSettingsWindow(window)
    }

    // MARK: - Running

    private func run() async {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        installCommitObserver()
        installSleepObservers()
        observeMenus()
        let frame = 1000.0 / Double(max(NSScreen.main?.maximumFramesPerSecond ?? 60, 1))
        var measurements: [InteractionLatency.Measurement] = []
        var setupFailure: String?

        if await waitUntil(timeout: 90, { $0.isReady }) {
            // Keys reach the window and the menu bar only while the app is active. Launched from a
            // script it may start behind another app, and a polite activate() can be turned down.
            NSApp.activate(ignoringOtherApps: true)
            ensureWindowSize()
            window?.makeKeyAndOrderFront(nil)
            await waitUntil(timeout: 5) { _ in NSApp.isActive }
            // The launch script places the window and the library finishes loading its artwork.
            try? await Task.sleep(for: .seconds(6))  // try?: only cancelled when the app quits
            let only = Set(
                (ProcessInfo.processInfo.environment[Self.onlyEnvironmentKey] ?? "")
                    .split(separator: ",").map { String($0) }
            )
            for step in Self.steps where (only.isEmpty || only.contains(step.id)) && step.available(self) {
                reportProgress(step.id)
                measurements += await measure(step, frameMilliseconds: frame)
            }
        } else {
            setupFailure =
                "the library or the player never became ready (window: \(window != nil), "
                + "playlists: \(browser.map { "\($0.playlistState)" } ?? "none"), player: \(playback.connectionState))"
        }

        let report = InteractionLatency.Report(
            appVersion: version,
            configuration: configuration,
            frameMilliseconds: frame,
            measurements: measurements,
            setupFailure: setupFailure
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: reportURL, options: .atomic)
        } catch {
            SpotiglassLog.error(
                .persistence, "Latency probe could not write its report: \(SpotiglassLog.describe(error))")
        }
        for line in report.summaryLines() { SpotiglassLog.info(.persistence, "latency: \(line)") }
        NSApp.terminate(nil)
    }

    /// The window as `scripts/screenshots.sh` places it, 1320 by 860 points. The script sizes it
    /// through System Events, which can be refused (a run over ssh); a smaller window lays the
    /// player bar out differently (the volume turns into a button), so the probe makes sure.
    private func ensureWindowSize() {
        guard let window else { return }
        let wanted = NSSize(width: 1320, height: 860)
        guard window.frame.width < wanted.width || window.frame.height < wanted.height else { return }
        var frame = window.frame
        frame.size = NSSize(width: max(frame.width, wanted.width), height: max(frame.height, wanted.height))
        if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            frame.origin = NSPoint(x: visible.minX + 120, y: visible.maxY - 80 - frame.height)
        }
        window.setFrame(frame, display: true)
    }

    /// Writes the step about to run next to the report. `scripts/latency-test.sh` waits for the
    /// report as long as the steps keep coming, so a run with more steps can take longer without
    /// ending in "no report" instead of the step that got stuck (#680).
    private func reportProgress(_ stepID: String) {
        let url = reportURL.appendingPathExtension("progress")
        try? Data(stepID.utf8).write(to: url, options: .atomic)  // try?: only the script's wait reads it
    }

    /// What the app shows now, for a try that went wrong.
    private var stateDescription: String {
        let key =
            NSApp.keyWindow.map { $0 === window ? "main" : ($0.identifier?.rawValue ?? "\(type(of: $0))") } ?? "none"
        let page = browser?.sidebarSelection.map { "\($0)" } ?? "none"
        let size = window.map { "\(Int($0.frame.width))×\(Int($0.frame.height))" } ?? "none"
        let sidebar = browser.map { $0.isSidebarShown ? "shown" : "hidden" } ?? "none"
        return "key window \(key), window \(size), page \(page), sidebar \(sidebar), "
            + "queue \(StoredFlag.queuePanelVisible.isOn ? "open" : "closed"), "
            + "palette \(palette.isPresented ? "open" : "closed"), "
            + "player \(isPlaying ? "playing" : "not playing"), song \(nowPlayingURI ?? "none"), "
            + "skip pending \(playback.isSkipCommandPending), skip preview \(playback.skipPreview != nil), "
            + "app active \(NSApp.isActive), focus \(Self.focusDescription(NSApp.keyWindow)), "
            + "menu items off: \(Self.disabledMenuShortcuts()), "
            + "songs selected \(browser?.selectedDetailTrackIDs.count ?? 0), "
            + "songs on screen a click reaches \(visibleSongRows().map { "\($0.count)" } ?? "none")"
    }

    private var isReady: Bool {
        guard window != nil, let browser else { return false }
        guard case .loaded = browser.playlistState else { return false }
        return isPlaying
    }

    private func measure(_ step: Step, frameMilliseconds: Double) async -> [InteractionLatency.Measurement] {
        if step.followUp != nil, let window { refreshClock.start(on: window) }
        defer { refreshClock.stop() }
        var times: [Double] = []
        var problems: [String] = []
        var frameTimes: [Double] = []
        var frameProblems: [String] = []
        let wanted = step.once ? 1 : Self.tries
        var redone = 0
        var setupProblem: String?
        // A try the app had no key window for proves nothing about the app: the input went to
        // another app's window. It is done again, up to as many times as there are tries (at least three) (#1195).
        while times.count + problems.count < wanted {
            guard redone < max(wanted, 3) else {
                setupProblem =
                    "the app had no key window in \(redone) tries: another app kept the keyboard "
                    + "(\(stateDescription))"
                break
            }
            try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
            await resetBetweenSteps(keepPalette: step.id == "palette.type" || step.id == "palette.close")
            guard NSApp.keyWindow != nil else {
                redone += 1
                continue
            }
            guard await step.prepare(self) else {
                if NSApp.keyWindow == nil {
                    redone += 1
                } else {
                    problems.append("couldn't get ready (\(stateDescription))")
                }
                continue
            }
            try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
            inputSentAt = nil
            menuOpenedAt = nil
            guard let shown = step.start(self), let started = inputSentAt else {
                problems.append("nothing to press (\(stateDescription))")
                continue
            }
            let followUp = step.followUp?(self)
            if let committed = await nextFrame(where: shown, recordingFramesFor: followUp?.seconds) {
                // A menu reaches the screen in its own loop, so its try ends where it opened.
                let end = menuOpenedAt.map { min($0, committed) } ?? committed
                times.append((end - started) * 1000 + frameMilliseconds)
                if let followUp {
                    // The frames that start while the animation runs, up to the first one after it,
                    // however long the last of them stalls.
                    // try?: only cancelled when the app quits
                    try? await Task.sleep(for: .seconds(followUp.seconds))
                    await waitUntil { $0.followingFramesEnded }
                    let frames = followingFrames?.all ?? []
                    followingFrames = nil
                    if followUp.settled(), let slowest = frames.max() {
                        frameTimes.append(slowest)
                    } else {
                        frameProblems.append("not settled after its animation (\(stateDescription))")
                    }
                }
            } else if NSApp.keyWindow == nil {
                redone += 1
            } else {
                problems.append("not shown after \(Int(Self.timeoutSeconds)) s (\(stateDescription))")
            }
            await step.finish(self)
        }
        await step.done(self)
        // Says in the report where the table made the selection a plain click would have made.
        // Shift-clicks and the arrow keys after them are the list's own there too (#840).
        let selectedByTheTable =
            clicksReachTheList == false
            && ["list.firstClick", "list.click", "list.clickAfterRange"].contains(step.id)
        let first = InteractionLatency.Measurement(
            id: step.id,
            title: step.title
                + (selectedByTheTable ? " (the table made the selection: plain clicks don't select here)" : ""),
            milliseconds: times,
            timedOut: problems.count,
            problems: problems,
            setupProblem: setupProblem,
            triesRedone: redone
        )
        guard step.followUp != nil else { return [first] }
        return [
            first,
            InteractionLatency.Measurement(
                id: step.id + ".frames",
                title: step.title + " (the slowest frame of the animation that follows)",
                milliseconds: frameTimes,
                timedOut: frameProblems.count,
                problems: frameProblems,
                budgetMilliseconds: frameMilliseconds,
                // Its animation never ran either: the same setup failure, not an empty slow line.
                setupProblem: setupProblem
            ),
        ]
    }

    /// Waits, without timing, until `condition` holds; `false` when it didn't within `timeout`.
    @discardableResult
    private func waitUntil(
        timeout: Double = 3,
        _ condition: @escaping (InteractionLatencyProbe) -> Bool
    ) async -> Bool {
        let deadline = CACurrentMediaTime() + timeout
        while CACurrentMediaTime() < deadline {
            if condition(self) { return true }
            try? await Task.sleep(for: .milliseconds(20))  // try?: only cancelled when the app quits
        }
        return condition(self)
    }

    /// Puts the app back where every step starts: main window in front, no Settings, palette
    /// closed (unless the step works in it).
    private func resetBetweenSteps(keepPalette: Bool) async {
        for other in NSApp.windows where Self.isSettingsWindow(other) && other.isVisible { other.close() }
        // Another app (a test run's window on a shared Mac) can take the keyboard between tries;
        // keys would go nowhere then. macOS turns a polite activate() down while another app is in
        // front, and every try then ran with no key window (#1195).
        if !NSApp.isActive || NSApp.keyWindow == nil {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            await waitUntil(timeout: 1) { _ in NSApp.isActive && NSApp.keyWindow != nil }
        }
        if NSApp.keyWindow !== window, !(keepPalette && palette.isPresented) {
            window?.makeKeyAndOrderFront(nil)
        }
        if !keepPalette, palette.isPresented {
            press(.escape)
            await waitUntil { !$0.palette.isPresented }
        }
    }

    /// Brings the sidebar back with ⌘S, untimed, when it is hidden. In a window too narrow for the
    /// sidebar and the queue side by side, opening the queue folds the sidebar away and closing it
    /// leaves it folded, which is how the queue step left it on CI's smaller screen (#688).
    private func showSidebar() async -> Bool {
        guard let browser else { return false }
        if !browser.isSidebarShown { press(.s, [.command]) }
        return await waitUntil { $0.browser?.isSidebarShown == true && $0.sidebarPlaylistRow() != nil }
    }

    /// Seek Forward's key, which `menu.firstShortcut` and `playback.seek` press. No keymap entry and
    /// no `MenuOnlyShortcuts` item takes it, so the menu bar's own key lookup finds the item (#962).
    static let seekForward: (key: Key, modifiers: NSEvent.ModifierFlags) = (.rightArrow, .command)

    /// Presses Seek Forward's key. The player re-anchors the position on every update it gets, so a
    /// new anchor alone says nothing: shown once the position is well ahead of where playing on
    /// would be.
    private func seekAhead() -> (() -> Bool)? {
        guard let before = playback.progressAnchor else { return nil }
        press(Self.seekForward.key, Self.seekForward.modifiers)
        return { [self] in
            guard let now = playback.progressAnchor else { return false }
            let date = Date()
            return now.interpolatedPositionMs(at: date) - before.interpolatedPositionMs(at: date)
                >= PlaybackSeekStep.milliseconds * 3 / 5
        }
    }

    private func showPage(_ selection: SidebarSelection) async -> Bool {
        guard let browser else { return false }
        if browser.sidebarSelection != selection {
            browser.sidebarSelection = selection
        }
        return await waitUntil { $0.browser?.sidebarSelection == selection }
    }

    // MARK: - Frames

    private struct PendingFrame {
        let id: Int
        let shown: () -> Bool
        /// For how long the frames after this one are timed too (``Step/followUp``).
        let recordsFramesFor: Double?
        let resume: (CFTimeInterval?) -> Void
    }

    /// How long the main thread has slept, waiting for input or the display, since the probe
    /// started; and since when it sleeps now.
    private var sleptSeconds: CFTimeInterval = 0
    private var asleepSince: CFTimeInterval?
    /// When the main thread last woke up.
    private var wokeAt: CFTimeInterval = 0

    /// Adds up the main thread's sleep, so a frame's own work can be told from its wait (#752).
    /// The run loop sleeps after every `beforeWaiting` observer has run, the work right after a
    /// commit (``AfterThisFrame``) included.
    private func installSleepObservers() {
        let falling = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 10_000_000
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.asleepSince = CACurrentMediaTime() }
        }
        let waking = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.afterWaiting.rawValue, true, -10_000_000
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let since = self.asleepSince else { return }
                self.wokeAt = CACurrentMediaTime()
                self.sleptSeconds += self.wokeAt - since
                self.asleepSince = nil
            }
        }
        // The run loop keeps them for the rest of the app's life, which ends with the probe.
        CFRunLoopAddObserver(CFRunLoopGetMain(), falling, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), waking, .commonModes)
    }

    /// Core Animation commits the frame in an observer at order 2000000 before the run loop
    /// sleeps; this one runs right after it.
    private func installCommitObserver() {
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue,
            true,
            2_000_001
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.frameCommitted() }
        }
        // The run loop keeps it for the rest of the app's life, which ends with the probe.
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// The work of each display refresh since the current try's first frame, while it is timed.
    private var followingFrames: InteractionLatency.RefreshFrames?
    /// Where the display's refreshes fall, while a step with an animation is timed.
    private let refreshClock = RefreshClock()
    /// Until when frames go into ``followingFrames``: the end of the animation.
    private var followingFramesEnd: CFTimeInterval = 0
    /// Whether a frame started after the animation: the last one in it has ended.
    private var followingFramesEnded = false
    private var lastCommitAt: CFTimeInterval = 0
    private var sleptAtLastCommit: CFTimeInterval = 0

    private func frameCommitted() {
        let now = CACurrentMediaTime()
        // From the last commit to this one, without the time the main thread slept in between
        // (waiting for input or the display): the work of this run loop pass, which counts towards
        // the display refresh it started in (#937).
        // Every pass that started during the animation, so one that stalls across its end counts.
        if followingFrames != nil, !followingFramesEnded {
            let startedAt = max(lastCommitAt, wokeAt)
            if startedAt < followingFramesEnd {
                followingFrames?.add(
                    passStartedAt: startedAt,
                    seconds: now - lastCommitAt - (sleptSeconds - sleptAtLastCommit)
                )
            } else {
                followingFramesEnded = true
            }
        }
        lastCommitAt = now
        sleptAtLastCommit = sleptSeconds
        guard let pending, pending.shown() else { return }
        self.pending = nil
        if let seconds = pending.recordsFramesFor {
            let screenRefresh = 1.0 / Double(max(window?.screen?.maximumFramesPerSecond ?? 60, 1))
            followingFrames = InteractionLatency.RefreshFrames(
                deadline: refreshClock.deadline ?? now,
                period: refreshClock.period ?? screenRefresh
            )
            followingFramesEnded = false
            followingFramesEnd = now + seconds
        }
        pending.resume(now)
    }

    /// The time of the first commit after which `shown` holds, or `nil` after the timeout.
    private func nextFrame(
        where shown: @escaping () -> Bool,
        recordingFramesFor seconds: Double? = nil
    ) async -> CFTimeInterval? {
        await withCheckedContinuation { continuation in
            var finished = false
            let resume: (CFTimeInterval?) -> Void = { value in
                guard !finished else { return }
                finished = true
                continuation.resume(returning: value)
            }
            nextPendingID += 1
            let id = nextPendingID
            pending = PendingFrame(
                id: id, shown: shown, recordsFramesFor: seconds, resume: resume)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeoutSeconds) { [weak self] in
                MainActor.assumeIsolated {
                    // A try that showed in time leaves this timer running: it may only end its own
                    // try, never a later one that is waiting by then.
                    if self?.pending?.id == id { self?.pending = nil }
                    resume(nil)
                }
            }
        }
    }

    // MARK: - Input

    enum Key {
        case space, escape, delete, `return`, rightArrow, leftArrow, upArrow, downArrow, comma, a, b, k, m, s, q, l, f,
            r, one, two

        var code: UInt16 {
            switch self {
            case .space: 49
            case .escape: 53
            case .delete: 51
            case .return: 36
            case .rightArrow: 124
            case .leftArrow: 123
            case .upArrow: 126
            case .downArrow: 125
            case .comma: 43
            case .a: 0
            case .b: 11
            case .k: 40
            case .m: 46
            case .s: 1
            case .q: 12
            case .l: 37
            case .f: 3
            case .r: 15
            case .one: 18
            case .two: 19
            }
        }

        var characters: String {
            switch self {
            case .space: " "
            case .escape: "\u{1B}"
            case .delete: "\u{7F}"
            case .return: "\r"
            case .rightArrow: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
            case .leftArrow: String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
            case .upArrow: String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
            case .downArrow: String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
            case .comma: ","
            case .a: "a"
            case .b: "b"
            case .k: "k"
            case .m: "m"
            case .s: "s"
            case .q: "q"
            case .l: "l"
            case .f: "f"
            case .r: "r"
            case .one: "1"
            case .two: "2"
            }
        }

        var isArrow: Bool { self == .rightArrow || self == .leftArrow || self == .upArrow || self == .downArrow }
    }

    private func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) {
        press(code: Self.keyCode(for: key), modifiers, arrow: key.isArrow)
    }

    /// Presses the shortcut the menu bar shows for the item titled `title`. macOS moves a
    /// shortcut whose character the keyboard layout can't type to another key: on a Swiss German
    /// layout Back's ⌘[ is ⌘ö, so pressing the key code of `[` (`ü` there) did nothing (#677).
    private func pressMenuShortcut(titled title: String) -> Bool {
        func find(in menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == title, !item.keyEquivalent.isEmpty { return item }
                if let found = item.submenu.flatMap(find) { return found }
            }
            return nil
        }
        guard let item = NSApp.mainMenu.flatMap(find), let code = Self.keyCode(typing: item.keyEquivalent) else {
            return false
        }
        press(code: code, item.keyEquivalentModifierMask, arrow: false)
        return true
    }

    private func press(code: UInt16, _ modifiers: NSEvent.ModifierFlags, arrow: Bool) {
        guard NSApp.keyWindow ?? window != nil else { return }
        inputSentAt = inputSentAt ?? CACurrentMediaTime()
        for keyDown in [true, false] {
            guard let event = Self.keyEvent(code: code, modifiers, arrow: arrow, keyDown: keyDown) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// A key event as the keyboard makes it: built from a Core Graphics event, which SwiftUI's menu
    /// bar items need to answer their shortcut. One made with `NSEvent.keyEvent` reaches the key
    /// monitors and the views, but the menu bar finds its item switched off and swallows it, so
    /// ⌥⌘S, ⌥⌘R, ⌘→ and ⌘[ never did anything (#677). Its characters come from the keyboard
    /// layout, as a real press's do; setting them by hand makes the menu bar ignore it too.
    static func keyEvent(code: UInt16, _ modifiers: NSEvent.ModifierFlags, arrow: Bool, keyDown: Bool) -> NSEvent? {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: keyDown) else { return nil }
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if arrow { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        event.flags = flags
        return NSEvent(cgEvent: event)
    }

    /// The key that types `key`'s character on this Mac's layout (`m` is not on the same key
    /// everywhere), or its US key code for the keys every layout has in one place.
    static func keyCode(for key: Key) -> UInt16 {
        switch key {
        case .space, .escape, .delete, .return, .rightArrow, .leftArrow, .upArrow, .downArrow: key.code
        default: keyCode(typing: key.characters) ?? key.code
        }
    }

    /// The key code that types `character` without modifiers on this Mac's keyboard layout.
    static func keyCode(typing character: String) -> UInt16? {
        let wanted = character.lowercased()
        return (0..<UInt16(128)).first { code in
            // Shift, ⌘ and the other modifier keys make a flags-changed event, which has no characters.
            guard let event = keyEvent(code: code, [], arrow: false, keyDown: true), event.type == .keyDown else {
                return false
            }
            return event.charactersIgnoringModifiers == wanted
        }
    }

    /// Clicks the middle of the player bar's control whose accessibility label is one of `label`.
    /// `false` when there is none. Only the player bar is searched: a Home card or a song row can
    /// carry the same label (Play, Pause) (#680).
    private func click(label: [String]) -> Bool {
        guard let window, let frame = Self.playerBarFrame(in: window, labelledAnyOf: Set(label)) else { return false }
        click(at: window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)))
        return true
    }

    /// The screen frame of the player bar's control labelled one of `labels`.
    static func playerBarFrame(in window: NSWindow, labelledAnyOf labels: Set<String>) -> NSRect? {
        guard let bar = window.contentView.flatMap(playerBar(in:)) else { return nil }
        return accessibilityFrames(under: bar, labelledAnyOf: labels).first
    }

    private var playerBar: NSView? { window?.contentView.flatMap(Self.playerBar(in:)) }

    /// The player bar: the part of the window, under every page, that holds the scrubber.
    static func playerBar(in content: NSView) -> NSView? {
        guard var view = views(in: content, where: { $0 is ScrubberTrackCanvasView }).first else { return nil }
        while let parent = view.superview, parent !== content { view = parent }
        return view
    }

    /// The scrubber's track, which a click seeks along.
    private var scrubber: NSView? {
        views(in: playerBar) { $0 is ScrubberTrackCanvasView }.first
    }

    /// Where the volume slider ends on the right, and the line it runs along, in window
    /// coordinates. SwiftUI draws the slider itself, with no view of its own to look up, so it's
    /// found by place: it closes the bar's row on the right, at the bar's inner edge, level with
    /// the song's artwork button on the left (#680).
    private func volumeSliderEnds() -> (right: CGFloat, y: CGFloat)? {
        guard playback.supportsPlayerVolume, let bar = playerBar,
            let artwork = views(in: bar, where: { $0 is NSButton }).min(by: {
                $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX
            })
        else { return nil }
        let frame = bar.convert(bar.bounds, to: nil)
        let artworkFrame = artwork.convert(artwork.bounds, to: nil)
        // The bar sits inside a margin, and its row inside a padding (#976).
        let inset = SpotiglassDesign.spacingM + SpotiglassDesign.spacingS
        return (frame.maxX - inset, artworkFrame.midY)
    }

    /// Where the first artist under the song in the player bar is: the bar's only scroll view
    /// holds the artist line (it scrolls when the names don't fit). In window coordinates.
    private func playerBarArtistPoint() -> NSPoint? {
        guard let line = views(in: playerBar, where: { $0 is NSScrollView }).first as? NSScrollView,
            let names = line.documentView, names.bounds.width > 0
        else { return nil }
        // A few points into the first name.
        let point = NSPoint(x: names.bounds.minX + min(6, names.bounds.width / 2), y: names.bounds.midY)
        return names.convert(point, to: nil)
    }

    /// The service switcher at the top of the sidebar.
    private func serviceSwitcher() -> NSView? {
        views(in: window?.contentView) { $0.identifier == MusicServiceSwitcher.anchorIdentifier }.first
    }

    /// The queue panel's list: the list along the right side of the window.
    private func queueList() -> NSTableView? {
        guard let window, StoredFlag.queuePanelVisible.isOn else { return nil }
        return views(in: window.contentView) { view in
            guard let list = view as? NSTableView, list.window != nil else { return false }
            return list.convert(list.bounds, to: nil).minX > window.contentLayoutRect.width * 0.55
        }.first as? NSTableView
    }

    /// The first album card on Home, in window coordinates. Home's first shelf, Recently played,
    /// is the only one that scrolls sideways, and lists albums; each card there is a focusable
    /// view of a card's size (#680).
    private func homeAlbumCardPoint() -> NSPoint? {
        guard case .loaded(let cards) = browser?.homeRecentlyPlayed,
            case .album = cards.first?.destination,
            let shelf = views(
                in: window?.contentView,
                where: { view in
                    guard let scroll = view as? NSScrollView, let document = scroll.documentView else { return false }
                    return document.frame.width > scroll.frame.width * 1.5 && scroll.frame.height > 120
                }
            ).first as? NSScrollView
        else { return nil }
        let visible = shelf.convert(shelf.bounds, to: nil)
        let card = views(in: shelf.documentView) { view in
            view.frame.height > 120 && view.frame.width > 80 && view.frame.width < 400
                && visible.contains(view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
        }.first
        return card.map { $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) }
    }

    private func views(in root: NSView?, where matches: (NSView) -> Bool) -> [NSView] {
        Self.views(in: root, where: matches)
    }

    /// Every view under `root`, breadth first, that `matches`.
    private static func views(in root: NSView?, where matches: (NSView) -> Bool) -> [NSView] {
        var queue: [NSView] = root.map { [$0] } ?? []
        var found: [NSView] = []
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if !view.isHiddenOrHasHiddenAncestor, matches(view) { found.append(view) }
            queue.append(contentsOf: view.subviews)
        }
        return found
    }

    /// The sidebar's list and the row of its second-to-last playlist. The sidebar's rows aren't in
    /// the in-app accessibility tree, so the row is found by place: playlists are its last rows,
    /// and the last one is the long playlist the scroll step opens. `nil` while the sidebar is
    /// hidden: the list at the window's left edge is then the page's, and a click there picks a
    /// song instead of opening a playlist (#688).
    private func sidebarPlaylistRow() -> (list: NSTableView, index: Int)? {
        guard browser?.isSidebarShown == true, let window else { return nil }
        let windowWidth = window.contentLayoutRect.width
        var queue: [NSView] = window.contentView.map { [$0] } ?? []
        while !queue.isEmpty {
            let view = queue.removeFirst()
            // The list at the window's left edge, narrower than half the window. The page's list
            // starts where the sidebar ends, which a check for the window's left third also took
            // in a wide window (#680).
            if let list = view as? NSTableView, list.numberOfRows >= 3, !list.isHiddenOrHasHiddenAncestor,
                case let frame = list.convert(list.bounds, to: nil),
                frame.minX < 20, frame.width < windowWidth * 0.5
            {
                return (list, list.numberOfRows - 2)
            }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    /// Where a scrubber try clicks: a quarter or three quarters into the song, whichever is further
    /// from where the song is, in window coordinates, and the position that is.
    private func scrubPoint() -> (inWindow: NSPoint, target: Int, duration: Int)? {
        guard let track = scrubber,
            let duration = playback.currentNowPlaying?.durationMilliseconds, duration > 0,
            let anchor = playback.progressAnchor
        else { return nil }
        let fraction = Double(anchor.interpolatedPositionMs(at: Date())) / Double(duration) < 0.5 ? 0.75 : 0.25
        let point = NSPoint(x: track.bounds.minX + track.bounds.width * fraction, y: track.bounds.midY)
        return (track.convert(point, to: nil), Int(fraction * Double(duration)), duration)
    }

    /// The pointer moves to `point` in the main window's coordinates, as a real pointer does before
    /// it clicks there: posted to the app's event queue, handed out by its own loop (#936).
    private func movePointer(to point: NSPoint) {
        guard let window,
            let event = NSEvent.mouseEvent(
                with: .mouseMoved,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 0,
                pressure: 0
            )
        else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// A click at `point` in `window`'s coordinates (the main window's when `nil`). `count` 2 is
    /// the second click of a double-click. `handedOutAtOnce`: each event is taken off the app's
    /// event queue and handed out before this returns, as the app's own event loop would.
    private func click(
        at point: NSPoint, in window: NSWindow? = nil, count: Int = 1, right: Bool = false,
        modifiers: NSEvent.ModifierFlags = [], handedOutAtOnce: Bool = false
    ) {
        guard let window = window ?? self.window else { return }
        inputSentAt = inputSentAt ?? CACurrentMediaTime()
        let types: [NSEvent.EventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        for type in types {
            guard
                let event = NSEvent.mouseEvent(
                    with: type,
                    location: point,
                    modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: count,
                    pressure: type == types[0] ? 1 : 0
                )
            else { return }
            NSApp.postEvent(event, atStart: false)
            while handedOutAtOnce,
                let next = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true)
            {
                NSApp.sendEvent(next)
            }
        }
    }

    // MARK: - Menus

    /// A right-click at `point` in the main window; the check turns true once a menu is open.
    ///
    /// The press goes to a card's own menu first, as a real one does (#1055), and otherwise
    /// straight to the list under the point (every page, the sidebar and Home are lists), which
    /// asks the clicked row for its menu and opens it, as for a real right-click. Posted to the
    /// window, it reaches the row, but SwiftUI's rows open their menu only for the real mouse
    /// button (a Control-click opens an empty one), so a posted press opened nothing on a song
    /// (#680).
    private func rightClick(at point: NSPoint) -> (() -> Bool)? {
        guard let window,
            let list = Self.ancestor(of: window.contentView?.superview?.hitTest(point), as: NSTableView.self),
            let event = NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        else { return nil }
        menuOpenedSinceInput = false
        inputSentAt = CACurrentMediaTime()
        // After the probe starts waiting: the menu runs its own loop until it closes. A turn of
        // the run loop, not a main-queue block, which would hold the main queue that long.
        // A card inside a list opens its own menu before the list sees the click, as a real
        // right-click does (#1055).
        RunLoop.main.perform(inModes: [.default]) {
            if CollectionMenuAnchorView.handle(event) != nil { list.rightMouseDown(with: event) }
        }
        return { [unowned self] in self.menuOpenedSinceInput }
    }

    /// The menu of the first song under Up Next (the list's headings are rows too) and where Play
    /// Now is in it: the menu a right-click on the song opens.
    private func queuePlayNow() -> (menu: NSMenu, item: Int)? {
        guard let list = queueList(), list.numberOfRows > 2 else { return nil }
        let playNow = SpotiglassL10n.string("queue.playNow")
        for row in 2..<list.numberOfRows {
            if let menu = menu(forRow: row, of: list), let item = menu.items.firstIndex(where: { $0.title == playNow })
            {
                return (menu, item)
            }
        }
        return nil
    }

    /// The menu a right-click on `row` opens, without opening it.
    private func menu(forRow row: Int, of list: NSTableView) -> NSMenu? {
        guard let window else { return nil }
        let rect = list.rect(ofRow: row)
        let point = list.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        guard
            let event = NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        else { return nil }
        return list.menu(for: event)
    }

    private static func ancestor<T: NSView>(of view: NSView?, as _: T.Type) -> T? {
        var current = view
        while let candidate = current {
            if let match = candidate as? T { return match }
            current = candidate.superview
        }
        return nil
    }

    private func rightClick(row: Int, of list: NSTableView) -> (() -> Bool)? {
        let rect = list.rect(ofRow: row)
        return rightClick(at: list.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
    }

    /// Context menus and pop-up menus tell AppKit's notification center when they open and close.
    private func observeMenus() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated {
                guard let self, !MenuBarWarmUp.isInMenuBar(menu) else { return }
                self.openMenu = menu
                self.menuOpenedSinceInput = true
                self.menuOpenedAt = self.menuOpenedAt ?? CACurrentMediaTime()
                // Closed from inside the menu's own loop, where nothing else of the probe runs;
                // the try is timed to here.
                let modes = Set(
                    [.common, .eventTracking, .modalPanel, .default, RunLoop.current.currentMode].compactMap { $0 })
                RunLoop.current.perform(inModes: Array(modes)) { menu.cancelTrackingWithoutAnimation() }
            }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated {
                guard let self, self.openMenu === menu else { return }
                self.openMenu = nil
            }
        }
    }

    /// Untimed: closes the menu a try opened. A menu that showed has closed itself already (see
    /// `observeMenus`); only after a try whose menu never showed is there one to wait for, so it
    /// can't open during the next try and end that one early.
    private func closeMenu() async {
        if !menuOpenedSinceInput { _ = await waitUntil(timeout: 1) { $0.openMenu != nil } }
        openMenu?.cancelTracking()
        _ = await waitUntil { $0.openMenu == nil }
    }

    // MARK: - Palette results

    /// The id of the playlist `mock_spotify.py --long-playlist` adds.
    private var longPlaylistID: String? {
        guard case .loaded(let rows) = browser?.playlistState else { return nil }
        return rows.first { $0.title == Self.longPlaylist }?.id
    }

    /// Untimed: the palette open, searched for the long playlist, with that playlist highlighted.
    private func showLongPlaylistInPalette() async -> Bool {
        guard let id = longPlaylistID else { return false }
        if !palette.isPresented { press(.k, [.command]) }
        guard await waitUntil({ $0.palette.isPresented }) else { return false }
        palette.applyExternalQuery(Self.longPlaylist)
        let itemID = "playlist-\(id)"
        guard await waitUntil(timeout: 5, { $0.palette.visibleItems.contains { $0.id == itemID } }) else {
            return false
        }
        if let index = palette.visibleItems.firstIndex(where: { $0.id == itemID }), palette.selectedIndex != index {
            palette.selectedIndex = index
        }
        return await waitUntil {
            $0.palette.visibleItems.indices.contains($0.palette.selectedIndex)
                && $0.palette.visibleItems[$0.palette.selectedIndex].id == itemID
        }
    }

    // MARK: - Settings

    private var settingsWindow: NSWindow? {
        NSApp.windows.first { Self.isSettingsWindow($0) && $0.isVisible }
    }

    /// Untimed: Settings open on its Appearance page, in front and taking clicks.
    private func showAppearanceSettings() async -> Bool {
        await showSettings(.appearance) {
            $0.settingsSegments(colorScheme: true) != nil && $0.settingsSegments(colorScheme: false) != nil
        }
    }

    /// Untimed: Settings open on `section`, in front and taking clicks, once `isShown` says the
    /// page's controls are there.
    private func showSettings(
        _ section: SpotiglassSettingsSection,
        isShown: @escaping (InteractionLatencyProbe) -> Bool
    ) async -> Bool {
        if settingsWindow == nil { press(.comma, [.command]) }
        guard await waitUntil({ $0.settingsWindow != nil && NSApp.keyWindow === $0.settingsWindow }),
            let settings = settingsWindow
        else { return false }
        if !isShown(self) {
            // Settings' sidebar rows, which leave out Account (#800).
            guard
                let sidebar = views(
                    in: settings.contentView,
                    where: { view in
                        guard let list = view as? NSTableView else { return false }
                        return list.convert(list.bounds, to: nil).minX < settings.frame.width * 0.3
                    }
                ).first as? NSTableView,
                let row = SpotiglassSettingsView.sidebarRows.firstIndex(of: section), row < sidebar.numberOfRows
            else { return false }
            let rect = sidebar.rect(ofRow: row)
            click(at: sidebar.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), in: settings)
            inputSentAt = nil
        }
        return await waitUntil(isShown)
    }

    /// The command whose shortcut `settings.shortcut` changes: one no other step presses, so a
    /// try that couldn't put it back leaves the rest of the run as it was.
    static let shortcutStepCommandID = CommandPaletteCommandID.refreshPlaylists

    /// The chord `settings.shortcut` records, ⌃⌥⇧J: bound to nothing and not a menu item's. J's
    /// key code on an ANSI keyboard, which the recorder reads as J on every layout.
    static let shortcutStepChord: (code: UInt16, modifiers: NSEvent.ModifierFlags) = (38, [.control, .option, .shift])
    // try?: a fixed, valid keystroke; the test checks it parses, and the step skips its tries if not.
    static let shortcutStepShortcut = try? CommandShortcut(keystroke: "ctrl-alt-shift-j")

    /// The shortcut field on Settings' Keyboard page for ``shortcutStepCommandID``.
    private func shortcutField() -> RecorderKeyContainerView? {
        views(in: settingsWindow?.contentView) { view in
            (view as? RecorderKeyContainerView)?.coordinator?.parent.commandID == Self.shortcutStepCommandID
        }.first as? RecorderKeyContainerView
    }

    private func putShortcutBack() {
        guard let store = shortcutStore else { return }
        do {
            try Self.restoreShortcut(shortcutBeforeStep, of: Self.shortcutStepCommandID, in: store)
        } catch {
            SpotiglassLog.error(
                .persistence, "Latency probe could not put a shortcut back: \(SpotiglassLog.describe(error))")
        }
    }

    /// Untimed: puts `commandID`'s shortcut back to `shortcut` (none when `nil`) after a try
    /// changed it.
    static func restoreShortcut(
        _ shortcut: CommandShortcut?,
        of commandID: String,
        in store: CommandPaletteKeymapStore
    ) throws {
        guard store.primaryShortcut(for: commandID) != shortcut else { return }
        if let shortcut {
            try store.setBinding(commandID: commandID, shortcut: shortcut, replaceConflicting: false)
        } else {
            try store.clearBinding(commandID: commandID)
        }
    }

    /// Settings' Light / Dark switch, or its language switch, on the Appearance page.
    private func settingsSegments(colorScheme: Bool) -> NSSegmentedControl? {
        let names =
            colorScheme
            ? AppearanceColorScheme.allCases.map(\.displayName)
            : AppLanguage.allCases.map(\.nativeDisplayName)
        return views(in: settingsWindow?.contentView) { view in
            guard let control = view as? NSSegmentedControl, control.segmentCount == names.count else { return false }
            return (0..<control.segmentCount).map { control.label(forSegment: $0) ?? "" } == names
        }.first as? NSSegmentedControl
    }

    /// Clicks the middle of a segment, the segments sharing the control's width.
    private func click(segment: Int, of control: NSSegmentedControl) {
        guard let settings = control.window else { return }
        let width = control.bounds.width / CGFloat(max(control.segmentCount, 1))
        let point = NSPoint(x: width * (CGFloat(segment) + 0.5), y: control.bounds.midY)
        click(at: control.convert(point, to: nil), in: settings)
    }

    /// Untimed: Settings closed and the main window in front again.
    private func showMainWindowAgain() {
        settingsWindow?.close()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The screen frames of every element under `root` labelled one of `labels` (a row reads its
    /// name first and then its details, "Night Drive, 8 tracks").
    static func accessibilityFrames(under root: NSView?, labelledAnyOf labels: Set<String>) -> [NSRect] {
        accessibilityFrames(under: root) { text in labels.contains { text == $0 || text.hasPrefix($0 + ",") } }
    }

    /// The screen frames of every element under `root` whose label (or a list's text) `matches`.
    private static func accessibilityFrames(under root: NSView?, where matches: (String) -> Bool) -> [NSRect] {
        var queue: [Any] = root.map { [$0] } ?? []
        var found: [NSRect] = []
        var visited = 0
        while !queue.isEmpty, visited < 20_000 {
            let element = queue.removeFirst()
            visited += 1
            guard let node = element as? NSAccessibilityElementProtocol & NSObjectProtocol else { continue }
            let accessible = node as? NSAccessibilityProtocol
            // A row reads its name first and then its details ("Night Drive, 8 tracks"); a list's
            // text carries its words as the value instead.
            let text = accessible?.accessibilityLabel() ?? (accessible?.accessibilityValue() as? String)
            if let text, matches(text) {
                let frame = node.accessibilityFrame()
                if frame.width > 0, frame.height > 0 { found.append(frame) }
            }
            if let children = accessible?.accessibilityChildren() { queue.append(contentsOf: children) }
            if let view = element as? NSView { queue.append(contentsOf: view.subviews) }
        }
        return found
    }

    /// What has keyboard focus in `window`: the text field being edited, or the responder.
    private static func focusDescription(_ window: NSWindow?) -> String {
        guard let responder = window?.firstResponder else { return "none" }
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSTextField {
            return "field \"\(field.placeholderString ?? "")\""
        }
        return "\(type(of: responder))"
    }

    /// The app's own menu bar items with a shortcut that are switched off.
    private static func disabledMenuShortcuts() -> String {
        var off: [String] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if !item.keyEquivalent.isEmpty, !item.isEnabled, item.action != nil { off.append(item.title) }
                if let sub = item.submenu { walk(sub) }
            }
        }
        NSApp.mainMenu.map(walk)
        return off.isEmpty ? "none" : off.joined(separator: ", ")
    }

    // MARK: - Scrolling

    private func showLongPlaylist() async -> Bool {
        guard let browser, let id = longPlaylistID else { return false }
        // The long one: since the sidebar click shows (#680), another playlist can be open here.
        if browser.sidebarSelection != .playlist(id) {
            guard await showPage(.playlist(id)) else { return false }
        }
        // Right after it opens, its list holds the first songs only (60 of 1000 on a Mac), and
        // the first try of the step that opened it found too few rows to get ready (#864).
        let songs = longPlaylistSongCount
        return await waitUntil(timeout: 10) {
            Self.listHoldsWholePlaylist(rows: $0.trackList()?.numberOfRows, songs: songs)
        }
    }

    /// Picks the long playlist's next sort, each try another one, and returns the check that the
    /// page lists its songs by it.
    private func pickNextSort() -> (() -> Bool)? {
        guard let browser, let id = longPlaylistID else { return nil }
        let picks: [PlaylistTrackSort] = [
            .init(key: .title), .init(key: .artist, ascending: false), .init(key: .album),
            .init(key: .duration, ascending: false), .playlistOrder,
        ]
        let current = picks.firstIndex(of: browser.trackSort(forPlaylist: id)) ?? picks.count - 1
        let next = picks[(current + 1) % picks.count]
        inputSentAt = CACurrentMediaTime()
        browser.setTrackSort(next, forPlaylist: id)
        return { browser.trackSort(forPlaylist: id) == next }
    }

    /// How many songs the long playlist has, as the library lists it.
    private var longPlaylistSongCount: Int? {
        guard case .loaded(let rows) = browser?.playlistState else { return nil }
        return rows.first { $0.title == Self.longPlaylist }?.trackCount
    }

    /// Whether a list with `rows` rows shows every one of the playlist's `songs`. Without a song
    /// count, more than 400 rows: what the steps in a long list need.
    nonisolated static func listHoldsWholePlaylist(rows: Int?, songs: Int?) -> Bool {
        guard let rows else { return false }
        return rows >= (songs ?? 401)
    }

    /// The page's list: the list right of the sidebar, left of the queue.
    private func pageList() -> NSTableView? {
        guard let window else { return nil }
        let width = window.contentLayoutRect.width
        return views(in: window.contentView) { view in
            guard let list = view as? NSTableView else { return false }
            let frame = list.convert(list.bounds, to: nil)
            return frame.minX > width * 0.15 && frame.minX < width * 0.55
        }.first as? NSTableView
    }

    /// The long playlist's list of songs.
    private func trackList() -> NSTableView? {
        scrollViewUnderTrackList()?.documentView as? NSTableView
    }

    /// A song row in the middle of what the list shows. The page's header is the list's first
    /// row, taller than a song.
    private func visibleSongRow() -> Int? {
        guard let list = trackList() else { return nil }
        let rows = list.rows(in: list.visibleRect)
        let songs = (rows.location..<(rows.location + rows.length)).filter { row in
            abs(list.rect(ofRow: row).height - TrackListRow.listRowHeight) < 1
                && list.visibleRect.contains(list.rect(ofRow: row))
        }
        return songs.isEmpty ? nil : songs[songs.count / 2]
    }

    /// The tallest scroll view in the window that holds more than two screens: the track list.
    private func scrollViewUnderTrackList() -> NSScrollView? {
        guard let content = window?.contentView else { return nil }
        var queue: [NSView] = [content]
        var best: NSScrollView?
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
                document.frame.height > scroll.contentView.bounds.height * 2,
                document.frame.height > (best?.documentView?.frame.height ?? 0)
            {
                best = scroll
            }
            queue.append(contentsOf: view.subviews)
        }
        return best
    }

    /// The middle of the track list, in window coordinates.
    private func scrollPoint(in window: NSWindow) -> NSPoint {
        guard let scroll = scrollViewUnderTrackList() else {
            return NSPoint(x: window.contentLayoutRect.width * 0.62, y: window.contentLayoutRect.height * 0.5)
        }
        return scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
    }

    /// One trackpad-sized scroll step down the list; shown once the list has moved. Turns back
    /// to the top after it reaches the end, so every try moves.
    private func scrollTrackList(pixels: Int32 = 120) -> (() -> Bool)? {
        guard let window, let scroll = scrollViewUnderTrackList() else { return nil }
        let before = scroll.contentView.bounds.origin.y
        let maxY = (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height
        let down = before < maxY - 400 - Double(pixels)
        let windowPoint = scrollPoint(in: window)
        let screenPoint = window.convertPoint(toScreen: windowPoint)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        guard
            let cg = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 1,
                wheel1: down ? -pixels : 120 * 40,
                wheel2: 0,
                wheel3: 0
            )
        else { return nil }
        cg.location = CGPoint(x: screenPoint.x, y: mainHeight - screenPoint.y)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        cg.setIntegerValueField(
            .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        // A scroll event made from a CGEvent carries no window, so neither NSApp nor the window
        // can route it: it goes straight to the list's scroll view, where a real one ends up.
        guard let event = NSEvent(cgEvent: cg) else { return nil }
        inputSentAt = CACurrentMediaTime()
        scroll.scrollWheel(with: event)
        return { scroll.contentView.bounds.origin.y != before }
    }

    // MARK: - Clicks in the long list

    /// The songs on screen in the long playlist that a click reaches: the table's visible rect
    /// runs on under the page's pinned header and the player bar, which take a click there
    /// themselves.
    private func visibleSongRows() -> Range<Int>? {
        guard let table = trackList(), let frame = window?.contentView?.superview else { return nil }
        let rows = table.rows(in: table.visibleRect)
        let reachable = (rows.location..<(rows.location + rows.length)).filter { row in
            // Past the header and footer rows, which aren't songs.
            guard row > 0, row < table.numberOfRows - 1 else { return false }
            let rect = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: rect.minX + rect.width * 0.4, y: rect.midY), to: nil)
            // That row's own view, not one pinned over it (the page's header) or beside it.
            guard let hit = frame.hitTest(point), hit.isDescendant(of: table) else { return false }
            return table.row(for: hit) == row
        }
        guard let first = reachable.first, let last = reachable.last else { return nil }
        return first..<(last + 1)
    }

    /// Where the keyboard is before a click in the long list.
    private enum ListKeyboard { case list, sidebar }

    /// Untimed, before each click: the long playlist open somewhere in its middle, nothing
    /// selected, and the keyboard in the list or, as in a freshly opened one, in the sidebar.
    /// Where a machine won't move the keyboard there, the try goes ahead without it.
    private func prepareListClick(keyboard place: ListKeyboard) async -> Bool {
        guard await showLongPlaylist(), let browser, let table = trackList(), table.numberOfRows > 400 else {
            return false
        }
        if visibleSongRows().map({ $0.lowerBound < 100 || $0.upperBound > table.numberOfRows - 100 }) ?? true {
            table.scrollRowToVisible(table.numberOfRows / 2)
        }
        if !browser.selectedDetailTrackIDs.isEmpty { browser.selectedDetailTrackIDs = [] }
        guard
            await waitUntil(
                timeout: 5, { $0.browser?.selectedDetailTrackIDs.isEmpty == true && $0.visibleSongRows() != nil })
        else { return false }
        if clicksReachTheList == nil { await findOutWhetherClicksReachTheList() }
        let keyboard: NSResponder? =
            switch place {
            case .list: table
            case .sidebar: sidebarPlaylistRow()?.list
            }
        if let keyboard {
            // Right after the page opens SwiftUI can still move the keyboard, so it's handed over
            // until it stays.
            await waitUntil { probe in
                if probe.window?.firstResponder !== keyboard { probe.window?.makeFirstResponder(keyboard) }
                return probe.window?.firstResponder === keyboard
            }
        }
        // The settle before the try lets a selection cleared here reach the table: a click before
        // that is undone by it.
        return true
    }

    /// Whether a plain click posted to the app's event queue selects its song in the long list.
    /// On GitHub's macOS runners it doesn't, as `LongListScrollCostTests` found (#748): the click
    /// reaches the window and the list's own handling of it (the shift-click and ⌘A from #710,
    /// the arrow keys after them from #718), but the table never selects the row. There the table
    /// selects the row of a plain click itself, right after the click went through, as the test
    /// does; shift-clicks and the arrow keys stay the list's (#840).
    private var clicksReachTheList: Bool?

    private func findOutWhetherClicksReachTheList() async {
        guard let browser, let table = trackList(), let row = middleSongRow() else { return }
        try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
        let rect = table.rect(ofRow: row)
        click(at: table.convert(NSPoint(x: rect.minX + rect.width * 0.4, y: rect.midY), to: nil))
        clicksReachTheList = await waitUntil(timeout: 1.5) { _ in !browser.selectedDetailTrackIDs.isEmpty }
        SpotiglassLog.info(.persistence, "latency: posted clicks reach the long list: \(clicksReachTheList == true)")
        browser.selectedDetailTrackIDs = []
        await waitUntil { _ in browser.selectedDetailTrackIDs.isEmpty }
        try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
    }

    /// The song each try of the steps after a selection clicks: one further down every time, so
    /// Add to Queue never finds the song it just added (the queue turns a repeat away).
    private var songsClickedForMenu = 0
    /// Add to Queue's own action, put back after each try of `menu.enqueueAfterClick`.
    private var enqueueBeforeTry: (() async -> Void)?

    /// Untimed, before ⌥⌘P or ⌥⌘E: a song selected with a click in the long list, from nothing
    /// selected, so the menu bar changes as it does when someone picks a song (#997).
    private func selectSongByClick() async -> Bool {
        guard await prepareListClick(keyboard: .list), let shown = visibleSongRows(), shown.count > 2 else {
            return false
        }
        // Once the cleared selection has reached the table (a click before that is undone by it).
        try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
        let row = shown.lowerBound + 1 + songsClickedForMenu % (shown.count - 2)
        songsClickedForMenu += 1
        guard let clicked = clickSong(row: row, expecting: 1) else { return false }
        return await waitUntil { _ in clicked() }
    }

    /// The rows a shift-click goes from and to, picked before each try.
    private var shiftClickRows: ClosedRange<Int>?

    /// The song in the middle of what's on screen.
    private func middleSongRow() -> Int? {
        visibleSongRows().map { $0.lowerBound + $0.count / 2 }
    }

    /// Untimed, before an arrow key or a click after a range: a song clicked, then a shift-click
    /// up to the second song on screen, as `LongListScrollCostTests` does before its arrow keys
    /// (#718). Up to 8 songs, with room below for the click after it. The range is in
    /// `shiftClickRows`.
    private func prepareUpwardRange() async -> Bool {
        shiftClickRows = nil
        guard await prepareListClick(keyboard: .list), let shown = visibleSongRows(), shown.count >= 6 else {
            return false
        }
        let rows = (shown.lowerBound + 1)...(shown.lowerBound + min(8, shown.count - 3))
        // Once the cleared selection has reached the table (a click before that is undone by it).
        try? await Task.sleep(for: .seconds(Self.settleSeconds))  // try?: only cancelled when the app quits
        guard let clicked = clickSong(row: rows.upperBound, expecting: 1), await waitUntil({ _ in clicked() }) else {
            return false
        }
        shiftClickRows = rows
        guard let ranged = clickSong(row: rows.lowerBound, modifiers: .shift, expecting: rows.count),
            await waitUntil({ _ in ranged() })
        else { return false }
        return true
    }

    /// Presses `key` with the list holding the keyboard; shown once `count` songs are selected.
    private func pressInTrackList(_ key: Key, _ modifiers: NSEvent.ModifierFlags = [], expecting count: Int)
        -> (() -> Bool)?
    {
        guard let browser, let table = trackList(), window?.firstResponder === table else { return nil }
        let before = browser.selectedDetailTrackIDs
        press(key, modifiers)
        return { browser.selectedDetailTrackIDs != before && browser.selectedDetailTrackIDs.count == count }
    }

    /// Scrolls the long list, untimed, so `row` is in the middle of what it shows.
    private func scrollTrackList(centering row: Int) {
        guard let table = trackList(), let scroll = scrollViewUnderTrackList() else { return }
        let clip = scroll.contentView
        let rect = clip.convert(table.rect(ofRow: row), from: table)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: rect.midY - clip.bounds.height / 2))
        scroll.reflectScrolledClipView(clip)
    }

    /// Clicks the song in `row`; shown once `count` songs are selected.
    private func clickSong(
        row: Int?, modifiers: NSEvent.ModifierFlags = [], expecting count: Int
    ) -> (() -> Bool)? {
        guard let row, let browser, let table = trackList() else { return nil }
        let rect = table.rect(ofRow: row)
        // On the title, clear of the cover and the hover play button.
        let point = table.convert(NSPoint(x: rect.minX + rect.width * 0.4, y: rect.midY), to: nil)
        if clicksReachTheList == false {
            // The click goes through the list's own handling, handed out at once so the table
            // can make a plain click's selection right after it, as `LongListScrollCostTests`
            // does. A shift-click is the list's alone: it sets the range itself (#710).
            click(at: point, modifiers: modifiers, handedOutAtOnce: true)
            if modifiers.isEmpty { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        } else {
            click(at: point, modifiers: modifiers)
        }
        return { browser.selectedDetailTrackIDs.count == count }
    }

    // MARK: - Lyrics timing hold

    /// Where the lyrics can be held (#858).
    enum LyricsHoldPlace: String, CaseIterable {
        /// The lyrics view in the main window (⌥⌘L).
        case lyrics
        /// The pop-out at its size with lyrics.
        case popOut
        /// The slim pop-out, whose one line is the one being sung (#643, #977).
        case strip = "popOut.strip"

        var title: String {
            switch self {
            case .lyrics: "lyrics view"
            case .popOut: "pop-out"
            case .strip: "pop-out strip"
            }
        }

        /// Whether a hold surface with `linePitch` belongs to this place's layout. The strip's hold
        /// moves one line per its own pitch; the full lyrics' per their text size. Right after a
        /// resize the other layout's surface can still be there for a pass, and a hold started on
        /// it would end with it.
        func holds(linePitch: CGFloat) -> Bool {
            switch self {
            case .lyrics: true
            case .popOut: linePitch != LyricsPopOutStripLine.holdLinePitch
            case .strip: linePitch == LyricsPopOutStripLine.holdLinePitch
            }
        }
    }

    /// The hold being driven: its surface, its window and where the pointer is.
    private struct LyricsHoldDrive {
        let surface: LyricsTimingHoldView
        let window: NSWindow
        /// The song the hold started on, whose saved shift the probe forgets afterwards.
        let songID: String
        var pointer: NSPoint
        var hold: LyricsTimingHold { surface.input.hold }
    }

    private var lyricsHold: LyricsHoldDrive?
    /// The pop-out's size before the probe picked one, put back when its steps are done.
    private var popOutSizeBeforeSteps: LyricsPopOutSize?
    /// Which way the pop-out's medium size steps next in the resize step's tries.
    private var popOutResizeGrows = false

    private var popOutWindow: NSWindow? {
        NSApp.windows.first { LyricsPopOutWindow.isPopOut($0) && $0.isVisible }
    }

    /// Opens the pop-out at `size` (as it is when `nil`) and waits for it to show at that size.
    private func showPopOut(_ size: LyricsPopOutSize?) async -> Bool {
        if popOutWindow == nil {
            scene.commandPaletteManager.execute(commandID: CommandPaletteCommandID.popOutLyrics)
            guard await waitUntil({ $0.popOutWindow != nil }) else { return false }
        }
        let sizes = LyricsPopOutSizeStore.shared
        popOutSizeBeforeSteps = popOutSizeBeforeSteps ?? sizes.size
        popOutWidthBeforeSteps = popOutWidthBeforeSteps ?? sizes.width
        if let size { sizes.size = size }
        return await waitUntil { $0.popOutWindow?.frame.height == LyricsPopOutWindow.roomSize.height }
    }

    /// How long the edge drag's pointer moves: as long as a quick drag by hand.
    private static let popOutEdgeDragSeconds = 0.4
    /// The pop-out's width before the probe dragged it, put back when its steps are done.
    private var popOutWidthBeforeSteps: CGFloat?
    /// Which way the widen step's next try drags the right edge.
    private var popOutWidenGrows = false
    /// The edge drag under way: its moves, one per trackpad event, until the mouse goes up.
    private var popOutEdgeDrag: Task<Void, Never>?

    /// A left press on the glass's right edge, the pointer moving `distance` sideways over
    /// `popOutEdgeDragSeconds` with a move about every 8 ms (a trackpad sends 120 a second), and the
    /// release, all through the app's event queue as a mouse sends them. The pointer goes where the
    /// time says, however late a move comes on a busy main thread.
    private func dragPopOutRightEdge(in window: NSWindow, by distance: CGFloat) -> Bool {
        guard let bounds = window.contentView?.bounds else { return false }
        let glass = LyricsPopOutWindow.glassRect(for: LyricsPopOutSizeStore.shared.size, in: bounds)
        let start = window.convertPoint(toScreen: NSPoint(x: glass.maxX - 1, y: glass.midY))
        func post(_ type: NSEvent.EventType, at screen: NSPoint) -> Bool {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: window.convertPoint(fromScreen: screen), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { return false }
            NSApp.postEvent(event, atStart: false)
            return true
        }
        let point = { (progress: Double) in NSPoint(x: start.x + distance * CGFloat(progress), y: start.y) }
        let began = CACurrentMediaTime()
        let first = 1 / (Self.popOutEdgeDragSeconds * 120)
        // The press and the first move together: the first move is what shows.
        guard post(.leftMouseDown, at: start), post(.leftMouseDragged, at: point(first)) else { return false }
        inputSentAt = CACurrentMediaTime()
        popOutEdgeDrag = Task { @MainActor [weak self] in
            var progress = first
            while progress < 1 {
                try? await Task.sleep(for: .milliseconds(8))  // try?: only cancelled when the app quits
                progress = min(1, (CACurrentMediaTime() - began) / Self.popOutEdgeDragSeconds)
                _ = post(.leftMouseDragged, at: point(progress))
            }
            _ = post(.leftMouseUp, at: point(1))
            self?.popOutEdgeDrag = nil
        }
        return true
    }

    private func closePopOut() async {
        if let size = popOutSizeBeforeSteps { LyricsPopOutSizeStore.shared.size = size }
        popOutSizeBeforeSteps = nil
        if let width = popOutWidthBeforeSteps { LyricsPopOutSizeStore.shared.width = width }
        popOutWidthBeforeSteps = nil
        popOutWindow?.close()
        await waitUntil { $0.popOutWindow == nil }
        window?.makeKeyAndOrderFront(nil)
    }

    /// A two-finger trackpad swipe over the pop-out's header, as the trackpad sends it: began, a
    /// few moves, ended. It goes straight to the pop-out's swipe handling, where the window's
    /// scroll events end up.
    private func swipe(in window: NSWindow, fingersDown: Bool) -> Bool {
        guard
            let surface = views(
                in: window.contentView?.superview,
                where: {
                    $0 is LyricsPopOutWindowConfigurator.ProbeView
                }
            ).first as? LyricsPopOutWindowConfigurator.ProbeView,
            let bounds = window.contentView?.bounds
        else { return false }
        let glass = LyricsPopOutWindow.glassRect(for: LyricsPopOutSizeStore.shared.size, in: bounds)
        let point = NSPoint(x: glass.midX, y: glass.maxY - 20)
        let step: CGFloat = fingersDown ? 6 : -6
        inputSentAt = inputSentAt ?? CACurrentMediaTime()
        let phases: [(NSEvent.Phase, CGFloat)] = [
            (.began, 0), (.changed, step), (.changed, step), (.changed, step), (.changed, step), (.ended, 0),
        ]
        for (phase, delta) in phases {
            _ = surface.handleSwipe(phase: phase, fingersDown: delta, sideways: 0, at: point)
        }
        return true
    }

    /// The surface that would take a right press at `place` in `window`: lyrics on screen, timed
    /// lines loaded, in the layout `place` asked for.
    private static func lyricsHoldSurface(at place: LyricsHoldPlace, in window: NSWindow?) -> LyricsTimingHoldView? {
        views(in: window?.contentView?.superview) { view in
            guard let surface = view as? LyricsTimingHoldView, surface.startsHolds,
                let context = surface.input.context()
            else { return false }
            return place.holds(linePitch: context.linePitch)
        }.first as? LyricsTimingHoldView
    }

    /// Untimed: shows the lyrics at `place`, waits for their timed lines and starts a hold on
    /// them, past the press delay.
    private func startLyricsHold(_ place: LyricsHoldPlace) async -> Bool {
        lyricsHold = nil
        let window: NSWindow?
        switch place {
        case .lyrics:
            if !scene.lyricsOverlayController.isPresented { press(.l, [.command, .option]) }
            window = self.window
        case .popOut, .strip:
            // Once the window has the size, not just the glass: a shrinking window trims itself a
            // moment after the glass, and a press placed before that landed off the lyrics.
            guard await showPopOut(place == .strip ? .slim : .lyrics), let popOut = popOutWindow else {
                return false
            }
            window = popOut
        }
        // The lyrics come from LRCLIB, as in a normal run (docs/screenshots.md).
        // The layout changes in a later pass: `lyricsHoldSurface` waits for the one `place` asked for.
        guard await waitUntil(timeout: 15, { _ in Self.lyricsHoldSurface(at: place, in: window) != nil }),
            let window, let surface = Self.lyricsHoldSurface(at: place, in: window),
            let songID = surface.input.context()?.songID
        else { return false }
        let center = surface.convert(NSPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
        let events = Self.lyricsHoldStartEvents(at: center, in: window)
        for event in events { NSApp.postEvent(event, atStart: false) }
        lyricsHold = LyricsHoldDrive(
            surface: surface, window: window, songID: songID, pointer: events.last?.locationInWindow ?? center)
        inputSentAt = nil
        return await waitUntil { _ in surface.input.hold.session != nil }
    }

    /// A right press at `point` and a move sideways past the drag slop: the hold starts at once,
    /// at the line on screen, with the lyrics not moved.
    static func lyricsHoldStartEvents(at point: NSPoint, in window: NSWindow) -> [NSEvent] {
        let moved = NSPoint(x: point.x + LyricsTimingHoldInput.dragSlop * 2, y: point.y)
        return [
            lyricsHoldEvent(.rightMouseDown, at: point, in: window),
            lyricsHoldEvent(.rightMouseDragged, at: moved, in: window),
        ].compactMap { $0 }
    }

    /// The drag that moves `session`'s held line by one: up to the next line, or back to the one
    /// before when the last is held. Returns where the pointer ends and the line it holds then.
    static func lyricsHoldLineStep(
        from point: NSPoint, session: LyricsTimingHold.Session, linePitch: CGFloat
    ) -> (point: NSPoint, heldIndex: Int) {
        let up = session.heldIndex < session.lines.count - 1
        // Exactly what the drag left over still needs to reach the next line, and half a point
        // more so it can't round to none. A plain line's height would let that half point add up
        // until a step back from the last line moved nothing.
        let distance = (up ? linePitch - session.leftoverPoints : linePitch + session.leftoverPoints) + 0.5
        return (
            NSPoint(x: point.x, y: point.y + (up ? distance : -distance)),
            session.heldIndex + (up ? 1 : -1)
        )
    }

    static func lyricsHoldEvent(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: type == .rightMouseUp ? 0 : 1
        )
    }

    /// Timed: one line's drag; shown once the next line is the held one.
    private func dragLyricsHoldOneLine() -> (() -> Bool)? {
        guard var drive = lyricsHold,
            let session = drive.hold.session, session.lines.count > 1,
            let pitch = drive.surface.input.context()?.linePitch
        else { return nil }
        let step = Self.lyricsHoldLineStep(from: drive.pointer, session: session, linePitch: pitch)
        guard let event = Self.lyricsHoldEvent(.rightMouseDragged, at: step.point, in: drive.window) else { return nil }
        drive.pointer = step.point
        lyricsHold = drive
        inputSentAt = CACurrentMediaTime()
        NSApp.postEvent(event, atStart: false)
        let hold = drive.hold
        return { hold.session?.heldIndex == step.heldIndex }
    }

    /// Timed: letting go; shown once the hold has ended and the song has the shift it saved.
    private func releaseLyricsHold() -> (() -> Bool)? {
        guard let drive = lyricsHold, let songID = drive.hold.session?.songID,
            let event = Self.lyricsHoldEvent(.rightMouseUp, at: drive.pointer, in: drive.window)
        else { return nil }
        let store = drive.surface.input.store
        inputSentAt = CACurrentMediaTime()
        NSApp.postEvent(event, atStart: false)
        let hold = drive.hold
        return { hold.session == nil && store.hasShift(for: songID) }
    }

    /// Untimed: ends a hold the try left and forgets the shift it saved, so every try starts on
    /// the lyrics' own timing and no shift stays behind.
    private func endLyricsHold() {
        guard let drive = lyricsHold else { return }
        // The song the hold started on, not whichever plays now: the song can change in between.
        let songIDs = Set([drive.songID, drive.hold.session?.songID].compactMap { $0 })
        drive.surface.input.cancel(buttonStillDown: false)
        for songID in songIDs { drive.surface.input.store.reset(for: songID) }
        lyricsHold = nil
    }

    /// Untimed, after a place's last try: closes the lyrics there and puts the pop-out's frame
    /// back.
    private func closeLyrics(_ place: LyricsHoldPlace) async {
        endLyricsHold()
        switch place {
        case .lyrics:
            if scene.lyricsOverlayController.isPresented { press(.l, [.command, .option]) }
            await waitUntil { !$0.scene.lyricsOverlayController.isPresented }
        case .popOut, .strip:
            guard let popOut = popOutWindow else { return }
            if let size = popOutSizeBeforeSteps { LyricsPopOutSizeStore.shared.size = size }
            popOutSizeBeforeSteps = nil
            popOut.close()
            await waitUntil { $0.popOutWindow == nil }
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Where the display's refreshes fall: the deadline of the latest one the display link announced,
/// and the time between them (#937).
@MainActor
private final class RefreshClock: NSObject {
    private var link: CADisplayLink?
    private(set) var deadline: CFTimeInterval?
    private(set) var period: CFTimeInterval?

    func start(on window: NSWindow) {
        let link = window.displayLink(target: self, selector: #selector(refreshed(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        deadline = nil
        period = nil
    }

    @objc private func refreshed(_ link: CADisplayLink) {
        deadline = link.targetTimestamp
        period = link.targetTimestamp - link.timestamp
    }
}
