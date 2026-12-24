import Foundation

/// Error envelope shared by all services:
/// `{"error":{"code":"…","message":"…","fields":{…},"details":{…}},"request_id":"…"}`.
struct APIError: LocalizedError, Equatable {
    let status: Int
    let code: String
    let message: String
    var fields: [String: String] = [:]
    var details: [String: String] = [:]

    var errorDescription: String? { message }
    /// No HTTP response at all: offline, timeout, refused connection.
    var isTransport: Bool { status == 0 }
    var isTemporary: Bool { isTransport || status >= 500 }

    static func transport(_ error: Error) -> APIError {
        APIError(status: 0, code: "NETWORK", message: "Нет соединения с сервером")
    }
}

enum AuthMode { case none, optional, required }

struct UploadFile: Equatable {
    var field = "image"
    let fileName: String
    let mimeType: String
    let data: Data
}

struct APIRequest {
    var method = "GET"
    var path: String
    var query: [URLQueryItem] = []
    var body: Data?
    var contentType = "application/json"
    var auth = AuthMode.optional
    var idempotencyKey: String?
    /// False for background checks whose failure the user doesn't need to hear about.
    var reportsProblems = true

    init(_ method: String = "GET", _ path: String, query: [URLQueryItem] = [], auth: AuthMode = .optional) {
        self.method = method
        self.path = path
        self.query = query
        self.auth = auth
    }

    func json<T: Encodable>(_ value: T) -> APIRequest {
        var copy = self
        copy.body = try? APIClient.encoder.encode(value)
        return copy
    }

    /// `multipart/form-data` with text fields and at most one file (posts and catalog submissions).
    func multipart(_ fields: [(String, String)], file: UploadFile? = nil) -> APIRequest {
        var copy = self
        let boundary = "shelf-" + UUID().uuidString
        var data = Data()
        func add(_ text: String) { data.append(Data(text.utf8)) }
        for (name, value) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        if let file {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.fileName)\"\r\n")
            add("Content-Type: \(file.mimeType)\r\n\r\n")
            data.append(file.data)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        copy.body = data
        copy.contentType = "multipart/form-data; boundary=" + boundary
        return copy
    }

    func silent() -> APIRequest {
        var copy = self
        copy.reportsProblems = false
        return copy
    }

    func idempotent(_ key: String = UUID().uuidString) -> APIRequest {
        var copy = self
        copy.idempotencyKey = key
        return copy
    }
}

/// HTTP client for one service. Clients share a `SessionStore`, refresh an expired access token once
/// and retry the request; a revoked or expired session signs the user out.
@MainActor
final class APIClient {
    let baseURL: URL
    private let urlSession: URLSession
    private let sessionStore: SessionStore

    init(baseURL: URL, sessionStore: SessionStore, configuration: URLSessionConfiguration = .default) {
        self.baseURL = baseURL
        self.sessionStore = sessionStore
        configuration.timeoutIntervalForRequest = 20
        self.urlSession = URLSession(configuration: configuration)
    }

    nonisolated static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    nonisolated static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = ISO8601.parse(text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported date \(text)")
        }
        return decoder
    }()

    func send<T: Decodable>(_ request: APIRequest, as type: T.Type = T.self) async throws -> T {
        let data = try await perform(request)
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError(status: 200, code: "INVALID_RESPONSE", message: "Сервер вернул неожиданный ответ")
        }
    }

    func send(_ request: APIRequest) async throws {
        _ = try await perform(request)
    }

    private func perform(_ request: APIRequest, retried: Bool = false) async throws -> Data {
        if request.auth == .required, sessionStore.session == nil {
            throw APIError(status: 401, code: "UNAUTHORIZED", message: "Требуется вход")
        }
        if request.auth != .none, !retried, sessionStore.needsRefresh {
            _ = try? await sessionStore.refresh()
        }
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await transfer(urlRequest(for: request))
        } catch let error as APIError {
            if request.reportsProblems { Self.report(error) }
            throw error
        }
        guard (200..<300).contains(response.statusCode) else {
            let error = Self.error(from: data, status: response.statusCode)
            // 502–504: the service is down or not reachable; a 500 is the screen's own error to explain.
            if (502...504).contains(response.statusCode), request.reportsProblems { Self.report(error) }
            if response.statusCode == 401, error.code == "UNAUTHORIZED", request.auth != .none, !retried,
               sessionStore.session != nil, (try? await sessionStore.refresh()) != nil {
                return try await perform(request, retried: true)
            }
            // The session ends only when User Service rejects the refresh token (inside `refresh()`). A service that
            // refuses a freshly renewed token has a problem of its own, and the user stays signed in.
            throw error
        }
        return data
    }

    private func urlRequest(for request: APIRequest) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(request.path), resolvingAgainstBaseURL: false)!
        if !request.query.isEmpty { components.queryItems = request.query }
        var urlRequest = URLRequest(url: components.url!)
        urlRequest.httpMethod = request.method
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = request.body {
            urlRequest.httpBody = body
            urlRequest.setValue(request.contentType, forHTTPHeaderField: "Content-Type")
        }
        if request.auth != .none, let token = sessionStore.session?.accessToken {
            urlRequest.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let key = request.idempotencyKey { urlRequest.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        return urlRequest
    }

    private func transfer(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError(status: 0, code: "INVALID_RESPONSE", message: "Сервер вернул неожиданный ответ")
            }
            return (data, http)
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.transport(error)
        }
    }

    /// Lost connection and unavailable services are announced once for the whole app (see AppModel), so every
    /// screen explains them the same way.
    nonisolated static let problemNotification = Notification.Name("ShelfAPIProblem")

    nonisolated private static func report(_ error: APIError) {
        NotificationCenter.default.post(name: problemNotification, object: nil, userInfo: ["error": error])
    }

    nonisolated static func error(from data: Data, status: Int) -> APIError {
        struct Envelope: Decodable {
            struct Body: Decodable {
                let code: String
                let message: String?
                let fields: [String: FlexibleText]?
                let details: [String: FlexibleText]?
            }
            let error: Body
        }
        guard let envelope = try? decoder.decode(Envelope.self, from: data) else {
            return APIError(status: status, code: status >= 500 ? "SERVICE_UNAVAILABLE" : "HTTP_\(status)",
                            message: "Ошибка сервера (\(status))")
        }
        return APIError(status: status, code: envelope.error.code, message: envelope.error.message ?? envelope.error.code,
                        fields: envelope.error.fields?.mapValues(\.text) ?? [:],
                        details: envelope.error.details?.mapValues(\.text) ?? [:])
    }
}

/// Accepts a string, a number or an array of strings (validation messages differ between services).
struct FlexibleText: Decodable {
    let text: String
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) { text = string }
        else if let number = try? container.decode(Double.self) { text = number.rounded() == number ? String(Int(number)) : String(number) }
        else if let list = try? container.decode([String].self) { text = list.joined(separator: "\n") }
        else { text = "" }
    }
}

/// Identifiers are opaque strings in the contract, but Catalog sends integers.
struct FlexibleID: Decodable, Hashable {
    let value: String
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) { value = String(number) }
        else { value = try container.decode(String.self) }
    }
}

enum ISO8601 {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let plain = ISO8601DateFormatter()

    static func parse(_ text: String) -> Date? {
        if let date = fractional.date(from: text) ?? plain.date(from: text) { return date }
        // .NET writes up to 7 fractional digits and may omit the zone for UTC values.
        var trimmed = text
        if let dot = trimmed.firstIndex(of: ".") {
            let tail = trimmed[dot...].drop(while: { $0 == "." || $0.isNumber })
            let digits = trimmed[trimmed.index(after: dot)...].prefix(while: \.isNumber).prefix(3)
            trimmed = String(trimmed[..<dot]) + "." + digits + tail
        }
        if !trimmed.hasSuffix("Z"), trimmed.range(of: #"[+-]\d{2}:\d{2}$"#, options: .regularExpression) == nil {
            trimmed += "Z"
        }
        return fractional.date(from: trimmed) ?? plain.date(from: trimmed)
    }

    static func string(_ date: Date) -> String { fractional.string(from: date) }
}
