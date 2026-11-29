import BitChordCore
import SwiftUI
import UIKit
import WebKit

struct LoginView: View {
    @Environment(AccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var browser = LoginBrowser()
    @State private var isSaving = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            BrowserView(webView: browser.webView)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if browser.isLoading {
                        ProgressView().padding(.top, 12)
                    }
                }
                .navigationTitle("Sign in to YouTube Music")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if isSaving {
                            ProgressView()
                        } else {
                            Button("Done") { Task { await finish() } }
                                .disabled(!browser.isOnMusic)
                        }
                    }
                }
                .alert("Couldn't sign in", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(problem ?? "")
                }
        }
        .interactiveDismissDisabled(isSaving)
        .task { browser.start() }
    }

    private func finish() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await accounts.signIn(try await browser.capture())
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

@MainActor @Observable
final class LoginBrowser: NSObject, WKNavigationDelegate {
    struct NotReady: LocalizedError {
        var errorDescription: String? {
            String(localized: "Finish signing in first, then tap Done.")
        }
    }

    @ObservationIgnored let webView: WKWebView
    private(set) var isOnMusic = false
    private(set) var isLoading = true

    private static let musicHost = "music.youtube.com"
    private static let loginURL = URL(string: "https://accounts.google.com/ServiceLogin?ltmpl=music&service=youtube&prompt=select_account&continue=https%3A%2F%2Fmusic.youtube.com%2F")!

    private static let probe = """
    try {
      if (!window.ytcfg || !window.ytcfg.get) return null;
      const get = (key) => {
        const value = window.ytcfg.get(key);
        return (value === undefined || value === null || value === '') ? null : String(value);
      };
      return {
        loggedIn: String(!!window.ytcfg.get('LOGGED_IN')),
        pageId: get('DELEGATED_SESSION_ID'),
        dataSyncId: get('DATASYNC_ID'),
        authUser: get('SESSION_INDEX'),
        visitorData: get('VISITOR_DATA')
      };
    } catch (e) {
      return null;
    }
    """

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        let version = UIDevice.current.systemVersion.replacingOccurrences(of: ".", with: "_")
        let major = UIDevice.current.systemVersion.split(separator: ".").first ?? "17"
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS \(version) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
        webView.navigationDelegate = self
    }

    func start() {
        guard webView.url == nil, !webView.isLoading else { return }
        webView.load(URLRequest(url: Self.loginURL))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        isOnMusic = webView.url?.host == Self.musicHost
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func capture() async throws -> Credentials {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        var seen = Set<String>()
        let header = cookies
            .filter { cookie in
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return Self.musicHost == domain || Self.musicHost.hasSuffix("." + domain)
            }
            .filter { seen.insert($0.name).inserted }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
        guard
            let config = try await webView.callAsyncJavaScript(Self.probe, arguments: [:], in: nil, contentWorld: .page) as? [String: Any],
            config["loggedIn"] as? String == "true"
        else { throw NotReady() }
        let credentials = Credentials(
            cookie: header,
            authUser: config["authUser"] as? String,
            pageId: config["pageId"] as? String,
            dataSyncId: config["dataSyncId"] as? String,
            visitorData: config["visitorData"] as? String
        )
        guard credentials.canSign else { throw NotReady() }
        return credentials
    }
}

private struct BrowserView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
