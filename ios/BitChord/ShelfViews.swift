import BitChordCore
import SwiftUI

enum Route: Hashable {
    case release(String)
    case artist(String)
    case shelf(Shelf)
}

extension ShelfItem {
    var route: Route? {
        browseId.map { $0.hasPrefix("UC") ? .artist($0) : .release($0) }
    }
}

extension View {
    func browseDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .release(let id): ReleaseView(browseId: id)
            case .artist(let id): ArtistView(browseId: id)
            case .shelf(let shelf): ShelfGridView(shelf: shelf)
            }
        }
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

struct ShelfItemLink<Label: View>: View {
    @Environment(Player.self) private var player
    let item: ShelfItem
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let route = item.route {
            NavigationLink(value: route, label: label)
                .buttonStyle(.plain)
        } else if let song = item.song {
            Button(action: { player.play(song) }, label: label)
                .buttonStyle(.plain)
        } else {
            label()
        }
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle = ""
    var font: Font = .bcTitle
    var showAll: Shelf?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title.isEmpty ? String(localized: "For you") : title)
                    .font(font)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.bcBody)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if let showAll {
                NavigationLink("Show all", value: Route.shelf(showAll))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 10)
    }
}

struct ShelfSection: View {
    let shelf: Shelf
    var headerFont: Font = .bcTitle
    var limit: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(
                title: shelf.title,
                subtitle: shelf.subtitle,
                font: headerFont,
                showAll: limit.flatMap { shelf.items.count > $0 ? shelf : nil }
            )
            switch shelf.layout {
            case .list: TrackPager(items: shelf.items)
            case .cards, .video: CardRow(items: Array(shelf.items.prefix(limit ?? .max)))
            }
        }
    }
}

struct CardRow: View {
    let items: [ShelfItem]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(items) { item in
                    ShelfItemLink(item: item) { ShelfCard(item: item) }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, Metrics.gutter, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
    }
}

struct ShelfCard: View {
    @Environment(Player.self) private var player
    let item: ShelfItem
    var width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Cover(url: artwork, cornerRadius: 12)
                .aspectRatio(item.isVideo ? 16 / 9 : 1, contentMode: .fit)
                .overlay { if isCurrent { PlayingBars(isPlaying: player.isPlaying) } }
                .padding(.bottom, 10)
            Text(item.title)
                .font(.bcTitle)
                .lineLimit(1)
            Text(item.subtitle)
                .font(.bcBody)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: width ?? (item.isVideo ? Metrics.videoCardWidth : Metrics.cardWidth))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var artwork: URL? {
        item.isVideo ? item.thumbnailURL : Artwork.resized(item.thumbnailURL, width: 480, height: 480)
    }

    private var isCurrent: Bool {
        item.videoId != nil && item.videoId == player.current?.videoId
    }
}

struct TrackPager: View {
    let items: [ShelfItem]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(items.chunked(Metrics.rowsPerColumn).enumerated()), id: \.offset) { _, column in
                    VStack(spacing: 0) {
                        ForEach(column) { item in
                            ShelfItemLink(item: item) {
                                CompactTrackRow(
                                    title: item.title,
                                    subtitle: item.subtitle,
                                    artwork: item.thumbnailURL,
                                    isVideo: item.isVideo,
                                    videoId: item.videoId
                                )
                            }
                        }
                    }
                    .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.88, 400) }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, Metrics.gutter, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
    }
}

struct CompactTrackRow: View {
    @Environment(Player.self) private var player
    let title: String
    let subtitle: String
    let artwork: URL?
    var isVideo = false
    var videoId: String?
    var secondary: Color = .secondary

    var body: some View {
        HStack(spacing: 12) {
            Cover(url: Artwork.resized(artwork, width: 160, height: 160), cornerRadius: 7)
                .frame(width: isVideo ? 85 : 48, height: 48)
                .overlay { if isCurrent { PlayingBars(isPlaying: player.isPlaying) } }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.bcTitle)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.bcBody)
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var isCurrent: Bool {
        videoId != nil && videoId == player.current?.videoId
    }
}

struct ShelfGridView: View {
    let shelf: Shelf

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14, alignment: .top)], spacing: 22) {
                ForEach(shelf.items) { item in
                    ShelfItemLink(item: item) {
                        GridCard(item: item)
                    }
                }
            }
            .padding(Metrics.gutter)
        }
        .navigationTitle(shelf.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GridCard: View {
    let item: ShelfItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Cover(url: item.isVideo ? item.thumbnailURL : Artwork.resized(item.thumbnailURL, width: 480, height: 480), cornerRadius: 12)
                .aspectRatio(item.isVideo ? 16 / 9 : 1, contentMode: .fit)
                .padding(.bottom, 10)
            Text(item.title).font(.bcTitle).lineLimit(1)
            Text(item.subtitle).font(.bcBody).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
