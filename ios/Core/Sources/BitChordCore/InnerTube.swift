import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct AudioStream: Sendable {
    public enum Kind: Sendable { case hls, progressive }

    public let url: URL
    public let kind: Kind
    public let headers: [String: String]
    public let codec: String
    public let kbps: Int?
    public let client: String
    public var isVideo = false
    public var loudnessDb: Double?
}

public struct InnerTubeError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}

public struct InnerTube: Sendable {
    private static let musicOrigin = "https://music.youtube.com"
    private static let musicBase = "https://music.youtube.com/youtubei/v1"
    private static let playerURL = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"

    private static let webRemixVersion = "1.20260707.12.00"
    private static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    private static let visionUserAgent =
        "Mozilla/5.0 (Apple Vision Pro; CPU OS 2_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/2.0 Safari/605.1.15"
    private static let iosVersion = "21.26.4"
    private static let iosUserAgent =
        "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"

    private static let aacItag = 140
    private static let androidMusicVersion = "7.21.50"
    private static let songsFilter = "EgWKAQIIAWoKEAkQChAFEAMQBA=="

    public static let shared = InnerTube()

    let session: URLSession
    private let language: String
    private let region: String
    private let visitor = Visitor()
    private let auth = SessionBox()

    public init(session: URLSession = .shared, locale: Locale = .current) {
        self.session = session
        language = locale.language.languageCode?.identifier ?? "en"
        region = locale.region?.identifier ?? "US"
    }

    public func searchSongs(_ query: String) async throws -> [Song] {
        let response = try await postMusic("search", ["query": query, "params": Self.songsFilter], signed: false)
        return Parser.searchSongs(response)
    }

    public func setCredentials(_ credentials: Credentials?) async {
        await auth.set(credentials)
    }

    public func account() async throws -> Account {
        guard let account = Parser.account(try await postMusic("account/account_menu", [:])) else {
            throw InnerTubeError(message: "YouTube Music did not say who is signed in.")
        }
        return account
    }

    public func radio(for videoId: String) async throws -> [Song] {
        let response = try await postMusic("next", [
            "videoId": videoId,
            "playlistId": "RDAMVM\(videoId)",
            "isAudioOnly": true,
        ])
        return Parser.watchQueue(response)
    }

    public func home() async throws -> HomeFeed {
        async let core = homePage("FEmusic_home")
        async let releases = try? homePage("FEmusic_new_releases")
        async let explore = try? homePage("FEmusic_explore")
        let feed = try await core
        var shelves = feed.shelves.withoutRepeats(of: [])
        for supplement in await [releases, explore] {
            guard let supplement else { continue }
            shelves += supplement.shelves.withoutRepeats(of: shelves)
        }
        return HomeFeed(shelves: shelves, continuation: feed.continuation)
    }

    private func homePage(_ browseId: String) async throws -> HomeFeed {
        let response = try await browse(browseId)
        return HomeFeed(shelves: Parser.home(response), continuation: Parser.continuationToken(response))
    }

    public func moreHome(_ token: String, after shown: [Shelf]) async throws -> HomeFeed {
        let response = try await browseContinuation(token)
        return HomeFeed(
            shelves: Parser.homeContinuation(response).withoutRepeats(of: shown),
            continuation: Parser.continuationToken(response)
        )
    }

    public func release(_ browseId: String) async throws -> ReleasePage {
        let response = try await browse(browseId)
        guard let page = Parser.release(response, browseId: browseId) else {
            throw InnerTubeError(message: "YouTube Music sent an empty page.")
        }
        guard page.isAlbum, let playlistId = Parser.albumPlaylistId(response) else { return page }
        let id = playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)"
        guard let playlist = try? await browse(id) else { return page }
        let listing = SongPage(songs: Parser.songs(playlist, credit: page.credit), continuation: Parser.continuationToken(playlist))
        guard listing.songs.count >= page.songs.count || listing.continuation != nil else { return page }
        return page.replacingSongs(with: listing)
    }

    public func moreSongs(_ token: String, credit: String? = nil) async throws -> SongPage {
        let response = try await browseContinuation(token)
        return SongPage(songs: Parser.songs(response, credit: credit), continuation: Parser.continuationToken(response))
    }

    public func artist(_ browseId: String) async throws -> ArtistPage {
        guard let page = Parser.artist(try await browse(browseId), browseId: browseId) else {
            throw InnerTubeError(message: "YouTube Music sent an empty page.")
        }
        return page
    }

    private func browse(_ browseId: String) async throws -> JSON {
        try await postMusic("browse", ["browseId": browseId])
    }

    private func browseContinuation(_ token: String) async throws -> JSON {
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? token
        return try await postMusic(
            "browse",
            ["continuation": token],
            query: "&ctoken=\(encoded)&continuation=\(encoded)&type=next"
        )
    }

    public func stream(for videoId: String) async throws -> AudioStream {
        var refusals: [String] = []

        var vision = try await visionPlayer(videoId)
        if Parser.refusal(vision) != nil {
            await visitor.discard()
            vision = try await visionPlayer(videoId)
        }
        if let refusal = Parser.refusal(vision) {
            refusals.append(refusal)
        } else {
            let progressive = Parser.adaptiveURL(vision, itag: Self.aacItag).map {
                AudioStream(
                    url: $0, kind: .progressive, headers: ["User-Agent": Self.visionUserAgent],
                    codec: "AAC-LC", kbps: 128, client: "VISIONOS"
                )
            }
            let loudness = Parser.adaptiveLoudness(vision, itag: Self.aacItag)
            if var stream = try await hlsAudio(vision, userAgent: Self.visionUserAgent, client: "VISIONOS", preferring: progressive) {
                stream.loudnessDb = loudness
                return stream
            }
            if var progressive {
                progressive.loudnessDb = loudness
                return progressive
            }
        }

        let ios = try await player(videoId, client: [
            "clientName": "IOS",
            "clientVersion": Self.iosVersion,
            "deviceMake": "Apple",
            "deviceModel": "iPhone16,2",
            "osName": "iPhone",
            "osVersion": "18.3.2.22D82",
        ], headers: [
            "User-Agent": Self.iosUserAgent,
            "X-YouTube-Client-Name": "5",
            "X-YouTube-Client-Version": Self.iosVersion,
        ])
        if let refusal = Parser.refusal(ios) {
            refusals.append(refusal)
        } else if let stream = try await hlsAudio(ios, userAgent: Self.iosUserAgent, client: "IOS") {
            return stream
        }

        throw InnerTubeError(message: refusals.first ?? "YouTube offered no stream this app can play.")
    }

    private func visionPlayer(_ videoId: String) async throws -> JSON {
        try await player(videoId, client: [
            "clientName": "VISIONOS",
            "clientVersion": "0.1",
            "osName": "VISION_OS",
            "deviceModel": "RealityDevice14,1",
            "platform": "MOBILE",
        ], headers: ["User-Agent": Self.visionUserAgent])
    }

    private func hlsAudio(_ response: JSON, userAgent: String, client: String, preferring progressive: AudioStream? = nil) async throws -> AudioStream? {
        guard let master = Parser.hlsManifest(response) else { return nil }
        let playlist = try await get(master, userAgent: userAgent)
        if Parser.hasWideVideo(master: playlist) {
            return AudioStream(
                url: master, kind: .hls, headers: [:],
                codec: "H.264 + AAC", kbps: nil, client: client, isVideo: true
            )
        }
        if let progressive { return progressive }
        guard let audio = Parser.audioRendition(master: playlist) else { return nil }
        let (codec, kbps): (String, Int?) = switch audio.group {
        case 233: ("HE-AAC", 48)
        case 234: ("AAC-LC", 128)
        default: ("AAC", nil)
        }
        return AudioStream(url: audio.url, kind: .hls, headers: [:], codec: codec, kbps: kbps, client: client)
    }

    func postMobile(_ endpoint: String, _ fields: JSON) async throws -> JSON {
        var body = fields
        var client: JSON = await clientContext([
            "clientName": "ANDROID_MUSIC",
            "clientVersion": Self.androidMusicVersion,
        ])
        client["androidSdkVersion"] = 34
        body["context"] = ["client": client]
        return try await post("\(Self.musicBase)/\(endpoint)?prettyPrint=false", headers: [
            "User-Agent": "com.google.android.apps.youtube.music/\(Self.androidMusicVersion) (Linux; U; Android 14) gzip",
            "X-YouTube-Client-Name": "21",
            "X-YouTube-Client-Version": Self.androidMusicVersion,
        ], body: body)
    }

    private func player(_ videoId: String, client: [String: String], headers: [String: String]) async throws -> JSON {
        try await post(Self.playerURL, headers: headers, body: [
            "context": ["client": await clientContext(client)],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true,
        ])
    }

    func postMusic(_ endpoint: String, _ fields: JSON, query: String = "", signed: Bool = true) async throws -> JSON {
        let credentials = signed ? await auth.credentials : nil
        var body = fields
        var context: JSON = ["client": await clientContext([
            "clientName": "WEB_REMIX",
            "clientVersion": Self.webRemixVersion,
        ], credentials: credentials)]
        if let user = credentials?.dataSyncId {
            context["user"] = ["onBehalfOfUser": user]
        }
        body["context"] = context
        var headers = [
            "User-Agent": Self.webUserAgent,
            "Origin": Self.musicOrigin,
            "Referer": "\(Self.musicOrigin)/",
            "X-Origin": Self.musicOrigin,
            "X-YouTube-Client-Name": "67",
            "X-YouTube-Client-Version": Self.webRemixVersion,
        ]
        if let credentials {
            headers["Cookie"] = credentials.cookie
            headers["X-Goog-AuthUser"] = credentials.authUser ?? "0"
            headers["X-Goog-PageId"] = credentials.pageId
            headers["Authorization"] = credentials.authorization(origin: Self.musicOrigin)
        }
        return try await post("\(Self.musicBase)/\(endpoint)?prettyPrint=false\(query)", headers: headers, body: body)
    }

    private func clientContext(_ client: [String: String], credentials: Credentials? = nil) async -> [String: String] {
        var context = client
        context["hl"] = language
        context["gl"] = region
        if let visitorData = credentials?.visitorData {
            context["visitorData"] = visitorData
        } else {
            context["visitorData"] = try? await visitor.id(minting: mintVisitorID)
        }
        return context
    }

    @Sendable private func mintVisitorID() async throws -> String {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/sw.js_data")!, timeoutInterval: 20)
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        let body = String(decoding: try await send(request), as: UTF8.self)
        guard let range = body.range(of: #"Cg[A-Za-z0-9_%-]{40,}"#, options: .regularExpression) else {
            throw InnerTubeError(message: "YouTube gave no visitor id.")
        }
        return String(body[range])
    }

    private func post(_ url: String, headers: [String: String], body: JSON) async throws -> JSON {
        guard let target = URL(string: url) else { throw InnerTubeError(message: "Bad URL: \(url)") }
        var request = URLRequest(url: target, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await send(request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? JSON else {
            throw InnerTubeError(message: "YouTube answered with something other than JSON.")
        }
        return json
    }

    private func get(_ url: URL, userAgent: String) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return String(decoding: try await send(request), as: UTF8.self)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw InnerTubeError(message: "YouTube answered HTTP \(status).")
        }
        return data
    }
}

private actor Visitor {
    private var current: String?

    func id(minting mint: @Sendable () async throws -> String) async throws -> String {
        if let current { return current }
        let fresh = try await mint()
        current = fresh
        return fresh
    }

    func discard() { current = nil }
}
