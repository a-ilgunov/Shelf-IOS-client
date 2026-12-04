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
        XCTAssertEqual(object.rating, .summary(RatingSummary(average: nil, count: 0)), "no ratings yet, not 0.0")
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
        XCTExpectFailure("Catalog Service does not fill capabilities in GET /catalog/categories yet") {
            XCTAssertTrue(books.supportsStatus)
        }
    }

    func testCommunityCreateAndSearchWithRealAccount() async throws {
        let session = SessionStore(refreshBaseURL: gateway, keychain: nil)
        let api = client(session)
        let auth = RemoteAuthService(client: api, session: session)
        let name = "stand" + String(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000)
        try await auth.register(email: name + "@polka.test", username: name, password: "Polka2026Test", confirmation: "Polka2026Test")
        let profiles = RemoteProfileService(users: api, communities: api, session: session)

        let title = "Клуб " + name
        try await profiles.createCommunity(name: title)
        let page = try await profiles.searchCommunities(name, cursor: nil)
        XCTAssertEqual(page.items.first?.name, title)
        XCTAssertEqual(page.items.first?.memberCount, 1, "the creator is the first member")

        do {
            try await profiles.createCommunity(name: title)
            XCTFail("names are unique")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "COMMUNITY_NAME_TAKEN")
        }
    }
}
