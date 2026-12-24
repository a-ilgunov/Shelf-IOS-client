import Foundation

/// Agreed test responses of Collection Service (L01–L12, see CollectionAPI.md). The real HTTP client
/// (`RemoteCollectionService`) talks to this stub through `CollectionStubProtocol`, so switching to the
/// deployed service only changes where requests go (`ShelfCollectionServiceReady`).
///
/// The stub follows the contract rules: default visibility `private`; hidden and missing collections are
/// both `404 COLLECTION_NOT_FOUND`; one status and one rating per user and object, shared by all
/// collections; rating is an integer 0–10 and 0 differs from null; statuses only from the category's
/// `allowed_statuses` and only for objects that are in one of the user's collections.
@MainActor
final class CollectionBackendStub {
    static var shared: CollectionBackendStub?

    struct SeedItem {
        let objectID: String
        var status: String? = nil
        var rating: Int? = nil
    }

    struct SeedCollection {
        let name: String
        var description: String? = nil
        let visibility: CollectionVisibility
        let createdAt: Date
        var items: [SeedItem] = []
    }

    struct Environment {
        /// Access of `viewer` (nil for a guest) to the owner's profile; Collection asks User for this.
        var relation: (_ viewer: String?, _ owner: String) async throws -> ViewerRelation
        /// Published catalog object; nil when it does not exist, throws when Catalog is unavailable.
        var object: (String) async throws -> CatalogObject?
        var categories: () async throws -> [CatalogCategory]
        /// Initial collections for an owner seen for the first time.
        var seed: (_ owner: String, _ viewer: String?) async -> [SeedCollection]
        var ownerName: (String) async -> String?
    }

    private struct StoredCollection: Codable {
        let id: String
        let ownerID: String
        var name: String
        var description: String?
        var visibility: CollectionVisibility
        let createdAt: Date
        var updatedAt: Date
    }

    private struct StoredItem: Codable {
        let id: String
        let collectionID: String
        let objectID: String
        let addedAt: Date
    }

    private struct State: Codable {
        var collections: [StoredCollection] = []
        var items: [StoredItem] = []
        var statuses: [String: String] = [:]
        var ratings: [String: Int] = [:]
        var seededOwners: Set<String> = []
        var idempotency: [String: String] = [:]
    }

    private var state = State()
    private let environment: Environment
    private let storeURL: URL?
    var latency: Duration = .milliseconds(150)

    init(environment: Environment, storeURL: URL?) {
        self.environment = environment
        self.storeURL = storeURL
        if let storeURL, let data = try? Data(contentsOf: storeURL),
           let saved = try? JSONDecoder.stub.decode(State.self, from: data) {
            state = saved
        }
    }

    /// All users' current ratings of an object, for the catalog average in offline mode.
    func ratings(of objectID: String) -> [Int] {
        state.ratings.filter { $0.key.hasSuffix("|" + objectID) }.map(\.value)
    }

    // MARK: Routing

    struct Response {
        let status: Int
        let body: Any?
    }

    func handle(method: String, url: URL, body: Data?, userID: String?) async -> Response {
        try? await Task.sleep(for: latency)
        var parts = url.pathComponents.filter { $0 != "/" }
        if let start = parts.firstIndex(where: { $0 == "collections" || $0 == "users" }) { parts.removeFirst(start) }
        let query = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .compactMap { item in item.value.map { (item.name, $0) } } ?? [], uniquingKeysWith: { $1 })
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        do {
            switch (method, parts.count, parts.first) {
            case ("POST", 1, "collections"):
                return try await createCollection(json, user: userID, key: query["idempotency_key"])
            case ("GET", 3, "users") where parts[2] == "collections":
                return try await list(owner: parts[1], viewer: userID, query: query)
            case ("GET", 2, "collections"):
                return try await read(parts[1], viewer: userID, query: query)
            case ("PATCH", 2, "collections"):
                return try await updateCollection(parts[1], json, user: userID)
            case ("DELETE", 2, "collections"):
                return try await deleteCollection(parts[1], user: userID)
            case ("POST", 3, "collections") where parts[2] == "items":
                return try await addItem(parts[1], json, user: userID, key: query["idempotency_key"])
            case ("DELETE", 4, "collections") where parts[2] == "items":
                return try await removeItem(parts[1], itemID: parts[3], user: userID)
            case ("GET", 4, "users") where parts[1] == "me" && parts[2] == "objects":
                return try await interaction(parts[3], user: userID)
            case (_, 5, "users") where parts[1] == "me" && parts[2] == "objects":
                return try await personal(method: method, objectID: parts[3], field: parts[4], json, user: userID)
            default:
                return Self.error(404, "NOT_FOUND", "Маршрут не найден")
            }
        } catch let failure as Failure {
            return failure.response
        } catch {
            return Self.error(503, "SERVICE_UNAVAILABLE", "Сервис временно недоступен")
        }
    }

    // MARK: L01, L02, L03

    private func createCollection(_ json: [String: Any], user: String?, key: String?) async throws -> Response {
        let user = try require(user)
        if let key, let id = state.idempotency["\(user)|create|\(key)"], let existing = collection(id) {
            return Response(status: 201, body: await collectionJSON(existing, viewer: user))
        }
        let fields = try validate(json, creating: true)
        let now = Date()
        let stored = StoredCollection(id: UUID().uuidString.lowercased(), ownerID: user, name: fields.name!,
                                      description: fields.description ?? nil, visibility: fields.visibility ?? .private,
                                      createdAt: now, updatedAt: now)
        state.collections.append(stored)
        if let key { state.idempotency["\(user)|create|\(key)"] = stored.id }
        save()
        return Response(status: 201, body: await collectionJSON(stored, viewer: user))
    }

    private func list(owner: String, viewer: String?, query: [String: String]) async throws -> Response {
        let ownerID = owner == "me" ? try require(viewer) : owner
        await seedIfNeeded(ownerID, viewer: viewer)
        let isOwner = ownerID == viewer
        if !isOwner, try await environment.relation(viewer, ownerID) == .profileHidden {
            throw Failure(Self.error(403, "FORBIDDEN", "Список коллекций недоступен"))
        }
        var visible: [StoredCollection] = []
        for collection in state.collections where collection.ownerID == ownerID {
            if try await canView(collection, viewer: viewer) { visible.append(collection) }
        }
        visible.sort { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id < $1.id }
        let (page, next) = try paginate(visible, query: query)
        var items: [[String: Any]] = []
        for collection in page {
            var preview: [String: Any] = ["id": collection.id, "name": collection.name,
                                          "created_at": ISO8601.string(collection.createdAt),
                                          "item_count": itemCount(collection.id)]
            if isOwner { preview["visibility"] = collection.visibility.rawValue }
            items.append(preview)
        }
        return Response(status: 200, body: ["items": items, "next_cursor": next.map { $0 as Any } ?? NSNull(), "total": visible.count])
    }

    private func read(_ id: String, viewer: String?, query: [String: String]) async throws -> Response {
        let collection = try await visibleCollection(id, viewer: viewer)
        var items = state.items.filter { $0.collectionID == id }
            .sorted { $0.addedAt != $1.addedAt ? $0.addedAt > $1.addedAt : $0.id < $1.id }
        var rendered: [String: [String: Any]] = [:]
        for item in items { rendered[item.id] = await itemJSON(item, owner: collection.ownerID) }
        if let search = query["q"]?.trimmed.lowercased(), !search.isEmpty {
            items = items.filter { item in
                ((rendered[item.id]?["object"] as? [String: Any])?["title"] as? String)?.lowercased().contains(search) == true
            }
        }
        let (page, next) = try paginate(items, query: query)
        var body = await collectionJSON(collection, viewer: viewer)
        body["items"] = page.compactMap { rendered[$0.id] }
        body["next_cursor"] = next.map { $0 as Any } ?? NSNull()
        return Response(status: 200, body: body)
    }

    // MARK: L04, L05

    private func updateCollection(_ id: String, _ json: [String: Any], user: String?) async throws -> Response {
        let user = try require(user)
        var collection = try await ownedCollection(id, user: user)
        let fields = try validate(json, creating: false)
        var changed = false
        if let name = fields.name, name != collection.name { collection.name = name; changed = true }
        if let description = fields.description, description != collection.description { collection.description = description; changed = true }
        if let visibility = fields.visibility, visibility != collection.visibility { collection.visibility = visibility; changed = true }
        if changed {
            collection.updatedAt = Date()
            state.collections[state.collections.firstIndex { $0.id == id }!] = collection
            save()
        }
        return Response(status: 200, body: await collectionJSON(collection, viewer: user))
    }

    private func deleteCollection(_ id: String, user: String?) async throws -> Response {
        let user = try require(user)
        _ = try await ownedCollection(id, user: user)
        // Statuses and ratings belong to (user, object) and survive the collection.
        state.collections.removeAll { $0.id == id }
        state.items.removeAll { $0.collectionID == id }
        save()
        return Response(status: 204, body: nil)
    }

    // MARK: L06, L07

    private func addItem(_ id: String, _ json: [String: Any], user: String?, key: String?) async throws -> Response {
        let user = try require(user)
        let collection = try await ownedCollection(id, user: user)
        guard let objectID = (json["object_id"] as? String) ?? (json["object_id"] as? NSNumber)?.stringValue else {
            throw Failure(Self.error(400, "VALIDATION_FAILED", "Укажите object_id", fields: ["object_id": "Обязательное поле"]))
        }
        let replayKey = key.map { "\(user)|item|\($0)" }
        if let replayKey, let itemID = state.idempotency[replayKey], let item = state.items.first(where: { $0.id == itemID }) {
            return Response(status: 201, body: await itemJSON(item, owner: user))
        }
        guard try await environment.object(objectID) != nil else {
            throw Failure(Self.error(404, "OBJECT_NOT_FOUND", "Объект не найден"))
        }
        if state.items.contains(where: { $0.collectionID == collection.id && $0.objectID == objectID }) {
            throw Failure(Self.error(409, "ALREADY_ADDED", "Этот объект уже добавлен в коллекцию"))
        }
        let item = StoredItem(id: UUID().uuidString.lowercased(), collectionID: collection.id, objectID: objectID, addedAt: Date())
        state.items.append(item)
        if let replayKey { state.idempotency[replayKey] = item.id }
        save()
        return Response(status: 201, body: await itemJSON(item, owner: user))
    }

    private func removeItem(_ id: String, itemID: String, user: String?) async throws -> Response {
        let user = try require(user)
        let collection = try await ownedCollection(id, user: user)
        guard state.items.contains(where: { $0.id == itemID && $0.collectionID == collection.id }) else {
            throw Failure(Self.error(404, "ITEM_NOT_FOUND", "Объект не найден в коллекции"))
        }
        state.items.removeAll { $0.id == itemID }
        save()
        return Response(status: 204, body: nil)
    }

    // MARK: L08–L12

    private func interaction(_ objectID: String, user: String?) async throws -> Response {
        let user = try require(user)
        guard try await environment.object(objectID) != nil else {
            throw Failure(Self.error(404, "OBJECT_NOT_FOUND", "Объект не найден"))
        }
        return Response(status: 200, body: interactionJSON(objectID, user: user))
    }

    private func personal(method: String, objectID: String, field: String, _ json: [String: Any],
                          user: String?) async throws -> Response {
        let user = try require(user)
        guard let object = try await environment.object(objectID) else {
            throw Failure(Self.error(404, "OBJECT_NOT_FOUND", "Объект не найден"))
        }
        let key = "\(user)|\(objectID)"
        switch (method, field) {
        case ("PUT", "status"):
            let ownIDs = Set(state.collections.filter { $0.ownerID == user }.map(\.id))
            guard state.items.contains(where: { $0.objectID == objectID && ownIDs.contains($0.collectionID) }) else {
                throw Failure(Self.error(409, "OBJECT_NOT_IN_COLLECTION", "Сначала добавьте объект в коллекцию"))
            }
            let category = try await environment.categories().first { $0.id == object.categoryID }
            guard let status = json["status"] as? String, let category, category.supportsStatus,
                  category.allowedStatuses.contains(status) else {
                throw Failure(Self.error(400, "INVALID_STATUS", "Недопустимый статус для данного раздела каталога"))
            }
            state.statuses[key] = status
        case ("DELETE", "status"):
            state.statuses[key] = nil
            save()
            return Response(status: 204, body: nil)
        case ("PUT", "rating"):
            guard let number = json["rating"] as? NSNumber, !CFNumberIsFloatType(number) || number.doubleValue == number.doubleValue.rounded(),
                  CFGetTypeID(number) != CFBooleanGetTypeID(), (0...10).contains(number.doubleValue) else {
                throw Failure(Self.error(400, "INVALID_RATING", "Оценка должна быть целым числом от 0 до 10"))
            }
            state.ratings[key] = number.intValue
        case ("DELETE", "rating"):
            state.ratings[key] = nil
            save()
            return Response(status: 204, body: nil)
        default:
            return Self.error(404, "NOT_FOUND", "Маршрут не найден")
        }
        save()
        return Response(status: 200, body: interactionJSON(objectID, user: user))
    }

    // MARK: Access

    private func canView(_ collection: StoredCollection, viewer: String?) async throws -> Bool {
        if collection.ownerID == viewer { return true }
        let relation = try await environment.relation(viewer, collection.ownerID)
        if relation == .profileHidden { return false }
        switch collection.visibility {
        case .public: return true
        case .friends: return relation == .friend
        case .private: return false
        }
    }

    /// Hidden and missing collections are indistinguishable: both are 404.
    private func visibleCollection(_ id: String, viewer: String?) async throws -> StoredCollection {
        guard let collection = collection(id), try await canView(collection, viewer: viewer) else {
            throw Failure(Self.error(404, "COLLECTION_NOT_FOUND", "Коллекция не найдена"))
        }
        return collection
    }

    private func ownedCollection(_ id: String, user: String) async throws -> StoredCollection {
        let collection = try await visibleCollection(id, viewer: user)
        guard collection.ownerID == user else {
            throw Failure(Self.error(403, "FORBIDDEN", "Недостаточно прав для изменения коллекции"))
        }
        return collection
    }

    private func require(_ user: String?) throws -> String {
        guard let user else { throw Failure(Self.error(401, "UNAUTHORIZED", "Требуется вход")) }
        return user
    }

    private func collection(_ id: String) -> StoredCollection? { state.collections.first { $0.id == id } }
    private func itemCount(_ id: String) -> Int { state.items.filter { $0.collectionID == id }.count }

    private func seedIfNeeded(_ owner: String, viewer: String?) async {
        guard !state.seededOwners.contains(owner) else { return }
        state.seededOwners.insert(owner)
        for seed in await environment.seed(owner, viewer) {
            let collection = StoredCollection(id: UUID().uuidString.lowercased(), ownerID: owner, name: seed.name,
                                              description: seed.description, visibility: seed.visibility,
                                              createdAt: seed.createdAt, updatedAt: seed.createdAt)
            state.collections.append(collection)
            for (index, item) in seed.items.enumerated() {
                state.items.append(StoredItem(id: UUID().uuidString.lowercased(), collectionID: collection.id,
                                              objectID: item.objectID, addedAt: seed.createdAt.addingTimeInterval(Double(index))))
                if let status = item.status { state.statuses["\(owner)|\(item.objectID)"] = status }
                if let rating = item.rating { state.ratings["\(owner)|\(item.objectID)"] = rating }
            }
        }
        save()
    }

    // MARK: Validation

    private struct Fields {
        var name: String?
        var description: String??
        var visibility: CollectionVisibility?
    }

    private func validate(_ json: [String: Any], creating: Bool) throws -> Fields {
        var fields = Fields()
        var errors: [String: String] = [:]
        if let raw = json["name"] as? String {
            let name = raw.trimmed
            if name.isEmpty { errors["name"] = "Введите название коллекции" }
            else if name.count > 100 { errors["name"] = "Название коллекции не должно превышать 100 символов" }
            else { fields.name = name }
        } else if creating || json.keys.contains("name") {
            errors["name"] = "Введите название коллекции"
        }
        if json.keys.contains("description") {
            if let text = json["description"] as? String, !text.trimmed.isEmpty {
                if text.count > 1000 { errors["description"] = "Описание коллекции не должно превышать 1000 символов" }
                else { fields.description = .some(text) }
            } else {
                fields.description = .some(nil)
            }
        }
        if let raw = json["visibility"] {
            if let value = raw as? String, let visibility = CollectionVisibility(rawValue: value) { fields.visibility = visibility }
            else { errors["visibility"] = "Выберите уровень видимости" }
        }
        guard errors.isEmpty else {
            throw Failure(Self.error(400, "VALIDATION_FAILED", "Проверьте введённые данные", fields: errors))
        }
        return fields
    }

    private func paginate<T>(_ items: [T], query: [String: String]) throws -> ([T], String?) {
        let limit = Int(query["limit"] ?? "20") ?? -1
        guard (1...100).contains(limit) else { throw Failure(Self.error(400, "INVALID_LIMIT", "limit должен быть от 1 до 100")) }
        var start = 0
        if let cursor = query["cursor"] {
            guard let data = Data(base64Encoded: cursor), let text = String(data: data, encoding: .utf8),
                  let offset = Int(text.replacingOccurrences(of: "offset:", with: "")), offset >= 0 else {
                throw Failure(Self.error(400, "INVALID_CURSOR", "Некорректный курсор"))
            }
            start = offset
        }
        let page = Array(items.dropFirst(start).prefix(limit))
        let end = start + page.count
        return (page, end < items.count ? Data("offset:\(end)".utf8).base64EncodedString() : nil)
    }

    // MARK: JSON

    private func collectionJSON(_ collection: StoredCollection, viewer: String?) async -> [String: Any] {
        var body: [String: Any] = [
            "id": collection.id, "owner_id": collection.ownerID, "name": collection.name,
            "description": collection.description ?? NSNull(), "created_at": ISO8601.string(collection.createdAt),
            "updated_at": ISO8601.string(collection.updatedAt), "item_count": itemCount(collection.id)
        ]
        if let name = await environment.ownerName(collection.ownerID) {
            body["owner"] = ["id": collection.ownerID, "username": name, "avatar_url": NSNull()]
        }
        if collection.ownerID == viewer { body["visibility"] = collection.visibility.rawValue }
        return body
    }

    private func itemJSON(_ item: StoredItem, owner: String) async -> [String: Any] {
        var body: [String: Any] = [
            "id": item.id, "object_id": item.objectID,
            "status": state.statuses["\(owner)|\(item.objectID)"] ?? NSNull(),
            "rating": state.ratings["\(owner)|\(item.objectID)"].map { $0 as Any } ?? NSNull()
        ]
        do {
            if let object = try await environment.object(item.objectID) {
                body["object"] = Self.objectJSON(object)
                body["object_status"] = "available"
            } else {
                body["object"] = NSNull()
                body["object_status"] = "not_found"
            }
        } catch {
            body["object"] = NSNull()
            body["object_status"] = "unavailable"
        }
        return body
    }

    private func interactionJSON(_ objectID: String, user: String) -> [String: Any] {
        let own = Set(state.collections.filter { $0.ownerID == user }.map(\.id))
        let containing = state.items.filter { $0.objectID == objectID && own.contains($0.collectionID) }.map(\.collectionID)
        return ["object_id": objectID, "status": state.statuses["\(user)|\(objectID)"] ?? NSNull(),
                "rating": state.ratings["\(user)|\(objectID)"].map { $0 as Any } ?? NSNull(),
                "collection_ids": containing]
    }

    static func objectJSON(_ object: CatalogObject) -> [String: Any] {
        var body: [String: Any] = ["id": object.id, "title": object.title, "category_id": object.categoryID,
                                   "description": object.description ?? NSNull(),
                                   "image_url": object.imageURL?.absoluteString ?? NSNull()]
        switch object.rating {
        case .summary(let summary):
            body["rating_summary"] = ["average": summary.average.map { $0 as Any } ?? NSNull(), "count": summary.count]
            body["rating_summary_status"] = "available"
        case .unavailable:
            body["rating_summary"] = NSNull()
            body["rating_summary_status"] = "unavailable"
        }
        return body
    }

    private struct Failure: Error { let response: Response; init(_ response: Response) { self.response = response } }

    static func error(_ status: Int, _ code: String, _ message: String, fields: [String: String] = [:]) -> Response {
        var error: [String: Any] = ["code": code, "message": message]
        if !fields.isEmpty { error["fields"] = fields }
        return Response(status: status, body: ["error": error, "request_id": "stub_" + UUID().uuidString.prefix(8)])
    }

    private func save() {
        guard let storeURL, let data = try? JSONEncoder.stub.encode(state) else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storeURL, options: .atomic)
    }
}

private extension JSONEncoder {
    static let stub: JSONEncoder = { let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; return encoder }()
}

private extension JSONDecoder {
    static let stub: JSONDecoder = { let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder }()
}

/// Routes the Collection client's requests to `CollectionBackendStub`.
final class CollectionStubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let request = self.request
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let userID = Self.userID(from: request.value(forHTTPHeaderField: "Authorization"))
        // The idempotency key travels as a header; pass it to the router with the query.
        var url = request.url!
        if let key = request.value(forHTTPHeaderField: "Idempotency-Key"),
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "idempotency_key", value: key)]
            url = components.url ?? url
        }
        let method = request.httpMethod ?? "GET"
        nonisolated(unsafe) let protocolInstance = self
        Task { @MainActor in
            guard let stub = CollectionBackendStub.shared else {
                protocolInstance.client?.urlProtocol(protocolInstance, didFailWithError: URLError(.cannotConnectToHost))
                return
            }
            let response = await stub.handle(method: method, url: url, body: body, userID: userID)
            let data = response.body.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
            let http = HTTPURLResponse(url: request.url!, statusCode: response.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
            protocolInstance.client?.urlProtocol(protocolInstance, didReceive: http, cacheStoragePolicy: .notAllowed)
            protocolInstance.client?.urlProtocol(protocolInstance, didLoad: data)
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    /// Collection identifies the user by the access token; the stub reads `user_id` from the JWT payload
    /// (offline test tokens look like `mock:<user id>`).
    static func userID(from header: String?) -> String? {
        guard let header, header.hasPrefix("Bearer ") else { return nil }
        let token = String(header.dropFirst(7))
        if token.hasPrefix("mock:") { return String(token.dropFirst(5)) }
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return claims["user_id"] as? String ?? claims["sub"] as? String
    }
}
