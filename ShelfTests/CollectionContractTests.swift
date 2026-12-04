import XCTest
@testable import Shelf

/// Contract checks of the Collection client against the agreed test responses (L01–L12).
@MainActor
final class CollectionContractTests: XCTestCase {
    private final class World {
        var relations: [String: ViewerRelation] = [:]
        var catalogDown = false
    }

    private var world = World()
    private var session: SessionStore!
    private var stub: CollectionBackendStub!
    private var service: RemoteCollectionService!
    private let catalog = MockCatalogService()

    override func setUp() async throws {
        world = World()
        session = SessionStore(refreshBaseURL: nil, keychain: nil)
        let world = self.world
        let catalog = self.catalog
        let environment = CollectionBackendStub.Environment(
            relation: { viewer, owner in
                if world.relations[owner] == .profileHidden { return .profileHidden }
                guard let viewer else { return .guest }
                return viewer == owner ? .owner : world.relations[owner] ?? .other
            },
            object: { id in
                if world.catalogDown { throw APIError(status: 503, code: "SERVICE_UNAVAILABLE", message: "down") }
                do { return try await catalog.object(id: id) } catch CatalogError.objectNotFound { return nil }
            },
            categories: { try await catalog.categories() },
            seed: { _, _ in [] },
            ownerName: { $0 == "anna" ? "Anna" : nil })
        stub = CollectionBackendStub(environment: environment, storeURL: nil)
        stub.latency = .zero
        CollectionBackendStub.shared = stub
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CollectionStubProtocol.self]
        let client = APIClient(baseURL: URL(string: "https://shelf.test/api/v1")!, sessionStore: session, configuration: configuration)
        service = RemoteCollectionService(client: client, catalog: catalog)
    }

    private func signIn(_ id: String?) {
        session.end()
        if let id { session.start(accessToken: "mock:" + id, refreshToken: "", expiresIn: 3600, userID: id, remember: false) }
    }

    private func create(_ name: String, _ visibility: CollectionVisibility) async throws -> ShelfCollection {
        try await service.create(name: name, description: nil, visibility: visibility, idempotencyKey: UUID().uuidString)
    }

    private func apiError(_ block: () async throws -> Void) async -> APIError? {
        do { try await block(); return nil } catch { return error as? APIError }
    }

    func testNewCollectionIsPrivateByDefault() async throws {
        signIn("anna")
        let response = await stub.handle(method: "POST", url: URL(string: "https://shelf.test/api/v1/collections")!,
                                         body: Data(#"{"name":"  Книги  "}"#.utf8), userID: "anna")
        XCTAssertEqual(response.status, 201)
        let body = try XCTUnwrap(response.body as? [String: Any])
        XCTAssertEqual(body["visibility"] as? String, "private")
        XCTAssertEqual(body["name"] as? String, "Книги", "name is trimmed")
    }

    func testListShowsOnlyAllowedCollectionsAndHidesVisibilityFromOthers() async throws {
        signIn("anna")
        _ = try await create("Книги", .public)
        _ = try await create("Фильмы", .friends)
        _ = try await create("Игры", .private)
        let own = try await service.collections(ownerID: "anna", cursor: nil, limit: 20)
        XCTAssertEqual(own.total, 3)
        XCTAssertEqual(Set(own.items.compactMap(\.visibility)), [.public, .friends, .private])

        signIn("boris")
        var page = try await service.collections(ownerID: "anna", cursor: nil, limit: 20)
        XCTAssertEqual(page.items.map(\.name), ["Книги"])
        XCTAssertEqual(page.total, 1, "hidden collections are not counted")
        XCTAssertNil(page.items.first?.visibility, "visibility is sent only to the owner")

        world.relations["anna"] = .friend
        page = try await service.collections(ownerID: "anna", cursor: nil, limit: 20)
        XCTAssertEqual(Set(page.items.map(\.name)), ["Книги", "Фильмы"])

        signIn(nil)
        world.relations["anna"] = nil
        page = try await service.collections(ownerID: "anna", cursor: nil, limit: 20)
        XCTAssertEqual(page.items.map(\.name), ["Книги"], "guests see public collections only")

        world.relations["anna"] = .profileHidden
        let error = await apiError { _ = try await self.service.collections(ownerID: "anna", cursor: nil, limit: 20) }
        XCTAssertEqual(error?.status, 403)
    }

    func testHiddenAndMissingCollectionsAreIndistinguishable() async throws {
        signIn("anna")
        let hidden = try await create("Игры", .private)
        let friendsOnly = try await create("Фильмы", .friends)
        signIn("boris")
        let first = await apiError { _ = try await self.service.collection(id: hidden.id, query: nil, cursor: nil) }
        let second = await apiError { _ = try await self.service.collection(id: "no-such-id", query: nil, cursor: nil) }
        let third = await apiError { _ = try await self.service.collection(id: friendsOnly.id, query: nil, cursor: nil) }
        XCTAssertEqual(first?.status, 404)
        XCTAssertEqual(first?.code, "COLLECTION_NOT_FOUND")
        XCTAssertEqual(first?.code, second?.code)
        XCTAssertEqual(first?.message, second?.message)
        XCTAssertEqual(third?.code, "COLLECTION_NOT_FOUND")
    }

    func testDuplicateObjectIsRejectedAndRetryWithSameKeyIsReplayed() async throws {
        signIn("anna")
        let collection = try await create("Книги", .private)
        let first = try await service.addItem(collectionID: collection.id, objectID: "17", idempotencyKey: "key-1")
        let replay = try await service.addItem(collectionID: collection.id, objectID: "17", idempotencyKey: "key-1")
        XCTAssertEqual(first.id, replay.id)
        let duplicate = await apiError {
            _ = try await self.service.addItem(collectionID: collection.id, objectID: "17", idempotencyKey: "key-2")
        }
        XCTAssertEqual(duplicate?.status, 409)
        XCTAssertEqual(duplicate?.code, "ALREADY_ADDED")
        let contents = try await service.collection(id: collection.id, query: nil, cursor: nil)
        XCTAssertEqual(contents.items.count, 1)
        let missing = await apiError {
            _ = try await self.service.addItem(collectionID: collection.id, objectID: "99999", idempotencyKey: "key-3")
        }
        XCTAssertEqual(missing?.code, "OBJECT_NOT_FOUND")
    }

    func testZeroRatingDiffersFromNoRating() async throws {
        signIn("anna")
        var interaction = try await service.interaction(objectID: "14")
        XCTAssertNil(interaction.rating)
        interaction = try await service.setRating(0, objectID: "14")
        XCTAssertEqual(interaction.rating, 0)
        let stored = try await service.interaction(objectID: "14")
        XCTAssertEqual(stored.rating, 0, "0 is stored, not treated as empty")

        let collection = try await create("Фильмы", .private)
        _ = try await service.addItem(collectionID: collection.id, objectID: "14", idempotencyKey: "k")
        let item = try await service.collection(id: collection.id, query: nil, cursor: nil).items.first
        XCTAssertEqual(item?.rating, 0)

        try await service.clearRating(objectID: "14")
        let cleared = try await service.interaction(objectID: "14")
        XCTAssertNil(cleared.rating)
    }

    func testRatingMustBeAnIntegerFromZeroToTen() async {
        let url = URL(string: "https://shelf.test/api/v1/users/me/objects/14/rating")!
        for body in [#"{"rating":11}"#, #"{"rating":-1}"#, #"{"rating":7.5}"#, #"{"rating":"5"}"#, #"{}"#] {
            let response = await stub.handle(method: "PUT", url: url, body: Data(body.utf8), userID: "anna")
            XCTAssertEqual(response.status, 400, body)
            XCTAssertEqual(((response.body as? [String: Any])?["error"] as? [String: Any])?["code"] as? String, "INVALID_RATING", body)
        }
        let ten = await stub.handle(method: "PUT", url: url, body: Data(#"{"rating":10}"#.utf8), userID: "anna")
        XCTAssertEqual(ten.status, 200)
    }

    func testStatusNeedsCollectionAndAllowedValue() async throws {
        signIn("anna")
        let notInCollection = await apiError { _ = try await self.service.setStatus("Читаю", objectID: "17") }
        XCTAssertEqual(notInCollection?.code, "OBJECT_NOT_IN_COLLECTION")

        let collection = try await create("Разное", .private)
        _ = try await service.addItem(collectionID: collection.id, objectID: "17", idempotencyKey: "book")
        let wrong = await apiError { _ = try await self.service.setStatus("Пройдено", objectID: "17") }
        XCTAssertEqual(wrong?.code, "INVALID_STATUS", "game status is not allowed for a book")
        let reading = try await service.setStatus("Читаю", objectID: "17")
        XCTAssertEqual(reading.status, "Читаю")

        _ = try await service.addItem(collectionID: collection.id, objectID: "10", idempotencyKey: "figure")
        let unsupported = await apiError { _ = try await self.service.setStatus("Читаю", objectID: "10") }
        XCTAssertEqual(unsupported?.code, "INVALID_STATUS", "figures do not support statuses")
    }

    func testStatusAndRatingAreSharedAndSurviveCollectionDeletion() async throws {
        signIn("anna")
        let first = try await create("Книги", .public)
        let second = try await create("Любимое", .private)
        _ = try await service.addItem(collectionID: first.id, objectID: "17", idempotencyKey: "a")
        _ = try await service.addItem(collectionID: second.id, objectID: "17", idempotencyKey: "b")
        _ = try await service.setStatus("Прочитано", objectID: "17")
        _ = try await service.setRating(9, objectID: "17")
        for id in [first.id, second.id] {
            let item = try await service.collection(id: id, query: nil, cursor: nil).items.first
            XCTAssertEqual(item?.status, "Прочитано")
            XCTAssertEqual(item?.rating, 9)
        }
        let shared = try await service.interaction(objectID: "17")
        XCTAssertEqual(Set(shared.collectionIDs ?? []), [first.id, second.id])

        try await service.delete(id: first.id)
        try await service.delete(id: second.id)
        let interaction = try await service.interaction(objectID: "17")
        XCTAssertEqual(interaction.status, "Прочитано")
        XCTAssertEqual(interaction.rating, 9)
        XCTAssertEqual(interaction.collectionIDs, [])
    }

    func testSearchFiltersOnlyThisCollection() async throws {
        signIn("anna")
        let collection = try await create("Книги", .public)
        _ = try await service.addItem(collectionID: collection.id, objectID: "17", idempotencyKey: "a")
        _ = try await service.addItem(collectionID: collection.id, objectID: "1", idempotencyKey: "b")
        let found = try await service.collection(id: collection.id, query: "ПРИН", cursor: nil)
        XCTAssertEqual(found.items.map(\.objectID), ["17"])
        let none = try await service.collection(id: collection.id, query: "дюна", cursor: nil)
        XCTAssertTrue(none.items.isEmpty)
    }

    func testValidationMessagesMatchRequirements() async throws {
        signIn("anna")
        let blank = await apiError { _ = try await self.service.create(name: "   ", description: nil, visibility: .private, idempotencyKey: "1") }
        XCTAssertEqual(blank?.fields["name"], "Введите название коллекции")
        let long = await apiError {
            _ = try await self.service.create(name: String(repeating: "я", count: 101), description: String(repeating: "о", count: 1001),
                                              visibility: .private, idempotencyKey: "2")
        }
        XCTAssertEqual(long?.fields["name"], "Название коллекции не должно превышать 100 символов")
        XCTAssertEqual(long?.fields["description"], "Описание коллекции не должно превышать 1000 символов")
        let exact = try await service.create(name: String(repeating: "я", count: 100), description: nil, visibility: .private,
                                             idempotencyKey: "3")
        XCTAssertEqual(exact.name.count, 100)
    }

    func testOnlyOwnerChangesACollection() async throws {
        signIn("anna")
        let shared = try await create("Фильмы", .friends)
        let secret = try await create("Игры", .private)
        world.relations["anna"] = .friend
        signIn("boris")
        let forbidden = await apiError { _ = try await self.service.addItem(collectionID: shared.id, objectID: "14", idempotencyKey: "x") }
        XCTAssertEqual(forbidden?.status, 403)
        let hidden = await apiError { try await self.service.delete(id: secret.id) }
        XCTAssertEqual(hidden?.status, 404, "a collection the user cannot see is not revealed")
        let rename = await apiError { _ = try await self.service.update(id: shared.id, name: "Моё", description: nil, visibility: nil) }
        XCTAssertEqual(rename?.status, 403)
    }

    func testEditingClearsDescriptionAndChangesVisibility() async throws {
        signIn("anna")
        let created = try await service.create(name: "Книги", description: "Описание", visibility: .private, idempotencyKey: "1")
        var updated = try await service.update(id: created.id, name: nil, description: .some(nil), visibility: nil)
        XCTAssertNil(updated.description)
        XCTAssertEqual(updated.name, "Книги")
        updated = try await service.update(id: created.id, name: nil, description: nil, visibility: .public)
        XCTAssertEqual(updated.visibility, .public)
    }

    func testCatalogOutageKeepsItemsWithPersonalValues() async throws {
        signIn("anna")
        let collection = try await create("Книги", .private)
        _ = try await service.addItem(collectionID: collection.id, objectID: "17", idempotencyKey: "a")
        _ = try await service.setRating(7, objectID: "17")
        world.catalogDown = true
        let item = try await service.collection(id: collection.id, query: nil, cursor: nil).items.first
        XCTAssertEqual(item?.objectState, .unavailable)
        XCTAssertNil(item?.object)
        XCTAssertEqual(item?.rating, 7)
    }

    func testListIsPagedByTwenty() async throws {
        signIn("anna")
        for index in 0..<25 { _ = try await create("К\(index)", .public) }
        let first = try await service.collections(ownerID: "anna", cursor: nil, limit: 20)
        XCTAssertEqual(first.items.count, 20)
        let cursor = try XCTUnwrap(first.nextCursor)
        let second = try await service.collections(ownerID: "anna", cursor: cursor, limit: 20)
        XCTAssertEqual(second.items.count, 5)
        XCTAssertNil(second.nextCursor)
        XCTAssertTrue(Set(first.items.map(\.id)).isDisjoint(with: second.items.map(\.id)))
    }
}
