import SwiftUI

/// The one row layout of the sidebar (#444): a tile, a title with an optional subtitle under it,
/// and what the row needs to say about itself at the trailing end.
///
/// Every row used to be shaped on its own: Search and Home were slim system labels with a
/// glyph, playlists and pins tall rows with a 48 pt cover, and each badge sat on the cover. Now
/// every row has the same height and tile size, so tiles, titles and subtitles form straight
/// columns down the whole sidebar, the way the rows of Finder, Music and Spotify's library do.
struct SidebarRow<Artwork: View, Title: View, Accessory: View>: View {
    var subtitle: String?
    @ViewBuilder let artwork: () -> Artwork
    @ViewBuilder let title: () -> Title
    @ViewBuilder let accessory: () -> Accessory

    init(
        subtitle: String? = nil,
        @ViewBuilder artwork: @escaping () -> Artwork,
        @ViewBuilder title: @escaping () -> Title,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.subtitle = subtitle
        self.artwork = artwork
        self.title = title
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: SpotiglassDesign.spacingXS) {
            artwork()
                .frame(width: Self.artworkSize, height: Self.artworkSize)
            VStack(alignment: .leading, spacing: SpotiglassDesign.spacingHalf) {
                title()
                    .font(.body)
                    .lineLimit(1)
                if let subtitle {
                    // A count still loading (or unknown) leaves the line blank but keeps its
                    // height, so rows don't jump when the count arrives.
                    Text(subtitle.nonEmptyLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            accessory()
        }
        // A floor, not a cap: content that ever outgrows it makes the row taller instead of
        // drawing over the next one, and `SidebarRowLayoutTests` notices.
        .frame(minHeight: SpotiglassDesign.Layout.sidebarRowHeight)
        .contentShape(Rectangle())
    }

    static var artworkSize: CGFloat { SpotiglassDesign.Layout.sidebarRowArtworkSize }
}

/// What a sidebar row says about itself at its trailing end, where Music and Spotify put it,
/// instead of on the cover: pinned, and now playing.
struct SidebarRowStatus: View {
    var isPinned = false
    var isNowPlaying = false
    var isPlaying = false

    var body: some View {
        if isPinned || isNowPlaying {
            HStack(spacing: SpotiglassDesign.spacingXS) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help(SpotiglassL10n.string("browser.pinned"))
                }
                if isNowPlaying {
                    PlayingWaveformIcon(isPlaying: isPlaying)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// The shape every tile in the sidebar's leading column is cut to: covers, pins and the symbol
/// tiles alike (#1047).
///
/// The symbol tiles used to be glossy icons with a light rim and a drop shadow, the covers flat
/// squares with 4 pt corners and a hairline, so at the same frame the symbol tiles looked bigger
/// and rounder than the covers under them. Now every tile is one squircle: the cover column's
/// size, an app icon's continuous corners, the covers' hairline and no shadow, so nothing draws
/// outside it.
struct SidebarTileShape: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    static var size: CGFloat { SpotiglassDesign.Layout.sidebarRowArtworkSize }
    static var cornerRadius: CGFloat { size * WaxLook.tileCornerShare }
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .frame(width: Self.size, height: Self.size)
            .clipShape(Self.shape)
            .overlay {
                Self.shape.strokeBorder(SpotiglassDesign.artworkBorderColor(colorScheme: colorScheme), lineWidth: 1)
            }
    }
}

extension View {
    /// Cuts the view to the sidebar's one tile shape (see `SidebarTileShape`).
    func sidebarTileShape() -> some View {
        modifier(SidebarTileShape())
    }
}

/// The tile of a sidebar row that has a symbol instead of a cover (Search, Home, Liked Songs):
/// one blue, one glyph size and weight, filled, the same whether the row is selected or not (the
/// row's highlight shows the selection), in the shape of every other tile (#1047).
struct SidebarSymbolTile: View {
    let systemImage: String

    /// Search was grey and Liked Songs followed the accent color while Home was blue, so the three
    /// read as three styles (#1047).
    static let color: WaxLook.TileColor = .blue

    var body: some View {
        let colors = Self.color.gradient
        LinearGradient(colors: [colors.top, colors.bottom], startPoint: .top, endPoint: .bottom)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: SidebarTileShape.size * WaxLook.tileGlyphShare, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.monochrome)
            }
            .sidebarTileShape()
            .accessibilityHidden(true)
    }
}

/// A sidebar destination without artwork of its own (Search, Home): a glossy icon tile in the
/// cover's column, so its title lines up with the covers below it (#444, #976, #1047).
struct SidebarDestinationRow<Accessory: View>: View {
    let titleKey: String
    let systemImage: String
    @ViewBuilder let accessory: () -> Accessory

    init(
        titleKey: String,
        systemImage: String,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.titleKey = titleKey
        self.systemImage = systemImage
        self.accessory = accessory
    }

    var body: some View {
        SidebarRow {
            SidebarSymbolTile(systemImage: systemImage)
        } title: {
            L10nText(titleKey)
        } accessory: {
            accessory()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Search, with the shortcut that searches from anywhere beside it: the command palette's, as
/// the keymap has it, so a rebind moves it (#976).
struct SearchSidebarRow: View {
    var keymapStore: CommandPaletteKeymapStore?

    var body: some View {
        SidebarDestinationRow(titleKey: "browser.search", systemImage: "magnifyingglass") {
            if let keymapStore {
                SidebarShortcutCap(keymapStore: keymapStore, commandID: CommandPaletteCommandID.openPalette)
            }
        }
    }
}

/// The cap reads the keymap on its own, so a rebind redraws it and not the sidebar.
private struct SidebarShortcutCap: View {
    @ObservedObject var keymapStore: CommandPaletteKeymapStore
    let commandID: String

    var body: some View {
        if let shortcut = keymapStore.primaryShortcut(for: commandID) {
            WaxShortcutCap(shortcut: shortcut)
                .accessibilityHidden(true)
        }
    }
}

struct LibraryHomeSidebarRow: View {
    var body: some View {
        SidebarDestinationRow(titleKey: "browser.home", systemImage: "house.fill")
    }
}

struct PinnedSidebarLibraryRow: View {
    let item: PinnedItem
    var isAwayFromThisMac = false
    /// Not observed: the row shows `item` and only acts on the pins, so a new pin elsewhere
    /// doesn't render every pinned row again (#797).
    @Environment(\.pinnedItemsStoreReference) private var pinnedStore
    @Environment(\.spotiglassLocale) private var spotiglassLocale
    @Environment(\.collectionPlaybackActions) private var playbackActions

    var body: some View {
        #if DEBUG
            let _ = ViewBodyTally.record("PinnedSidebarLibraryRow:\(item.id)")
        #endif
        PinnedRowView(
            item: item,
            isAwayFromThisMac: isAwayFromThisMac,
            onUnpin: { pinnedStore?.unpin(id: item.id) }
        )
        .contextMenu {
            // A pinned playlist or album plays, shuffles and queues like its card (#1068), and
            // every pin but Liked Songs has Copy Link (#1067).
            let collection = playbackActions == nil ? nil : PlayableCollection(pin: item, artists: [])
            let menu = CollectionMenu.menu(
                for: .pinnable(item), isPinned: true, canRename: false, canDelete: false,
                canPlay: collection != nil, link: MusicShareLink.forPin(item))
            ForEach(Array(menu.sections.dropLast().enumerated()), id: \.offset) { _, section in
                ForEach(section, id: \.self) { entry in
                    Button(menu.title(for: entry, placement: .sidebar, locale: spotiglassLocale)) {
                        if entry == .copyLink {
                            menu.copyLink()
                        } else if let collection {
                            playbackActions?.perform(entry, on: collection)
                        }
                    }
                    .disabled(!menu.isEnabled(entry))
                }
                Divider()
            }
            Button(SpotiglassL10n.string("browser.unpin.short", locale: spotiglassLocale)) {
                pinnedStore?.unpin(id: item.id)
            }
        }
    }
}
