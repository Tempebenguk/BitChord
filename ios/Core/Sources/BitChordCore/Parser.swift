import Foundation

typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func obj(_ key: String) -> JSON? { self[key] as? JSON }
    func arr(_ key: String) -> [Any] { self[key] as? [Any] ?? [] }
    func str(_ key: String) -> String? { self[key] as? String }
}

enum Parser {
    static let typeWords: Set<String> = [
        "song", "video", "album", "single", "ep", "artist", "playlist", "podcast", "episode",
        "lagu", "artis",
    ]

    static func searchSongs(_ response: JSON) -> [Song] {
        unique(collect("musicResponsiveListItemRenderer", in: response).compactMap { listItem($0) })
    }

    static func listItem(_ renderer: JSON, credit: String? = nil) -> Song? {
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

        let subtitleRuns = columns.count > 1 ? runs(columns[1]) : []
        let parts = text(columns.count > 1 ? columns[1] : nil)
            .components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let rowType = parts.first { typeWords.contains($0.lowercased()) }?.lowercased()
        let artist = parts.first { !typeWords.contains($0.lowercased()) && !isDuration($0) && !isTally($0) }
        let fixed = renderer.arr("fixedColumns").compactMap {
            ($0 as? JSON)?.obj("musicResponsiveListItemFixedColumnRenderer")?.obj("text")
        }.map(text)
        let thumbnails = renderer.obj("thumbnail")?.obj("musicThumbnailRenderer")?.obj("thumbnail")
        return Song(
            videoId: videoId,
            title: title,
            artist: artist ?? credit ?? "Unknown artist",
            album: runText(subtitleRuns, pageType: "MUSIC_PAGE_TYPE_ALBUM"),
            durationText: parts.last.flatMap { isDuration($0) ? $0 : nil } ?? fixed.first(where: isDuration),
            thumbnailURL: lastThumbnail(thumbnails),
            isVideo: rowType == "video" || isWide(thumbnails)
        )
    }

    static func watchQueue(_ response: JSON) -> [Song] {
        unique(collect("playlistPanelVideoRenderer", in: response).compactMap(panelItem))
    }

    private static func panelItem(_ renderer: JSON) -> Song? {
        guard let videoId = renderer.str("videoId") else { return nil }
        let title = text(renderer.obj("title"))
        guard !title.isEmpty else { return nil }
        let byline = runs(renderer.obj("longBylineText"))
        let artist = byline.prefix { !($0.str("text") ?? "").contains("•") }
            .compactMap { $0.str("text") }
            .joined()
            .trimmingCharacters(in: .whitespaces)
        let duration = text(renderer.obj("lengthText"))
        let views = byline.compactMap { $0.str("text") }.contains {
            $0.range(of: #"\b(views|x ditonton|penayangan)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return Song(
            videoId: videoId,
            title: title,
            artist: artist.isEmpty ? "Unknown artist" : artist,
            album: runText(byline, pageType: "MUSIC_PAGE_TYPE_ALBUM"),
            durationText: duration.isEmpty ? nil : duration,
            thumbnailURL: lastThumbnail(renderer.obj("thumbnail")),
            isVideo: views
        )
    }

    static func artist(fromSubtitle subtitle: String) -> String {
        subtitle.components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !typeWords.contains($0.lowercased()) && !isTally($0) && !isDuration($0) }
            ?? subtitle
    }

    static func refusal(_ response: JSON) -> String? {
        let status = response.obj("playabilityStatus")
        guard status?.str("status") != "OK" else { return nil }
        return status?.str("reason") ?? status?.str("status") ?? "YouTube returned no playability status"
    }

    static func hlsManifest(_ response: JSON) -> URL? {
        response.obj("streamingData")?.str("hlsManifestUrl").flatMap(URL.init(string:))
    }

    static func adaptiveLoudness(_ response: JSON, itag: Int) -> Double? {
        let format = response.obj("streamingData")?.arr("adaptiveFormats")
            .compactMap { $0 as? JSON }
            .first { ($0["itag"] as? Int) == itag }
        return (format?["loudnessDb"] as? NSNumber)?.doubleValue
    }

    static func adaptiveURL(_ response: JSON, itag: Int) -> URL? {
        response.obj("streamingData")?.arr("adaptiveFormats")
            .compactMap { $0 as? JSON }
            .first { ($0["itag"] as? Int) == itag }?
            .str("url")
            .flatMap(URL.init(string:))
    }

    static func audioPlaylist(master: String) -> URL? {
        audioRendition(master: master)?.url
    }

    static func hasWideVideo(master: String) -> Bool {
        master.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("#EXT-X-STREAM-INF:") && $0.contains("avc1") }
            .contains { line in
                guard let range = line.range(of: #"RESOLUTION=\d+x\d+"#, options: .regularExpression) else { return false }
                let size = line[range].dropFirst("RESOLUTION=".count).split(separator: "x").compactMap { Double($0) }
                guard size.count == 2, size[1] > 0 else { return false }
                return !(0.85...1.15).contains(size[0] / size[1])
            }
    }

    static func audioRendition(master: String) -> (group: Int, url: URL)? {
        master.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }
            .compactMap { line -> (group: Int, url: URL)? in
                guard let uri = attribute("URI", in: line).flatMap(URL.init(string:)) else { return nil }
                return (Int(attribute("GROUP-ID", in: line) ?? "") ?? 0, uri)
            }
            .max { $0.group < $1.group }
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

    static func runs(_ node: JSON?) -> [JSON] {
        node?.arr("runs").compactMap { $0 as? JSON } ?? []
    }

    static func text(_ node: JSON?) -> String {
        runs(node).compactMap { $0.str("text") }.joined()
    }

    static func pageType(_ run: JSON) -> String? {
        run.obj("navigationEndpoint")?.obj("browseEndpoint")?.obj("browseEndpointContextSupportedConfigs")?
            .obj("browseEndpointContextMusicConfig")?.str("pageType")
    }

    static func runText(_ runs: [JSON], pageType type: String) -> String? {
        runs.first { pageType($0) == type }?.str("text")
    }

    static func lastThumbnail(_ node: JSON?) -> URL? {
        (node?.arr("thumbnails").last as? JSON)?.str("url").flatMap(URL.init(string:))
    }

    static func isWide(_ node: JSON?) -> Bool {
        guard
            let last = node?.arr("thumbnails").last as? JSON,
            let width = (last["width"] as? NSNumber)?.doubleValue,
            let height = (last["height"] as? NSNumber)?.doubleValue,
            width > 0, height > 0
        else { return false }
        return !(0.85...1.15).contains(width / height)
    }

    static func isDuration(_ text: String) -> Bool {
        text.range(of: #"^\d+([:.]\d{2}){1,2}$"#, options: .regularExpression) != nil
    }

    static func isTally(_ text: String) -> Bool {
        text.range(
            of: #"^[\d.,]+\s*(rb|jt|m|k|b)?\s+(x\s+)?(plays|views|likes|songs|tracks|subscribers|pemutaran|ditonton|penayangan|lagu|pelanggan|audiens)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    static func unique(_ songs: [Song]) -> [Song] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.videoId).inserted }
    }
}
