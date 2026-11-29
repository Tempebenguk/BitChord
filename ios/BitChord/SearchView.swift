import BitChordCore
import SwiftUI

struct SearchView: View {
    @Environment(Player.self) private var player
    @State private var query = ""
    @State private var submitted = ""
    @State private var state: LoadState = .idle

    enum LoadState {
        case idle, loading, loaded([Song]), failed(String)
    }

    var body: some View {
        content
            .navigationTitle("Search")
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Songs on YouTube Music"
            )
            .onSubmit(of: .search) {
                submitted = query.trimmingCharacters(in: .whitespaces)
            }
            .task(id: submitted) {
                await search(submitted)
            }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .idle:
            ContentUnavailableView(
                "Search for a song",
                systemImage: "music.magnifyingglass",
                description: Text("Playing one starts a radio of tracks like it.")
            )
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Search didn't go through", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Search again") { Task { await search(submitted) } }
                    .buttonStyle(.borderedProminent)
            }
        case .loaded(let songs) where songs.isEmpty:
            ContentUnavailableView.search(text: submitted)
        case .loaded(let songs):
            List(songs) { song in
                Button {
                    player.play(song)
                } label: {
                    SongRow(
                        song: song,
                        isCurrent: player.current?.id == song.id,
                        isPlaying: player.isPlaying
                    )
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
    }

    private func search(_ text: String) async {
        guard !text.isEmpty else {
            state = .idle
            return
        }
        state = .loading
        do {
            state = .loaded(try await InnerTube.shared.searchSongs(text))
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
