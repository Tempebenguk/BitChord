import Foundation
import Testing
@testable import BitChordCore

private func json(_ text: String) throws -> JSON {
    try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON)
}

private func browseRun(_ text: String, _ id: String, _ pageType: String) -> String {
    """
    {"text":"\(text)","navigationEndpoint":{"browseEndpoint":{"browseId":"\(id)",
     "browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"\(pageType)"}}}}}
    """
}

private func listRow(_ id: String, _ title: String, _ second: String, fixed: String? = nil) -> String {
    let fixedColumns = fixed.map {
        #","fixedColumns":[{"musicResponsiveListItemFixedColumnRenderer":{"text":{"runs":[{"text":"\#($0)"}]}}}]"#
    } ?? ""
    return """
    {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"\(id)"}\(fixedColumns),"flexColumns":[
      {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"\(title)"}]}}},
      {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[\(second)]}}}]}}
    """
}

private func card(_ title: String, _ subtitle: String, browse: String? = nil, video: String? = nil, wide: Bool = false) -> String {
    let endpoint = browse.map { #"{"browseEndpoint":{"browseId":"\#($0)"}}"# }
        ?? video.map { #"{"watchEndpoint":{"videoId":"\#($0)"}}"# } ?? "{}"
    let size = wide ? #""width":400,"height":225"# : #""width":226,"height":226"#
    return """
    {"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"\(title)"}]},"subtitle":{"runs":[{"text":"\(subtitle)"}]},
      "navigationEndpoint":\(endpoint),
      "thumbnailRenderer":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://x/\(title)=w226-h226",\(size)}]}}}}}
    """
}

private func home(_ sections: String) -> String {
    """
    {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[\(sections)]}}}}]}}}
    """
}

private func carousel(_ title: String, _ items: [String]) -> String {
    """
    {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"\(title)"}]}}},
      "contents":[\(items.joined(separator: ","))]}}
    """
}

@Test func homeReadsListCardAndVideoShelvesAndSkipsGenreButtons() throws {
    let response = try json(home([
        carousel("Pilihan cepat", [listRow("a", "Teh Hijau", #"{"text":"Tulus"},{"text":" • "},{"text":"253 jt pemutaran"}"#)]),
        carousel("Playlist trending komunitas", [card("Pop 90an", "Dadang • 18 jt x ditonton", browse: "VLPL1")]),
        carousel("Video musik", [card("Klip", "Tulus", video: "v1", wide: true), card("Klip 2", "Tulus", video: "v2", wide: true)]),
        carousel("Jenis musik & suasana", [#"{"musicNavigationButtonRenderer":{}}"#]),
    ].joined(separator: ",")))

    let shelves = Parser.home(response)

    #expect(shelves.map(\.title) == ["Pilihan cepat", "Playlist trending komunitas", "Video musik"])
    #expect(shelves.map(\.layout) == [.list, .cards, .video])
    #expect(shelves[0].items.first?.subtitle == "Tulus")
    #expect(shelves[1].items.first?.browseId == "VLPL1")
}

@Test func shelfItemSongDropsTalliesFromCredit() {
    let item = ShelfItem(title: "Klip", subtitle: "Lagu • Tulus • 20 jt x ditonton", thumbnailURL: nil, videoId: "v", browseId: nil)

    #expect(item.song?.artist == "Tulus")
}

@Test func repeatedShelvesAreDroppedByTitleAndOverlap() {
    let item = { (id: String) in ShelfItem(title: id, subtitle: "", thumbnailURL: nil, videoId: nil, browseId: id) }
    let first = Shelf(title: "Album & single", subtitle: "", items: ["a", "b", "c"].map(item), layout: .cards)
    let overlap = Shelf(title: "Album & single terbaru", subtitle: "", items: ["a", "b", "d"].map(item), layout: .cards)
    let sameTitle = Shelf(title: "album & SINGLE", subtitle: "", items: ["x"].map(item), layout: .cards)
    let fresh = Shelf(title: "Trending", subtitle: "", items: ["y"].map(item), layout: .cards)

    #expect([overlap, sameTitle, fresh].withoutRepeats(of: [first]).map(\.title) == ["Trending"])
}

@Test func albumPageCreditsRowsFromHeaderAndReadsDottedDurations() throws {
    let response = try json("""
    {"contents":{"twoColumnBrowseResultsRenderer":{
      "tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[{"musicResponsiveHeaderRenderer":{
        "title":{"runs":[{"text":"Manusia"}]},
        "straplineTextOne":{"runs":[\(browseRun("Tulus", "UC_DHl", "MUSIC_PAGE_TYPE_ARTIST"))]},
        "subtitle":{"runs":[{"text":"Album"},{"text":" • "},{"text":"2022"}]},
        "thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://x/cover=w544-h544"}]}}},
        "description":{"musicDescriptionShelfRenderer":{"description":{"runs":[{"text":"Album studio keempat."}]}}},
        "buttons":[{"musicPlayButtonRenderer":{"playNavigationEndpoint":{"watchPlaylistEndpoint":{"playlistId":"OLAK5uy_x"}}}}]
      }}]}}}}],
      "secondaryContents":{"sectionListRenderer":{"contents":[
        {"musicShelfRenderer":{"contents":[\(listRow("t1", "Tujuh Belas", #"{"text":""}"#, fixed: "4.15"))]}},
        \(carousel("Rilis untuk Anda", [card("Teh Hijau", "Single • 2026", browse: "MPREb_2")]))
      ]}}}}}
    """)

    let page = try #require(Parser.release(response, browseId: "MPREb_7FN"))

    #expect(page.title == "Manusia")
    #expect(page.credit == "Tulus")
    #expect(page.creditArtistId == "UC_DHl")
    #expect(page.kind == "Album")
    #expect(page.year == "2022")
    #expect(page.description == "Album studio keempat.")
    #expect(page.isAlbum)
    #expect(page.songs.first?.artist == "Tulus")
    #expect(page.songs.first?.durationText == "4.15")
    #expect(page.songs.first?.durationSeconds == 255)
    #expect(page.songs.first?.thumbnailURL?.absoluteString == "https://x/cover=w544-h544")
    #expect(page.sections.map(\.title) == ["Rilis untuk Anda"])
    #expect(Parser.albumPlaylistId(response) == "OLAK5uy_x")
}

@Test func artistPageReadsTopSongsMoreLinkAndShelves() throws {
    let response = try json("""
    {"header":{"musicImmersiveHeaderRenderer":{"title":{"runs":[{"text":"Tulus"}]},
      "monthlyListenerCount":{"runs":[{"text":"54,5 jt audiens bulanan"}]},
      "description":{"runs":[{"text":"TULUS adalah penyanyi."}]},
      "thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://x/p=w2880-h1200-p"}]}}}}},
     "contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":[
      {"musicShelfRenderer":{"title":{"runs":[{"text":"Lagu teratas","navigationEndpoint":{"browseEndpoint":{"browseId":"VLOLAK_top"}}}]},
        "contents":[\(listRow("s1", "Teh Hijau", #"{"text":"Tulus"}"#))]}},
      \(carousel("Album", [card("Manusia", "2022", browse: "MPREb_1"), card("Monokrom", "2016", browse: "MPREb_0")])),
      \(carousel("Single & EP", [card("Teh Hijau", "Single • 2026", browse: "MPREb_2")])),
      \(carousel("Penggemar mungkin juga suka", [card("Nadin Amizah", "9,88 jt audiens bulanan", browse: "UCZh")]))
     ]}}}}]}}}
    """)

    let page = try #require(Parser.artist(response, browseId: "UC_DHl"))

    #expect(page.name == "Tulus")
    #expect(page.audience == "54,5 jt audiens bulanan")
    #expect(page.description == "TULUS adalah penyanyi.")
    #expect(page.songs.map(\.title) == ["Teh Hijau"])
    #expect(page.moreSongsId == "VLOLAK_top")
    #expect(page.sections.map(\.title) == ["Album", "Single & EP", "Penggemar mungkin juga suka"])
    #expect(page.topRelease?.browseId == "MPREb_2")
    #expect(page.sections.last?.items.first?.isArtist == true)
}

@Test func continuationTokenReadsBothShapes() throws {
    let command = try json(#"{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"abc"}}}}"#)
    let legacy = try json(#"{"continuations":[{"nextContinuationData":{"continuation":"def"}}]}"#)

    #expect(Parser.continuationToken(command) == "abc")
    #expect(Parser.continuationToken(legacy) == "def")
}
