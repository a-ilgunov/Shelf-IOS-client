import XCTest
@testable import Shelf

/// Serves fixed responses and records the requests a client sends.
final class FixtureProtocol: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(request)
        let url = request.url!
        let key = "\(request.httpMethod ?? "GET") \(url.path)"
        let (status, body) = Self.routes[key] ?? Self.routes[key + "?" + (url.query ?? "")] ?? (404, #"{"error":{"code":"NOT_FOUND","message":"нет"}}"#)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class ServiceDecodingTests: XCTestCase {
    private var session: SessionStore!

    override func setUp() {
        FixtureProtocol.routes = [:]
        FixtureProtocol.requests = []
        session = SessionStore(refreshBaseURL: nil, keychain: nil)
    }

    private func client(_ base: String = "https://shelf.test/api/v1") -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        return APIClient(baseURL: URL(string: base)!, sessionStore: session, configuration: configuration)
    }

    // MARK: Catalog

    func testCatalogBareArrayPageAndRatings() async throws {
        let objects = (1...20).map { #"{"id":\#($0),"title":"Объект \#($0)","category_id":1,"image_url":null,"rating_summary":{"average":null,"count":0},"rating_summary_status":"available"}"# }
        FixtureProtocol.routes["GET /api/v1/catalog/objects"] = (200, "[" + objects.joined(separator: ",") + "]")
        let catalog = RemoteCatalogService(client: client())
        let page = try await catalog.objects(query: nil, categoryID: "1", from: nil, limit: 20)
        XCTAssertEqual(page.items.count, 20)
        XCTAssertEqual(page.next, .page(2))
        XCTAssertEqual(page.items[0].id, "1")
        XCTAssertEqual(page.items[0].rating, .summary(RatingSummary(average: nil, count: 0)), "no ratings is not 0.0")
        let query = FixtureProtocol.requests.last?.url?.query ?? ""
        XCTAssertTrue(query.contains("category_id=1") && query.contains("page=1"), query)
    }

    func testCatalogCursorPageAndUnavailableAverage() async throws {
        FixtureProtocol.routes["GET /api/v1/catalog/objects"] = (200, #"""
        {"items":[{"id":"7","title":"Дюна","category_id":"1","rating_summary":null,"rating_summary_status":"unavailable"},
                  {"id":"8","title":"Акира","category_id":"2","rating_summary":{"average":8.66,"count":3}}],
         "next_cursor":"abc"}
        """#)
        let page = try await RemoteCatalogService(client: client()).objects(query: "ду", categoryID: nil, from: nil, limit: 20)
        XCTAssertEqual(page.next, .cursor("abc"))
        XCTAssertEqual(page.items[0].rating, .unavailable)
        XCTAssertEqual(page.items[1].rating, .summary(RatingSummary(average: 8.66, count: 3)))
        XCTAssertEqual(Format.rating(8.66), "8,7")
    }

    func testCategoriesCapabilitiesAndMissingObject() async throws {
        FixtureProtocol.routes["GET /api/v1/catalog/categories"] = (200, #"""
        {"items":[{"id":1,"name":"Книги","capabilities":{"supports_status":true,"allowed_statuses":["Читаю","Прочитано"]}},
                  {"id":2,"name":"Фигурки"}]}
        """#)
        FixtureProtocol.routes["GET /api/v1/catalog/objects/5"] = (404, #"{"error":{"code":"NOT_FOUND","message":"Объект каталога не найден"},"request_id":"r"}"#)
        let catalog = RemoteCatalogService(client: client())
        let categories = try await catalog.categories()
        XCTAssertEqual(categories[0].allowedStatuses, ["Читаю", "Прочитано"])
        XCTAssertTrue(categories[0].supportsStatus)
        XCTAssertFalse(categories[1].supportsStatus, "a category without capabilities has no statuses")
        do {
            _ = try await catalog.object(id: "5")
            XCTFail("expected not found")
        } catch {
            XCTAssertEqual(error as? CatalogError, .objectNotFound)
        }
    }

    // MARK: Errors and auth

    func testErrorEnvelopeWithFields() {
        let error = APIClient.error(from: Data(#"""
        {"error":{"code":"INVALID_REGISTRATION","message":"Проверьте данные","fields":{"email":"Введите корректный адрес электронной почты"}},"request_id":"req_1"}
        """#.utf8), status: 400)
        XCTAssertEqual(error.code, "INVALID_REGISTRATION")
        XCTAssertEqual(error.fields["email"], "Введите корректный адрес электронной почты")
        XCTAssertEqual(APIClient.error(from: Data("<html>".utf8), status: 502).code, "SERVICE_UNAVAILABLE")
    }

    func testLoginStartsSessionAndMapsLockout() async throws {
        FixtureProtocol.routes["POST /auth/login"] = (200, #"""
        {"access_token":"a","refresh_token":"r","expires_in":899,"user":{"id":"11111111-1111-4111-8111-111111111111","email":"anna@example.com","username":"Anna","avatar_url":null,"banner_url":null,"description":null,"friends_count":0,"privacy":{"profile_visibility":"public"}}}
        """#)
        let auth = RemoteAuthService(client: client("https://shelf.test"), session: session)
        try await auth.login(identifier: "anna@example.com", password: "ExamplePass123!", remember: false)
        XCTAssertEqual(session.userID, "11111111-1111-4111-8111-111111111111")
        XCTAssertEqual(AuthMessages.login(APIError(status: 429, code: "LOGIN_LOCKED", message: "")),
                       "Вход по этому идентификатору временно заблокирован на 1 час")
        XCTAssertEqual(AuthMessages.login(APIError(status: 401, code: "BAD_CREDENTIALS", message: "")),
                       "Неверный адрес электронной почты, имя пользователя или пароль")
    }

    func testCollectionStubReadsUserFromJWT() {
        // Payload {"user_id":"u-42"} encoded as base64url.
        let token = "eyJhbGciOiJIUzI1NiJ9.eyJ1c2VyX2lkIjoidS00MiJ9.signature"
        XCTAssertEqual(CollectionStubProtocol.userID(from: "Bearer " + token), "u-42")
        XCTAssertEqual(CollectionStubProtocol.userID(from: "Bearer mock:anna"), "anna")
        XCTAssertNil(CollectionStubProtocol.userID(from: nil))
    }

    // MARK: User Service

    private func signedInProfiles() -> RemoteProfileService {
        session.start(accessToken: "a", refreshToken: "r", expiresIn: 3600, userID: "me-id", remember: false)
        let users = client("https://users.test")
        return RemoteProfileService(users: users, communities: client(), session: session)
    }

    func testPrivateProfileHidesSections() async throws {
        let profiles = signedInProfiles()
        FixtureProtocol.routes["GET /users/u2"] = (200, #"{"id":"u2","username":"Anna","avatar_url":null,"banner_url":null,"is_private":true}"#)
        for path in ["/users/me/friends", "/users/me/blocks"] { FixtureProtocol.routes["GET " + path] = (200, #"{"items":[],"next_cursor":null}"#) }
        FixtureProtocol.routes["GET /friend-requests"] = (200, #"{"items":[],"next_cursor":null}"#)
        let profile = try await profiles.profile(id: "u2")
        XCTAssertTrue(profile.isPrivate)
        XCTAssertNil(profile.friends)
        XCTAssertEqual(profile.relationship, ProfileRelationship.none)
    }

    func testAcceptUsesRequestIDFromIncomingList() async throws {
        let profiles = signedInProfiles()
        FixtureProtocol.routes["GET /friend-requests"] = (200, #"""
        {"items":[{"id":"req-9","status":"pending","created_at":"2026-11-26T10:00:00Z","user":{"id":"u2","username":"anna_books","avatar_url":null}}],"next_cursor":null}
        """#)
        FixtureProtocol.routes["POST /friend-requests/req-9/accept"] = (409, #"{"error":{"code":"FRIEND_REQUEST_NOT_PENDING","message":"Заявка больше не ожидает ответа"}}"#)
        do {
            _ = try await profiles.perform(.acceptRequest, for: "u2")
            XCTFail("expected a stale request")
        } catch FriendshipError.noLongerCurrent {
            XCTAssertTrue(FixtureProtocol.requests.contains { $0.url?.path == "/friend-requests/req-9/accept" })
        }
    }

    func testFriendRequestSendsIdempotencyKeyWithoutBody() async throws {
        let profiles = signedInProfiles()
        FixtureProtocol.routes["POST /users/u3/friend-requests"] = (403, #"{"error":{"code":"INTERACTION_BLOCKED","message":"Взаимодействие недоступно"}}"#)
        do {
            _ = try await profiles.perform(.requestFriendship, for: "u3")
            XCTFail("expected a block")
        } catch FriendshipError.blocked {
            let request = try XCTUnwrap(FixtureProtocol.requests.last)
            XCTAssertNotNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a")
        }
    }

    func testUserSearchUsesCursor() async throws {
        let profiles = signedInProfiles()
        FixtureProtocol.routes["GET /users"] = (200, #"{"items":[{"id":"u1","username":"Anna","avatar_url":null}],"next_cursor":"c2"}"#)
        let page = try await profiles.searchUsers("an", cursor: "c1")
        XCTAssertEqual(page.users.map(\.name), ["Anna"])
        XCTAssertEqual(page.nextCursor, "c2")
        let query = FixtureProtocol.requests.last?.url?.query ?? ""
        XCTAssertTrue(query.contains("q=an") && query.contains("cursor=c1"), query)
        XCTAssertNil(FixtureProtocol.requests.last?.value(forHTTPHeaderField: "Authorization"), "search is public")
    }
}
