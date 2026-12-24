import SwiftUI

/// "Открытое сообщество — владелец / участник / гость" (O03, O06, O07, O09).
struct CommunityView: View {
    let communityID: String
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @State private var community: Community?
    @State private var error: Error?
    @State private var posts = Paged<Post>()
    @State private var showsLeave = false
    @State private var busy = false
    @State private var deleting: Post?

    init(communityID: String, flow: ShelfFlow) {
        self.communityID = communityID
        self.flow = flow
        app = flow.app
    }

    var body: some View {
        PageColumn {
            BackLink(title: flow.previousTitle(before: .community(id: communityID)) ?? "Назад", action: flow.back)
            if let community {
                header(community)
                actions(community)
                Text("Публикации").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.accent).padding(.top, 6)
                Rectangle().fill(ProfileColor.line).frame(height: 0.8).padding(.top, -10)
                if community.canPost {
                    Button {
                        flow.show(.createPost(communityID: community.id, communityName: community.name))
                    } label: {
                        Label("Создать публикацию", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("community.createPost")
                } else if community.isMember {
                    InfoBox(text: "В этом сообществе публикует только владелец")
                }
                postsSection(community)
            } else if let error {
                failure(error)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .task(id: "\(app.dataVersion)|\(app.userID ?? "-")") { await load() }
        // Pull down to see posts and member changes made by other people.
        .refreshes { await load() }
        .confirmDialog(Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                       title: "Удалить публикацию?", message: "Публикацию после удаления не вернуть", confirm: "Удалить") {
            if let post = deleting { Task { await delete(post) } }
        }
    }

    private func header(_ community: Community) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image("community_standard_banner").resizable().scaledToFill()
                .frame(maxWidth: .infinity).frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            HStack(spacing: 14) {
                CommunityAvatar(size: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(community.name).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("community.name")
                    Text("Открытое сообщество").font(.footnote).foregroundStyle(ProfileColor.muted)
                }
            }
            HStack {
                if let count = community.memberCount {
                    Text(Format.members(count)).font(.subheadline).foregroundStyle(Palette.accent)
                        .accessibilityIdentifier("community.members")
                }
                Spacer()
                if community.isOwner { Text("Вы — владелец").font(.footnote).foregroundStyle(ProfileColor.muted) }
            }
        }
    }

    @ViewBuilder private func actions(_ community: Community) -> some View {
        if community.isOwner {
            Button { flow.show(.manageCommunity(id: community.id)) } label: {
                HStack(spacing: 8) { Icon(name: "community_management", size: 18); Text("Управление сообществом") }
            }
            .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("community.manage")
        } else if community.isMember {
            VStack(spacing: 8) {
                Button { withAnimation { showsLeave.toggle() } } label: {
                    HStack(spacing: 8) {
                        Icon(name: "check", size: 14); Text("Вы подписаны")
                        Icon(name: "down_arrow", size: 12).rotationEffect(.degrees(showsLeave ? 180 : 0))
                    }
                }
                .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("community.subscribed")
                if showsLeave {
                    Button { Task { await setMember(false) } } label: {
                        HStack(spacing: 10) { Icon(name: "settings_log_out_in_profile", size: 18); Text("Отписаться") }
                            .font(.subheadline).foregroundStyle(Palette.accent)
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).padding(.horizontal, 16)
                            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 13))
                            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(ProfileColor.line) }
                    }
                    .buttonStyle(.plain).disabled(busy).accessibilityIdentifier("community.leave")
                }
            }
        } else {
            Button("Подписаться") {
                guard app.isSignedIn else { flow.requireLogin(); return }
                Task { await setMember(true) }
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(busy).accessibilityIdentifier("community.join")
        }
    }

    @ViewBuilder private func postsSection(_ community: Community) -> some View {
        if !posts.loaded && posts.failed {
            ErrorBox(text: "Не удалось загрузить публикации. Попробуйте позже") { Task { await loadPosts(reset: true) } }
        } else if !posts.loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
        } else if posts.items.isEmpty {
            VStack(spacing: 14) {
                Icon(name: "community_no_publications", size: 64)
                Text("В сообществе пока нет публикаций").font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity).padding(.top, 30).accessibilityIdentifier("community.noPosts")
        } else {
            PostList(posts: posts, flow: flow, ownerID: community.ownerID, showsCommunity: true,
                     loadMore: { Task { await loadPosts(reset: false) } }) { deleting = $0 }
        }
    }

    @ViewBuilder private func failure(_ error: Error) -> some View {
        if (error as? APIError)?.status == 404 {
            VStack(spacing: 18) {
                Icon(name: "community_not_found_and_standard_avatar", size: 64)
                Text("Сообщество не найдено").font(.headline)
                Button("Вернуться назад", action: flow.back).buttonStyle(SoftButtonStyle())
            }
            .frame(maxWidth: .infinity).padding(.top, 100).accessibilityIdentifier("community.notFound")
        } else {
            VStack(spacing: 14) {
                Icon(name: "community_data_unavailable", size: 64)
                Text("Данные недоступны").font(.headline)
                ErrorBox(text: CommunityMessages.text(for: error, fallback: "Не удалось загрузить данные. Попробуйте позже")) {
                    Task { await load() }
                }
            }
            .frame(maxWidth: .infinity).padding(.top, 100)
        }
    }

    private func load() async {
        do {
            community = try await app.communities.community(id: communityID)
            error = nil
            await loadPosts(reset: true)
        } catch {
            if !Task.isCancelled { self.error = error; community = nil }
        }
    }

    private func loadPosts(reset: Bool) async {
        // "Повторить" after a failed refresh of a fully loaded list has no cursor and starts over.
        let reset = reset || (posts.failed && posts.cursor == nil)
        guard reset || (posts.cursor != nil && !posts.loading) else { return }
        // Only "show more" shows the loading row; a refresh keeps the list as it is until the new page comes.
        if !reset { posts.loading = true }
        defer { posts.loading = false }
        do {
            let page = try await app.communities.posts(communityID: communityID, cursor: reset ? nil : posts.cursor)
            posts.apply(page.items, next: page.nextCursor, reset: reset)
        } catch {
            if !Task.isCancelled { posts.failed = true }
        }
    }

    private func setMember(_ join: Bool) async {
        busy = true
        defer { busy = false }
        do {
            if join { try await app.communities.join(id: communityID) } else { try await app.communities.leave(id: communityID) }
            showsLeave = false
            app.notify(join ? "Вы подписались на сообщество" : "Вы отписались от сообщества")
            app.dataChanged()
        } catch {
            app.notify(CommunityMessages.text(for: error, fallback: join ? "Не удалось подписаться. Попробуйте позже"
                                                                        : "Не удалось отписаться. Попробуйте позже"), error: true)
        }
    }

    private func delete(_ post: Post) async {
        do {
            try await app.communities.deletePost(id: post.id)
            posts.items.removeAll { $0.id == post.id }
            app.notify("Публикация удалена")
            app.dataChanged()
        } catch {
            app.notify(CommunityMessages.text(for: error, fallback: "Не удалось удалить публикацию. Попробуйте позже"), error: true)
        }
    }
}
