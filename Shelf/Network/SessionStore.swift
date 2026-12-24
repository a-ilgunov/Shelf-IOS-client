import Foundation
import Security

/// The signed-in session shared by all API clients. "Запомнить меня" keeps it in the Keychain;
/// otherwise it lives only until the app is closed.
@MainActor
final class SessionStore: ObservableObject {
    struct Session: Codable, Equatable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var userID: String
        var remember: Bool
    }

    @Published private(set) var session: Session?
    /// Set when User Service rejected the refresh token, as opposed to signing out.
    @Published private(set) var expired = false
    /// User Service base URL for `POST /auth/refresh`; nil when tokens are local test values.
    private let refreshBaseURL: URL?
    private let keychain: Keychain?
    private var refreshTask: Task<Session, Error>?

    init(refreshBaseURL: URL?, keychain: Keychain? = Keychain(service: "ru.shelf.ios.session")) {
        self.refreshBaseURL = refreshBaseURL
        self.keychain = keychain
        if let data = keychain?.read(), let saved = try? JSONDecoder().decode(Session.self, from: data) {
            session = saved
        }
    }

    var userID: String? { session?.userID }
    var needsRefresh: Bool {
        guard refreshBaseURL != nil, let session else { return false }
        return session.expiresAt.timeIntervalSinceNow < 30
    }

    func start(accessToken: String, refreshToken: String, expiresIn: TimeInterval, userID: String, remember: Bool) {
        expired = false
        let session = Session(accessToken: accessToken, refreshToken: refreshToken,
                              expiresAt: Date().addingTimeInterval(expiresIn), userID: userID, remember: remember)
        self.session = session
        persist(session)
    }

    func end() {
        refreshTask?.cancel()
        refreshTask = nil
        session = nil
        keychain?.delete()
    }

    /// Rotates the token pair. Concurrent callers share one request because the old refresh token
    /// stops working after the first successful rotation.
    @discardableResult
    func refresh() async throws -> Session {
        if let refreshTask { return try await refreshTask.value }
        guard let current = session, let refreshBaseURL else {
            throw APIError(status: 401, code: "UNAUTHORIZED", message: "Требуется вход")
        }
        let task = Task { () throws -> Session in
            var request = URLRequest(url: refreshBaseURL.appendingPathComponent("auth/refresh"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": current.refreshToken])
            let data: Data, response: URLResponse
            do { (data, response) = try await URLSession.shared.data(for: request) }
            catch { throw APIError.transport(error) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw APIClient.error(from: data, status: status) }
            struct Pair: Decodable { let accessToken: String; let refreshToken: String; let expiresIn: Double }
            let pair = try APIClient.decoder.decode(Pair.self, from: data)
            return Session(accessToken: pair.accessToken, refreshToken: pair.refreshToken,
                           expiresAt: Date().addingTimeInterval(pair.expiresIn), userID: current.userID,
                           remember: current.remember)
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let renewed = try await task.value
            guard session?.userID == renewed.userID else { throw CancellationError() }
            session = renewed
            persist(renewed)
            return renewed
        } catch let error as APIError where error.status == 401 {
            end()
            expired = true
            throw error
        }
    }

    private func persist(_ session: Session) {
        if session.remember, let data = try? JSONEncoder().encode(session) {
            keychain?.write(data)
        } else {
            keychain?.delete()
        }
    }
}

struct Keychain {
    let service: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "session"]
    }

    func read() -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        return SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    func write(_ data: Data) {
        let attributes = [kSecValueData as String: data,
                          kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [String: Any]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}
