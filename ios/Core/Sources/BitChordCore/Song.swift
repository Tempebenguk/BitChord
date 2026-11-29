import Foundation

public struct Song: Identifiable, Hashable, Sendable {
    public let videoId: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationText: String?
    public let thumbnailURL: URL?
    public let isVideo: Bool

    public var id: String { videoId }

    public init(
        videoId: String,
        title: String,
        artist: String,
        album: String? = nil,
        durationText: String? = nil,
        thumbnailURL: URL? = nil,
        isVideo: Bool = false
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.album = album
        self.durationText = durationText
        self.thumbnailURL = thumbnailURL
        self.isVideo = isVideo
    }

    public func artworkURL(size: Int) -> URL? {
        Artwork.resized(thumbnailURL, width: size, height: size)
    }

    public var durationSeconds: Int? {
        guard let text = durationText else { return nil }
        let parts = text.split(whereSeparator: { $0 == ":" || $0 == "." }).compactMap { Int($0) }
        guard (2...3).contains(parts.count) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}

public enum Artwork {
    public static func resized(_ url: URL?, width: Int, height: Int) -> URL? {
        guard let url else { return nil }
        let string = url.absoluteString
        guard let range = string.range(of: #"=w\d+-h\d+"#, options: .regularExpression) else { return url }
        return URL(string: string.replacingCharacters(in: range, with: "=w\(width)-h\(height)"))
    }
}
