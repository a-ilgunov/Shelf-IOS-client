import Foundation

struct ProfileContact: Identifiable, Hashable {
    let id: String
    let name: String
    var avatarURL: URL? = nil
}

/// Collection access level. Raw values are the Collection API values.
enum CollectionVisibility: String, CaseIterable, Codable {
    case `public`, friends, `private`

    var title: String {
        switch self {
        case .public: "Все"
        case .friends: "Только друзья"
        case .private: "Только я"
        }
    }

    var hint: String {
        switch self {
        case .public: "Все, включая гостей"
        case .friends: "Владелец и друзья"
        case .private: "Только владелец"
        }
    }

    var symbol: String {
        switch self {
        case .public: "globe"
        case .friends: "person.2"
        case .private: "lock"
        }
    }
}

/// A collection in someone's list. Visibility is sent only to the owner.
struct ProfileCollection: Identifiable, Hashable {
    let id: String
    let name: String
    let date: Date
    var visibility: CollectionVisibility?
    var itemCount: Int?
}

struct CollectionsPage {
    let items: [ProfileCollection]
    let total: Int?
    let nextCursor: String?
}

struct Community: Identifiable, Hashable {
    let id: String
    let name: String
    var memberCount: Int? = nil
}

struct CommunitiesPage {
    let items: [Community]
    let nextCursor: String?
}

struct ProfileSection<Item> {
    let total: Int
    let preview: [Item]
}

enum ProfileRelationship: Equatable { case none, friends, incoming, requested, blocked }

enum ProfileAction {
    case requestFriendship, acceptRequest, declineRequest, cancelRequest, removeFriend, block, unblock

    var failureMessage: String {
        switch self {
        case .requestFriendship: "Не удалось отправить заявку. Попробуйте позже"
        case .acceptRequest: "Не удалось принять заявку. Попробуйте позже"
        case .declineRequest: "Не удалось отклонить заявку. Попробуйте позже"
        case .cancelRequest: "Не удалось отменить заявку"
        case .removeFriend: "Не удалось удалить пользователя из друзей"
        case .block: "Не удалось заблокировать пользователя"
        case .unblock: "Не удалось разблокировать пользователя"
        }
    }
}

enum FriendshipError: Error { case noLongerCurrent, blocked }
enum ProfileError: LocalizedError, Equatable {
    case notFound, sectionHidden, unavailable
    var errorDescription: String? {
        switch self {
        case .notFound: "Профиль не найден"
        case .sectionHidden: "Раздел скрыт настройками приватности"
        case .unavailable: "Раздел пока недоступен"
        }
    }
}

enum FriendsList: Equatable {
    case friends(userID: String)
    case incoming, outgoing
}

struct FriendsPage {
    let contacts: [ProfileContact]
    let nextCursor: String?
    /// Known only for the owner's own lists; other lists are paged without a total.
    let total: Int?
    let incomingCount: Int?
}

struct UsersPage {
    let users: [ProfileContact]
    let nextCursor: String?
}

struct UserProfile: Identifiable {
    let id: String
    let name: String
    var avatarURL: URL? = nil
    let bio: String
    /// True when the profile is closed to the viewer: only the name and avatar are public.
    var isPrivate = false
    /// Nil when the section is hidden by privacy or its service has no endpoint yet.
    let friends: ProfileSection<ProfileContact>?
    let communities: ProfileSection<Community>?
    let collections: ProfileSection<ProfileCollection>?
    var relationship: ProfileRelationship
}

@MainActor
protocol ProfileService: AnyObject {
    func myProfile() async throws -> UserProfile
    func profile(id: String) async throws -> UserProfile
    func friendsPage(_ list: FriendsList, cursor: String?) async throws -> FriendsPage
    func perform(_ action: ProfileAction, for id: String) async throws -> UserProfile
    func searchUsers(_ query: String, cursor: String?) async throws -> UsersPage
    func communitiesPage(userID: String, cursor: String?) async throws -> CommunitiesPage
    func searchCommunities(_ query: String, cursor: String?) async throws -> CommunitiesPage
    func createCommunity(name: String) async throws
    /// How the signed-in viewer relates to a profile; used by collection access checks.
    func relation(to ownerID: String) async throws -> ViewerRelation
}

enum ViewerRelation: Equatable {
    case owner, friend, other, guest
    /// The owner's profile itself is closed to the viewer, so none of their collections are visible.
    case profileHidden
}
