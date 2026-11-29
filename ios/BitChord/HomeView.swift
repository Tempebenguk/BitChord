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
    @ObservationIgnored private var loadedSession: Int?

    func load(session: Int) async {
        guard loadedSession != session else { return }
        if loadedSession != nil {
            shelves = []
            continuation = nil
        }
        loadedSession = session
        await refresh()
    }

    func refresh() async {
        if shelves.isEmpty { state = .loading }
        do {
            let feed = try await InnerTube.shared.home()
            shelves = feed.shelves
            continuation = feed.continuation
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
    @Environment(AccountStore.self) private var accounts
    @State private var model = HomeModel()
    @State private var showsLogin = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Image("Wordmark")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 31)
                        .foregroundStyle(.primary)
                        .accessibilityLabel("BitChord")
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    AvatarButton()
                        .padding(.trailing, -6)
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)
                .padding(.bottom, accounts.isSignedIn ? 22 : 6)

                if accounts.sessionKey != nil, !accounts.isSignedIn {
                    SignInBanner { showsLogin = true }
                        .padding(.bottom, 14)
                }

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
        .task(id: accounts.sessionKey) {
            guard let session = accounts.sessionKey else { return }
            await model.load(session: session)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showsLogin) {
            LoginView()
        }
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
