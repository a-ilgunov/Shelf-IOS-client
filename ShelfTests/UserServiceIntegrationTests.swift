import XCTest
@testable import Shelf

/// Runs the client against a live User Service. Skipped unless the address is given:
/// `TEST_RUNNER_SHELF_USER_SERVICE_URL=http://localhost:8081 xcodebuild … -only-testing:ShelfTests/UserServiceIntegrationTests test`
@MainActor
final class UserServiceIntegrationTests: XCTestCase {
    @MainActor private struct Account {
        let session: SessionStore
        let auth: RemoteAuthService
        let profiles: RemoteProfileService
        let name: String
        var id: String { session.userID ?? "" }
    }

    private var baseURL: URL!

    override func setUpWithError() throws {
        guard let value = ProcessInfo.processInfo.environment["SHELF_USER_SERVICE_URL"], let url = URL(string: value) else {
            throw XCTSkip("SHELF_USER_SERVICE_URL is not set")
        }
        baseURL = url
    }

    private func account(_ prefix: String) async throws -> Account {
        let session = SessionStore(refreshBaseURL: baseURL, keychain: nil)
        let client = APIClient(baseURL: baseURL, sessionStore: session, configuration: .ephemeral)
        let auth = RemoteAuthService(client: client, session: session)
        let name = prefix + String(Int(Date().timeIntervalSince1970 * 1000) % 100_000_000)
        try await auth.register(email: name + "@polka.test", username: name, password: "Polka2026Test", confirmation: "Polka2026Test")
        return Account(session: session, auth: auth, profiles: RemoteProfileService(users: client, communities: client, session: session), name: name)
    }

    func testRegistrationLoginAndValidation() async throws {
        let anna = try await account("anna")
        XCTAssertNotNil(anna.session.userID, "registration signs in right away")
        let me = try await anna.profiles.myProfile()
        XCTAssertEqual(me.name, anna.name)
        XCTAssertEqual(me.friends?.total, 0)

        await anna.auth.logout()
        XCTAssertNil(anna.session.session)
        do {
            try await anna.auth.login(identifier: anna.name, password: "wrong-password", remember: false)
            XCTFail("expected bad credentials")
        } catch {
            XCTAssertEqual(AuthMessages.login(error), "Неверный адрес электронной почты, имя пользователя или пароль")
        }
        try await anna.auth.login(identifier: anna.name + "@polka.test", password: "Polka2026Test", remember: false)
        XCTAssertNotNil(anna.session.userID)

        do {
            try await anna.auth.register(email: "not-an-email", username: "x", password: "1", confirmation: "2")
            XCTFail("expected validation errors")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 400)
            XCTAssertFalse(error.fields.isEmpty, "field messages are shown under the fields")
        }
    }

    func testExpiredAccessTokenIsRefreshedSilently() async throws {
        let anna = try await account("refresh")
        let old = try XCTUnwrap(anna.session.session)
        // Pretend the access token has expired: the next request must rotate the pair first.
        anna.session.start(accessToken: old.accessToken, refreshToken: old.refreshToken, expiresIn: 0,
                           userID: old.userID, remember: false)
        _ = try await anna.profiles.myProfile()
        XCTAssertNotEqual(anna.session.session?.refreshToken, old.refreshToken)
        XCTAssertGreaterThan(anna.session.session?.expiresAt.timeIntervalSinceNow ?? 0, 60)
    }

    func testFriendshipCycle() async throws {
        let anna = try await account("anna")
        let boris = try await account("boris")

        let found = try await anna.profiles.searchUsers(boris.name, cursor: nil)
        XCTAssertEqual(found.users.first?.id, boris.id, "exact match comes first")

        var profile = try await anna.profiles.profile(id: boris.id)
        XCTAssertEqual(profile.relationship, .none)
        XCTAssertFalse(profile.isPrivate)

        profile = try await anna.profiles.perform(.requestFriendship, for: boris.id)
        XCTAssertEqual(profile.relationship, .requested)
        let outgoing = try await anna.profiles.friendsPage(.outgoing, cursor: nil)
        XCTAssertEqual(outgoing.contacts.map(\.id), [boris.id])

        let incoming = try await boris.profiles.friendsPage(.incoming, cursor: nil)
        XCTAssertEqual(incoming.contacts.map(\.id), [anna.id])
        XCTAssertEqual(incoming.incomingCount, 1)
        let value1 = try await boris.profiles.profile(id: anna.id).relationship
        XCTAssertEqual(value1, .incoming)

        profile = try await boris.profiles.perform(.acceptRequest, for: anna.id)
        XCTAssertEqual(profile.relationship, .friends)
        let value2 = try await anna.profiles.profile(id: boris.id).relationship
        XCTAssertEqual(value2, .friends)
        let friends = try await anna.profiles.friendsPage(.friends(userID: anna.id), cursor: nil)
        XCTAssertEqual(friends.contacts.map(\.id), [boris.id])
        XCTAssertEqual(friends.total, 1)
        let value3 = try await anna.profiles.relation(to: boris.id)
        XCTAssertEqual(value3, .friend, "friends-only collections become visible")

        profile = try await anna.profiles.perform(.removeFriend, for: boris.id)
        XCTAssertEqual(profile.relationship, .none)
        let value4 = try await boris.profiles.profile(id: anna.id).relationship
        XCTAssertEqual(value4, .none)
        let value5 = try await anna.profiles.relation(to: boris.id)
        XCTAssertEqual(value5, .other)
    }

    func testDeclinedRequestIsNoLongerCurrentAndBlockStopsRequests() async throws {
        let anna = try await account("anna")
        let boris = try await account("boris")

        _ = try await anna.profiles.perform(.requestFriendship, for: boris.id)
        _ = try await anna.profiles.friendsPage(.outgoing, cursor: nil)   // the screen has read the request
        _ = try await boris.profiles.perform(.declineRequest, for: anna.id)
        do {
            _ = try await anna.profiles.perform(.cancelRequest, for: boris.id)
        } catch FriendshipError.noLongerCurrent {
            // «Заявка больше не актуальна»
        }
        let value6 = try await anna.profiles.profile(id: boris.id).relationship
        XCTAssertEqual(value6, .none)

        let blocked = try await anna.profiles.perform(.block, for: boris.id)
        XCTAssertEqual(blocked.relationship, .blocked)
        do {
            _ = try await boris.profiles.perform(.requestFriendship, for: anna.id)
            XCTFail("a blocked user cannot send a request")
        } catch FriendshipError.blocked {}
        let unblocked = try await anna.profiles.perform(.unblock, for: boris.id)
        XCTAssertEqual(unblocked.relationship, .none)
    }
}
