import Combine
import Foundation

struct Notice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var isError = false
}

/// Services shared by all tabs. With `ShelfMocks` everything runs on test data; otherwise User, Catalog
/// and Community go to the configured servers and Collection uses its agreed test responses until
/// `ShelfCollectionServiceReady` is turned on.
@MainActor
final class AppModel: ObservableObject {
    let config: AppConfig
    let session: SessionStore
    let auth: AuthService
    let profiles: ProfileService
    let catalog: CatalogService
    let collections: CollectionService
    let communities: CommunityService
    let submissions: SubmissionService
    @Published private(set) var notice: Notice?
    /// Bumped after collection, status or rating changes so that open pages reload their data.
    @Published private(set) var dataVersion = 0
    private(set) var collectionStub: CollectionBackendStub?
    private var sessionObserver: Any?
    private var expiryObserver: Any?
    private var problemObserver: Any?
    /// The connection notice stays on screen over the screens' own "Не удалось…" for its 3 seconds.
    private var problemShownAt: Date?

    var userID: String? { session.userID }
    var isSignedIn: Bool { session.session != nil }

    init(config: AppConfig = .load()) {
        self.config = config
        let mocks = config.useMocks
        let session = SessionStore(refreshBaseURL: mocks ? nil : config.baseURL(for: .user), keychain: mocks ? nil : Keychain(service: "ru.shelf.ios.session"))
        self.session = session
        let users = APIClient(baseURL: config.baseURL(for: .user), sessionStore: session)
        let communities = APIClient(baseURL: config.baseURL(for: .community), sessionStore: session)

        let catalog: CatalogService = mocks ? MockCatalogService()
            : RemoteCatalogService(client: APIClient(baseURL: config.baseURL(for: .catalog), sessionStore: session))
        let profiles: ProfileService = mocks ? MockProfileService(session: session)
            : RemoteProfileService(users: users, session: session)
        self.catalog = catalog
        self.profiles = profiles
        self.communities = mocks ? MockCommunityService(session: session, catalog: catalog)
            : RemoteCommunityService(client: communities, users: users)
        submissions = mocks ? MockSubmissionService(session: session, catalog: catalog)
            : RemoteSubmissionService(catalog: APIClient(baseURL: config.baseURL(for: .catalog), sessionStore: session),
                                      moderation: APIClient(baseURL: config.baseURL(for: .moderation), sessionStore: session))
        auth = mocks ? MockAuthService(session: session) : RemoteAuthService(client: users, session: session)

        let configuration = URLSessionConfiguration.default
        // Test data always uses the agreed Collection responses; the server is used once it is ready.
        if mocks || !config.collectionServiceReady {
            let stub = Self.makeCollectionStub(mocks: mocks, catalog: catalog, profiles: profiles)
            CollectionBackendStub.shared = stub
            collectionStub = stub
            configuration.protocolClasses = [CollectionStubProtocol.self]
            (catalog as? MockCatalogService)?.storedRatings = { [weak stub] in stub?.ratings(of: $0) ?? [] }
        }
        let collectionClient = APIClient(baseURL: config.baseURL(for: .collection), sessionStore: session,
                                         configuration: configuration)
        var ownerNames: [String: String] = [:]
        collections = RemoteCollectionService(client: collectionClient, catalog: catalog, viewer: { session.userID }) { ownerID in
            if let name = ownerNames[ownerID] { return name }
            let name = try? await profiles.profile(id: ownerID).name
            ownerNames[ownerID] = name
            return name
        }
        sessionObserver = session.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        expiryObserver = session.$expired.removeDuplicates().filter { $0 }.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.notify("Сессия истекла. Войдите снова", error: true) }
        }
        problemObserver = NotificationCenter.default.addObserver(forName: APIClient.problemNotification, object: nil, queue: .main) { [weak self] note in
            guard let error = note.userInfo?["error"] as? APIError else { return }
            MainActor.assumeIsolated { self?.announce(error) }
        }
    }

    func dataChanged() { dataVersion += 1 }

    private func announce(_ problem: APIError) {
        let text = problem.isTransport ? "Нет соединения с сервером. Проверьте интернет и попробуйте снова"
            : "Сервис временно недоступен. Попробуйте позже"
        notify(text, error: true)
        problemShownAt = Date()
    }

    func notify(_ text: String, error: Bool = false) {
        if error, let shown = problemShownAt, Date().timeIntervalSince(shown) < 3, notice?.isError == true { return }
        let notice = Notice(text: text, isError: error)
        self.notice = notice
        Task {
            try? await Task.sleep(for: .seconds(3))
            if self.notice == notice { self.notice = nil }
        }
    }

    /// Profile with its community and collection sections, which come from Community and Collection Services.
    func loadProfile(id: String?) async throws -> UserProfile {
        let profile: UserProfile
        if let id { profile = try await profiles.profile(id: id) } else { profile = try await profiles.myProfile() }
        guard !profile.isPrivate else { return profile }
        async let joined = communitySection(of: profile.id)
        async let owned = collectionSection(of: profile.id)
        var unavailable = profile.unavailable
        var groups: ProfileSection<Community>?
        var shelves: ProfileSection<ProfileCollection>?
        do { groups = try await joined } catch { unavailable.insert(.communities) }
        do { shelves = try await owned } catch { unavailable.insert(.collections) }
        return UserProfile(id: profile.id, name: profile.name, avatarURL: profile.avatarURL, bio: profile.bio,
                           isPrivate: profile.isPrivate, friends: profile.friends, communities: groups, collections: shelves,
                           relationship: profile.relationship, unavailable: unavailable)
    }

    /// Neither service sends a total, so the lists are read to the end to count them; a very long list has no number.
    private func communitySection(of id: String) async throws -> ProfileSection<Community>? {
        var items: [Community] = []
        var cursor: String?
        do {
            for _ in 0..<10 {
                let page = try await communities.userCommunities(userID: id, cursor: cursor, limit: 20)
                items += page.items
                cursor = page.nextCursor
                if cursor == nil { break }
            }
        } catch let error as APIError where error.status == 403 {
            return nil
        }
        return ProfileSection(total: cursor == nil ? items.count : nil, preview: Array(items.prefix(2)))
    }

    private func collectionSection(of id: String) async throws -> ProfileSection<ProfileCollection>? {
        var items: [ProfileCollection] = []
        var cursor: String?
        do {
            for _ in 0..<5 {
                let page = try await collections.collections(ownerID: id, cursor: cursor, limit: 100)
                items += page.items
                cursor = page.nextCursor
                if let total = page.total { return ProfileSection(total: total, preview: Array(items.prefix(2))) }
                if cursor == nil { break }
            }
        } catch let error as APIError where error.status == 403 {
            return nil
        }
        return ProfileSection(total: cursor == nil ? items.count : nil, preview: Array(items.prefix(2)))
    }

    private static func makeCollectionStub(mocks: Bool, catalog: CatalogService, profiles: ProfileService) -> CollectionBackendStub {
        var names: [String: String] = [:]
        // Short caches: the stub checks access per collection and reads one card per item, which the real
        // service does in batches (access-check, objects/resolve).
        var relations: [String: (ViewerRelation, Date)] = [:]
        var objects: [String: (CatalogObject?, Date)] = [:]
        let environment = CollectionBackendStub.Environment(
            relation: { viewer, owner in
                let key = (viewer ?? "-") + "|" + owner
                if !mocks, let (relation, time) = relations[key], Date().timeIntervalSince(time) < 20 { return relation }
                let relation = try await profiles.relation(to: owner)
                relations[key] = (relation, Date())
                return relation
            },
            object: { id in
                if !mocks, let (object, time) = objects[id], Date().timeIntervalSince(time) < 60 { return object }
                let object: CatalogObject?
                do { object = try await catalog.object(id: id) } catch CatalogError.objectNotFound { object = nil }
                objects[id] = (object, Date())
                return object
            },
            categories: { try await catalog.categories() },
            seed: { owner, viewer in
                if mocks { return MockCollections.offlineSeed(owner: owner) }
                if owner == viewer { return [] }
                let objects = (try? await catalog.objects(query: nil, categoryID: nil, from: nil, limit: 20).items) ?? []
                return MockCollections.qaSet(objects: objects.map(\.id))
            },
            ownerName: { owner in
                if let name = names[owner] { return name }
                let name = try? await profiles.profile(id: owner).name
                names[owner] = name
                return name
            })
        let storeURL = mocks ? nil : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("collection-test-backend.json")
        return CollectionBackendStub(environment: environment, storeURL: storeURL)
    }
}
