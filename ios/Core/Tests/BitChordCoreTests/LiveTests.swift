import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BitChordCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["BITCHORD_LIVE"] == "1"))
func homeAlbumAndArtistLoadFromYouTube() async throws {
    let api = InnerTube(locale: Locale(identifier: "id_ID"))

    let home = try await api.home()
    #expect(home.shelves.count >= 4)
    #expect(Set(home.shelves.map { $0.title.lowercased() }).count == home.shelves.count)

    let album = try await api.release("MPREb_7FNmIeIV9kf")
    #expect(album.title == "Manusia")
    #expect(album.credit == "Tulus")
    #expect(album.songs.count == 10)
    #expect(album.songs.allSatisfy { $0.artist == "Tulus" && $0.durationSeconds != nil })

    let artist = try await api.artist("UC_DHlXllTSMB8pTC38_leFg")
    #expect(artist.name == "Tulus")
    #expect(!artist.songs.isEmpty)
    #expect(artist.topRelease != nil)
    let top = try await api.release(try #require(artist.moreSongsId))
    #expect(top.songs.count > artist.songs.count)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["BITCHORD_LIVE"] == "1"))
func searchRadioAndStreamWorkAgainstYouTube() async throws {
    let api = InnerTube(locale: Locale(identifier: "id_ID"))

    let songs = try await api.searchSongs("tulus hati-hati di jalan")
    let first = try #require(songs.first)
    #expect(songs.count > 5)

    let radio = try await api.radio(for: first.videoId)
    #expect(radio.count > 10)

    let stream = try await api.stream(for: first.videoId)
    var request = URLRequest(url: stream.url)
    for (name, value) in stream.headers { request.setValue(value, forHTTPHeaderField: name) }
    request.setValue("bytes=0-1048575", forHTTPHeaderField: "Range")
    let (data, response) = try await URLSession.shared.data(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 206)
    #expect(stream.kind == .progressive)
    #expect(!stream.isVideo)
    #expect(data.count > 1_000_000)

    let video = try await api.stream(for: "dQw4w9WgXcQ")
    #expect(video.isVideo)
    #expect(video.kind == .hls)
}
