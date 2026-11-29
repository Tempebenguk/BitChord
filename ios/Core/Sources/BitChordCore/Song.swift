import Foundation

public struct Song: Identifiable, Hashable, Sendable {
    public let videoId: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationText: String?
    public let thumbnailURL: URL?

    public var id: String { videoId }

    public init(
        videoId: String,
        title: String,
        artist: String,
        album: String? = nil,
        durationText: String? = nil,
        thumbnailURL: URL? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.album = album
        self.durationText = durationText
        self.thumbnailURL = thumbnailURL
    }

    public func artworkURL(size: Int) -> URL? {
        guard let url = thumbnailURL else { return nil }
        let string = url.absoluteString
        guard let range = string.range(of: #"=w\d+-h\d+"#, options: .regularExpression) else { return url }
        return URL(string: string.replacingCharacters(in: range, with: "=w\(size)-h\(size)"))
    }
}
