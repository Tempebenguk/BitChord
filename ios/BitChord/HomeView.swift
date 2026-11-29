import BitChordCore
import Observation
import SwiftUI

@MainActor @Observable
final class HomeModel {
    enum Phase { case loading, loaded, failed(String) }

    private(set) var state: Phase = .loading
    private(set) var shelves: [Shelf] = []
    private(set) var isLoadingMore = false
    @ObservationIgnored private var continuation: String?
    @ObservationIgnored private var hasLoaded = false

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    func refresh() async {
        if shelves.isEmpty { state = .loading }
        do {
            let feed = try await InnerTube.shared.home()
            shelves = feed.shelves
            continuation = feed.continuation
            hasLoaded = true
            state = .loaded
        } catch is CancellationError {
        } catch {
            if shelves.isEmpty { state = .failed(error.localizedDescription) }
        }
    }

    func loadMore() async {
        guard !isLoadingMore, let token = continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await InnerTube.shared.moreHome(token, after: shelves) else { return }
        shelves += page.shelves
        continuation = page.continuation
    }
}

struct HomeView: View {
    @State private var model = HomeModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Image("Wordmark")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 31)
                    .foregroundStyle(.primary)
                    .accessibilityLabel("BitChord")
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.top, 8)
                    .padding(.bottom, 22)

                switch model.state {
                case .loading:
                    HomeSkeleton()
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Couldn't load Home", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Retry") { Task { await model.refresh() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                case .loaded:
                    ForEach(model.shelves) { shelf in
                        ShelfSection(shelf: shelf)
                            .padding(.bottom, 26)
                    }
                    Color.clear
                        .frame(height: 1)
                        .task(id: model.shelves.count) { await model.loadMore() }
                    if model.isLoadingMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                }
            }
        }
        .refreshable { await model.refresh() }
        .task { await model.loadIfNeeded() }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct HomeSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(0..<3, id: \.self) { section in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 4)
                        .frame(width: 140, height: 16)
                        .padding(.horizontal, Metrics.gutter)
                    if section == 0 {
                        VStack(spacing: 8) {
                            ForEach(0..<Metrics.rowsPerColumn, id: \.self) { _ in
                                HStack(spacing: 12) {
                                    RoundedRectangle(cornerRadius: 7).frame(width: 48, height: 48)
                                    VStack(alignment: .leading, spacing: 6) {
                                        RoundedRectangle(cornerRadius: 4).frame(width: 160, height: 14)
                                        RoundedRectangle(cornerRadius: 4).frame(width: 100, height: 12)
                                    }
                                    Spacer()
                                }
                            }
                        }
                        .padding(.horizontal, Metrics.gutter)
                    } else {
                        HStack(spacing: 14) {
                            ForEach(0..<3, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 8) {
                                    RoundedRectangle(cornerRadius: 12).frame(width: Metrics.cardWidth, height: Metrics.cardWidth)
                                    RoundedRectangle(cornerRadius: 4).frame(width: 110, height: 14)
                                    RoundedRectangle(cornerRadius: 4).frame(width: 80, height: 12)
                                }
                            }
                        }
                        .padding(.horizontal, Metrics.gutter)
                    }
                }
            }
        }
        .foregroundStyle(Color(uiColor: .tertiarySystemFill))
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}
