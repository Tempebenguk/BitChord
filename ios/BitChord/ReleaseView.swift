import BitChordCore
import SwiftUI

struct ReleaseView: View {
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var colorScheme
    let browseId: String

    @State private var page: ReleasePage?
    @State private var songs: [Song] = []
    @State private var continuation: String?
    @State private var error: String?
    @State private var tint: UIColor?

    var body: some View {
        let palette = PagePalette.make(tint: tint, dark: colorScheme == .dark)
        ScrollView {
            if let page {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ReleaseHeader(page: page, songs: songs, palette: palette)
                    trackList(numbered: page.isAlbum, palette: palette)
                    if continuation != nil {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .task(id: songs.count) { await loadMore(credit: page.credit) }
                    }
                    if page.isAlbum, let description = page.description {
                        AboutSection(title: "About the album", text: description)
                            .padding(.top, 28)
                    }
                    ForEach(page.sections) { shelf in
                        ShelfSection(shelf: shelf, headerFont: .bcHeadline, limit: 5)
                            .padding(.top, 22)
                    }
                }
                .padding(.bottom, 32)
            } else if let error {
                LoadFailed(message: error) { Task { await load() } }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 160)
            }
        }
        .foregroundStyle(.primary, palette.secondary)
        .tint(palette.accent)
        .background(palette.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.4), value: palette)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
    }

    @ViewBuilder private func trackList(numbered: Bool, palette: PagePalette) -> some View {
        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
            Button { player.play(song, in: songs) } label: {
                ReleaseTrackRow(
                    song: song,
                    number: numbered ? index + 1 : nil,
                    isCurrent: song.videoId == player.current?.videoId,
                    isPlaying: player.isPlaying,
                    palette: palette
                )
            }
            .buttonStyle(.plain)
            if index < songs.count - 1 {
                Divider()
                    .padding(.leading, numbered ? Metrics.gutter * 2 + 24 : Metrics.gutter + 68)
            }
        }
    }

    private func load() async {
        guard page == nil else { return }
        error = nil
        do {
            let loaded = try await InnerTube.shared.release(browseId)
            page = loaded
            songs = loaded.songs
            continuation = loaded.continuation
            tint = await CoverTint.color(for: Artwork.resized(loaded.thumbnailURL, width: 120, height: 120))
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadMore(credit: String) async {
        guard let token = continuation else { return }
        guard let more = try? await InnerTube.shared.moreSongs(token, credit: credit.isEmpty ? nil : credit) else {
            continuation = nil
            return
        }
        let known = Set(songs.map(\.videoId))
        songs += more.songs.filter { !known.contains($0.videoId) }
        continuation = more.songs.isEmpty ? nil : more.continuation
    }
}

private struct ReleaseHeader: View {
    @Environment(Player.self) private var player
    let page: ReleasePage
    let songs: [Song]
    let palette: PagePalette

    var body: some View {
        VStack(spacing: 0) {
            Cover(url: Artwork.resized(page.thumbnailURL, width: 720, height: 720), cornerRadius: 12, placeholder: palette.elevated)
                .aspectRatio(1, contentMode: .fit)
                .containerRelativeFrame(.horizontal) { width, _ in width * 0.76 }
                .frame(maxHeight: 420)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                .padding(.top, 8)

            Text(page.title)
                .font(.bcHeadline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 20)
                .accessibilityAddTraits(.isHeader)

            if !page.credit.isEmpty {
                credit
                    .font(.system(.title3, weight: .regular))
                    .lineLimit(1)
                    .padding(.top, 2)
            }
            if !meta.isEmpty {
                Text(meta)
                    .font(.bcLabel)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 4)
            }

            if !songs.isEmpty {
                HStack(spacing: 14) {
                    Button { player.playShuffled(songs) } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(Color.primary.opacity(0.07)))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
                    }
                    .accessibilityLabel("Shuffle")
                    Button { player.play(songs[0], in: songs) } label: {
                        Label("Play", systemImage: "play.fill")
                            .font(.bcTitle)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .foregroundStyle(Color(uiColor: .systemBackground))
                            .background(Capsule().fill(Color.primary))
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 420)
                .padding(.top, 18)
            }
        }
        .padding(.horizontal, Metrics.gutter + 8)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 18)
    }

    @ViewBuilder private var credit: some View {
        if let artist = page.creditArtistId {
            NavigationLink(value: Route.artist(artist)) {
                Text(page.credit).foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
        } else {
            Text(page.credit).foregroundStyle(.secondary)
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let kind = page.kind { parts.append(kind.capitalized) }
        if let year = page.year { parts.append(year) }
        if !songs.isEmpty {
            parts.append(String(AttributedString(localized: "^[\(songs.count) Track](inflect: true)").characters))
        }
        let minutes = songs.compactMap(\.durationSeconds).reduce(0, +) / 60
        if minutes > 0 {
            parts.append(minutes < 60
                ? String(localized: "\(minutes) min")
                : String(localized: "\(minutes / 60)h \(minutes % 60)m"))
        }
        return parts.joined(separator: " · ")
    }
}

private struct ReleaseTrackRow: View {
    let song: Song
    let number: Int?
    let isCurrent: Bool
    let isPlaying: Bool
    let palette: PagePalette

    var body: some View {
        HStack(spacing: number == nil ? 14 : Metrics.gutter) {
            if let number {
                ZStack {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .foregroundStyle(palette.accent)
                            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                            .accessibilityLabel("Now playing")
                    } else {
                        Text("\(number)")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 24, height: 52)
            } else {
                Cover(url: song.artworkURL(size: 160), cornerRadius: 8, placeholder: palette.elevated)
                    .frame(width: song.isVideo ? 92 : 52, height: 52)
                    .overlay { if isCurrent { PlayingBars(isPlaying: isPlaying) } }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.bcTitle)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.bcBody)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

struct AboutSection: View {
    let title: LocalizedStringKey
    let text: String
    var footnote: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.bcHeadline)
                .accessibilityAddTraits(.isHeader)
            if let footnote {
                Label(footnote, systemImage: "person.2.fill")
                    .font(.bcLabel)
                    .foregroundStyle(.secondary)
            }
            Button { expanded.toggle() } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(text)
                        .font(.bcBody)
                        .foregroundStyle(.secondary)
                        .lineLimit(expanded ? nil : 4)
                        .multilineTextAlignment(.leading)
                    Text(expanded ? LocalizedStringKey("Less") : LocalizedStringKey("More"))
                        .font(.bcLabel)
                        .foregroundStyle(.tint)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Metrics.gutter + 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LoadFailed: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn't load this page", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Retry", action: retry)
                .buttonStyle(.borderedProminent)
        }
        .padding(.top, 80)
    }
}
