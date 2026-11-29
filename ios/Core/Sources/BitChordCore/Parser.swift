import Foundation

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func obj(_ key: String) -> JSON? { self[key] as? JSON }
    func arr(_ key: String) -> [Any] { self[key] as? [Any] ?? [] }
    func str(_ key: String) -> String? { self[key] as? String }
}

enum Parser {
    private static let typeWords: Set<String> = ["song", "video", "episode"]

    static func searchSongs(_ response: JSON) -> [Song] {
        unique(collect("musicResponsiveListItemRenderer", in: response).compactMap(listItem))
    }

    private static func listItem(_ renderer: JSON) -> Song? {
        let playEndpoint = renderer.obj("overlay")?.obj("musicItemThumbnailOverlayRenderer")?.obj("content")?
            .obj("musicPlayButtonRenderer")?.obj("playNavigationEndpoint")?.obj("watchEndpoint")
        guard let videoId = renderer.obj("playlistItemData")?.str("videoId") ?? playEndpoint?.str("videoId") else {
            return nil
        }
        let columns = renderer.arr("flexColumns").compactMap {
            ($0 as? JSON)?.obj("musicResponsiveListItemFlexColumnRenderer")?.obj("text")
        }
        let title = text(columns.first)
        guard !title.isEmpty else { return nil }

        let subtitleRuns = columns.count > 1 ? columns[1].arr("runs").compactMap { $0 as? JSON } : []
        let parts = text(columns.count > 1 ? columns[1] : nil)
            .components(separatedBy: " • ")
            .filter { !$0.isEmpty }
        let artist = parts.first { !typeWords.contains($0.lowercased()) && !isDuration($0) }
        return Song(
            videoId: videoId,
            title: title,
            artist: artist ?? "Unknown artist",
            album: runText(subtitleRuns, pageType: "MUSIC_PAGE_TYPE_ALBUM"),
            durationText: parts.last.flatMap { isDuration($0) ? $0 : nil },
            thumbnailURL: lastThumbnail(
                renderer.obj("thumbnail")?.obj("musicThumbnailRenderer")?.obj("thumbnail")
            )
        )
    }

    static func watchQueue(_ response: JSON) -> [Song] {
        unique(collect("playlistPanelVideoRenderer", in: response).compactMap(panelItem))
    }

    private static func panelItem(_ renderer: JSON) -> Song? {
        guard let videoId = renderer.str("videoId") else { return nil }
        let title = text(renderer.obj("title"))
        guard !title.isEmpty else { return nil }
        let runs = renderer.obj("longBylineText")?.arr("runs").compactMap { $0 as? JSON } ?? []
        let artist = runs.prefix { !($0.str("text") ?? "").contains("•") }
            .compactMap { $0.str("text") }
            .joined()
            .trimmingCharacters(in: .whitespaces)
        let duration = text(renderer.obj("lengthText"))
        return Song(
            videoId: videoId,
            title: title,
            artist: artist.isEmpty ? "Unknown artist" : artist,
            album: runText(runs, pageType: "MUSIC_PAGE_TYPE_ALBUM"),
            durationText: duration.isEmpty ? nil : duration,
            thumbnailURL: lastThumbnail(renderer.obj("thumbnail"))
        )
    }

    static func refusal(_ response: JSON) -> String? {
        let status = response.obj("playabilityStatus")
        guard status?.str("status") != "OK" else { return nil }
        return status?.str("reason") ?? status?.str("status") ?? "YouTube returned no playability status"
    }

    static func hlsManifest(_ response: JSON) -> URL? {
        response.obj("streamingData")?.str("hlsManifestUrl").flatMap(URL.init(string:))
    }

    static func adaptiveURL(_ response: JSON, itag: Int) -> URL? {
        response.obj("streamingData")?.arr("adaptiveFormats")
            .compactMap { $0 as? JSON }
            .first { ($0["itag"] as? Int) == itag }?
            .str("url")
            .flatMap(URL.init(string:))
    }

    static func audioPlaylist(master: String) -> URL? {
        master.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }
            .compactMap { line -> (group: Int, url: URL)? in
                guard let uri = attribute("URI", in: line).flatMap(URL.init(string:)) else { return nil }
                return (Int(attribute("GROUP-ID", in: line) ?? "") ?? 0, uri)
            }
            .max { $0.group < $1.group }?
            .url
    }

    private static func attribute(_ name: String, in line: Substring) -> String? {
        guard let start = line.range(of: "\(name)=\"") else { return nil }
        let rest = line[start.upperBound...]
        return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
    }

    static func collect(_ name: String, in node: Any) -> [JSON] {
        var found: [JSON] = []
        func walk(_ node: Any) {
            if let object = node as? JSON {
                for (key, value) in object {
                    if key == name, let match = value as? JSON { found.append(match) }
                    walk(value)
                }
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(node)
        return found
    }

    private static func text(_ node: JSON?) -> String {
        node?.arr("runs").compactMap { ($0 as? JSON)?.str("text") }.joined() ?? ""
    }

    private static func runText(_ runs: [JSON], pageType: String) -> String? {
        runs.first {
            $0.obj("navigationEndpoint")?.obj("browseEndpoint")?.obj("browseEndpointContextSupportedConfigs")?
                .obj("browseEndpointContextMusicConfig")?.str("pageType") == pageType
        }?.str("text")
    }

    private static func lastThumbnail(_ node: JSON?) -> URL? {
        (node?.arr("thumbnails").last as? JSON)?.str("url").flatMap(URL.init(string:))
    }

    private static func isDuration(_ text: String) -> Bool {
        text.range(of: #"^\d+(:\d{2}){1,2}$"#, options: .regularExpression) != nil
    }

    private static func unique(_ songs: [Song]) -> [Song] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.videoId).inserted }
    }
}
