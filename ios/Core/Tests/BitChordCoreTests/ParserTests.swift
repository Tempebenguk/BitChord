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

@Test func searchRowReadsCreditAlbumAndDuration() throws {
    let response = try json("""
    {"contents":{"musicShelfRenderer":{"contents":[{"musicResponsiveListItemRenderer":{
      "playlistItemData":{"videoId":"E7kHvjvU6JY"},
      "thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[
        {"url":"https://yt3.googleusercontent.com/x=w60-h60-l90-rj"},
        {"url":"https://yt3.googleusercontent.com/x=w120-h120-l90-rj"}]}}},
      "flexColumns":[
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Hati-Hati di Jalan"}]}}},
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[
          \(browseRun("Tulus", "UC_DHlXllTSMB8pTC38_leFg", "MUSIC_PAGE_TYPE_ARTIST")),
          {"text":" • "},
          \(browseRun("Manusia", "MPREb_7FNmIeIV9kf", "MUSIC_PAGE_TYPE_ALBUM")),
          {"text":" • "},{"text":"4:02"}]}}},
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"333M plays"}]}}}]
    }}]}}}
    """)

    let songs = Parser.searchSongs(response)

    #expect(songs == [Song(
        videoId: "E7kHvjvU6JY",
        title: "Hati-Hati di Jalan",
        artist: "Tulus",
        album: "Manusia",
        durationText: "4:02",
        thumbnailURL: URL(string: "https://yt3.googleusercontent.com/x=w120-h120-l90-rj")
    )])
}

@Test func searchRowOnAllTabSkipsRowTypeWord() throws {
    let response = try json("""
    {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"a"},"flexColumns":[
      {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Title"}]}}},
      {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[
        {"text":"Song"},{"text":" • "},{"text":"Raisa & Isyana"},{"text":" • "},{"text":"3:59"}]}}}]}}
    """)

    #expect(Parser.searchSongs(response).first?.artist == "Raisa & Isyana")
}

@Test func watchQueueStopsCreditAtFirstBulletAndDropsRepeats() throws {
    let row = """
    {"playlistPanelVideoRenderer":{"videoId":"yPYZpwSpKmA",
      "title":{"runs":[{"text":"Together Forever"}]},
      "longBylineText":{"runs":[
        \(browseRun("Rick Astley", "UCwZEU0wAwIyZb4x5G_KJp2w", "MUSIC_PAGE_TYPE_ARTIST")),
        {"text":" • "},{"text":"209M views"}]},
      "lengthText":{"runs":[{"text":"3:24"}]},
      "thumbnail":{"thumbnails":[{"url":"https://i.ytimg.com/vi/yPYZpwSpKmA/hqdefault.jpg"}]}}}
    """
    let response = try json(#"{"contents":[\#(row),\#(row)]}"#)

    let queue = Parser.watchQueue(response)

    #expect(queue.count == 1)
    #expect(queue.first?.artist == "Rick Astley")
    #expect(queue.first?.album == nil)
    #expect(queue.first?.durationText == "3:24")
}

@Test func refusalReportsYouTubeReason() throws {
    let refused = try json(#"{"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm your age"}}"#)
    let playable = try json(#"{"playabilityStatus":{"status":"OK"}}"#)

    #expect(Parser.refusal(refused) == "Sign in to confirm your age")
    #expect(Parser.refusal(playable) == nil)
}

@Test func adaptiveURLPicksRequestedItag() throws {
    let response = try json("""
    {"streamingData":{"adaptiveFormats":[
      {"itag":251,"url":"https://rr.googlevideo.com/opus"},
      {"itag":140,"url":"https://rr.googlevideo.com/aac"}]}}
    """)

    #expect(Parser.adaptiveURL(response, itag: 140)?.absoluteString == "https://rr.googlevideo.com/aac")
    #expect(Parser.adaptiveURL(response, itag: 139) == nil)
}

@Test func audioPlaylistPicksHighestAudioGroup() {
    let master = """
    #EXTM3U
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:URI="https://manifest.googlevideo.com/itag/233/index.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
    #EXT-X-MEDIA:URI="https://manifest.googlevideo.com/itag/234/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
    #EXT-X-STREAM-INF:BANDWIDTH=300000,CODECS="mp4a.40.5,avc1.4d400c",AUDIO="233"
    https://manifest.googlevideo.com/itag/160/index.m3u8
    """

    #expect(Parser.audioPlaylist(master: master)?.absoluteString == "https://manifest.googlevideo.com/itag/234/index.m3u8")
    #expect(Parser.audioPlaylist(master: "#EXTM3U\n") == nil)
}

@Test func artworkURLResizesMusicCoversOnly() {
    let cover = Song(videoId: "a", title: "t", artist: "a",
                     thumbnailURL: URL(string: "https://yt3.googleusercontent.com/x=w120-h120-l90-rj"))
    let still = Song(videoId: "b", title: "t", artist: "a",
                     thumbnailURL: URL(string: "https://i.ytimg.com/vi/b/hqdefault.jpg"))

    #expect(cover.artworkURL(size: 544)?.absoluteString == "https://yt3.googleusercontent.com/x=w544-h544-l90-rj")
    #expect(still.artworkURL(size: 544) == still.thumbnailURL)
}

@Test func wideVideoVariantsMeanTheTrackIsAVideo() {
    let albumArtOnly = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=147528,CODECS="avc1.4D400C,mp4a.40.2",RESOLUTION=240x240,AUDIO="234"
    https://manifest.googlevideo.com/a
    #EXT-X-STREAM-INF:BANDWIDTH=60831,CODECS="vp09.00.10.08,mp4a.40.5",RESOLUTION=256x144,AUDIO="233"
    https://manifest.googlevideo.com/vp9
    """
    let musicVideo = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=1248435,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=25,AUDIO="234"
    https://manifest.googlevideo.com/b
    """

    #expect(!Parser.hasWideVideo(master: albumArtOnly))
    #expect(Parser.hasWideVideo(master: musicVideo))
}

@Test func queueRowsCountingViewsAreVideos() throws {
    let response = try json("""
    {"contents":[
      {"playlistPanelVideoRenderer":{"videoId":"v","title":{"runs":[{"text":"Klip"}]},
        "longBylineText":{"runs":[{"text":"Tulus"},{"text":" • "},{"text":"20 jt x ditonton"}]}}},
      {"playlistPanelVideoRenderer":{"videoId":"s","title":{"runs":[{"text":"Lagu"}]},
        "longBylineText":{"runs":[{"text":"Tulus"},{"text":" • "},{"text":"Manusia"},{"text":" • "},{"text":"2022"}]}}}]}
    """)

    let queue = Parser.watchQueue(response)

    #expect(queue.map(\.isVideo) == [true, false])
}
