import Foundation

struct ShelfCollection: Identifiable, Hashable {
    let id: String
    let ownerID: String
    var ownerName: String?
    var name: String
    var description: String?
    var createdAt: Date?
    /// Sent only to the owner.
    var visibility: CollectionVisibility?
    var itemCount: Int?
}

enum CollectionObjectState: String, Hashable {
    case available
    /// Catalog did not answer; the item and the owner's values are still shown.
    case unavailable
    /// The object was removed from the catalog.
    case notFound = "not_found"
}

struct CollectionItem: Identifiable, Hashable {
    let id: String
    let objectID: String
    var object: CatalogObject?
    var objectState: CollectionObjectState
    /// Owner's status and rating, the same in every collection of this owner.
    var status: String?
    var rating: Int?
}

struct CollectionContents {
    var collection: ShelfCollection
    var items: [CollectionItem]
    var nextCursor: String?
}

/// The signed-in user's own state for a catalog object. `nil` status or rating means "not set";
/// a rating of 0 is a real rating.
struct ObjectInteraction: Equatable {
    let objectID: String
    var status: String?
    var rating: Int?
    /// IDs of the user's collections containing the object. Not in the L08 table yet; the client
    /// needs it to know whether a status may be set (see CollectionAPI.md).
    var collectionIDs: [String]?
}

@MainActor
protocol CollectionService: AnyObject {
    func collections(ownerID: String, cursor: String?, limit: Int) async throws -> CollectionsPage          // L02
    func collection(id: String, query: String?, cursor: String?) async throws -> CollectionContents        // L03
    func create(name: String, description: String?, visibility: CollectionVisibility, idempotencyKey: String) async throws -> ShelfCollection  // L01
    func update(id: String, name: String?, description: String??, visibility: CollectionVisibility?) async throws -> ShelfCollection  // L04
    func delete(id: String) async throws                                                                   // L05
    func addItem(collectionID: String, objectID: String, idempotencyKey: String) async throws -> CollectionItem  // L06
    func removeItem(collectionID: String, itemID: String) async throws                                    // L07
    func interaction(objectID: String) async throws -> ObjectInteraction                                  // L08
    func setStatus(_ status: String, objectID: String) async throws -> ObjectInteraction                  // L09
    func clearStatus(objectID: String) async throws                                                       // L10
    func setRating(_ rating: Int, objectID: String) async throws -> ObjectInteraction                     // L11
    func clearRating(objectID: String) async throws                                                       // L12
}

/// Collection Service over HTTP. With test data (`ShelfMocks`) or `ShelfCollectionServiceReady` off, its session is
/// routed to `CollectionStubProtocol`, which answers with the agreed test responses.
@MainActor
final class RemoteCollectionService: CollectionService {
    private let client: APIClient
    private let catalog: CatalogService
    /// Collection Service sends only `owner_id`; the page shows the owner's name from User Service.
    private let ownerName: (String) async -> String?
    /// The signed-in user, whose collections are searched for an object.
    private let viewer: () -> String?
    /// Own collections that hold an object. `ObjectInteraction` in the contract has no such list, so the client
    /// finds it in the collections themselves and keeps it current after adding and removing.
    private var memberships: [String: [String]] = [:]

    init(client: APIClient, catalog: CatalogService, viewer: @escaping () -> String? = { nil },
         ownerName: @escaping (String) async -> String? = { _ in nil }) {
        self.client = client
        self.catalog = catalog
        self.viewer = viewer
        self.ownerName = ownerName
    }

    /// Own collections holding the object, page by page; nil when they can't be read.
    private func collectionsHolding(_ objectID: String) async -> [String]? {
        if let known = memberships[key(objectID)] { return known }
        guard let owner = viewer(), let own = try? await collections(ownerID: owner, cursor: nil, limit: 100) else { return nil }
        var found: [String] = []
        for collection in own.items where collection.itemCount != 0 {
            var cursor: String?
            repeat {
                guard let page = try? await self.collection(id: collection.id, query: nil, cursor: cursor) else { return nil }
                if page.items.contains(where: { $0.objectID == objectID }) { found.append(collection.id); break }
                cursor = page.nextCursor
            } while cursor != nil
        }
        memberships[key(objectID)] = found
        return found
    }

    /// Per user, so that another account never sees these lists.
    private func key(_ objectID: String) -> String { (viewer() ?? "-") + "|" + objectID }

    private func withMemberships(_ dto: InteractionDTO) async -> ObjectInteraction {
        var model = dto.model
        if model.collectionIDs == nil { model.collectionIDs = await collectionsHolding(model.objectID) }
        return model
    }

    // MARK: DTOs (snake_case on the wire)

    /// Collection Service sends numeric ids and cursors and names the count `items_count`; the agreed test
    /// responses use strings, `item_count` and an `owner` object. Both are accepted.
    struct CollectionDTO: Decodable {
        struct Owner: Decodable { let id: String; let username: String }
        let id: FlexibleID
        let ownerId: String?
        let owner: Owner?
        let name: String
        let description: String?
        let createdAt: Date?
        let visibility: CollectionVisibility?
        let itemCount: Int?
        let itemsCount: Int?

        var model: ShelfCollection {
            ShelfCollection(id: id.value, ownerID: ownerId ?? owner?.id ?? "", ownerName: owner?.username, name: name,
                            description: description?.nilIfBlank, createdAt: createdAt, visibility: visibility,
                            itemCount: itemCount ?? itemsCount)
        }
        var preview: ProfileCollection {
            ProfileCollection(id: id.value, name: name, date: createdAt ?? .distantPast, visibility: visibility,
                              itemCount: itemCount ?? itemsCount)
        }
    }

    struct ItemDTO: Decodable {
        let id: FlexibleID
        let objectId: FlexibleID?
        let object: RemoteCatalogService.ObjectDTO?
        let objectStatus: String?
        let status: String?
        let rating: Int?

        var model: CollectionItem {
            let state = CollectionObjectState(rawValue: objectStatus ?? "") ?? (object == nil ? .unavailable : .available)
            return CollectionItem(id: id.value, objectID: objectId?.value ?? object?.object.id ?? "", object: object?.object,
                                  objectState: state, status: status, rating: rating)
        }
    }

    /// Items of a collection: a page `{items, next_cursor}` nested in the collection, or the agreed flat list.
    struct ItemsDTO: Decodable {
        let items: [ItemDTO]
        let nextCursor: FlexibleID?

        init(from decoder: Decoder) throws {
            if let flat = try? [ItemDTO](from: decoder) {
                items = flat
                nextCursor = nil
                return
            }
            let page = try decoder.container(keyedBy: CodingKeys.self)
            items = try page.decode([ItemDTO].self, forKey: .items)
            nextCursor = try page.decodeIfPresent(FlexibleID.self, forKey: .nextCursor)
        }

        private enum CodingKeys: String, CodingKey { case items, nextCursor }
    }

    struct InteractionDTO: Decodable {
        let objectId: FlexibleID
        let status: String?
        let rating: Int?
        let collectionIds: [String]?
        var model: ObjectInteraction {
            ObjectInteraction(objectID: objectId.value, status: status, rating: rating, collectionIDs: collectionIds)
        }
    }

    // MARK: L01–L12

    func collections(ownerID: String, cursor: String?, limit: Int) async throws -> CollectionsPage {
        struct Response: Decodable { let items: [CollectionDTO]; let nextCursor: FlexibleID?; let total: Int? }
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(.init(name: "cursor", value: cursor)) }
        let response: Response = try await client.send(APIRequest("GET", "users/\(ownerID)/collections", query: query))
        return CollectionsPage(items: response.items.map(\.preview), total: response.total, nextCursor: response.nextCursor?.value)
    }

    func collection(id: String, query: String?, cursor: String?) async throws -> CollectionContents {
        struct Response: Decodable {
            let id: FlexibleID
            let ownerId: String?
            let owner: CollectionDTO.Owner?
            let name: String
            let description: String?
            let createdAt: Date?
            let visibility: CollectionVisibility?
            let itemCount: Int?
            let itemsCount: Int?
            let items: ItemsDTO
            let nextCursor: FlexibleID?
        }
        var items = [URLQueryItem(name: "limit", value: "20")]
        if let query, !query.isEmpty { items.append(.init(name: "q", value: query)) }
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        let response: Response = try await client.send(APIRequest("GET", "collections/\(id)", query: items))
        let collection = CollectionDTO(id: response.id, ownerId: response.ownerId, owner: response.owner, name: response.name,
                                       description: response.description, createdAt: response.createdAt,
                                       visibility: response.visibility, itemCount: response.itemCount, itemsCount: response.itemsCount)
        var model = collection.model
        if model.ownerName == nil, !model.ownerID.isEmpty { model.ownerName = await ownerName(model.ownerID) }
        if model.itemCount == nil, query?.isEmpty != false, cursor == nil {
            // L03 has no count; the owner's list has it. Not needed when the whole collection fits on one page.
            model.itemCount = (response.items.nextCursor ?? response.nextCursor) == nil ? response.items.items.count
                : await itemCount(of: model)
        }
        return CollectionContents(collection: model, items: response.items.items.map(\.model),
                                  nextCursor: (response.items.nextCursor ?? response.nextCursor)?.value)
    }

    private func itemCount(of collection: ShelfCollection) async -> Int? {
        var cursor: String?
        for _ in 0..<5 {
            guard let page = try? await collections(ownerID: collection.ownerID, cursor: cursor, limit: 100) else { return nil }
            if let found = page.items.first(where: { $0.id == collection.id }) { return found.itemCount }
            cursor = page.nextCursor
            if cursor == nil { return nil }
        }
        return nil
    }

    func create(name: String, description: String?, visibility: CollectionVisibility, idempotencyKey: String) async throws -> ShelfCollection {
        struct Body: Encodable { let name: String; let description: String?; let visibility: CollectionVisibility }
        let request = APIRequest("POST", "collections", auth: .required)
            .json(Body(name: name, description: description, visibility: visibility)).idempotent(idempotencyKey)
        let dto: CollectionDTO = try await client.send(request)
        return dto.model
    }

    func update(id: String, name: String?, description: String??, visibility: CollectionVisibility?) async throws -> ShelfCollection {
        // PATCH: absent keys stay unchanged, an explicit null clears the description.
        var body: [String: Any] = [:]
        if let name { body["name"] = name }
        // Collection Service reads null as "not changed", so an empty string removes the description.
        if let description { body["description"] = description ?? "" }
        if let visibility { body["visibility"] = visibility.rawValue }
        var request = APIRequest("PATCH", "collections/\(id)", auth: .required)
        request.body = try JSONSerialization.data(withJSONObject: body)
        let dto: CollectionDTO = try await client.send(request)
        return dto.model
    }

    func delete(id: String) async throws {
        try await client.send(APIRequest("DELETE", "collections/\(id)", auth: .required))
        memberships = memberships.mapValues { $0.filter { $0 != id } }
    }

    func addItem(collectionID: String, objectID: String, idempotencyKey: String) async throws -> CollectionItem {
        struct Body: Encodable { let objectId: String }
        let request = APIRequest("POST", "collections/\(collectionID)/items", auth: .required)
            .json(Body(objectId: objectID)).idempotent(idempotencyKey)
        let dto: ItemDTO = try await client.send(request)
        let item = dto.model
        if var known = memberships[key(item.objectID)], !known.contains(collectionID) {
            known.append(collectionID)
            memberships[key(item.objectID)] = known
        }
        return item
    }

    func removeItem(collectionID: String, itemID: String) async throws {
        try await client.send(APIRequest("DELETE", "collections/\(collectionID)/items/\(itemID)", auth: .required))
        memberships = [:]
    }

    func interaction(objectID: String) async throws -> ObjectInteraction {
        let dto: InteractionDTO = try await client.send(APIRequest("GET", "users/me/objects/\(objectID)", auth: .required))
        return await withMemberships(dto)
    }

    func setStatus(_ status: String, objectID: String) async throws -> ObjectInteraction {
        struct Body: Encodable { let status: String }
        let request = APIRequest("PUT", "users/me/objects/\(objectID)/status", auth: .required).json(Body(status: status))
        let dto: InteractionDTO = try await client.send(request)
        return await withMemberships(dto)
    }

    func clearStatus(objectID: String) async throws {
        try await client.send(APIRequest("DELETE", "users/me/objects/\(objectID)/status", auth: .required))
    }

    func setRating(_ rating: Int, objectID: String) async throws -> ObjectInteraction {
        struct Body: Encodable { let rating: Int }
        let request = APIRequest("PUT", "users/me/objects/\(objectID)/rating", auth: .required).json(Body(rating: rating))
        let dto: InteractionDTO = try await client.send(request)
        return await withMemberships(dto)
    }

    func clearRating(objectID: String) async throws {
        try await client.send(APIRequest("DELETE", "users/me/objects/\(objectID)/rating", auth: .required))
    }
}
