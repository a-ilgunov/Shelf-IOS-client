import Foundation

struct ShelfCollection: Identifiable, Hashable {
    let id: String
    let ownerID: String
    var ownerName: String?
    var name: String
    var description: String?
    let createdAt: Date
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

/// Collection Service over HTTP. Until the service is deployed, its session is routed to
/// `CollectionStubProtocol`, which answers with the agreed test responses.
@MainActor
final class RemoteCollectionService: CollectionService {
    private let client: APIClient
    private let catalog: CatalogService

    init(client: APIClient, catalog: CatalogService) {
        self.client = client
        self.catalog = catalog
    }

    // MARK: DTOs (snake_case on the wire)

    struct CollectionDTO: Decodable {
        struct Owner: Decodable { let id: String; let username: String }
        let id: String
        let ownerId: String?
        let owner: Owner?
        let name: String
        let description: String?
        let createdAt: Date
        let visibility: CollectionVisibility?
        let itemCount: Int?

        var model: ShelfCollection {
            ShelfCollection(id: id, ownerID: ownerId ?? owner?.id ?? "", ownerName: owner?.username, name: name,
                            description: description?.nilIfBlank, createdAt: createdAt, visibility: visibility,
                            itemCount: itemCount)
        }
        var preview: ProfileCollection {
            ProfileCollection(id: id, name: name, date: createdAt, visibility: visibility, itemCount: itemCount)
        }
    }

    struct ItemDTO: Decodable {
        let id: String
        let objectId: FlexibleID
        let object: RemoteCatalogService.ObjectDTO?
        let objectStatus: String?
        let status: String?
        let rating: Int?

        var model: CollectionItem {
            let state = CollectionObjectState(rawValue: objectStatus ?? "") ?? (object == nil ? .unavailable : .available)
            return CollectionItem(id: id, objectID: objectId.value, object: object?.object, objectState: state,
                                  status: status, rating: rating)
        }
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
        struct Response: Decodable { let items: [CollectionDTO]; let nextCursor: String?; let total: Int? }
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(.init(name: "cursor", value: cursor)) }
        let response: Response = try await client.send(APIRequest("GET", "users/\(ownerID)/collections", query: query))
        return CollectionsPage(items: response.items.map(\.preview), total: response.total, nextCursor: response.nextCursor)
    }

    func collection(id: String, query: String?, cursor: String?) async throws -> CollectionContents {
        struct Response: Decodable {
            let id: String
            let ownerId: String?
            let owner: CollectionDTO.Owner?
            let name: String
            let description: String?
            let createdAt: Date
            let visibility: CollectionVisibility?
            let itemCount: Int?
            let items: [ItemDTO]
            let nextCursor: String?
        }
        var items = [URLQueryItem(name: "limit", value: "20")]
        if let query, !query.isEmpty { items.append(.init(name: "q", value: query)) }
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        let response: Response = try await client.send(APIRequest("GET", "collections/\(id)", query: items))
        let collection = CollectionDTO(id: response.id, ownerId: response.ownerId, owner: response.owner, name: response.name,
                                       description: response.description, createdAt: response.createdAt,
                                       visibility: response.visibility, itemCount: response.itemCount)
        return CollectionContents(collection: collection.model, items: response.items.map(\.model),
                                  nextCursor: response.nextCursor)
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
        if let description { body["description"] = description ?? NSNull() }
        if let visibility { body["visibility"] = visibility.rawValue }
        var request = APIRequest("PATCH", "collections/\(id)", auth: .required)
        request.body = try JSONSerialization.data(withJSONObject: body)
        let dto: CollectionDTO = try await client.send(request)
        return dto.model
    }

    func delete(id: String) async throws {
        try await client.send(APIRequest("DELETE", "collections/\(id)", auth: .required))
    }

    func addItem(collectionID: String, objectID: String, idempotencyKey: String) async throws -> CollectionItem {
        struct Body: Encodable { let objectId: String }
        let request = APIRequest("POST", "collections/\(collectionID)/items", auth: .required)
            .json(Body(objectId: objectID)).idempotent(idempotencyKey)
        let dto: ItemDTO = try await client.send(request)
        return dto.model
    }

    func removeItem(collectionID: String, itemID: String) async throws {
        try await client.send(APIRequest("DELETE", "collections/\(collectionID)/items/\(itemID)", auth: .required))
    }

    func interaction(objectID: String) async throws -> ObjectInteraction {
        let dto: InteractionDTO = try await client.send(APIRequest("GET", "users/me/objects/\(objectID)", auth: .required))
        return dto.model
    }

    func setStatus(_ status: String, objectID: String) async throws -> ObjectInteraction {
        struct Body: Encodable { let status: String }
        let request = APIRequest("PUT", "users/me/objects/\(objectID)/status", auth: .required).json(Body(status: status))
        let dto: InteractionDTO = try await client.send(request)
        return dto.model
    }

    func clearStatus(objectID: String) async throws {
        try await client.send(APIRequest("DELETE", "users/me/objects/\(objectID)/status", auth: .required))
    }

    func setRating(_ rating: Int, objectID: String) async throws -> ObjectInteraction {
        struct Body: Encodable { let rating: Int }
        let request = APIRequest("PUT", "users/me/objects/\(objectID)/rating", auth: .required).json(Body(rating: rating))
        let dto: InteractionDTO = try await client.send(request)
        return dto.model
    }

    func clearRating(objectID: String) async throws {
        try await client.send(APIRequest("DELETE", "users/me/objects/\(objectID)/rating", auth: .required))
    }
}
