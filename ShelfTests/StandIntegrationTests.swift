import XCTest
@testable import Shelf

/// Catalog and Community through the gateway of the local stand (Stand/start.sh). Skipped unless the address is given:
/// `TEST_RUNNER_SHELF_API_URL=http://localhost:8080/api/v1 xcodebuild … -only-testing:ShelfTests/StandIntegrationTests test`
@MainActor
final class StandIntegrationTests: XCTestCase {
    private var gateway: URL!

    override func setUpWithError() throws {
        guard let value = ProcessInfo.processInfo.environment["SHELF_API_URL"], let url = URL(string: value) else {
            throw XCTSkip("SHELF_API_URL is not set")
        }
        gateway = url
    }

    private func client(_ session: SessionStore) -> APIClient {
        APIClient(baseURL: gateway, sessionStore: session, configuration: .ephemeral)
    }

    func testCatalogSectionsPagesSearchAndObject() async throws {
        let catalog = RemoteCatalogService(client: client(SessionStore(refreshBaseURL: nil, keychain: nil)))
        let categories = try await catalog.categories()
        XCTAssertFalse(categories.isEmpty, "run Stand/start.sh to fill the catalog")
        let books = try XCTUnwrap(categories.first { $0.name == "Книги" })

        let first = try await catalog.objects(query: nil, categoryID: nil, from: nil, limit: 20)
        XCTAssertEqual(first.items.count, 20)
        let next = try XCTUnwrap(first.next)
        let second = try await catalog.objects(query: nil, categoryID: nil, from: next, limit: 20)
        XCTAssertTrue(Set(first.items.map(\.id)).isDisjoint(with: second.items.map(\.id)), "pages do not repeat")

        let section = try await catalog.objects(query: nil, categoryID: books.id, from: nil, limit: 20)
        XCTAssertTrue(section.items.allSatisfy { $0.categoryID == books.id })

        let found = try await catalog.objects(query: "дюна", categoryID: nil, from: nil, limit: 20)
        XCTAssertEqual(found.items.count, 2, "search covers all sections")
        let prefixed = try await catalog.objects(query: "маг", categoryID: nil, from: nil, limit: 20)
        XCTAssertTrue(prefixed.items.first?.title.lowercased().hasPrefix("маг") == true)

        let object = try await catalog.object(id: found.items[0].id)
        XCTAssertEqual(object.title, "Дюна")
        // Other tests rate objects on the same stand, so only the rule is checked: no ratings means no average
        // (not 0.0), and any rating, 0 included, gives one.
        guard case .summary(let summary) = object.rating else { return XCTFail("Catalog shows the rating summary") }
        XCTAssertEqual(summary.average == nil, summary.count == 0, "average \(String(describing: summary.average)), count \(summary.count)")
        do {
            _ = try await catalog.object(id: "999999")
            XCTFail("expected not found")
        } catch {
            XCTAssertEqual(error as? CatalogError, .objectNotFound)
        }
    }

    func testCatalogReportsStatusCapabilities() async throws {
        // The contract requires capabilities per section; the iOS client shows statuses only when they are sent.
        let catalog = RemoteCatalogService(client: client(SessionStore(refreshBaseURL: nil, keychain: nil)))
        let categories = try await catalog.categories()
        let books = try XCTUnwrap(categories.first { $0.name == "Книги" })
        XCTAssertTrue(books.supportsStatus, "sections list their statuses")
        XCTAssertTrue(books.allowedStatuses.contains("Прочитано"))
    }

    func testCommunityCreateAndSearchWithRealAccount() async throws {
        let session = SessionStore(refreshBaseURL: gateway, keychain: nil)
        let api = client(session)
        let auth = RemoteAuthService(client: api, session: session)
        let name = "stand" + String(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000)
        try await auth.register(email: name + "@polka.test", username: name, password: "Polka2026Test", confirmation: "Polka2026Test")
        let communities = RemoteCommunityService(client: api, users: api)

        let title = "Клуб " + name
        let created = try await communities.create(name: title, policy: .allMembers)
        XCTAssertEqual(created.myMembership, .owner)
        let page = try await communities.search(name, cursor: nil)
        XCTAssertEqual(page.items.first?.name, title)
        XCTAssertEqual(page.items.first?.memberCount, 1, "the creator is the first member")
        let mine = try await communities.userCommunities(userID: try XCTUnwrap(session.userID), cursor: nil, limit: 20)
        XCTAssertEqual(mine.items.map(\.id), [created.id], "O08 lists the user's communities")

        do {
            _ = try await communities.create(name: title, policy: .allMembers)
            XCTFail("names are unique")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "COMMUNITY_NAME_TAKEN")
        }
    }

    func testPostsCommentsAndFeedWithRealAccounts() async throws {
        let stamp = String(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000)
        func account(_ name: String) async throws -> (SessionStore, RemoteCommunityService) {
            let session = SessionStore(refreshBaseURL: gateway, keychain: nil)
            let api = client(session)
            try await RemoteAuthService(client: api, session: session)
                .register(email: name + "@polka.test", username: name, password: "Polka2026Test", confirmation: "Polka2026Test")
            return (session, RemoteCommunityService(client: api, users: api))
        }
        let (_, owner) = try await account("own" + stamp)
        let (readerSession, reader) = try await account("rd" + stamp)

        let community = try await owner.create(name: "Посты " + stamp, policy: .allMembers)
        let objectID = try await RemoteCatalogService(client: client(SessionStore(refreshBaseURL: nil, keychain: nil)))
            .objects(query: nil, categoryID: nil, from: nil, limit: 1).items.first?.id
        // 1×1 PNG.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        await XCTExpectFailureAsync("Catalog has no /internal/catalog/objects/resolve, which Community calls for catalog_object_id") {
            do {
                let attached = try await owner.createPost(communityID: community.id, NewPost(text: "С объектом", objectID: objectID),
                                                          idempotencyKey: UUID().uuidString)
                XCTAssertEqual(attached.object?.id, objectID)
            } catch {
                XCTFail("post with a catalog object: \(error)")
            }
        }
        let post = try await owner.createPost(communityID: community.id,
                                              NewPost(text: "Первый пост", image: UploadFile(fileName: "a.png", mimeType: "image/png", data: png)),
                                              idempotencyKey: UUID().uuidString)
        XCTAssertEqual(post.communityName, community.name)
        XCTAssertNotNil(post.imageURL, "the image is stored in S3 and returned as a link")
        if let url = post.imageURL {
            let (_, response) = try await URLSession.shared.data(from: url)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "the image link opens: \(url)")
        }

        do {
            _ = try await reader.createPost(communityID: community.id, NewPost(text: "Чужой"), idempotencyKey: UUID().uuidString)
            XCTFail("only members post")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 403)
        }
        try await reader.join(id: community.id)
        let feed = try await reader.feed(cursor: nil)
        XCTAssertEqual(feed.items.first?.id, post.id, "the feed shows posts of joined communities")

        let comment = try await reader.addComment(postID: post.id, text: "Отличный пост")
        XCTAssertEqual(comment.author.name, "rd" + stamp)
        let afterComment = try await owner.post(id: post.id)
        XCTAssertEqual(afterComment.commentCount, 1)
        try await owner.deleteComment(id: comment.id)
        let left = try await reader.comments(postID: post.id, cursor: nil)
        XCTAssertEqual(left.items.count, 0, "the community owner deletes any comment")

        let mine = try await reader.userCommunities(userID: try XCTUnwrap(readerSession.userID), cursor: nil, limit: 20)
        XCTAssertEqual(mine.items.map(\.id), [community.id])
        try await reader.leave(id: community.id)
        try await owner.deletePost(id: post.id)
        try await owner.delete(id: community.id)
    }

    func testCollectionsStatusesAndRatingsWithRealAccount() async throws {
        let session = SessionStore(refreshBaseURL: gateway, keychain: nil)
        let api = client(session)
        let name = "col" + String(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000)
        try await RemoteAuthService(client: api, session: session)
            .register(email: name + "@polka.test", username: name, password: "Polka2026Test", confirmation: "Polka2026Test")
        let catalog = RemoteCatalogService(client: api)
        let collections = RemoteCollectionService(client: api, catalog: catalog) { _ in name }
        let sections = try await catalog.categories()
        let books = try XCTUnwrap(sections.first { $0.name == "Книги" })
        let shelf = try await catalog.objects(query: nil, categoryID: books.id, from: nil, limit: 20)
        let book = try XCTUnwrap(shelf.items.first)

        let created = try await collections.create(name: "Полка " + name, description: "Стенд", visibility: .public,
                                                   idempotencyKey: UUID().uuidString)
        let item = try await collections.addItem(collectionID: created.id, objectID: book.id, idempotencyKey: UUID().uuidString)
        XCTAssertEqual(item.objectID, book.id)
        let contents = try await collections.collection(id: created.id, query: nil, cursor: nil)
        XCTAssertEqual(contents.collection.ownerName, name)
        XCTAssertEqual(contents.items.map(\.objectID), [book.id])
        let owner = try XCTUnwrap(session.userID)
        let mine = try await collections.collections(ownerID: owner, cursor: nil, limit: 20)
        XCTAssertEqual(mine.items.first?.itemCount, 1)

        let status = try XCTUnwrap(books.allowedStatuses.first)
        _ = try await collections.setStatus(status, objectID: book.id)
        let rated = try await collections.setRating(0, objectID: book.id)
        XCTAssertEqual(rated.rating, 0, "zero is a rating, not its absence")
        XCTAssertEqual(rated.status, status)
        let summary = try await catalog.object(id: book.id).rating
        guard case .summary(let value) = summary else { return XCTFail("Catalog shows the average from Collection") }
        XCTAssertGreaterThanOrEqual(value.count, 1)

        let renamed = try await collections.update(id: created.id, name: "Новое имя", description: nil, visibility: nil)
        XCTAssertEqual(renamed.name, "Новое имя")
        try await collections.clearRating(objectID: book.id)
        try await collections.removeItem(collectionID: created.id, itemID: item.id)
        try await collections.delete(id: created.id)
    }
}

/// `XCTExpectFailure` for async checks.
@MainActor
func XCTExpectFailureAsync(_ reason: String, _ body: () async -> Void) async {
    let options = XCTExpectedFailure.Options()
    options.isStrict = false
    XCTExpectFailure(reason, options: options)
    await body()
}
