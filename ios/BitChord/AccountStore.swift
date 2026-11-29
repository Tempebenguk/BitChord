import BitChordCore
import Foundation
import Observation
import Security

@MainActor @Observable
final class AccountStore {
    private(set) var account: Account?
    private(set) var isSignedIn = false
    private(set) var sessionKey: Int?

    init() {
        Task { await restore() }
    }

    func signIn(_ credentials: Credentials) async throws {
        await InnerTube.shared.setCredentials(credentials)
        do {
            account = try await InnerTube.shared.account()
            try Keychain.save(credentials)
        } catch {
            await InnerTube.shared.setCredentials(isSignedIn ? Keychain.load() : nil)
            throw error
        }
        isSignedIn = true
        sessionKey = (sessionKey ?? 0) + 1
    }

    func signOut() async {
        Keychain.delete()
        await InnerTube.shared.setCredentials(nil)
        account = nil
        isSignedIn = false
        sessionKey = (sessionKey ?? 0) + 1
    }

    private func restore() async {
        if let saved = Keychain.load() {
            await InnerTube.shared.setCredentials(saved)
            isSignedIn = true
            sessionKey = 1
            account = try? await InnerTube.shared.account()
        } else {
            sessionKey = 0
        }
    }
}

enum Keychain {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain error \(status)" }
    }

    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.music.bitchord.ios",
        kSecAttrAccount as String: "youtube-music-session",
    ]

    static func load() -> Credentials? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    static func save(_ credentials: Credentials) throws {
        delete()
        var item = base
        item[kSecValueData as String] = try JSONEncoder().encode(credentials)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func delete() {
        SecItemDelete(base as CFDictionary)
    }
}
