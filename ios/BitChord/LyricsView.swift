import BitChordCore
import SwiftUI

struct LyricsView: View {
    @Environment(Player.self) private var player

    var body: some View {
        Group {
            switch player.lyrics {
            case .idle, .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Loading")
            case .missing:
                ContentUnavailableView(
                    "No lyrics for this song",
                    systemImage: "quote.bubble",
                    description: Text("YouTube Music and LRCLIB don't have lyrics for it.")
                )
            case .loaded(let lyrics):
                LyricLines(lyrics: lyrics)
            }
        }
        .task(id: player.current?.videoId) { player.loadLyricsIfNeeded() }
    }
}

private struct LyricLines: View {
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lyrics: Lyrics
    @State private var userScrolledAt = Date.distantPast

    private static let falloffAlpha: [Double] = [1, 0.78, 0.66, 0.56, 0.5]
    private static let falloffBlur: [CGFloat] = [0, 1, 1, 1.7, 2.4]

    var body: some View {
        let active = lyrics.activeIndex(at: player.elapsed)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: lyrics.isSynced ? 22 : 14) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                        row(line, index: index, active: active)
                            .id(index)
                    }
                    Text("Lyrics: \(lyrics.source)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 20)
                }
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in userScrolledAt = .now })
            .onChange(of: active) { _, index in
                guard let index, Date.now.timeIntervalSince(userScrolledAt) > 3 else { return }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.1)) {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0, y: 0.3))
                }
            }
            .onAppear {
                if let active { proxy.scrollTo(active, anchor: UnitPoint(x: 0, y: 0.3)) }
            }
        }
    }

    @ViewBuilder private func row(_ line: LyricLine, index: Int, active: Int?) -> some View {
        let distance = active.map { min(abs(index - $0), Self.falloffAlpha.count - 1) }
        let alpha = lyrics.isSynced ? Self.falloffAlpha[distance ?? Self.falloffAlpha.count - 1] : 0.85
        let blur = lyrics.isSynced && !reduceMotion ? Self.falloffBlur[distance ?? Self.falloffBlur.count - 1] : 0
        let label = Group {
            if line.text.isEmpty {
                Image(systemName: "ellipsis")
                    .font(.title2.weight(.bold))
                    .accessibilityLabel("Instrumental")
            } else {
                Text(line.text)
                    .font(lyrics.isSynced ? .title.weight(.bold) : .title2.weight(.bold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .opacity(alpha)
        .blur(radius: blur)
        .scaleEffect(distance == 0 ? 1 : 0.97, anchor: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: distance)

        if let time = line.time {
            Button { player.seek(to: time) } label: { label }
                .buttonStyle(.plain)
                .accessibilityAddTraits(distance == 0 ? .isSelected : [])
        } else {
            label
        }
    }
}
