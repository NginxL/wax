import SwiftUI

/// The circular "pinned" badge overlaid on artwork.
///
/// This exists because the same badge was previously drawn at six call sites
/// with three glyph sizes (9, 10, 11) and three padding pairs (3+2, 4+4, 5+4),
/// so the pin visibly changed size and inset depending on which screen you were
/// on. One component owns the glyph, the padding and the colors; call sites pick
/// only a scale, which is tied to how large the artwork underneath is.
struct PinnedBadge: View {
    enum Scale {
        /// Row-sized artwork, roughly 40 to 56 points.
        case compact
        /// Header and card artwork, roughly 104 points and up.
        case prominent

        var glyphSize: CGFloat {
            switch self {
            case .compact: 9
            case .prominent: 11
            }
        }

        var innerPadding: CGFloat {
            switch self {
            case .compact: 3
            case .prominent: 4
            }
        }

        var outerPadding: CGFloat {
            switch self {
            case .compact: 2
            case .prominent: 4
            }
        }
    }

    var scale: Scale = .compact

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: scale.glyphSize, weight: .semibold))
            .foregroundStyle(SpotiglassDesign.mediaBadgeForegroundColor(colorScheme: colorScheme))
            .padding(scale.innerPadding)
            .background(
                Circle().fill(SpotiglassDesign.mediaBadgeBackgroundColor(colorScheme: colorScheme))
            )
            .padding(scale.outerPadding)
            .help(SpotiglassL10n.string("browser.pinned"))
            .accessibilityLabel(SpotiglassL10n.string("browser.pinned"))
    }
}

/// Placeholder artwork for Liked Songs, which has no cover image of its own.
///
/// Previously drawn four different ways. Three surfaces used a secondary fill
/// with an accent-tinted heart and a border, while the Home tile used a
/// hard-coded sRGB gradient with a white heart and no border, so it was the one
/// Liked Songs tile that ignored light mode, the accent color and increased
/// contrast.
struct LikedSongsArtwork: View {
    let size: CGFloat
    var cornerRadius: CGFloat = SpotiglassDesign.cornerS

    var body: some View {
        // A glossy blue tile with a white heart, the same everywhere (#976): the sidebar's symbol
        // tile blue, so Home and the Liked Songs page match the sidebar row (#1047).
        WaxIconTile(
            systemImage: Self.systemImage,
            color: Self.tileColor,
            size: size,
            cornerRadius: cornerRadius,
            glyphShare: Self.glyphShare
        )
    }

    /// Filled everywhere, like Home's house, whether or not the row is selected (#1047).
    static let systemImage = "heart.fill"
    static let tileColor: WaxLook.TileColor = SidebarSymbolTile.color

    /// The heart is a cover's emblem rather than an icon's symbol, so it leaves more room.
    static let glyphShare: CGFloat = 0.42
}
