import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct LyricLine: Hashable, Sendable {
    public let time: TimeInterval?
    public let text: String

    public init(time: TimeInterval?, text: String) {
        self.time = time
        self.text = text
    }
}

public struct Lyrics: Sendable {
    public let lines: [LyricLine]
    public let source: String

    public var isSynced: Bool { lines.contains { $0.time != nil } }

    public func activeIndex(at time: TimeInterval) -> Int? {
        guard isSynced else { return nil }
        return lines.lastIndex { ($0.time ?? .infinity) <= time + 0.15 }
    }
}

extension InnerTube {
    public func lyrics(for song: Song, duration: TimeInterval) async -> Lyrics? {
        let youtube = try? await youtubeLyrics(videoId: song.videoId)
        if let youtube, youtube.isSynced { return youtube }
        if let synced = try? await LRCLib.synced(title: song.title, artist: song.artist, duration: duration, session: session) {
            return synced
        }
        return youtube
    }

    private func youtubeLyrics(videoId: String) async throws -> Lyrics? {
        let next = try await postMusic("next", ["videoId": videoId])
        guard let endpoint = Parser.lyricsEndpoint(next) else { return nil }
        var fields: JSON = ["browseId": endpoint.browseId]
        if let params = endpoint.params { fields["params"] = params }
        let page = try await postMobile("browse", fields)
        return Parser.lyrics(page)
    }
}

enum LRCLib {
    private static let base = "https://lrclib.net/api"
    private static let agent = "BitChord iOS (https://github.com/kushagrasinghx/BitChord)"

    static func synced(title: String, artist: String, duration: TimeInterval, session: URLSession) async throws -> Lyrics? {
        let title = clean(title), artist = clean(artist)
        let seconds = Int(duration.rounded())
        if seconds > 0,
           let exact = try await get("get", ["track_name": title, "artist_name": artist, "duration": "\(seconds)"], session) as? [String: Any],
           let lrc = exact["syncedLyrics"] as? String,
           let lyrics = parse(lrc) {
            return lyrics
        }
        guard let hits = try await get("search", ["track_name": title, "artist_name": artist], session) as? [[String: Any]] else {
            return nil
        }
        let best = hits
            .filter { ($0["syncedLyrics"] as? String)?.isEmpty == false }
            .min { abs(($0["duration"] as? Double ?? 0) - Double(seconds)) < abs(($1["duration"] as? Double ?? 0) - Double(seconds)) }
        return (best?["syncedLyrics"] as? String).flatMap(parse)
    }

    static func parse(_ lrc: String) -> Lyrics? {
        var lines: [LyricLine] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var stamps: [TimeInterval] = []
            while let stamp = rest.range(of: #"^\[(\d{1,2}):(\d{2})[.:](\d{2,3})\]"#, options: .regularExpression) {
                let digits = rest[stamp].dropFirst().dropLast()
                    .split(whereSeparator: { $0 == ":" || $0 == "." })
                if digits.count == 3, let minutes = Double(digits[0]), let seconds = Double(digits[1]), let fraction = Double(digits[2]) {
                    stamps.append(minutes * 60 + seconds + fraction / (digits[2].count == 2 ? 100 : 1000))
                }
                rest = rest[stamp.upperBound...]
            }
            let text = String(rest)
                .replacingOccurrences(of: #"<\d{1,3}:\d{2}[.:]\d{2,3}>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "<R>", with: "")
                .trimmingCharacters(in: .whitespaces)
            lines += stamps.map { LyricLine(time: $0, text: text) }
        }
        lines.sort { ($0.time ?? 0) < ($1.time ?? 0) }
        let kept = lines.enumerated().filter { index, line in
            guard line.text.isEmpty, index + 1 < lines.count else { return true }
            return (lines[index + 1].time ?? 0) - (line.time ?? 0) >= 4
        }.map(\.element)
        guard kept.contains(where: { !$0.text.isEmpty }) else { return nil }
        return Lyrics(lines: kept, source: "LRCLIB")
    }

    static func clean(_ text: String) -> String {
        let stripped = text
            .replacingOccurrences(
                of: #"\((?:from|feat\.?|official|lyrical|video|audio|remix)[^)]*\)|\[[^\]]*\]|\b(?:official (?:video|audio|music video)|lyrical|full song|4k video)\b"#,
                with: " ",
                options: [.regularExpression, .caseInsensitive]
            )
            .components(separatedBy: " | ").first ?? text
        let collapsed = stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? text : collapsed
    }

    private static func get(_ endpoint: String, _ query: [String: String], _ session: URLSession) async throws -> Any? {
        var components = URLComponents(string: "\(base)/\(endpoint)")
        components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try JSONSerialization.jsonObject(with: data)
    }
}

extension Parser {
    static func lyricsEndpoint(_ next: JSON) -> (browseId: String, params: String?)? {
        collect("tabRenderer", in: next)
            .flatMap { collect("browseEndpoint", in: $0) }
            .first { $0.str("browseId")?.hasPrefix("MPLY") == true }
            .flatMap { endpoint in endpoint.str("browseId").map { ($0, endpoint.str("params")) } }
    }

    static func lyrics(_ page: JSON) -> Lyrics? {
        if let timed = firstArray("timedLyricsData", in: page) {
            let lines = timed.compactMap { $0 as? JSON }.compactMap { line -> LyricLine? in
                guard
                    let text = line.str("lyricLine")?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
                    let start = line.obj("cueRange")?.str("startTimeMilliseconds").flatMap(Double.init)
                else { return nil }
                return LyricLine(time: start / 1000, text: text)
            }
            if !lines.isEmpty {
                return Lyrics(lines: lines.sorted { ($0.time ?? 0) < ($1.time ?? 0) }, source: "YouTube Music")
            }
        }
        guard let shelf = collect("musicDescriptionShelfRenderer", in: page).first else { return nil }
        let lines = text(shelf.obj("description"))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { LyricLine(time: nil, text: $0) }
        return lines.isEmpty ? nil : Lyrics(lines: lines, source: "YouTube Music")
    }

    static func firstArray(_ name: String, in node: Any) -> [Any]? {
        if let object = node as? JSON {
            if let match = object[name] as? [Any] { return match }
            for value in object.values {
                if let found = firstArray(name, in: value) { return found }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let found = firstArray(name, in: value) { return found }
            }
        }
        return nil
    }
}
