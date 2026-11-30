import BitChordCore
import SwiftUI

@main
struct BitChordApp: App {
    @State private var player: Player
    @State private var accounts = AccountStore()
    @State private var equalizer: EqualizerStore

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 256 << 20)
        let player = Player()
        _player = State(initialValue: player)
        _equalizer = State(initialValue: EqualizerStore(engine: player.dsp))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(player)
                .environment(accounts)
                .environment(equalizer)
                .tint(.brand)
        }
    }
}

struct RootView: View {
    @Environment(Player.self) private var player
    @State private var showsNowPlaying = false

    var body: some View {
        TabView {
            tab { HomeView() }
                .tabItem { Label("Home", systemImage: "house.fill") }
            tab { SearchView() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
        }
        .sheet(isPresented: $showsNowPlaying) {
            NowPlayingView()
        }
    }

    private func tab(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack {
            content().browseDestinations()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if player.current != nil {
                MiniPlayer { showsNowPlaying = true }
            }
        }
    }
}

struct SongRow: View {
    let song: Song
    var isCurrent = false
    var isPlaying = false

    var body: some View {
        HStack(spacing: 14) {
            Cover(url: song.artworkURL(size: 160), cornerRadius: 8)
                .frame(width: song.isVideo ? 92 : 52, height: 52)
                .overlay { if isCurrent { PlayingBars(isPlaying: isPlaying) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.bcTitle)
                    .lineLimit(1)
                Text([song.artist, song.album].compactMap { $0 }.joined(separator: " · "))
                    .font(.bcBody)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

struct PlayingBars: View {
    let isPlaying: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(.black.opacity(0.45))
            .overlay {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, isActive: isPlaying)
            }
            .accessibilityLabel("Now playing")
    }
}

struct Cover: View {
    let url: URL?
    let cornerRadius: CGFloat
    var placeholder: Color = Color(uiColor: .secondarySystemFill)
    var bordered = true

    var body: some View {
        Rectangle()
            .fill(placeholder)
            .overlay {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil || url == nil {
                        Image(systemName: "music.note")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .thumbnailBorder(bordered ? cornerRadius : nil)
        .accessibilityHidden(true)
    }
}
