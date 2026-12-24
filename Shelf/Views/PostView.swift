import SwiftUI

/// "#18379 · 31 · Страница публикации" with "#18381 · 36 · комментарии" (O11–O15).
struct PostView: View {
    let postID: String
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @State private var post: Post?
    @State private var ownerID: String?
    @State private var missing = false
    @State private var failed = false
    @State private var comments = Paged<PostComment>()
    @State private var draft = ""
    @State private var sending = false
    @State private var deletingPost = false
    @State private var deletingComment: PostComment?
    @FocusState private var composing: Bool

    init(postID: String, flow: ShelfFlow) {
        self.postID = postID
        self.flow = flow
        app = flow.app
    }

    private var viewer: String? { app.userID }

    var body: some View {
        PageColumn {
            BackLink(title: flow.previousTitle(before: .post(id: postID)) ?? "Назад", action: flow.back)
            if let post {
                PostCard(post: post, flow: flow, canDelete: viewer != nil && (post.author.id == viewer || ownerID == viewer),
                         fullText: true, onDelete: { deletingPost = true })
                Text("Комментарии \(post.commentCount)").font(.title3.weight(.semibold)).padding(.top, 6)
                    .accessibilityIdentifier("post.commentCount")
                composer
                commentList(post)
            } else if missing {
                Text("Публикация не найдена").font(.title3.weight(.semibold)).frame(maxWidth: .infinity).padding(.top, 80)
                    .accessibilityIdentifier("post.notFound")
            } else if failed {
                ErrorBox(text: "Не удалось загрузить публикацию. Попробуйте позже") { Task { await load() } }.padding(.top, 60)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .task(id: app.userID ?? "-") { await load() }
        // Pull down to see new comments of other people.
        .refreshes { await load() }
        .confirmDialog($deletingPost, title: "Удалить публикацию?", message: "Публикацию после удаления не вернуть",
                       confirm: "Удалить") { Task { await deletePost() } }
        .confirmDialog(Binding(get: { deletingComment != nil }, set: { if !$0 { deletingComment = nil } }),
                       title: "Удалить комментарий?", confirm: "Удалить") {
            if let comment = deletingComment { Task { await delete(comment) } }
        }
    }

    @ViewBuilder private var composer: some View {
        if app.isSignedIn {
            let text = draft.trimmed
            let tooLong = draft.count > CommunityLimits.comment
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    TextField("", text: $draft, prompt: Text("Написать комментарий").foregroundColor(ProfileColor.muted), axis: .vertical)
                        .lineLimit(1...6).focused($composing).font(.subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 20))
                        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(tooLong ? Palette.rust : ProfileColor.line) }
                        .accessibilityIdentifier("comment.field")
                    Button { Task { await send() } } label: {
                        Icon(name: text.isEmpty || tooLong ? "message_inactive_send_button" : "message_active_send_button", size: 38)
                    }
                    .buttonStyle(.plain).disabled(text.isEmpty || tooLong || sending)
                    .accessibilityLabel("Отправить комментарий").accessibilityIdentifier("comment.send")
                }
                HStack {
                    Text("\(draft.count) / \(CommunityLimits.comment)").font(.caption2)
                        .foregroundStyle(tooLong ? Palette.rust : ProfileColor.muted)
                    if tooLong { Text("Комментарий не должен превышать 2000 символов").font(.caption2).foregroundStyle(Palette.rust) }
                }
            }
        } else {
            VStack(spacing: 10) {
                Text("Войдите, чтобы оставить комментарий").font(.footnote).foregroundStyle(ProfileColor.muted)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 12)
                    .background(ShelfColor.selected, in: RoundedRectangle(cornerRadius: 12))
                Button("Войти") { flow.requireLogin() }.buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("comment.login")
            }
        }
    }

    @ViewBuilder private func commentList(_ post: Post) -> some View {
        LazyVStack(spacing: 10) {
            ForEach(comments.items) { comment in
                CommentRow(comment: comment, isPostAuthor: comment.author.id == post.author.id,
                           canDelete: viewer != nil && (comment.author.id == viewer || ownerID == viewer), flow: flow) {
                    deletingComment = comment
                }
            }
            if comments.failed {
                ErrorBox(text: "Не удалось загрузить комментарии. Попробуйте позже") { Task { await loadComments(reset: !comments.loaded) } }
            } else if comments.cursor != nil {
                Button("Показать ещё комментарии") { Task { await loadComments(reset: false) } }
                    .buttonStyle(SoftButtonStyle(height: 46)).disabled(comments.loading).accessibilityIdentifier("comments.more")
            } else if !comments.loaded {
                ProgressView().padding(.top, 12)
            } else if comments.items.isEmpty {
                Text("Комментариев пока нет").font(.subheadline).foregroundStyle(ProfileColor.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 20).accessibilityIdentifier("comments.empty")
            }
        }
    }

    private func load() async {
        do {
            let loaded = try await app.communities.post(id: postID)
            post = loaded
            failed = false
            ownerID = try? await app.communities.community(id: loaded.communityID).ownerID
            await loadComments(reset: true)
        } catch let error as APIError where error.status == 404 {
            // Also when the page was already open: the post is gone.
            post = nil
            missing = true
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func loadComments(reset: Bool) async {
        comments.loading = true
        defer { comments.loading = false }
        do {
            let page = try await app.communities.comments(postID: postID, cursor: reset ? nil : comments.cursor)
            comments.apply(page.items, next: page.nextCursor, reset: reset)
        } catch {
            if !Task.isCancelled { comments.failed = true }
        }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            let comment = try await app.communities.addComment(postID: postID, text: draft.trimmed)
            comments.items.insert(comment, at: 0)
            post?.commentCount += 1
            draft = ""
            composing = false
            app.dataChanged()
        } catch {
            app.notify(CommunityMessages.text(for: error, fallback: "Не удалось отправить комментарий. Попробуйте позже"), error: true)
        }
    }

    private func delete(_ comment: PostComment) async {
        do {
            try await app.communities.deleteComment(id: comment.id)
            comments.items.removeAll { $0.id == comment.id }
            post?.commentCount -= 1
            app.notify("Комментарий удалён")
            app.dataChanged()
        } catch {
            app.notify(CommunityMessages.text(for: error, fallback: "Не удалось удалить комментарий. Попробуйте позже"), error: true)
            // Someone else has deleted it already: show the current list and counter.
            if (error as? APIError)?.status == 404 { await load() }
        }
    }

    private func deletePost() async {
        do {
            try await app.communities.deletePost(id: postID)
            app.notify("Публикация удалена")
            app.dataChanged()
            flow.back()
        } catch {
            app.notify(CommunityMessages.text(for: error, fallback: "Не удалось удалить публикацию. Попробуйте позже"), error: true)
        }
    }
}

struct CommentRow: View {
    let comment: PostComment
    let isPostAuthor: Bool
    let canDelete: Bool
    let flow: ShelfFlow
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Button { flow.openProfile(id: comment.author.id) } label: {
                    HStack(spacing: 8) {
                        InitialsAvatar(name: comment.author.name, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(comment.author.name).font(.footnote.weight(.semibold))
                                if isPostAuthor { Text("Автор").font(.footnote.weight(.semibold)).foregroundStyle(ProfileColor.muted) }
                            }
                            Text(Format.postDate.string(from: comment.createdAt)).font(.caption2).foregroundStyle(ProfileColor.muted)
                        }
                    }
                }
                .buttonStyle(.plain).accessibilityIdentifier("comment.author")
                Spacer(minLength: 0)
                if canDelete {
                    Menu {
                        Button(role: .destructive, action: delete) { Label("Удалить комментарий", systemImage: "trash") }
                    } label: {
                        Icon(name: "feed_post_menu", size: 18).frame(width: 36, height: 30)
                    }
                    .accessibilityLabel("Действия с комментарием").accessibilityIdentifier("comment.menu")
                }
            }
            Text(Format.linked(comment.text)).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
    }
}
