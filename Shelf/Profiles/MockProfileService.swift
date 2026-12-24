import Foundation

/// In-memory users for UI tests and offline runs (`-ShelfMocks YES`).
@MainActor
final class MockProfileService: ProfileService {
    static let ownerID = "anna"
    private let owner = ProfileContact(id: ownerID, name: "Anna")
    private let session: SessionStore
    private static let initialFriends: [ProfileContact] = {
        let first = [
            ProfileContact(id: "masha", name: "Маша"), ProfileContact(id: "ilya", name: "Илья"),
            ProfileContact(id: "sonya", name: "Соня"), ProfileContact(id: "dima", name: "Дима"),
            ProfileContact(id: "alisa", name: "Алиса")
        ]
        let names = """
            Александр Алексей Алина Анастасия Андрей Анна Антон Арина Богдан Вадим Валерий Василий Вера Виктор Виктория Владимир Галина Георгий
            Глеб Григорий Даниил Дарья Денис Диана Дмитрий Ева Евгений Евгения Егор Екатерина Елена Елизавета Захар Злата Зоя Иван Игорь Инна
            Ирина Карина Кирилл Кристина Ксения Лариса Лев Леонид Лидия Лилия Любовь Людмила Майя Макар Максим Маргарита Марина Мария Марк
            Марта Матвей Милана Михаил Надежда Наталья Нина Оксана Олег Ольга Павел Пётр Полина Прохор Раиса Регина Роман Ростислав Руслан
            Руслана Савелий Светлана Семён Сергей София Станислав Степан Таисия Тамара Татьяна Тимофей Тимур Ульяна Фёдор Филипп Эдуард Элина
            Эмилия Юлия Юрий Яна Ярослав Ярослава Агата Агния Адам Аделина Алёна Альбина Амелия Ангелина Анфиса Аркадий Арсений Афанасий
            Борис Валентин Валентина Варвара Вероника Владислав Геннадий Герман Давид Демид Елисей Ефим Зинаида Изабелла Инесса Иосиф Леся
            """
        let more = names.split(whereSeparator: { $0.isWhitespace }).map { name in
            ProfileContact(id: "friend-" + name, name: String(name))
        }
        return Array((first + more).prefix(128))
    }()
    private let incoming = [ProfileContact(id: "lena", name: "Лена"), .init(id: "kolya", name: "Коля"),
                            .init(id: "sasha", name: "Саша")]
    private let outgoing = [ProfileContact(id: "miroslava", name: "Мирослава"), .init(id: "artem", name: "Артём"),
                            .init(id: "valeria", name: "Валерия"), .init(id: "nikita", name: "Никита")]
    private let strangers = [ProfileContact(id: "maksim", name: "Maksim"), .init(id: "user04", name: "user04"),
                             .init(id: "user06", name: "user06")]
    private var contacts: [ProfileContact] { Self.initialFriends + incoming + outgoing + strangers }
    private var relationships: [String: ProfileRelationship] = [:]
    /// Friends blocked by the owner: the friendship stays, as in User Service.
    private var blockedFriends: Set<String> = []

    init(session: SessionStore) { self.session = session }

    private func friends(of id: String) -> [ProfileContact] {
        if id == owner.id { return contacts.filter { relationship(for: $0.id) == .friends || blockedFriends.contains($0.id) } }
        var list: [ProfileContact] = []
        if Self.initialFriends.contains(where: { $0.id == id }) {
            list = Self.initialFriends.filter { $0.id != id }
        }
        if relationship(for: id) == .friends { list.insert(owner, at: 0) }
        return list
    }

    func friendsPage(_ list: FriendsList, cursor: String?) async throws -> FriendsPage {
        let members: [ProfileContact]
        let showRequests: Bool
        switch list {
        case .friends(let id):
            showRequests = id == owner.id
            let list = friends(of: id)
            members = showRequests ? list : list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .incoming:
            showRequests = true
            members = contacts.filter { relationship(for: $0.id) == .incoming }
        case .outgoing:
            showRequests = true
            members = contacts.filter { relationship(for: $0.id) == .requested }
        case .blocked:
            showRequests = false
            members = contacts.filter { relationship(for: $0.id) == .blocked }
        }
        let (page, next) = Self.slice(members, cursor: cursor, limit: showRequests ? 9 : 20)
        return FriendsPage(contacts: page, nextCursor: next, total: showRequests ? members.count : nil,
                           incomingCount: showRequests ? contacts.filter { relationship(for: $0.id) == .incoming }.count : nil)
    }

    func searchUsers(_ query: String, cursor: String?) async throws -> UsersPage {
        let found = Self.ranked([owner] + contacts, query: query, name: \.name)
        let (users, next) = Self.slice(found, cursor: cursor)
        return UsersPage(users: users, nextCursor: next)
    }

    func myProfile() async throws -> UserProfile {
        let visibleFriends = friends(of: owner.id)
        return UserProfile(id: owner.id, name: owner.name, bio: "Не всё интересное можно рассказать словами.",
            friends: .init(total: visibleFriends.count, preview: Array(visibleFriends.prefix(5))),
            communities: nil, collections: nil, relationship: .none)
    }

    func profile(id: String) async throws -> UserProfile {
        if id == owner.id { return try await myProfile() }
        guard let contact = contacts.first(where: { $0.id == id }) else { throw ProfileError.notFound }
        let members = friends(of: id)
        return UserProfile(id: id, name: contact.name, bio: "Не всё интересное можно рассказать словами.",
            friends: .init(total: members.count, preview: Array(members.prefix(5))),
            communities: nil, collections: nil, relationship: relationship(for: id))
    }

    func perform(_ action: ProfileAction, for id: String) async throws -> UserProfile {
        var profile = try await profile(id: id)
        switch (action, profile.relationship) {
        case (.block, _):
            if profile.relationship == .friends { blockedFriends.insert(id) }
            profile.relationship = .blocked
        case (.unblock, .blocked) where blockedFriends.contains(id):
            blockedFriends.remove(id)
            profile.relationship = .friends
        case (.removeFriend, .blocked) where blockedFriends.contains(id):
            blockedFriends.remove(id)
        case (.acceptRequest, .incoming): profile.relationship = .friends
        case (.unblock, .blocked), (.cancelRequest, .requested), (.declineRequest, .incoming), (.removeFriend, .friends):
            profile.relationship = .none
        case (.requestFriendship, .none): profile.relationship = .requested
        default: throw FriendshipError.noLongerCurrent
        }
        relationships[id] = profile.relationship
        return try await self.profile(id: id)
    }

    func relation(to ownerID: String) async throws -> ViewerRelation {
        guard let viewer = session.userID else { return .guest }
        if ownerID == viewer { return .owner }
        if ownerID == "dima" { return .profileHidden }
        return relationship(for: ownerID) == .friends ? .friend : .other
    }


    private func relationship(for id: String) -> ProfileRelationship {
        if let changed = relationships[id] { return changed }
        if incoming.contains(where: { $0.id == id }) { return .incoming }
        if outgoing.contains(where: { $0.id == id }) { return .requested }
        if strangers.contains(where: { $0.id == id }) { return .none }
        return .friends
    }

    // Offset cursors keep the mock close to the server's cursor paging.
    static func slice<T>(_ items: [T], cursor: String?, limit: Int = 20) -> ([T], String?) {
        let start = cursor.flatMap(Int.init) ?? 0
        let page = Array(items.dropFirst(start).prefix(limit))
        let end = start + page.count
        return (page, end < items.count ? String(end) : nil)
    }

    /// Exact match, then prefix, then substring; alphabetical inside each group.
    static func ranked<T>(_ items: [T], query: String, name: KeyPath<T, String>) -> [T] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return items }
        func rank(_ item: T) -> Int? {
            let value = item[keyPath: name].lowercased()
            if value == needle { return 0 }
            if value.hasPrefix(needle) { return 1 }
            return value.contains(needle) ? 2 : nil
        }
        var scored: [(item: T, rank: Int)] = []
        for item in items {
            if let value = rank(item) { scored.append((item, value)) }
        }
        scored.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            let left = lhs.item[keyPath: name], right = rhs.item[keyPath: name]
            return left.localizedCaseInsensitiveCompare(right) == .orderedAscending
        }
        return scored.map(\.item)
    }
}
