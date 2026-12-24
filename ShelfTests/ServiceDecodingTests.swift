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
        return RemoteProfileService(users: users, session: session)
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

    // MARK: Community

    func testCommunityPostsCommentsAndUserCommunities() async throws {
        let post = #"{"id":"5b0c8a3e-0000-4000-8000-000000000001","community_id":"c1","author_id":"u1","author":{"id":"u1","username":"masha","avatar_url":null},"text":"Привет","image_url":"https://s3.test/p.png","catalog_object":{"id":7,"title":"Дюна","category_id":1,"image_url":null,"rating_summary":{"average":8.5,"count":2}},"created_at":"2026-12-11T10:15:30.123456Z","comment_count":3}"#
        FixtureProtocol.routes["GET /api/v1/feed"] = (200, #"{"items":["# + post + #"],"next_cursor":"n1"}"#)
        FixtureProtocol.routes["POST /api/v1/communities/c1/posts"] = (201, post)
        FixtureProtocol.routes["GET /api/v1/posts/p1/comments"] = (200, #"{"items":[{"id":"k1","post_id":"p1","author_id":"u2","text":"Да","created_at":"2026-12-11T10:16:00Z"}],"next_cursor":null}"#)
        FixtureProtocol.routes["GET /api/v1/users/u2"] = (200, #"{"id":"u2","username":"ilya","is_private":false}"#)
        FixtureProtocol.routes["GET /api/v1/users/u1/communities"] = (200, #"{"items":[{"id":"c1","name":"Книги","image_url":null,"member_count":4,"visibility":"public","my_membership":"owner"}],"next_cursor":null}"#)
        session.start(accessToken: "a", refreshToken: "r", expiresIn: 3600, userID: "u1", remember: false)
        let communities = RemoteCommunityService(client: client(), users: client())

        let feed = try await communities.feed(cursor: nil)
        XCTAssertEqual(feed.nextCursor, "n1")
        let first = try XCTUnwrap(feed.items.first)
        XCTAssertEqual(first.author.name, "masha")
        XCTAssertEqual(first.object?.id, "7")
        XCTAssertEqual(first.object?.ratingAverage, 8.5)
        XCTAssertEqual(first.commentCount, 3)

        _ = try await communities.createPost(communityID: "c1", NewPost(text: "Привет", image: UploadFile(fileName: "p.png", mimeType: "image/png", data: Data([1, 2])), objectID: "7"), idempotencyKey: "key-1")
        let upload = try XCTUnwrap(FixtureProtocol.requests.last { $0.httpMethod == "POST" })
        XCTAssertEqual(upload.value(forHTTPHeaderField: "Idempotency-Key"), "key-1")
        XCTAssertTrue(upload.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)

        let comments = try await communities.comments(postID: "p1", cursor: nil)
        XCTAssertEqual(comments.items.first?.author.name, "ilya", "comment authors are resolved through User Service")

        let mine = try await communities.userCommunities(userID: "u1", cursor: nil, limit: 2)
        XCTAssertEqual(mine.items.first?.isOwner, true)
        XCTAssertEqual(mine.items.first?.memberCount, 4)
        XCTAssertTrue(FixtureProtocol.requests.contains { $0.url?.query?.contains("limit=2") == true })
    }

    // MARK: Collection

    func testCollectionServiceFormatWithNumericIDsAndNestedItems() async throws {
        let object = #"{"id":7,"title":"Дюна","category_id":1,"image_url":null,"capabilities":{"supports_status":true,"allowed_statuses":["Читаю"]},"rating_summary":{"average":0,"count":1}}"#
        FixtureProtocol.routes["GET /api/v1/users/u1/collections"] = (200, #"{"items":[{"id":3,"name":"Книги","visibility":"public","created_at":"2026-12-21T17:18:10.016792Z","items_count":2}],"next_cursor":4}"#)
        FixtureProtocol.routes["GET /api/v1/collections/3"] = (200, #"{"id":3,"name":"Книги","description":null,"visibility":"public","owner_id":"u1","items":{"items":[{"id":11,"object":"# + object + #","status":"Читаю","rating":0}],"next_cursor":12}}"#)
        FixtureProtocol.routes["GET /api/v1/users/u1"] = (200, #"{"id":"u1","username":"anna","is_private":false}"#)
        let profiles = RemoteProfileService(users: client(), session: session)
        let collections = RemoteCollectionService(client: client(), catalog: RemoteCatalogService(client: client())) {
            try? await profiles.profile(id: $0).name
        }

        let page = try await collections.collections(ownerID: "u1", cursor: nil, limit: 20)
        XCTAssertEqual(page.items.first?.id, "3")
        XCTAssertEqual(page.items.first?.itemCount, 2, "items_count")
        XCTAssertEqual(page.nextCursor, "4", "numeric cursor")

        let contents = try await collections.collection(id: "3", query: nil, cursor: nil)
        XCTAssertEqual(contents.collection.ownerName, "anna", "the owner's name comes from User Service")
        XCTAssertEqual(contents.items.first?.id, "11")
        XCTAssertEqual(contents.items.first?.objectID, "7", "the object id is taken from the object")
        XCTAssertEqual(contents.items.first?.rating, 0)
        XCTAssertEqual(contents.items.first?.status, "Читаю")
        XCTAssertEqual(contents.nextCursor, "12")
    }

    /// Collection Service sends no count with a collection: a longer one takes it from the owner's list.
    func testCollectionCountAndRemovedDescription() async throws {
        session.start(accessToken: "t", refreshToken: "r", expiresIn: 900, userID: "u1", remember: false)
        let item = #"{"id":11,"object":{"id":7,"title":"Дюна","category_id":1},"status":null,"rating":null}"#
        FixtureProtocol.routes["GET /api/v1/collections/3"] = (200, #"{"id":3,"name":"Книги","visibility":"public","owner_id":"u1","items":{"items":["# + item + #"],"next_cursor":12}}"#)
        FixtureProtocol.routes["GET /api/v1/users/u1/collections"] = (200, #"{"items":[{"id":3,"name":"Книги","items_count":45}],"next_cursor":null}"#)
        FixtureProtocol.routes["PATCH /api/v1/collections/3"] = (200, #"{"id":3,"name":"Книги","description":"","visibility":"public","owner_id":"u1"}"#)
        let collections = RemoteCollectionService(client: client(), catalog: RemoteCatalogService(client: client()))
        let long = try await collections.collection(id: "3", query: nil, cursor: nil)
        XCTAssertEqual(long.collection.itemCount, 45, "not the number of loaded cards")
        let search = try await collections.collection(id: "3", query: "дю", cursor: nil)
        XCTAssertNil(search.collection.itemCount, "found objects are not the size of the collection")
        FixtureProtocol.routes["GET /api/v1/collections/3"] = (200, #"{"id":3,"name":"Книги","visibility":"public","owner_id":"u1","items":{"items":["# + item + #"],"next_cursor":null}}"#)
        let short = try await collections.collection(id: "3", query: nil, cursor: nil)
        XCTAssertEqual(short.collection.itemCount, 1)
        let updated = try await collections.update(id: "3", name: nil, description: .some(nil), visibility: nil)
        XCTAssertNil(updated.description)
    }

    // MARK: Profile sections

    func testFailedSectionIsNotShownAsHidden() async throws {
        session.start(accessToken: "t", refreshToken: "r", expiresIn: 900, userID: "u1", remember: false)
        FixtureProtocol.routes["GET /users/me"] = (200, #"{"id":"u1","username":"anna","friends_count":2}"#)
        FixtureProtocol.routes["GET /users/me/friends"] = (500, #"{"error":{"code":"INTERNAL_SERVER_ERROR","message":"нет"}}"#)
        let profile = try await RemoteProfileService(users: client("https://shelf.test"), session: session).myProfile()
        XCTAssertNil(profile.friends)
        XCTAssertEqual(profile.unavailable, [.friends])
    }

    func testBlockedUsersPage() async throws {
        session.start(accessToken: "t", refreshToken: "r", expiresIn: 900, userID: "u1", remember: false)
        FixtureProtocol.routes["GET /users/me/blocks"] = (200, #"{"items":[{"id":"u2","username":"ilya","avatar_url":null}],"next_cursor":"b2"}"#)
        let page = try await RemoteProfileService(users: client("https://shelf.test"), session: session).friendsPage(.blocked, cursor: nil)
        XCTAssertEqual(page.contacts.map(\.name), ["ilya"])
        XCTAssertEqual(page.nextCursor, "b2")
    }

    // MARK: Text

    func testOnlyWebAddressesBecomeLinks() {
        let text = "Читайте https://shelf.test/a?b=1, пишите на a@b.ru или example.com"
        let linked = Format.linked(text)
        XCTAssertEqual(String(linked.characters), text, "the text itself does not change")
        XCTAssertEqual(linked.runs.compactMap(\.link).map(\.absoluteString), ["https://shelf.test/a?b=1"])
    }

    // MARK: Session

    func testServiceRejectingRenewedTokenKeepsTheSession() async throws {
        URLProtocol.registerClass(FixtureProtocol.self)
        defer { URLProtocol.unregisterClass(FixtureProtocol.self) }
        let store = SessionStore(refreshBaseURL: URL(string: "https://shelf.test/api/v1")!, keychain: nil)
        store.start(accessToken: "old", refreshToken: "r1", expiresIn: 3600, userID: "u1", remember: false)
        let catalog = APIClient(baseURL: URL(string: "https://shelf.test/api/v1")!, sessionStore: store, configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [FixtureProtocol.self]
            return configuration
        }())
        FixtureProtocol.routes["GET /api/v1/catalog/submissions/me"] = (401, #"{"error":{"code":"UNAUTHORIZED","message":"Недействительный токен"}}"#)
        FixtureProtocol.routes["POST /api/v1/auth/refresh"] = (200, #"{"access_token":"new","refresh_token":"r2","expires_in":900}"#)

        do {
            try await catalog.send(APIRequest("GET", "catalog/submissions/me", auth: .required))
            XCTFail("the service keeps answering 401")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 401)
        }
        XCTAssertEqual(store.session?.accessToken, "new", "the token was renewed and the user is still signed in")

        FixtureProtocol.routes["POST /api/v1/auth/refresh"] = (401, #"{"error":{"code":"UNAUTHORIZED","message":"Сессия истекла"}}"#)
        _ = try? await catalog.send(APIRequest("GET", "catalog/submissions/me", auth: .required))
        XCTAssertNil(store.session, "a rejected refresh token ends the session")
        XCTAssertTrue(store.expired, "and tells the app to say that the session expired")
    }

    func testConnectionAndServiceProblemsAreAnnouncedUnlessSilent() async throws {
        var announced: [APIError] = []
        let observer = NotificationCenter.default.addObserver(forName: APIClient.problemNotification, object: nil, queue: nil) { note in
            if let error = note.userInfo?["error"] as? APIError { announced.append(error) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let offline = URLSessionConfiguration.ephemeral
        offline.protocolClasses = [OfflineProtocol.self]
        let client = APIClient(baseURL: URL(string: "https://shelf.test/api/v1")!, sessionStore: session, configuration: offline)
        _ = try? await client.send(APIRequest("GET", "feed"))
        XCTAssertEqual(announced.last?.isTransport, true)

        FixtureProtocol.routes["GET /api/v1/feed"] = (503, #"{"error":{"code":"SERVICE_UNAVAILABLE","message":"нет"}}"#)
        _ = try? await self.client().send(APIRequest("GET", "feed"))
        XCTAssertEqual(announced.last?.status, 503)
        let count = announced.count
        _ = try? await self.client().send(APIRequest("GET", "feed").silent())
        FixtureProtocol.routes["GET /api/v1/feed"] = (404, #"{"error":{"code":"NOT_FOUND","message":"нет"}}"#)
        _ = try? await self.client().send(APIRequest("GET", "feed"))
        XCTAssertEqual(announced.count, count, "silent requests and ordinary errors like 404 are not announced")
    }
}

/// Answers every request as if the device were offline.
final class OfflineProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
