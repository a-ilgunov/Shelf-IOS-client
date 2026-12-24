import Foundation

struct CatalogCategory: Identifiable, Hashable {
    let id: String
    let name: String
    let supportsStatus: Bool
    let allowedStatuses: [String]
}

/// Average of the users' current ratings. `average == nil` means there are no ratings yet, which is not 0.
struct RatingSummary: Hashable {
    let average: Double?
    let count: Int
}

enum RatingState: Hashable {
    case summary(RatingSummary)
    /// Catalog could not read the aggregates from Collection; the object stays readable.
    case unavailable
}

struct CatalogObject: Identifiable, Hashable {
    let id: String
    let title: String
    var description: String?
    let categoryID: String
    var imageURL: URL?
    var rating: RatingState
}

enum PageToken: Hashable {
    case page(Int)
    case cursor(String)
}

struct CatalogPage {
    let items: [CatalogObject]
    let next: PageToken?
}

@MainActor
protocol CatalogService: AnyObject {
    func categories() async throws -> [CatalogCategory]
    func objects(query: String?, categoryID: String?, from token: PageToken?, limit: Int) async throws -> CatalogPage
    func object(id: String) async throws -> CatalogObject
}

extension CatalogService {
    func category(for object: CatalogObject) async -> CatalogCategory? {
        try? await categories().first { $0.id == object.categoryID }
    }
}

enum CatalogError: Error, Equatable { case objectNotFound }

// MARK: - Catalog Service API

@MainActor
final class RemoteCatalogService: CatalogService {
    private let client: APIClient
    /// Kept for half a minute: an approved submission may add a section while the app is open.
    private var cachedCategories: (items: [CatalogCategory], time: Date)?
    /// Catalog pages by number and always returns 20 objects per page.
    private let serverPageSize = 20

    init(client: APIClient) { self.client = client }

    struct CategoryDTO: Decodable {
        struct Capabilities: Decodable {
            let supportsStatus: Bool?
            let allowedStatuses: [String]?
        }
        let id: FlexibleID
        let name: String
        let capabilities: Capabilities?
    }

    struct ObjectDTO: Decodable {
        struct Rating: Decodable {
            let average: Double?
            let count: Int?
        }
        let id: FlexibleID
        let title: String
        let description: String?
        let categoryId: FlexibleID
        let imageUrl: String?
        let ratingSummary: Rating?
        let ratingSummaryStatus: String?

        var object: CatalogObject {
            let rating: RatingState
            if ratingSummaryStatus == "unavailable" {
                rating = .unavailable
            } else {
                rating = .summary(RatingSummary(average: ratingSummary?.average, count: ratingSummary?.count ?? 0))
            }
            return CatalogObject(id: id.value, title: title, description: description?.nilIfBlank, categoryID: categoryId.value,
                                 imageURL: imageUrl.flatMap(URL.init(string:)), rating: rating)
        }
    }

    /// The contract describes `{items, next_cursor}` (Catalog sends the cursor as a number); early Catalog builds
    /// returned a bare array paged by `page`.
    private enum ObjectList: Decodable {
        case array([ObjectDTO])
        case page([ObjectDTO], String?)

        init(from decoder: Decoder) throws {
            if let array = try? [ObjectDTO](from: decoder) { self = .array(array); return }
            struct Page: Decodable { let items: [ObjectDTO]; let nextCursor: FlexibleID? }
            let page = try Page(from: decoder)
            self = .page(page.items, page.nextCursor?.value)
        }
    }

    func categories() async throws -> [CatalogCategory] {
        if let cachedCategories, Date().timeIntervalSince(cachedCategories.time) < 30 { return cachedCategories.items }
        struct Response: Decodable { let items: [CategoryDTO] }
        let response: Response = try await client.send(APIRequest("GET", "catalog/categories", auth: .none))
        let categories = response.items.map {
            CatalogCategory(id: $0.id.value, name: $0.name, supportsStatus: $0.capabilities?.supportsStatus ?? false,
                            allowedStatuses: $0.capabilities?.allowedStatuses ?? [])
        }
        cachedCategories = (categories, Date())
        return categories
    }

    func objects(query: String?, categoryID: String?, from token: PageToken?, limit: Int) async throws -> CatalogPage {
        var items: [URLQueryItem] = []
        if let query { items.append(.init(name: "q", value: query)) }
        if let categoryID { items.append(.init(name: "category_id", value: categoryID)) }
        items.append(.init(name: "limit", value: String(limit)))
        let pageNumber: Int
        switch token {
        case .cursor(let cursor): items.append(.init(name: "cursor", value: cursor)); pageNumber = 1
        case .page(let page): pageNumber = page
        case nil: pageNumber = 1
        }
        items.append(.init(name: "page", value: String(pageNumber)))
        let list: ObjectList = try await client.send(APIRequest("GET", "catalog/objects", query: items, auth: .none))
        switch list {
        case .array(let objects):
            let next = objects.count >= serverPageSize && limit >= serverPageSize ? PageToken.page(pageNumber + 1) : nil
            return CatalogPage(items: objects.prefix(limit).map(\.object), next: next)
        case .page(let objects, let cursor):
            return CatalogPage(items: objects.prefix(limit).map(\.object), next: cursor.map(PageToken.cursor))
        }
    }

    func object(id: String) async throws -> CatalogObject {
        do {
            let dto: ObjectDTO = try await client.send(APIRequest("GET", "catalog/objects/\(id)", auth: .none))
            return dto.object
        } catch let error as APIError where error.status == 404 || (error.status == 400 && error.code == "ILLEGAL_ARGUMENT_VALUE") {
            throw CatalogError.objectNotFound
        }
    }
}

extension String {
    var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
