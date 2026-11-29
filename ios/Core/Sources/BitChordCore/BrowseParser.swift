import Foundation

extension Parser {
    private static let kindWords: Set<String> = [
        "album", "single", "ep", "playlist", "artist", "podcast", "episode", "song", "video",
    ]
    private static let releaseWords: Set<String> = ["album", "single", "ep"]
    private static let headerRenderers = ["musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer"]

    static func sectionList(_ response: JSON) -> [JSON] {
        (response.obj("contents")?.obj("singleColumnBrowseResultsRenderer")?.arr("tabs").first as? JSON)?
            .obj("tabRenderer")?.obj("content")?.obj("sectionListRenderer")?.arr("contents")
            .compactMap { $0 as? JSON } ?? []
    }

    static func home(_ response: JSON) -> [Shelf] {
        sectionList(response).compactMap { section in
            section.obj("musicCarouselShelfRenderer").flatMap(carouselShelf)
                ?? section.obj("musicShelfRenderer").flatMap(plainShelf)
        }
    }

    static func homeContinuation(_ response: JSON) -> [Shelf] {
        var shelves: [Shelf] = []
        func walk(_ node: Any) {
            if let object = node as? JSON {
                if let shelf = object.obj("musicCarouselShelfRenderer").flatMap(carouselShelf) { shelves.append(shelf) }
                if let shelf = object.obj("musicShelfRenderer").flatMap(plainShelf) { shelves.append(shelf) }
                object.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(response)
        return shelves
    }

    static func continuationToken(_ response: JSON) -> String? {
        let endpoint = collect("continuationItemRenderer", in: response).first?.obj("continuationEndpoint")
        let command = endpoint?.obj("continuationCommand")
            ?? endpoint?.obj("commandExecutorCommand")?.arr("commands")
                .compactMap { ($0 as? JSON)?.obj("continuationCommand") }.first
        return command?.str("token")
            ?? collect("nextContinuationData", in: response).first?.str("continuation")
    }

    static func carouselShelf(_ carousel: JSON) -> Shelf? {
        let header = carousel.obj("header")?.obj("musicCarouselShelfBasicHeaderRenderer")
        let title = text(header?.obj("title"))
        let contents = carousel.arr("contents").compactMap { $0 as? JSON }
        let parsed = contents.compactMap { item -> ShelfItem? in
            if let card = item.obj("musicTwoRowItemRenderer") { return twoRowItem(card) }
            guard let row = item.obj("musicResponsiveListItemRenderer") else { return nil }
            if let song = listItem(row) {
                return ShelfItem(
                    title: song.title, subtitle: song.artist, thumbnailURL: song.thumbnailURL,
                    videoId: song.videoId, browseId: nil, isVideo: song.isVideo
                )
            }
            return artistRow(row)
        }
        let items = mentionsVideo(title) ? parsed.filter { $0.videoId != nil } : parsed
        guard !items.isEmpty else { return nil }
        let fromList = contents.first?.obj("musicResponsiveListItemRenderer") != nil
        return Shelf(
            title: title,
            subtitle: text(header?.obj("strapline")),
            items: items,
            layout: Shelf.layout(title: title, items: items, fromList: fromList)
        )
    }

    static func plainShelf(_ shelf: JSON) -> Shelf? {
        let title = text(shelf.obj("title"))
        let items = shelf.arr("contents").compactMap { ($0 as? JSON)?.obj("musicResponsiveListItemRenderer") }
            .compactMap { listItem($0) }
            .map {
                ShelfItem(
                    title: $0.title, subtitle: $0.artist, thumbnailURL: $0.thumbnailURL,
                    videoId: $0.videoId, browseId: nil, isVideo: $0.isVideo
                )
            }
        guard !items.isEmpty else { return nil }
        return Shelf(title: title, subtitle: "", items: items, layout: Shelf.layout(title: title, items: items, fromList: true))
    }

    static func twoRowItem(_ renderer: JSON) -> ShelfItem? {
        let title = text(renderer.obj("title"))
        guard !title.isEmpty else { return nil }
        let endpoint = renderer.obj("navigationEndpoint")
        let browseId = endpoint?.obj("browseEndpoint")?.str("browseId")
        let videoId = endpoint?.obj("watchEndpoint")?.str("videoId")
            ?? browseId.flatMap { $0.hasPrefix("MPED") ? String($0.dropFirst(4)) : nil }
        let resolvedBrowseId = browseId.flatMap { $0.hasPrefix("MPED") ? nil : $0 }
        let thumbnails = renderer.obj("thumbnailRenderer")?.obj("musicThumbnailRenderer")?.obj("thumbnail")
        let subtitle = text(renderer.obj("subtitle"))
        let isVideo = resolvedBrowseId == nil && videoId != nil
            && (isWide(thumbnails) || renderer.str("aspectRatio")?.contains("16_9") == true)
        if let id = resolvedBrowseId,
           !["VL", "PL", "MPRE", "UC"].contains(where: id.hasPrefix),
           mentionsVideo(title) || mentionsVideo(subtitle) {
            return nil
        }
        return ShelfItem(
            title: title, subtitle: subtitle, thumbnailURL: lastThumbnail(thumbnails),
            videoId: videoId, browseId: resolvedBrowseId, isVideo: isVideo
        )
    }

    static func artistRow(_ renderer: JSON) -> ShelfItem? {
        guard
            let endpoint = renderer.obj("navigationEndpoint")?.obj("browseEndpoint"),
            endpoint.obj("browseEndpointContextSupportedConfigs")?.obj("browseEndpointContextMusicConfig")?
                .str("pageType")?.contains("ARTIST") == true,
            let browseId = endpoint.str("browseId")
        else { return nil }
        let columns = renderer.arr("flexColumns").compactMap {
            ($0 as? JSON)?.obj("musicResponsiveListItemFlexColumnRenderer")?.obj("text")
        }
        let title = text(columns.first)
        guard !title.isEmpty else { return nil }
        return ShelfItem(
            title: title,
            subtitle: columns.count > 1 ? text(columns[1]) : "",
            thumbnailURL: lastThumbnail(renderer.obj("thumbnail")?.obj("musicThumbnailRenderer")?.obj("thumbnail")),
            videoId: nil,
            browseId: browseId
        )
    }

    private static func mentionsVideo(_ text: String) -> Bool {
        text.range(of: #"\bvideos?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func songs(_ response: JSON, credit: String? = nil) -> [Song] {
        unique(collect("musicResponsiveListItemRenderer", in: response).compactMap { listItem($0, credit: credit) })
    }

    static func release(_ response: JSON, browseId: String) -> ReleasePage? {
        guard let header = headerRenderers.lazy.compactMap({ collect($0, in: response).first }).first else {
            return nil
        }
        let title = text(header.obj("title"))
        guard !title.isEmpty else { return nil }
        let lines = ["straplineTextOne", "subtitle"].map { runs(header.obj($0)) }
        let parts = lines.flatMap { line in
            line.compactMap { $0.str("text") }.joined()
                .components(separatedBy: CharacterSet(charactersIn: "•·"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        let year = parts.last { $0.count == 4 && $0.allSatisfy(\.isNumber) }
        let kind = parts.first { kindWords.contains($0.lowercased()) }
        let credit = parts.filter { $0 != year && $0 != kind }.joined(separator: ", ")
        let isRelease = parts.contains { releaseWords.contains($0.lowercased()) }
        let artistRun = lines.flatMap { $0 }.first { pageType($0)?.contains("ARTIST") == true }
        let cover = collect("musicThumbnailRenderer", in: header).first.flatMap { lastThumbnail($0.obj("thumbnail")) }
        let description = collect("musicDescriptionShelfRenderer", in: response).lazy
            .map { text($0.obj("description")) }
            .first { !$0.isEmpty }
        return ReleasePage(
            browseId: browseId,
            title: title,
            credit: credit,
            creditArtistId: artistRun?.obj("navigationEndpoint")?.obj("browseEndpoint")?.str("browseId"),
            kind: kind,
            year: year,
            thumbnailURL: cover,
            songs: songs(response, credit: isRelease && !credit.isEmpty ? credit : nil).map { $0.withCover(cover) },
            continuation: continuationToken(response),
            description: description,
            sections: collect("musicCarouselShelfRenderer", in: response).compactMap(carouselShelf)
        )
    }

    static func albumPlaylistId(_ response: JSON) -> String? {
        if let header = headerRenderers.lazy.compactMap({ collect($0, in: response).first }).first {
            let buttons = collect("musicPlayButtonRenderer", in: header) + collect("buttonRenderer", in: header)
            for button in buttons {
                let endpoint = button.obj("playNavigationEndpoint") ?? button.obj("navigationEndpoint") ?? button
                if let id = endpoint.obj("watchPlaylistEndpoint")?.str("playlistId")
                    ?? endpoint.obj("watchEndpoint")?.str("playlistId") {
                    return id
                }
            }
        }
        guard
            let canonical = response.obj("microformat")?.obj("microformatDataRenderer")?.str("urlCanonical"),
            let range = canonical.range(of: "list=")
        else { return nil }
        let id = canonical[range.upperBound...].prefix { $0 != "&" }
        return id.isEmpty ? nil : String(id)
    }

    static func artist(_ response: JSON, browseId: String) -> ArtistPage? {
        let header = response.obj("header")
        guard let renderer = header?.obj("musicImmersiveHeaderRenderer") ?? header?.obj("musicVisualHeaderRenderer") else {
            return nil
        }
        let name = text(renderer.obj("title"))
        guard !name.isEmpty else { return nil }
        let photo = (renderer.obj("thumbnail") ?? renderer.obj("foregroundThumbnail"))?.obj("musicThumbnailRenderer")
            ?? collect("musicThumbnailRenderer", in: renderer).first

        var songs: [Song] = []
        var moreSongsId: String?
        var sections: [Shelf] = []
        for section in sectionList(response) {
            if let shelf = section.obj("musicShelfRenderer") {
                songs += shelf.arr("contents").compactMap { ($0 as? JSON)?.obj("musicResponsiveListItemRenderer") }
                    .compactMap { listItem($0, credit: name) }
                if moreSongsId == nil {
                    moreSongsId = runs(shelf.obj("title")).first?.obj("navigationEndpoint")?
                        .obj("browseEndpoint")?.str("browseId")
                }
            }
            if let carousel = section.obj("musicCarouselShelfRenderer") {
                let title = text(carousel.obj("header")?.obj("musicCarouselShelfBasicHeaderRenderer")?.obj("title"))
                let items = carousel.arr("contents").compactMap { ($0 as? JSON)?.obj("musicTwoRowItemRenderer") }
                    .compactMap(twoRowItem)
                    .filter { $0.browseId != nil || $0.isVideo }
                if !title.isEmpty, !items.isEmpty {
                    sections.append(Shelf(
                        title: title, subtitle: "", items: items,
                        layout: Shelf.layout(title: title, items: items, fromList: false)
                    ))
                }
            }
        }
        let description = [text(renderer.obj("description"))]
            + collect("musicDescriptionShelfRenderer", in: response).map { text($0.obj("description")) }
        let audience = text(renderer.obj("monthlyListenerCount"))
        return ArtistPage(
            browseId: browseId,
            name: name,
            thumbnailURL: lastThumbnail(photo?.obj("thumbnail")),
            audience: audience.isEmpty ? nil : audience,
            description: description.first { !$0.isEmpty },
            songs: unique(songs),
            moreSongsId: moreSongsId,
            sections: sections
        )
    }
}
