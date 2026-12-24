import SwiftUI

/// Posts with endless loading, "Загружаем публикации…" and "Больше публикаций нет"; shared by the feed and
/// the community page. The author can delete a post, and so can the community owner (`ownerID`).
struct PostList: View {
    let posts: Paged<Post>
    let flow: ShelfFlow
    var ownerID: String?
    var showsCommunity = true
    let loadMore: () -> Void
    let delete: (Post) -> Void

    var body: some View {
        LazyVStack(spacing: 14) {
            ForEach(posts.items) { post in
                let viewer = flow.app.userID
                PostCard(post: post, flow: flow, canDelete: viewer != nil && (post.author.id == viewer || ownerID == viewer),
                         showsCommunity: showsCommunity, onDelete: { delete(post) })
                    .onAppear { if post.id == posts.items.last?.id { loadMore() } }
            }
            if posts.loading && posts.loaded {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Загружаем публикации…").font(.footnote).foregroundStyle(ProfileColor.muted)
                }.padding(.vertical, 16)
            } else if posts.failed && posts.loaded {
                ErrorBox(text: "Не удалось загрузить публикации. Попробуйте позже", retry: loadMore)
            } else if posts.loaded && posts.cursor == nil && !posts.items.isEmpty {
                VStack(spacing: 8) {
                    Icon(name: "feed_no_more_posts", size: 36)
                    Text("Больше публикаций нет").font(.subheadline).foregroundStyle(ProfileColor.muted)
                }.padding(.vertical, 16).accessibilityIdentifier("feed.end")
            }
        }
    }
}

/// Root of the «Лента» tab (O16): new posts of the user's communities, or open communities for a guest.
struct FeedView: View {
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @State private var feed = Paged<Post>()
    @State private var deleting: Post?

    init(flow: ShelfFlow) {
        self.flow = flow
        app = flow.app
    }

    var body: some View {
        PageColumn {
            header
            if !app.isSignedIn {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Войдите, чтобы видеть публикации своих сообществ").font(.title3)
                    HStack(spacing: 22) {
                        Button("Войти") { flow.show(.login) }.accessibilityIdentifier("feed.login")
                        Button("Зарегистрироваться") { flow.show(.register) }
                    }
                    .font(.subheadline.weight(.semibold)).underline().foregroundStyle(Palette.accent).buttonStyle(.plain)
                }
                Text("Публикации открытых сообществ").font(.footnote).foregroundStyle(ProfileColor.muted).padding(.top, 4)
            }
            content
        }
        .task(id: "\(app.dataVersion)|\(app.userID ?? "-")") { await load(reset: true) }
        .refreshes { await load(reset: true) }
        .confirmDialog(Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                       title: "Удалить публикацию?", message: "Публикацию после удаления не вернуть", confirm: "Удалить") {
            if let post = deleting { Task { await delete(post) } }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Icon(name: "feed_shelf", size: 34)
            Text("Лента").font(.system(size: 27, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { flow.show(.catalog) } label: { Icon(name: "feed_catalog_menu", size: 22).frame(width: 40, height: 40) }
                .accessibilityLabel("Каталог").accessibilityIdentifier("feed.catalog")
            Button { flow.show(.search) } label: { Icon(name: "feed_search", size: 22).frame(width: 40, height: 40) }
                .accessibilityLabel("Поиск")
        }
        .buttonStyle(.plain).padding(.top, 16)
    }

    @ViewBuilder private var content: some View {
        if !feed.loaded && feed.failed {
            StateMessage(icon: "icloud.slash", text: "Не удалось загрузить ленту. Попробуйте позже", bold: true,
                         action: ("Повторить", { Task { await load(reset: true) } }))
                .padding(.top, 60)
        } else if !feed.loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
        } else if feed.items.isEmpty {
            VStack(spacing: 14) {
                Icon(name: "feed_illustration_new_feed", size: 140)
                Text("Лента пуста.").font(.title3.weight(.semibold))
                Text("Подпишитесь на сообщества или добавьте объекты в коллекции, чтобы здесь появились публикации")
                    .font(.subheadline).foregroundStyle(ProfileColor.muted).multilineTextAlignment(.center)
                Button("Найти сообщества") { flow.show(.searchCommunities) }.buttonStyle(PrimaryButtonStyle()).frame(maxWidth: 200)
            }
            .frame(maxWidth: .infinity).padding(.top, 50).accessibilityIdentifier("feed.empty")
        } else {
            PostList(posts: feed, flow: flow, loadMore: { Task { await load(reset: false) } }) { deleting = $0 }
        }
    }

    private func load(reset: Bool) async {
        // "Повторить" after a failed refresh of a fully loaded list has no cursor and starts over.
        let reset = reset || (feed.failed && feed.cursor == nil)
        guard reset || (feed.cursor != nil && !feed.loading) else { return }
        // Only "show more" shows the loading row; a refresh keeps the list as it is until the new page comes.
        if !reset { feed.loading = true }
        defer { feed.loading = false }
        do {
            let page = try await app.communities.feed(cursor: reset ? nil : feed.cursor)
            feed.apply(page.items, next: page.nextCursor, reset: reset)
        } catch {
            if !Task.isCancelled { feed.failed = true }
        }
    }

    private func delete(_ post: Post) async {
        do {
            try await app.communities.deletePost(id: post.id)
            feed.items.removeAll { $0.id == post.id }
            app.notify("Публикация удалена")
            app.dataChanged()
        } catch {
            app.notify(CommunityMessages.text(for: error, fallback: "Не удалось удалить публикацию. Попробуйте позже"), error: true)
        }
    }
}
