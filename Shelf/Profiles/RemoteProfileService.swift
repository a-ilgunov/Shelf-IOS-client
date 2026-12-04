import Foundation

/// Profiles, user search, friendship and blocking through User Service; community lists through Community Service.
@MainActor
final class RemoteProfileService: ProfileService {
    private let users: APIClient
    private let communities: APIClient
    private let session: SessionStore
    /// Pending request IDs by the other participant, filled whenever request lists are read.
    private var incomingRequests: [String: String] = [:]
    private var outgoingRequests: [String: String] = [:]

    init(users: APIClient, communities: APIClient, session: SessionStore) {
        self.users = users
        self.communities = communities
        self.session = session
    }

    // MARK: DTOs

    struct UserPreviewDTO: Decodable {
        let id: String
        let username: String
        let avatarUrl: String?
        var contact: ProfileContact { ProfileContact(id: id, name: username, avatarURL: avatarUrl.flatMap(URL.init(string:))) }
    }

    struct MeDTO: Decodable {
        let id: String
        let username: String
        let avatarUrl: String?
        let description: String?
        let friendsCount: Int
    }

    struct ProfileDTO: Decodable {
        let id: String
        let username: String
        let avatarUrl: String?
        let isPrivate: Bool
        let description: String?
        let friendsCount: Int?
    }

    struct ListDTO<Item: Decodable>: Decodable {
        let items: [Item]
        let nextCursor: String?
    }

    struct RequestDTO: Decodable {
        let id: String
        let user: UserPreviewDTO
    }

    struct CommunityPreviewDTO: Decodable {
        let id: String
        let name: String
        let memberCount: Int?
        var community: Community { Community(id: id, name: name, memberCount: memberCount) }
    }

    // MARK: Profiles

    func myProfile() async throws -> UserProfile {
        let me: MeDTO = try await users.send(APIRequest("GET", "users/me", auth: .required))
        let friends = try? await friendPreview(of: "me", total: me.friendsCount)
        return UserProfile(id: me.id, name: me.username, avatarURL: me.avatarUrl.flatMap(URL.init(string:)),
                           bio: me.description ?? "", friends: friends, communities: nil, collections: nil, relationship: .none)
    }

    func profile(id: String) async throws -> UserProfile {
        if id == session.userID { return try await myProfile() }
        let dto: ProfileDTO
        do {
            dto = try await users.send(APIRequest("GET", "users/\(id)"))
        } catch let error as APIError where error.status == 404 {
            throw ProfileError.notFound
        }
        let relationship = session.userID == nil ? ProfileRelationship.none : try await relationship(with: id)
        var friends: ProfileSection<ProfileContact>?
        if !dto.isPrivate, let total = dto.friendsCount {
            friends = try? await friendPreview(of: id, total: total)
        }
        return UserProfile(id: dto.id, name: dto.username, avatarURL: dto.avatarUrl.flatMap(URL.init(string:)),
                           bio: dto.description ?? "", isPrivate: dto.isPrivate, friends: friends,
                           communities: nil, collections: nil, relationship: relationship)
    }

    private func friendPreview(of id: String, total: Int) async throws -> ProfileSection<ProfileContact> {
        let path = id == "me" ? "users/me/friends" : "users/\(id)/friends"
        let page: ListDTO<UserPreviewDTO> = try await users.send(
            APIRequest("GET", path, query: [.init(name: "limit", value: "5")], auth: id == "me" ? .required : .optional))
        return ProfileSection(total: total, preview: page.items.map(\.contact))
    }

    func relation(to ownerID: String) async throws -> ViewerRelation {
        guard let viewer = session.userID else {
            let profile: ProfileDTO = try await users.send(APIRequest("GET", "users/\(ownerID)", auth: .none))
            return profile.isPrivate ? .profileHidden : .guest
        }
        if ownerID == viewer { return .owner }
        let profile: ProfileDTO = try await users.send(APIRequest("GET", "users/\(ownerID)"))
        if profile.isPrivate { return .profileHidden }
        // Friends-only access also needs the absence of a block in either direction; the viewer's own
        // block is the only direction the public API reveals.
        async let friend = contains(ownerID, in: "users/me/friends")
        async let blocked = contains(ownerID, in: "users/me/blocks")
        let isFriend = try await friend
        let isBlocked = try await blocked
        return isFriend && !isBlocked ? .friend : .other
    }

    // MARK: Friends and requests

    func friendsPage(_ list: FriendsList, cursor: String?) async throws -> FriendsPage {
        switch list {
        case .friends(let id):
            let own = id == session.userID
            let path = own ? "users/me/friends" : "users/\(id)/friends"
            var query = [URLQueryItem(name: "limit", value: "20")]
            if let cursor { query.append(.init(name: "cursor", value: cursor)) }
            let page: ListDTO<UserPreviewDTO>
            do {
                page = try await users.send(APIRequest("GET", path, query: query, auth: own ? .required : .optional))
            } catch let error as APIError where error.status == 403 {
                throw ProfileError.sectionHidden
            }
            var total: Int?
            var incoming: Int?
            if own, cursor == nil {
                async let me: MeDTO = users.send(APIRequest("GET", "users/me", auth: .required))
                async let requests = allRequests(.incoming)
                total = try await me.friendsCount
                incoming = try? await requests.count
            }
            return FriendsPage(contacts: page.items.map(\.contact), nextCursor: page.nextCursor,
                               total: total, incomingCount: incoming)
        case .incoming, .outgoing:
            // Pending requests are few; reading them whole gives exact counters for the tabs.
            let items = try await allRequests(list)
            let incomingCount = list == .incoming ? items.count : (try? await allRequests(.incoming))?.count
            return FriendsPage(contacts: items, nextCursor: nil, total: items.count, incomingCount: incomingCount)
        }
    }

    private func allRequests(_ list: FriendsList) async throws -> [ProfileContact] {
        let direction = list == .incoming ? "incoming" : "outgoing"
        var contacts: [ProfileContact] = []
        var ids: [String: String] = [:]
        var cursor: String?
        repeat {
            var query = [URLQueryItem(name: "direction", value: direction), .init(name: "limit", value: "20")]
            if let cursor { query.append(.init(name: "cursor", value: cursor)) }
            let page: ListDTO<RequestDTO> = try await users.send(APIRequest("GET", "friend-requests", query: query, auth: .required))
            for request in page.items {
                contacts.append(request.user.contact)
                ids[request.user.id] = request.id
            }
            cursor = page.nextCursor
        } while cursor != nil && contacts.count < 400
        if list == .incoming { incomingRequests = ids } else { outgoingRequests = ids }
        return contacts
    }

    private func contains(_ userID: String, in path: String) async throws -> Bool {
        var cursor: String?
        var pages = 0
        repeat {
            var query = [URLQueryItem(name: "limit", value: "20")]
            if let cursor { query.append(.init(name: "cursor", value: cursor)) }
            let page: ListDTO<UserPreviewDTO> = try await users.send(APIRequest("GET", path, query: query, auth: .required))
            if page.items.contains(where: { $0.id == userID }) { return true }
            cursor = page.nextCursor
            pages += 1
        } while cursor != nil && pages < 50
        return false
    }

    /// User Service has no relationship field, so it is derived from the viewer's own lists.
    private func relationship(with id: String) async throws -> ProfileRelationship {
        async let blocked = contains(id, in: "users/me/blocks")
        async let friend = contains(id, in: "users/me/friends")
        async let incoming = allRequests(.incoming)
        async let outgoing = allRequests(.outgoing)
        if try await blocked { return .blocked }
        if try await friend { return .friends }
        if try await incoming.contains(where: { $0.id == id }) { return .incoming }
        if try await outgoing.contains(where: { $0.id == id }) { return .requested }
        return .none
    }

    func perform(_ action: ProfileAction, for id: String) async throws -> UserProfile {
        do {
            switch action {
            case .requestFriendship:
                try await users.send(APIRequest("POST", "users/\(id)/friend-requests", auth: .required).idempotent())
            case .acceptRequest:
                let request = try await requestID(with: id, list: .incoming)
                try await users.send(APIRequest("POST", "friend-requests/\(request)/accept", auth: .required))
            case .declineRequest, .cancelRequest:
                let request = try await requestID(with: id, list: action == .declineRequest ? .incoming : .outgoing)
                try await users.send(APIRequest("DELETE", "friend-requests/\(request)", auth: .required))
            case .removeFriend:
                try await users.send(APIRequest("DELETE", "users/me/friends/\(id)", auth: .required))
            case .block:
                try await users.send(APIRequest("PUT", "users/me/blocks/\(id)", auth: .required))
            case .unblock:
                try await users.send(APIRequest("DELETE", "users/me/blocks/\(id)", auth: .required))
            }
        } catch let error as APIError {
            switch error.code {
            case "FRIEND_REQUEST_NOT_PENDING", "FRIEND_REQUEST_NOT_FOUND", "REQUEST_ALREADY_EXISTS",
                 "INCOMING_REQUEST_EXISTS", "ALREADY_FRIENDS":
                throw FriendshipError.noLongerCurrent
            case "INTERACTION_BLOCKED":
                throw FriendshipError.blocked
            default:
                throw error
            }
        }
        return try await profile(id: id)
    }

    private func requestID(with userID: String, list: FriendsList) async throws -> String {
        let cached = list == .incoming ? incomingRequests[userID] : outgoingRequests[userID]
        if let cached { return cached }
        _ = try await allRequests(list)
        let fresh = list == .incoming ? incomingRequests[userID] : outgoingRequests[userID]
        guard let fresh else { throw FriendshipError.noLongerCurrent }
        return fresh
    }

    // MARK: Search

    func searchUsers(_ query: String, cursor: String?) async throws -> UsersPage {
        var items = [URLQueryItem(name: "q", value: query), .init(name: "limit", value: "20")]
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        let page: ListDTO<UserPreviewDTO> = try await users.send(APIRequest("GET", "users", query: items, auth: .none))
        return UsersPage(users: page.items.map(\.contact), nextCursor: page.nextCursor)
    }

    // MARK: Communities

    /// `GET /users/{id}/communities` (O08) is in the contract but not in Community Service yet.
    func communitiesPage(userID: String, cursor: String?) async throws -> CommunitiesPage {
        throw ProfileError.unavailable
    }

    func searchCommunities(_ query: String, cursor: String?) async throws -> CommunitiesPage {
        var items = [URLQueryItem(name: "q", value: query), .init(name: "limit", value: "20")]
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        let page: ListDTO<CommunityPreviewDTO> = try await communities.send(APIRequest("GET", "communities", query: items))
        return CommunitiesPage(items: page.items.map(\.community), nextCursor: page.nextCursor)
    }

    func createCommunity(name: String) async throws {
        struct Body: Encodable { let name: String }
        try await communities.send(APIRequest("POST", "communities", auth: .required).json(Body(name: name)))
    }
}
