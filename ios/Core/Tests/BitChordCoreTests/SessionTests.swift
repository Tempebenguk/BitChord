import Foundation
import Testing
@testable import BitChordCore

@Test func sha1MatchesKnownVectors() {
    #expect(SHA1.hex("") == "da39a3ee5e6b4b0d3255bfef95601890afd80709")
    #expect(SHA1.hex("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d")
    #expect(SHA1.hex(String(repeating: "a", count: 1000)) == "291e9a6c66994949b57ba5e650361e98fc36b1ba")
}

@Test func authorizationSignsTimestampSapisidAndOrigin() {
    let credentials = Credentials(
        cookie: "HSID=h; SAPISID=secret; __Secure-3PAPISID=other",
        authUser: "1", pageId: nil, dataSyncId: nil, visitorData: nil
    )
    let header = credentials.authorization(origin: "https://music.youtube.com", now: Date(timeIntervalSince1970: 1_700_000_000))

    #expect(header == "SAPISIDHASH 1700000000_\(SHA1.hex("1700000000 secret https://music.youtube.com"))")
}

@Test func credentialsWithoutApiSidCannotSign() {
    let partial = Credentials(cookie: "NID=1; HSID=h", authUser: nil, pageId: nil, dataSyncId: nil, visitorData: nil)
    let secure = Credentials(cookie: "__Secure-3PAPISID=x", authUser: nil, pageId: nil, dataSyncId: nil, visitorData: nil)

    #expect(!partial.canSign)
    #expect(secure.canSign)
}

@Test func dataSyncIdPrefersPageIdThenDelegatedHalf() {
    let personal = Credentials(cookie: "", authUser: nil, pageId: nil, dataSyncId: "1234||5678", visitorData: nil)
    let single = Credentials(cookie: "", authUser: nil, pageId: nil, dataSyncId: "1234||", visitorData: nil)
    let brand = Credentials(cookie: "", authUser: nil, pageId: "brand", dataSyncId: "1234||5678", visitorData: nil)

    #expect(personal.dataSyncId == "5678")
    #expect(single.dataSyncId == "1234")
    #expect(brand.dataSyncId == "brand")
}

@Test func accountMenuReadsNameEmailAndPhoto() throws {
    let response = try #require(JSONSerialization.jsonObject(with: Data("""
    {"actions":[{"openPopupAction":{"popup":{"multiPageMenuRenderer":{"header":{"activeAccountHeaderRenderer":{
      "accountName":{"runs":[{"text":"Septian"}]},
      "channelHandle":{"runs":[{"text":"@septian"}]},
      "accountPhoto":{"thumbnails":[{"url":"https://yt3/a=s48"},{"url":"https://yt3/a=s88"}]}}}}}}}]}
    """.utf8)) as? JSON)

    let account = try #require(Parser.account(response))

    #expect(account.name == "Septian")
    #expect(account.email == "@septian")
    #expect(account.photoURL?.absoluteString == "https://yt3/a=s88")
}
