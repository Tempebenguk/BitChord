import BitChordCore
import SwiftUI

struct MiniPlayer: View {
    @Environment(Player.self) private var player
    let open: () -> Void

    var body: some View {
        if let song = player.current {
            HStack(spacing: 4) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Cover(url: song.artworkURL(size: 120), cornerRadius: 6)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if let error = player.errorMessage {
                                Label(error, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.brand)
                                    .lineLimit(1)
                            } else {
                                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(song.title), \(song.artist)")
                .accessibilityHint("Opens the player")

                PlayPauseButton(size: 22)
                Button(action: player.next) {
                    Image(systemName: "forward.fill").font(.system(size: 20))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next track")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .background(.bar)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.brand)
                    .frame(height: 2)
                    .scaleEffect(x: progress, anchor: .leading)
                    .accessibilityHidden(true)
            }
        }
    }

    private var progress: CGFloat {
        player.duration > 0 ? min(1, player.elapsed / player.duration) : 0
    }
}

struct PlayPauseButton: View {
    @Environment(Player.self) private var player
    let size: CGFloat

    var body: some View {
        Button(action: player.togglePlayback) {
            ZStack {
                if player.isBuffering {
                    ProgressView()
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: max(44, size * 2), height: max(44, size * 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.isPlaying ? Text("Pause") : Text("Play"))
    }
}

struct NowPlayingView: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrubbing: Double?
    @State private var showsLyrics = false
    @State private var showsOutput = false
    @State private var pendingQueueScroll = false

    private static let upNextAnchor = "up-next"

    var body: some View {
        Group {
            if showsLyrics, let song = player.current {
                lyricsLayout(song)
            } else {
                coverLayout
            }
        }
        .foregroundStyle(.white, .white.opacity(0.75))
        .tint(.white)
        .background(backdrop.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showsOutput) {
            AudioOutputSheet()
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.down")
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Close player")
        .padding(.leading, -10)
    }

    private var coverLayout: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    closeButton
                    if let song = player.current {
                        track(song)
                        scrubber.padding(.top, 24)
                        controls.padding(.top, 8)
                        bottomRow.padding(.top, 20)
                        upNext
                    } else {
                        ContentUnavailableView("Nothing is playing", systemImage: "music.note")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .task(id: pendingQueueScroll) {
                guard pendingQueueScroll else { return }
                try? await Task.sleep(for: .milliseconds(60))
                withAnimation { proxy.scrollTo(Self.upNextAnchor, anchor: .top) }
                pendingQueueScroll = false
            }
        }
    }

    private func lyricsLayout(_ song: Song) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            closeButton
            HStack(spacing: 12) {
                Cover(url: song.artworkURL(size: 160), cornerRadius: 8)
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.bcTitle).lineLimit(1)
                    Text(song.artist).font(.bcBody).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            LyricsView()
                .frame(maxHeight: .infinity)
            scrubber
            controls.padding(.top, 4)
            bottomRow.padding(.top, 12)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private var bottomRow: some View {
        VStack(spacing: 6) {
            HStack {
                Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { showsLyrics.toggle() } } label: {
                    Image(systemName: showsLyrics ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(showsLyrics ? Text("Close lyrics") : Text("Lyrics"))
                Spacer()
                Button { showsOutput = true } label: {
                    Image(systemName: player.output.symbol == "iphone" ? "airplayaudio" : player.output.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 64, height: 40)
                        .background(Capsule().fill(.white.opacity(0.14)))
                }
                .accessibilityLabel("Audio output")
                Spacer()
                Button {
                    if showsLyrics {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { showsLyrics = false }
                    }
                    pendingQueueScroll = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Up Next")
            }
            .buttonStyle(.plain)
            Button { showsOutput = true } label: {
                Text(player.output.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Playing on \(player.output.name)"))
        }
    }

    @ViewBuilder private func track(_ song: Song) -> some View {
        if player.isVideo {
            VideoSurface()
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                .padding(.top, 12)
                .padding(.bottom, 32)
        } else {
            Cover(url: song.artworkURL(size: 544), cornerRadius: 12)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1 : 0.84)
                .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25), value: player.isPlaying)
                .padding(.top, 12)
                .padding(.bottom, 32)
        }

        Text(song.title)
            .font(.title2.weight(.bold))
            .lineLimit(2)
        Text(song.artist)
            .font(.title3)
            .foregroundStyle(.secondary)
            .lineLimit(1)

        if let error = player.errorMessage {
            HStack(alignment: .firstTextBaseline) {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                Spacer()
                Button("Try again", action: player.resume)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.top, 16)
        }
    }

    private var scrubber: some View {
        let position = scrubbing ?? player.elapsed
        let length = max(player.duration, 1)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { min(position, length) }, set: { scrubbing = $0 }),
                in: 0...length,
                onEditingChanged: { editing in
                    if !editing, let target = scrubbing {
                        player.seek(to: target)
                        scrubbing = nil
                    }
                }
            )
            .disabled(player.duration == 0)
            .accessibilityLabel("Position")
            .accessibilityValue("\(clock(position)) of \(clock(player.duration))")

            HStack {
                Text(clock(position))
                Spacer()
                Text("-" + clock(max(0, player.duration - position)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private var controls: some View {
        HStack {
            Spacer()
            Button(action: player.previous) {
                Image(systemName: "backward.fill").font(.system(size: 30)).frame(width: 64, height: 64)
            }
            .accessibilityLabel("Previous track")
            Spacer()
            PlayPauseButton(size: 44)
            Spacer()
            Button(action: player.next) {
                Image(systemName: "forward.fill").font(.system(size: 30)).frame(width: 64, height: 64)
            }
            .accessibilityLabel("Next track")
            Spacer()
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var upNext: some View {
        Text("Up Next")
            .font(.title3.weight(.bold))
            .padding(.top, 40)
            .padding(.bottom, 8)
            .id(Self.upNextAnchor)

        if !player.upNext.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(player.upNext) { song in
                    Button { player.jump(to: song) } label: {
                        SongRow(song: song).padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        switch player.radio {
        case .loading:
            HStack(spacing: 12) {
                ProgressView()
                Text("Finding tracks like this one").foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        case .failed:
            HStack(alignment: .firstTextBaseline) {
                Text("Couldn't load what plays next.").foregroundStyle(.secondary)
                Spacer()
                Button("Try again", action: player.retryRadio).font(.body.weight(.semibold))
            }
            .padding(.vertical, 8)
        case .idle where player.upNext.isEmpty:
            Text("Nothing queued after this track.")
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        case .idle:
            EmptyView()
        }
    }

    private var backdrop: some View {
        let top = player.artworkTint?.darkened(0.65) ?? Color(white: 0.16)
        let bottom = player.artworkTint?.darkened(0.85) ?? Color(white: 0.06)
        return LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: player.artworkTint)
    }
}
