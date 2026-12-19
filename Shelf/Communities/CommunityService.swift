import Foundation

enum CommunityRole: String, Decodable { case owner, member }

enum PostingPolicy: String, Codable, CaseIterable {
    case allMembers = "all_members", ownerOnly = "owner_only"

    var title: String {
        switch self {
        case .allMembers: "Все участники"
        case .ownerOnly: "Только владелец"
        }
    }
}

/// `CommunityPreview` in lists and `Community` on its page.
struct Community: Identifiable, Hashable {
    let id: String
    var name: String
    var memberCount: Int? = nil
    var myMembership: CommunityRole? = nil
    var ownerID: String? = nil
    var postingPolicy: PostingPolicy = .allMembers

    var isMember: Bool { myMembership != nil }
    var isOwner: Bool { myMembership == .owner }
    var canPost: Bool { isOwner || (myMembership == .member && postingPolicy == .allMembers) }
}

struct CommunitiesPage {
    let items: [Community]
    let nextCursor: String?
}

struct PostAuthor: Hashable {
    let id: String
    let name: String
    var avatarURL: URL?
}

/// Catalog object attached to a post.
struct PostObject: Hashable {
    let id: String
    let title: String
    var categoryID: String?
    var imageURL: URL?
    var ratingAverage: Double?
    var ratingCount = 0
}

struct Post: Identifiable, Hashable {
    let id: String
    let communityID: String
    var communityName: String?
    let author: PostAuthor
    let text: String
    var imageURL: URL?
    var object: PostObject?
    let createdAt: Date
    var commentCount: Int
}

struct PostsPage {
    let items: [Post]
    let nextCursor: String?
}

struct PostComment: Identifiable, Hashable {
    let id: String
    let postID: String
    let author: PostAuthor
    let text: String
    let createdAt: Date
}

struct CommentsPage {
    let items: [PostComment]
    let nextCursor: String?
}

struct NewPost {
    var text = ""
    var image: UploadFile?
    var objectID: String?
}

enum CommunityLimits {
    static let name = 3...64
    static let postText = 10_000
    static let comment = 2_000
    static let imageBytes = 10 * 1024 * 1024
}

/// Community Service, O01–O16.
@MainActor
protocol CommunityService: AnyObject {
    func search(_ query: String?, cursor: String?) async throws -> CommunitiesPage
    func userCommunities(userID: String, cursor: String?, limit: Int) async throws -> CommunitiesPage
    func community(id: String) async throws -> Community
    func create(name: String, policy: PostingPolicy) async throws -> Community
    func update(id: String, name: String?, policy: PostingPolicy?) async throws -> Community
    func delete(id: String) async throws
    func join(id: String) async throws
    func leave(id: String) async throws
    func posts(communityID: String, cursor: String?) async throws -> PostsPage
    func createPost(communityID: String, _ post: NewPost, idempotencyKey: String) async throws -> Post
    func post(id: String) async throws -> Post
    func deletePost(id: String) async throws
    func comments(postID: String, cursor: String?) async throws -> CommentsPage
    func addComment(postID: String, text: String) async throws -> PostComment
    func deleteComment(id: String) async throws
    func feed(cursor: String?) async throws -> PostsPage
}

final class RemoteCommunityService: CommunityService {
    private let client: APIClient
    private let users: APIClient
    private var names: [String: String] = [:]
    private var communityNames: [String: String] = [:]

    init(client: APIClient, users: APIClient) {
        self.client = client
        self.users = users
    }

    // MARK: DTOs

    private struct ListDTO<Item: Decodable>: Decodable {
        let items: [Item]
        let nextCursor: String?
    }

    private struct CommunityDTO: Decodable {
        let id: String
        let name: String
        let ownerId: String?
        let postingPolicy: PostingPolicy?
        let memberCount: Int?
        let myMembership: CommunityRole?

        var model: Community {
            Community(id: id, name: name, memberCount: memberCount, myMembership: myMembership, ownerID: ownerId,
                      postingPolicy: postingPolicy ?? .allMembers)
        }
    }

    private struct PostDTO: Decodable {
        struct Author: Decodable { let id: String; let username: String?; let avatarUrl: String? }
        struct Object: Decodable {
            struct Rating: Decodable { let average: Double?; let count: Int? }
            let id: FlexibleID
            let title: String
            let categoryId: FlexibleID?
            let imageUrl: String?
            let ratingSummary: Rating?
        }
        let id: String
        let communityId: String
        let authorId: String
        let author: Author?
        let text: String?
        let imageUrl: String?
        let catalogObject: Object?
        let createdAt: Date
        let commentCount: Int?

        var model: Post {
            Post(id: id, communityID: communityId,
                 author: PostAuthor(id: authorId, name: author?.username ?? "Пользователь",
                                    avatarURL: author?.avatarUrl.flatMap(URL.init(string:))),
                 text: text ?? "", imageURL: imageUrl.flatMap(URL.init(string:)),
                 object: catalogObject.map {
                     PostObject(id: $0.id.value, title: $0.title, categoryID: $0.categoryId?.value,
                                imageURL: $0.imageUrl.flatMap(URL.init(string:)),
                                ratingAverage: $0.ratingSummary?.average, ratingCount: $0.ratingSummary?.count ?? 0)
                 },
                 createdAt: createdAt, commentCount: commentCount ?? 0)
        }
    }

    private struct CommentDTO: Decodable {
        let id: String
        let postId: String
        let authorId: String
        let text: String
        let createdAt: Date
    }

    private static func query(_ cursor: String?, limit: Int = 20, _ extra: [URLQueryItem] = []) -> [URLQueryItem] {
        var items = extra + [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        return items
    }

    // MARK: Communities

    func search(_ query: String?, cursor: String?) async throws -> CommunitiesPage {
        let extra = query.map { [URLQueryItem(name: "q", value: $0)] } ?? []
        let page: ListDTO<CommunityDTO> = try await client.send(APIRequest("GET", "communities", query: Self.query(cursor, extra)))
        return CommunitiesPage(items: page.items.map(\.model), nextCursor: page.nextCursor)
    }

    func userCommunities(userID: String, cursor: String?, limit: Int) async throws -> CommunitiesPage {
        let page: ListDTO<CommunityDTO> = try await client.send(
            APIRequest("GET", "users/\(userID)/communities", query: Self.query(cursor, limit: limit)))
        return CommunitiesPage(items: page.items.map(\.model), nextCursor: page.nextCursor)
    }

    func community(id: String) async throws -> Community {
        let community = try await (client.send(APIRequest("GET", "communities/\(id)")) as CommunityDTO).model
        communityNames[id] = community.name
        return community
    }

    private struct Changes: Encodable { let name: String?; let postingPolicy: PostingPolicy? }

    func create(name: String, policy: PostingPolicy) async throws -> Community {
        try await (client.send(APIRequest("POST", "communities", auth: .required)
            .json(Changes(name: name, postingPolicy: policy))) as CommunityDTO).model
    }

    func update(id: String, name: String?, policy: PostingPolicy?) async throws -> Community {
        try await (client.send(APIRequest("PATCH", "communities/\(id)", auth: .required)
            .json(Changes(name: name, postingPolicy: policy))) as CommunityDTO).model
    }

    func delete(id: String) async throws {
        try await client.send(APIRequest("DELETE", "communities/\(id)", auth: .required))
    }

    func join(id: String) async throws {
        try await client.send(APIRequest("POST", "communities/\(id)/join", auth: .required))
    }

    func leave(id: String) async throws {
        try await client.send(APIRequest("DELETE", "communities/\(id)/membership", auth: .required))
    }

    // MARK: Posts

    func posts(communityID: String, cursor: String?) async throws -> PostsPage {
        let page: ListDTO<PostDTO> = try await client.send(
            APIRequest("GET", "communities/\(communityID)/posts", query: Self.query(cursor)))
        return PostsPage(items: await named(page.items.map(\.model)), nextCursor: page.nextCursor)
    }

    func createPost(communityID: String, _ post: NewPost, idempotencyKey: String) async throws -> Post {
        var fields: [(String, String)] = []
        if !post.text.trimmed.isEmpty { fields.append(("text", post.text)) }
        if let objectID = post.objectID { fields.append(("catalog_object_id", objectID)) }
        let request = APIRequest("POST", "communities/\(communityID)/posts", auth: .required)
            .multipart(fields, file: post.image).idempotent(idempotencyKey)
        return await named([try await (client.send(request) as PostDTO).model])[0]
    }

    func post(id: String) async throws -> Post {
        await named([try await (client.send(APIRequest("GET", "posts/\(id)")) as PostDTO).model])[0]
    }

    func deletePost(id: String) async throws {
        try await client.send(APIRequest("DELETE", "posts/\(id)", auth: .required))
    }

    func feed(cursor: String?) async throws -> PostsPage {
        let page: ListDTO<PostDTO> = try await client.send(APIRequest("GET", "feed", query: Self.query(cursor)))
        return PostsPage(items: await named(page.items.map(\.model)), nextCursor: page.nextCursor)
    }

    /// Posts carry only `community_id`; the cards show the community name.
    private func named(_ posts: [Post]) async -> [Post] {
        var result = posts
        for index in result.indices {
            let id = result[index].communityID
            if communityNames[id] == nil, let community = try? await community(id: id) { communityNames[id] = community.name }
            result[index].communityName = communityNames[id]
        }
        return result
    }

    // MARK: Comments

    func comments(postID: String, cursor: String?) async throws -> CommentsPage {
        let page: ListDTO<CommentDTO> = try await client.send(APIRequest("GET", "posts/\(postID)/comments", query: Self.query(cursor)))
        var items: [PostComment] = []
        for dto in page.items { items.append(await comment(dto)) }
        return CommentsPage(items: items, nextCursor: page.nextCursor)
    }

    func addComment(postID: String, text: String) async throws -> PostComment {
        struct Body: Encodable { let text: String }
        let dto: CommentDTO = try await client.send(APIRequest("POST", "posts/\(postID)/comments", auth: .required)
            .json(Body(text: text)))
        return await comment(dto)
    }

    func deleteComment(id: String) async throws {
        try await client.send(APIRequest("DELETE", "comments/\(id)", auth: .required))
    }

    /// Comments carry only `author_id`; names come from public User profiles.
    private func comment(_ dto: CommentDTO) async -> PostComment {
        PostComment(id: dto.id, postID: dto.postId, author: PostAuthor(id: dto.authorId, name: await name(of: dto.authorId)),
                    text: dto.text, createdAt: dto.createdAt)
    }

    private func name(of userID: String) async -> String {
        if let name = names[userID] { return name }
        struct UserDTO: Decodable { let username: String }
        guard let user: UserDTO = try? await users.send(APIRequest("GET", "users/\(userID)")) else { return "Пользователь" }
        names[userID] = user.username
        return user.username
    }
}

/// Russian texts for Community Service errors.
enum CommunityMessages {
    static func text(for error: Error, fallback: String) -> String {
        guard let error = error as? APIError else { return fallback }
        if error.isTransport { return "Нет соединения с сервером. Проверьте интернет и попробуйте снова" }
        switch error.code {
        case "COMMUNITY_NAME_TAKEN": return "Сообщество с таким названием уже существует"
        case "COMMUNITY_OWNER_LIMIT": return "Можно создать не более 10 сообществ"
        case "COMMUNITY_NOT_FOUND": return "Сообщество не найдено или было удалено"
        case "POST_NOT_FOUND": return "Публикация не найдена или была удалена"
        case "COMMENT_NOT_FOUND": return "Комментарий не найден или был удалён"
        case "POST_CREATION_LIMIT_EXCEEDED": return "Достигнут лимит: не более 10 публикаций в час"
        case "COMMENT_CREATION_LIMIT_EXCEEDED": return "Комментарии можно отправлять не чаще одного раза в 10 секунд"
        case "POST_CONTENT_REQUIRED": return "Добавьте текст или изображение"
        case "POST_TEXT_TOO_LONG": return "Текст публикации не должен превышать 10 000 символов"
        case "INVALID_POST_IMAGE": return invalidImage(error.message)
        case "PAYLOAD_TOO_LARGE": return "Изображение не должно превышать 10 МБ"
        case "CATALOG_OBJECT_UNAVAILABLE", "INVALID_CATALOG_OBJECT_ID": return "Объект каталога недоступен"
        case "FORBIDDEN": return error.status == 403 ? forbidden(error.message) : fallback
        case "UNAUTHORIZED": return "Сессия истекла. Войдите снова"
        default: return fallback
        }
    }

    /// Community names the reason only in the English message.
    private static func invalidImage(_ message: String) -> String {
        let text = message.lowercased()
        if text.contains("pixel") { return "Слишком большое разрешение изображения: сервер его не принимает" }
        if text.contains("size") { return "Изображение не должно превышать 10 МБ" }
        if text.contains("decode") || text.contains("empty") { return "Изображение повреждено или пустое" }
        return "Изображение должно быть в формате JPEG, PNG, WebP или GIF"
    }

    private static func forbidden(_ message: String) -> String {
        let text = message.lowercased()
        if text.contains("owner cannot leave") { return "Владелец не может покинуть своё сообщество" }
        if text.contains("post") && text.contains("delete") { return "Удалить публикацию может только автор или владелец сообщества" }
        if text.contains("comment") { return "Удалить комментарий может только автор или владелец сообщества" }
        if text.contains("owner") { return "Это действие доступно только владельцу сообщества" }
        return "Нет права публиковать в этом сообществе"
    }
}
