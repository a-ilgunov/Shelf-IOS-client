import SwiftUI

/// "#18686 · 8 · Просмотр заблокированных пользователей" (U16), opened from the profile menu.
struct BlockedUsersView: View {
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @State private var users = Paged<ProfileContact>()
    @State private var unblocking: String?

    init(flow: ShelfFlow) {
        self.flow = flow
        app = flow.app
    }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: "Профиль", title: "Заблокированные") { flow.back() }
            if users.items.isEmpty && users.failed {
                ErrorBox(text: "Не удалось загрузить список заблокированных пользователей") { Task { await load(reset: true) } }
            } else if !users.loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            } else if users.items.isEmpty {
                StateMessage(icon: "nosign", text: "Вы никого не заблокировали")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(users.items) { user in
                        row(user)
                        Rectangle().fill(ProfileColor.line).frame(height: 0.8)
                    }
                }
                if users.failed {
                    ErrorBox(text: "Не удалось загрузить список заблокированных пользователей") {
                        Task { await load(reset: users.cursor == nil) }
                    }
                } else if users.cursor != nil {
                    ShowMoreButton(loading: users.loading) { Task { await load(reset: false) } }
                }
            }
        }
        // Reloads after a user is unblocked from their profile.
        .task(id: app.dataVersion) { await load(reset: true) }
        .refreshes { await load(reset: true) }
    }

    private func row(_ user: ProfileContact) -> some View {
        HStack(spacing: 12) {
            Button { flow.openProfile(id: user.id) } label: {
                HStack(spacing: 12) {
                    InitialsAvatar(name: user.name, size: 40)
                    Text(user.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("blocked.user." + user.id)
            Button("Разблокировать") { Task { await unblock(user) } }
                .buttonStyle(CompactButtonStyle(fill: ShelfColor.soft, font: .footnote.weight(.semibold), height: 34))
                .disabled(unblocking != nil).accessibilityIdentifier("blocked.unblock." + user.id)
        }
        .padding(.vertical, 10)
    }

    private func load(reset: Bool) async {
        guard reset || !users.loading else { return }
        users.loading = true
        defer { users.loading = false }
        do {
            let page = try await flow.profiles.friendsPage(.blocked, cursor: reset ? nil : users.cursor)
            users.apply(page.contacts, next: page.nextCursor, reset: reset)
        } catch {
            if !Task.isCancelled { users.failed = true }
        }
    }

    private func unblock(_ user: ProfileContact) async {
        unblocking = user.id
        defer { unblocking = nil }
        do {
            _ = try await flow.profiles.perform(.unblock, for: user.id)
            users.items.removeAll { $0.id == user.id }
            app.notify("Пользователь разблокирован")
            app.dataChanged()
        } catch {
            app.notify("Не удалось разблокировать пользователя. Попробуйте позже", error: true)
        }
    }
}
