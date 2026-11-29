import BitChordCore
import SwiftUI

struct ArtistView: View {
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var colorScheme
    let browseId: String

    @State private var page: ArtistPage?
    @State private var topSongs: [Song] = []
    @State private var error: String?
    @State private var tint: UIColor?

    var body: some View {
        let palette = PagePalette.make(tint: tint, dark: colorScheme == .dark)
        ScrollView {
            if let page {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ArtistHero(page: page, palette: palette)
                    actions(palette: palette)
                    if let release = page.topRelease {
                        TopReleaseCard(item: release, palette: palette)
                            .padding(.horizontal, Metrics.gutter)
                            .padding(.bottom, 22)
                    }
                    if !topSongs.isEmpty {
                        SectionHeader(title: String(localized: "Top songs"), font: .bcHeadline)
                        ArtistSongPager(songs: topSongs, palette: palette)
                    }
                    ForEach(page.sections) { shelf in
                        ShelfSection(shelf: shelf, headerFont: .bcHeadline, limit: 5)
                            .padding(.top, 22)
                    }
                    if let description = page.description {
                        AboutSection(title: "About the artist", text: description, footnote: page.audience)
                            .padding(.top, 28)
                    }
                }
                .padding(.bottom, 32)
            } else if let error {
                LoadFailed(message: error) { Task { await load() } }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 220)
            }
        }
        .foregroundStyle(.primary, palette.secondary)
        .tint(palette.accent)
        .background(palette.background.ignoresSafeArea())
        .ignoresSafeArea(edges: page == nil ? [] : .top)
        .animation(.easeInOut(duration: 0.4), value: palette)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
    }

    private func actions(palette: PagePalette) -> some View {
        HStack(spacing: 24) {
            Button { player.playShuffled(topSongs) } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
            }
            .accessibilityLabel("Shuffle")
            Button {
                if let first = topSongs.first { player.play(first, in: topSongs) }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(palette.background)
                    .offset(x: 2)
                    .frame(width: 70, height: 70)
                    .background(Circle().fill(Color.primary))
            }
            .accessibilityLabel("Play")
        }
        .buttonStyle(.plain)
        .disabled(topSongs.isEmpty)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 22)
    }

    private func load() async {
        guard page == nil else { return }
        error = nil
        do {
            let loaded = try await InnerTube.shared.artist(browseId)
            page = loaded
            topSongs = loaded.songs
            async let color = CoverTint.color(for: Artwork.resized(loaded.thumbnailURL, width: 120, height: 120))
            if let more = loaded.moreSongsId, let full = try? await InnerTube.shared.release(more), !full.songs.isEmpty {
                topSongs = Array(full.songs.prefix(20))
            }
            tint = await color
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ArtistHero: View {
    let page: ArtistPage
    let palette: PagePalette

    var body: some View {
        Color.clear
            .aspectRatio(1 / 0.95, contentMode: .fit)
            .overlay {
                Cover(url: Artwork.resized(page.thumbnailURL, width: 1200, height: 1140), cornerRadius: 0, placeholder: palette.elevated, bordered: false)
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: palette.background.opacity(0), location: 0.55),
                        .init(color: palette.background, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottom) {
                Text(page.name)
                    .font(.bcDisplay)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, Metrics.gutter + 8)
                    .padding(.bottom, 14)
                    .accessibilityAddTraits(.isHeader)
            }
            .clipped()
            .padding(.bottom, 8)
    }
}

private struct TopReleaseCard: View {
    let item: ShelfItem
    let palette: PagePalette

    var body: some View {
        ShelfItemLink(item: item) {
            HStack(spacing: 12) {
                Cover(url: Artwork.resized(item.thumbnailURL, width: 480, height: 480), cornerRadius: 12, placeholder: palette.elevated)
                    .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.subtitle)
                        .font(.bcBody)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(item.title)
                        .font(.bcTitleLarge)
                        .lineLimit(2)
                    Text(recentLabel)
                        .font(.bcBody)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    private var recentLabel: LocalizedStringKey {
        let subtitle = item.subtitle.lowercased()
        if subtitle.contains("single") { return "Recent Single" }
        if subtitle.range(of: #"\bep\b"#, options: .regularExpression) != nil { return "Recent EP" }
        return "Recent Album"
    }
}

private struct ArtistSongPager: View {
    @Environment(Player.self) private var player
    let songs: [Song]
    let palette: PagePalette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(songs.chunked(Metrics.rowsPerColumn).enumerated()), id: \.offset) { _, column in
                    VStack(spacing: 0) {
                        ForEach(column) { song in
                            Button { player.play(song, in: songs) } label: {
                                CompactTrackRow(
                                    title: song.title,
                                    subtitle: song.artist,
                                    artwork: song.thumbnailURL,
                                    isVideo: song.isVideo,
                                    videoId: song.videoId,
                                    secondary: palette.secondary
                                )
                            }
                            .buttonStyle(.plain)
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
