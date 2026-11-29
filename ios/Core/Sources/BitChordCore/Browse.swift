import Foundation

public struct ShelfItem: Identifiable, Hashable, Sendable {
    public let title: String
    public let subtitle: String
    public let thumbnailURL: URL?
    public let videoId: String?
    public let browseId: String?
    public let isVideo: Bool

    public init(
        title: String,
        subtitle: String,
        thumbnailURL: URL?,
        videoId: String?,
        browseId: String?,
        isVideo: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.videoId = videoId
        self.browseId = browseId
        self.isVideo = isVideo
    }

    public var id: String { browseId ?? videoId ?? title }
    public var isArtist: Bool { browseId?.hasPrefix("UC") == true }

    public var song: Song? {
        videoId.map {
            Song(
                videoId: $0,
                title: title,
                artist: Parser.artist(fromSubtitle: subtitle),
                thumbnailURL: thumbnailURL,
                isVideo: isVideo
            )
        }
    }

    public var releaseYear: Int? {
        subtitle.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression).flatMap { Int(subtitle[$0]) }
    }
}

public struct Shelf: Identifiable, Hashable, Sendable {
    public enum Layout: Sendable { case cards, list, video }

    public let title: String
    public let subtitle: String
    public let items: [ShelfItem]
    public let layout: Layout

    public var id: String { title }

    static func layout(title: String, items: [ShelfItem], fromList: Bool) -> Layout {
        guard let first = items.first else { return .cards }
        if fromList && first.videoId != nil { return .list }
        if title.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Listen again") == .orderedSame {
            return .list
        }
        if items.filter(\.isVideo).count * 2 > items.count { return .video }
        return .cards
    }
}

public struct HomeFeed: Sendable {
    public let shelves: [Shelf]
    public let continuation: String?
}

public struct SongPage: Sendable {
    public let songs: [Song]
    public let continuation: String?
}

public struct ReleasePage: Sendable {
    public let browseId: String
    public let title: String
    public let credit: String
    public let creditArtistId: String?
    public let kind: String?
    public let year: String?
    public let thumbnailURL: URL?
    public let songs: [Song]
    public let continuation: String?
    public let description: String?
    public let sections: [Shelf]

    public var isAlbum: Bool { browseId.hasPrefix("MPRE") }

    func replacingSongs(with page: SongPage) -> ReleasePage {
        ReleasePage(
            browseId: browseId, title: title, credit: credit, creditArtistId: creditArtistId,
            kind: kind, year: year, thumbnailURL: thumbnailURL,
            songs: page.songs.map { $0.withCover(thumbnailURL) }, continuation: page.continuation,
            description: description, sections: sections
        )
    }
}

public struct ArtistPage: Sendable {
    public let browseId: String
    public let name: String
    public let thumbnailURL: URL?
    public let audience: String?
    public let description: String?
    public let songs: [Song]
    public let moreSongsId: String?
    public let sections: [Shelf]

    public var topRelease: ShelfItem? {
        sections.flatMap(\.items)
            .enumerated()
            .filter { $0.element.browseId?.hasPrefix("MPRE") == true }
            .max { lhs, rhs in
                let left = lhs.element.releaseYear ?? 0, right = rhs.element.releaseYear ?? 0
                return left == right ? lhs.offset > rhs.offset : left < right
            }?
            .element
    }
}

extension Song {
    func withCover(_ cover: URL?) -> Song {
        guard thumbnailURL == nil, let cover else { return self }
        return Song(
            videoId: videoId, title: title, artist: artist, album: album,
            durationText: durationText, thumbnailURL: cover, isVideo: isVideo
        )
    }
}

extension [Shelf] {
    func withoutRepeats(of existing: [Shelf]) -> [Shelf] {
        var shown = existing
        var titles = Set(existing.map { $0.title.lowercased() })
        return filter { shelf in
            let keys = Set(shelf.items.compactMap(\.browseId))
            let repeats = !keys.isEmpty && shown.contains { other in
                let shared = other.items.compactMap(\.browseId).filter(keys.contains).count
                return shared > 0 && Double(shared) >= 0.6 * Double(Swift.min(shelf.items.count, other.items.count))
            }
            guard !repeats, titles.insert(shelf.title.lowercased()).inserted else { return false }
            shown.append(shelf)
            return true
        }
    }
}
