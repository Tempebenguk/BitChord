import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BitChordCore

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
    let (data, response) = try await URLSession.shared.data(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    #expect(stream.kind == .hls)
    #expect(String(decoding: data, as: UTF8.self).hasPrefix("#EXTM3U"))
}
