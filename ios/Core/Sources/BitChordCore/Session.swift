import Foundation

public struct Credentials: Codable, Sendable, Equatable {
    public let cookie: String
    public let authUser: String?
    public let pageId: String?
    public let dataSyncId: String?
    public let visitorData: String?

    public init(cookie: String, authUser: String?, pageId: String?, dataSyncId: String?, visitorData: String?) {
        self.cookie = cookie
        self.authUser = authUser
        self.pageId = pageId
        self.dataSyncId = Self.normalized(dataSyncId: pageId ?? dataSyncId)
        self.visitorData = visitorData
    }

    public var canSign: Bool { sapisid != nil }

    var sapisid: String? {
        let jar = Dictionary(
            cookie.split(separator: ";").compactMap { entry -> (String, String)? in
                let pair = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else { return nil }
                return (pair[0], pair[1])
            },
            uniquingKeysWith: { first, _ in first }
        )
        return ["SAPISID", "__Secure-3PAPISID", "__Secure-1PAPISID"].lazy.compactMap { jar[$0] }.first
    }

    func authorization(origin: String, now: Date = Date()) -> String? {
        guard let sapisid else { return nil }
        let timestamp = Int(now.timeIntervalSince1970)
        return "SAPISIDHASH \(timestamp)_\(SHA1.hex("\(timestamp) \(sapisid) \(origin)"))"
    }

    static func normalized(dataSyncId raw: String?) -> String? {
        guard let value = raw, !value.isEmpty else { return nil }
        guard let range = value.range(of: "||") else { return value }
        let after = String(value[range.upperBound...]), before = String(value[..<range.lowerBound])
        return after.isEmpty ? (before.isEmpty ? nil : before) : after
    }
}

public struct Account: Codable, Sendable, Equatable {
    public let name: String
    public let email: String
    public let photoURL: URL?
}

enum SHA1 {
    static func hex(_ text: String) -> String {
        digest(Array(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476, 0xC3D2_E1F0]
        var data = message
        let bitLength = UInt64(message.count) * 8
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        data += (0..<8).reversed().map { UInt8(truncatingIfNeeded: bitLength >> (UInt64($0) * 8)) }

        for chunk in stride(from: 0, to: data.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 80)
            for i in 0..<16 {
                let base = chunk + i * 4
                w[i] = UInt32(data[base]) << 24 | UInt32(data[base + 1]) << 16 | UInt32(data[base + 2]) << 8 | UInt32(data[base + 3])
            }
            for i in 16..<80 {
                let value = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]
                w[i] = value << 1 | value >> 31
            }
            var (a, b, c, d, e) = (h[0], h[1], h[2], h[3], h[4])
            for i in 0..<80 {
                let (f, k): (UInt32, UInt32)
                switch i {
                case 0..<20: (f, k) = ((b & c) | (~b & d), 0x5A82_7999)
                case 20..<40: (f, k) = (b ^ c ^ d, 0x6ED9_EBA1)
                case 40..<60: (f, k) = ((b & c) | (b & d) | (c & d), 0x8F1B_BCDC)
                default: (f, k) = (b ^ c ^ d, 0xCA62_C1D6)
                }
                let temp = (a << 5 | a >> 27) &+ f &+ e &+ k &+ w[i]
                (e, d, c, b, a) = (d, c, b << 30 | b >> 2, a, temp)
            }
            h[0] = h[0] &+ a
            h[1] = h[1] &+ b
            h[2] = h[2] &+ c
            h[3] = h[3] &+ d
            h[4] = h[4] &+ e
        }
        return h.flatMap { word in (0..<4).reversed().map { UInt8(truncatingIfNeeded: word >> (UInt32($0) * 8)) } }
    }
}

actor SessionBox {
    private(set) var credentials: Credentials?

    func set(_ credentials: Credentials?) {
        self.credentials = credentials
    }
}

extension Parser {
    static func account(_ response: JSON) -> Account? {
        guard let header = collect("activeAccountHeaderRenderer", in: response).first else { return nil }
        let name = text(header.obj("accountName"))
        guard !name.isEmpty else { return nil }
        let email = [text(header.obj("email")), header.obj("email")?.str("simpleText") ?? "", text(header.obj("channelHandle"))]
            .first { !$0.isEmpty } ?? ""
        return Account(name: name, email: email, photoURL: lastThumbnail(header.obj("accountPhoto")))
    }
}
