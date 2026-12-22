import Foundation
import Security

struct SiteSession: Codable {
    var domain: String
    var cookies: [String: String]
    var email: String?
    var updatedAt: Date
}

final class SessionStore: @unchecked Sendable {
    static let shared = SessionStore()

    private let lock = NSLock()
    private var sessions: [String: SiteSession] = [:]
    private let service = "com.iamnewhands.esjzone.session"
    private let account = "sites"
    private let fallbackKey = "esjzone.sessions.fallback"

    private init() {
        load()
    }

    func session(for domain: String) -> SiteSession? {
        lock.lock(); defer { lock.unlock() }
        return sessions[domain]
    }

    func hasCredentials(_ domain: String) -> Bool {
        guard let session = session(for: domain) else { return false }
        let key = session.cookies["ews_key"] ?? ""
        let token = session.cookies["ews_token"] ?? ""
        return !key.isEmpty && !token.isEmpty
    }

    func hasAnyCredentials() -> Bool {
        EsjzoneURL.domains.contains { hasCredentials($0) }
    }

    func email(for domain: String) -> String? {
        session(for: domain)?.email
    }

    func cookieHeader(for domain: String) -> String {
        guard let session = session(for: domain), !session.cookies.isEmpty else { return "" }
        return session.cookies
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }

    func save(_ session: SiteSession) {
        lock.lock()
        sessions[session.domain] = session
        persistLocked()
        lock.unlock()
    }

    func mergeCookies(domain: String, cookies: [String: String]) {
        guard !cookies.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard var session = sessions[domain] else { return }
        var merged = session.cookies
        for (key, value) in cookies {
            if value.isEmpty || value.lowercased() == "deleted" {
                merged.removeValue(forKey: key)
            } else {
                merged[key] = value
            }
        }
        guard merged != session.cookies else { return }
        session.cookies = merged
        session.updatedAt = Date()
        sessions[domain] = session
        persistLocked()
    }

    func clear(domain: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let domain = domain {
            sessions.removeValue(forKey: domain)
        } else {
            sessions.removeAll()
        }
        persistLocked()
    }

    var loggedDomains: [String] {
        EsjzoneURL.domains.filter { hasCredentials($0) }
    }

    // MARK: - Persistence

    private func load() {
        if let data = readKeychain(), let decoded = try? JSONDecoder().decode([String: SiteSession].self, from: data) {
            sessions = decoded
            return
        }
        if let data = UserDefaults.standard.data(forKey: fallbackKey),
           let decoded = try? JSONDecoder().decode([String: SiteSession].self, from: data) {
            sessions = decoded
        }
    }

    private func persistLocked() {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        if !writeKeychain(data) {
            UserDefaults.standard.set(data, forKey: fallbackKey)
        }
    }

    private func readKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    private func writeKeychain(_ data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        if updateStatus != errSecItemNotFound { SecItemDelete(query as CFDictionary) }
        var addAttributes = query
        addAttributes[kSecValueData as String] = data
        addAttributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(addAttributes as CFDictionary, nil)
        return status == errSecSuccess
    }
}
