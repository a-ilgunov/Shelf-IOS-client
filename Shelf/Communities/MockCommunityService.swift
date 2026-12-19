import UIKit

/// Offline Community Service with the same rules as the server: name 3–64 and unique, up to 10 owned
/// communities, the owner can't leave, posting policy, delete rights of author/owner.
final class MockCommunityService: CommunityService {
    private let session: SessionStore
    private let catalog: CatalogService
    private var communities: [Community]
    private var members: [String: Set<String>]
    private var posts: [Post]
    private var comments: [PostComment]

    private static let users = [
        "anna": "Anna", "masha": "Маша", "ilya": "Илья", "sonya": "Соня", "alisa": "Алиса", "maksim": "Maksim"
    ]

    init(session: SessionStore, catalog: CatalogService) {
        self.session = session
        self.catalog = catalog
        let names = [
            "Мир книгоманов", "Фильмы Нолана", "Аниме и саундтреки", "Винил и кассеты",
            "Манга и комиксы", "Настольные игры", "Ретро-игры и эмуляция", "Саундтреки и джаз",
            "Сериалы и дорамы", "Фигурки и статуэтки", "Артбуки и концепт-арт", "Аудиокниги и подкасты",
            "Джаз и акустическая музыка", "Искусство и арт-принты", "Классическое кино",
            "Коллекционные виниловые коробки", "Кофейные книги и журналы", "Лайт-новеллы и ранобэ",
            "Мерч и коллекционные вещи", "Поэзия и литературные журналы", "Фотокниги",
            "Художественные альбомы", "Экспериментальное кино", "Японская анимация"
        ]
        var members: [String: Set<String>] = [:]
        communities = names.enumerated().map { index, name in
            let id = "community-\(index)"
            let owner = index < 2 ? "anna" : (index % 2 == 0 ? "masha" : "sonya")
            var set: Set<String> = [owner, "masha", "alisa"]
            if index < 10 { set.insert("anna") }
            if index % 3 == 0 { set.insert("ilya") }
            members[id] = set
            return Community(id: id, name: name, ownerID: owner, postingPolicy: index == 3 ? .ownerOnly : .allMembers)
        }
        self.members = members

        let texts = [
            "Дочитала «Дюну» — давно книга так не затягивала. Кто читал продолжение?",
            "Собрали подборку на выходные, делитесь своими находками.",
            "Пересмотрел «Интерстеллар» в кинотеатре. Звук на большом экране — отдельный опыт.",
            "Нашла редкое издание на барахолке, в отличном состоянии!",
            "Какой саундтрек у вас на повторе в этом месяце?",
            "Начинаю серию обзоров: по одной книге в неделю."
        ]
        let authors = ["masha", "alisa", "anna", "sonya", "ilya"]
        let now = Date()
        posts = (0..<32).map { index in
            let communityIndex = [0, 1, 2, 4, 0, 5, 1, 3][index % 8]
            let author = index % 8 == 3 ? "sonya" : authors[index % authors.count]
            return Post(id: "post-\(index)", communityID: "community-\(communityIndex)",
                        author: PostAuthor(id: author, name: Self.users[author] ?? author),
                        text: texts[index % texts.count],
                        object: index % 3 == 0 ? PostObject(id: "1", title: "Дюна", categoryID: "1", ratingAverage: 8.4, ratingCount: 12) : nil,
                        createdAt: now.addingTimeInterval(-Double(index) * 3_700), commentCount: 0)
        }
        comments = (0..<26).map { index in
            let author = ["masha", "ilya", "anna", "alisa"][index % 4]
            return PostComment(id: "comment-\(index)", postID: index < 24 ? "post-0" : "post-1",
                               author: PostAuthor(id: author, name: Self.users[author] ?? author),
                               text: ["Согласна!", "А мне вторая часть понравилась больше.", "Спасибо за подборку",
                                      "Добавила себе в коллекцию"][index % 4],
                               createdAt: now.addingTimeInterval(-Double(index) * 600))
        }
        for index in posts.indices { posts[index].commentCount = comments.filter { $0.postID == posts[index].id }.count }
        posts[1].imageURL = Self.sampleImage()
    }

    /// A drawn picture for the post with an image, written to the temporary folder like uploaded images.
    private static func sampleImage() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mock-post-image.png")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let size = CGSize(width: 800, height: 520)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.96, green: 0.80, blue: 0.68, alpha: 1).cgColor,
                          UIColor(red: 0.65, green: 0.33, blue: 0.12, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.85).setFill()
            for (index, height) in [300.0, 240, 280, 220].enumerated() {
                UIBezierPath(roundedRect: CGRect(x: 250 + Double(index) * 80, y: 440 - height, width: 50, height: height), cornerRadius: 25).fill()
            }
        }
        guard let data = image.pngData(), (try? data.write(to: url)) != nil else { return nil }
        return url
    }

    private var viewer: String? { session.userID }

    private func signedIn() throws -> String {
        guard let viewer else { throw APIError(status: 401, code: "UNAUTHORIZED", message: "Authentication required") }
        return viewer
    }

    private func view(_ community: Community) -> Community {
        var copy = community
        copy.memberCount = members[community.id]?.count ?? 0
        if let viewer, members[community.id]?.contains(viewer) == true {
            copy.myMembership = community.ownerID == viewer ? .owner : .member
        } else {
            copy.myMembership = nil
        }
        return copy
    }

    private func index(of id: String) throws -> Int {
        guard let index = communities.firstIndex(where: { $0.id == id }) else {
            throw APIError(status: 404, code: "COMMUNITY_NOT_FOUND", message: "Community not found")
        }
        return index
    }

    private func slice<T>(_ items: [T], cursor: String?, limit: Int = 20) -> ([T], String?) {
        let start = cursor.flatMap(Int.init) ?? 0
        let end = min(items.count, start + limit)
        return (start < end ? Array(items[start..<end]) : [], end < items.count ? String(end) : nil)
    }

    private func communityName(_ id: String) -> String? { communities.first { $0.id == id }?.name }

    private func withName(_ post: Post) -> Post {
        var copy = post
        copy.communityName = communityName(post.communityID)
        return copy
    }

    // MARK: Communities

    func search(_ query: String?, cursor: String?) async throws -> CommunitiesPage {
        let text = query?.trimmed.lowercased() ?? ""
        if text.count == 1 { throw APIError(status: 400, code: "QUERY_TOO_SHORT", message: "Query is too short") }
        let found = communities.filter { text.isEmpty || $0.name.lowercased().contains(text) }
            .sorted { lhs, rhs in
                let l = lhs.name.lowercased().hasPrefix(text), r = rhs.name.lowercased().hasPrefix(text)
                return l != r ? l : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        let (items, next) = slice(found.map(view), cursor: cursor)
        return CommunitiesPage(items: items, nextCursor: next)
    }

    func userCommunities(userID: String, cursor: String?, limit: Int) async throws -> CommunitiesPage {
        let own = communities.filter { members[$0.id]?.contains(userID) == true }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let (items, next) = slice(own.map(view), cursor: cursor, limit: limit)
        return CommunitiesPage(items: items, nextCursor: next)
    }

    func community(id: String) async throws -> Community { view(communities[try index(of: id)]) }

    func create(name: String, policy: PostingPolicy) async throws -> Community {
        let viewer = try signedIn()
        let name = name.trimmed
        guard CommunityLimits.name.contains(name.count) else {
            throw APIError(status: 400, code: "VALIDATION_FAILED", message: "Request validation failed")
        }
        guard communities.filter({ $0.ownerID == viewer }).count < 10 else {
            throw APIError(status: 429, code: "COMMUNITY_OWNER_LIMIT", message: "Owner limit")
        }
        guard !communities.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
            throw APIError(status: 409, code: "COMMUNITY_NAME_TAKEN", message: "Name taken")
        }
        let community = Community(id: UUID().uuidString, name: name, ownerID: viewer, postingPolicy: policy)
        communities.insert(community, at: 0)
        members[community.id] = [viewer]
        return view(community)
    }

    func update(id: String, name: String?, policy: PostingPolicy?) async throws -> Community {
        let viewer = try signedIn()
        let index = try index(of: id)
        guard communities[index].ownerID == viewer else {
            throw APIError(status: 403, code: "FORBIDDEN", message: "Only the community owner can perform this action")
        }
        if let name = name?.trimmed {
            guard CommunityLimits.name.contains(name.count) else {
                throw APIError(status: 400, code: "VALIDATION_FAILED", message: "Request validation failed")
            }
            guard !communities.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) else {
                throw APIError(status: 409, code: "COMMUNITY_NAME_TAKEN", message: "Name taken")
            }
            communities[index].name = name
        }
        if let policy { communities[index].postingPolicy = policy }
        return view(communities[index])
    }

    func delete(id: String) async throws {
        let viewer = try signedIn()
        let index = try index(of: id)
        guard communities[index].ownerID == viewer else {
            throw APIError(status: 403, code: "FORBIDDEN", message: "Only the community owner can perform this action")
        }
        communities.remove(at: index)
        let removed = Set(posts.filter { $0.communityID == id }.map(\.id))
        posts.removeAll { removed.contains($0.id) }
        comments.removeAll { removed.contains($0.postID) }
    }

    func join(id: String) async throws {
        let viewer = try signedIn()
        _ = try index(of: id)
        members[id, default: []].insert(viewer)
    }

    func leave(id: String) async throws {
        let viewer = try signedIn()
        let index = try index(of: id)
        if communities[index].ownerID == viewer {
            throw APIError(status: 403, code: "FORBIDDEN", message: "The owner cannot leave the community")
        }
        guard members[id]?.remove(viewer) != nil else {
            throw APIError(status: 404, code: "MEMBERSHIP_NOT_FOUND", message: "Membership not found")
        }
    }

    // MARK: Posts

    func posts(communityID: String, cursor: String?) async throws -> PostsPage {
        _ = try index(of: communityID)
        let (items, next) = slice(posts.filter { $0.communityID == communityID }.map(withName), cursor: cursor)
        return PostsPage(items: items, nextCursor: next)
    }

    func createPost(communityID: String, _ new: NewPost, idempotencyKey: String) async throws -> Post {
        let viewer = try signedIn()
        let community = view(communities[try index(of: communityID)])
        guard community.canPost else {
            throw APIError(status: 403, code: "FORBIDDEN", message: "Membership and permission to publish are required")
        }
        if let existing = posts.first(where: { $0.id == "post-" + idempotencyKey }) { return withName(existing) }
        let text = new.text.trimmed
        guard !text.isEmpty || new.image != nil else {
            throw APIError(status: 400, code: "POST_CONTENT_REQUIRED", message: "Text or image is required")
        }
        guard text.count <= CommunityLimits.postText else {
            throw APIError(status: 400, code: "POST_TEXT_TOO_LONG", message: "Text is too long")
        }
        var imageURL: URL?
        if let image = new.image {
            guard image.data.count <= CommunityLimits.imageBytes else {
                throw APIError(status: 413, code: "PAYLOAD_TOO_LARGE", message: "Too large")
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + image.fileName)
            try? image.data.write(to: url)
            imageURL = url
        }
        var object: PostObject?
        if let id = new.objectID {
            guard let found = try? await catalog.object(id: id) else {
                throw APIError(status: 400, code: "CATALOG_OBJECT_UNAVAILABLE", message: "Catalog object unavailable")
            }
            var average: Double?, count = 0
            if case .summary(let summary) = found.rating { average = summary.average; count = summary.count }
            object = PostObject(id: found.id, title: found.title, categoryID: found.categoryID, imageURL: found.imageURL,
                                ratingAverage: average, ratingCount: count)
        }
        let post = Post(id: "post-" + idempotencyKey, communityID: communityID,
                        author: PostAuthor(id: viewer, name: Self.users[viewer] ?? viewer),
                        text: text, imageURL: imageURL, object: object, createdAt: Date(), commentCount: 0)
        posts.insert(post, at: 0)
        return withName(post)
    }

    func post(id: String) async throws -> Post {
        guard let post = posts.first(where: { $0.id == id }) else {
            throw APIError(status: 404, code: "POST_NOT_FOUND", message: "Post not found")
        }
        return withName(post)
    }

    func deletePost(id: String) async throws {
        let viewer = try signedIn()
        let post = try await post(id: id)
        let owner = communities.first { $0.id == post.communityID }?.ownerID
        guard post.author.id == viewer || owner == viewer else {
            throw APIError(status: 403, code: "FORBIDDEN", message: "Only the post author or community owner can delete the post")
        }
        posts.removeAll { $0.id == id }
        comments.removeAll { $0.postID == id }
    }

    func feed(cursor: String?) async throws -> PostsPage {
        let visible = viewer.map { viewer in posts.filter { members[$0.communityID]?.contains(viewer) == true } } ?? posts
        let (items, next) = slice(visible.map(withName), cursor: cursor)
        return PostsPage(items: items, nextCursor: next)
    }

    // MARK: Comments

    func comments(postID: String, cursor: String?) async throws -> CommentsPage {
        _ = try await post(id: postID)
        let (items, next) = slice(comments.filter { $0.postID == postID }, cursor: cursor)
        return CommentsPage(items: items, nextCursor: next)
    }

    func addComment(postID: String, text: String) async throws -> PostComment {
        let viewer = try signedIn()
        _ = try await post(id: postID)
        let text = text.trimmed
        guard (1...CommunityLimits.comment).contains(text.count) else {
            throw APIError(status: 400, code: "VALIDATION_FAILED", message: "Request validation failed")
        }
        if let last = comments.first(where: { $0.author.id == viewer }), Date().timeIntervalSince(last.createdAt) < 10 {
            throw APIError(status: 429, code: "COMMENT_CREATION_LIMIT_EXCEEDED", message: "Too many comments")
        }
        let comment = PostComment(id: UUID().uuidString, postID: postID,
                                  author: PostAuthor(id: viewer, name: Self.users[viewer] ?? viewer), text: text, createdAt: Date())
        comments.insert(comment, at: 0)
        if let index = posts.firstIndex(where: { $0.id == postID }) { posts[index].commentCount += 1 }
        return comment
    }

    func deleteComment(id: String) async throws {
        let viewer = try signedIn()
        guard let comment = comments.first(where: { $0.id == id }) else {
            throw APIError(status: 404, code: "COMMENT_NOT_FOUND", message: "Comment not found")
        }
        let post = try await post(id: comment.postID)
        let owner = communities.first { $0.id == post.communityID }?.ownerID
        guard comment.author.id == viewer || owner == viewer else {
            throw APIError(status: 403, code: "FORBIDDEN", message: "Only the comment author or community owner can delete the comment")
        }
        comments.removeAll { $0.id == id }
        if let index = posts.firstIndex(where: { $0.id == comment.postID }) { posts[index].commentCount -= 1 }
    }
}
