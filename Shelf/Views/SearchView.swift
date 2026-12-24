import SwiftUI

/// "Поиск" tab (#18058): users or communities by name from two characters, and the way to the catalog.
struct SearchView: View {
    let flow: ShelfFlow

    private enum Category: String, CaseIterable { case users = "Пользователи", communities = "Сообщества" }
    private struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        var detail: String?
        var avatarURL: URL?
        var joined = false
    }

    @State private var category = Category.users
    @State private var query = ""
    @State private var rows: [Row] = []
    @State private var next: String?
    @State private var loaded = false
    @State private var failed = false
    @State private var moreFailed = false
    @State private var loadingMore = false
    @State private var reload = 0

    private var search: String { query.trimmed }

    init(flow: ShelfFlow, communities: Bool = false) {
        self.flow = flow
        _category = State(initialValue: communities ? .communities : .users)
    }

    var body: some View {
        PageColumn {
            ScreenHeader(title: "Поиск")
            HStack(spacing: 4) {
                ForEach(Category.allCases, id: \.self) { item in
                    Button { category = item } label: {
                        Text(item.rawValue).font(.subheadline.weight(category == item ? .semibold : .regular))
                            .foregroundStyle(category == item ? Palette.accent : ProfileColor.muted)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(category == item ? ShelfColor.card : .clear, in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(category == item ? .isSelected : [])
                    .accessibilityIdentifier("search.category." + (item == .users ? "users" : "communities"))
                }
            }
            .padding(4).background(ProfileColor.peach, in: RoundedRectangle(cornerRadius: 14))
            SearchField(text: $query, prompt: category == .users ? "Поиск пользователей по имени" : "Поиск сообществ по названию",
                        id: "search.query")
            Button { flow.show(.catalog) } label: {
                HStack {
                    Text("Перейти в каталог").font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Palette.accent).frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("search.catalog")
            results
        }
        .task(id: "\(category.rawValue)|\(search)|\(reload)") { await runSearch() }
    }

    @ViewBuilder private var results: some View {
        if search.isEmpty {
            StateMessage(icon: category == .users ? "person.crop.circle.badge.questionmark" : "person.3",
                         text: category == .users ? "Введите имя пользователя для поиска" : "Введите название сообщества для поиска")
        } else if search.count < 2 {
            StateMessage(icon: "magnifyingglass", text: "Введите не менее 2 символов для поиска")
        } else if failed {
            ErrorBox(text: "Не удалось выполнить поиск. Попробуйте позже") { reload += 1 }
        } else if !loaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if rows.isEmpty {
            StateMessage(icon: "magnifyingglass", text: category == .users ? "Пользователи не найдены" : "Сообщества не найдены")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    rowView(row)
                    Rectangle().fill(ProfileColor.line).frame(height: 0.8)
                }
            }
            if moreFailed {
                ErrorBox(text: category == .users ? "Не удалось загрузить пользователей" : "Не удалось загрузить сообщества") {
                    Task { await loadMore() }
                }
            } else if next != nil {
                ShowMoreButton(loading: loadingMore) { Task { await loadMore() } }
            }
        }
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        let content = HStack(spacing: 12) {
            Group {
                if let url = row.avatarURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { avatarPlaceholder }
                } else {
                    avatarPlaceholder
                }
            }
            .frame(width: 40, height: 40).clipShape(category == .users ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.subheadline)
                if let detail = row.detail { Text(detail).font(.caption).foregroundStyle(ProfileColor.muted) }
                if category == .communities {
                    if row.joined {
                        Text("Вы подписаны").font(.caption).foregroundStyle(ProfileColor.muted)
                    } else {
                        Button("Подписаться") { Task { await join(row) } }
                            .buttonStyle(CompactButtonStyle(fill: ShelfColor.soft, font: .caption.weight(.semibold), height: 30, radius: 8))
                            .padding(.top, 4).accessibilityIdentifier("search.join." + row.id)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 8).contentShape(Rectangle())
        if category == .users {
            Button { flow.openProfile(id: row.id) } label: { content }
                .buttonStyle(.plain).accessibilityIdentifier("search.user." + row.id)
        } else {
            Button { flow.show(.community(id: row.id)) } label: { content }
                .buttonStyle(.plain).accessibilityIdentifier("search.community." + row.id)
        }
    }

    private func join(_ row: Row) async {
        guard flow.app.isSignedIn else { flow.requireLogin(); return }
        do {
            try await flow.app.communities.join(id: row.id)
            if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index].joined = true }
            flow.app.notify("Вы подписались на сообщество")
            flow.app.dataChanged()
        } catch {
            flow.app.notify(CommunityMessages.text(for: error, fallback: "Не удалось подписаться. Попробуйте позже"), error: true)
        }
    }

    private var avatarPlaceholder: some View {
        Image(systemName: category == .users ? "person" : "person.3").font(.callout).foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(ProfileColor.peach)
    }

    private func runSearch() async {
        rows = []
        next = nil
        loaded = false
        failed = false
        moreFailed = false
        guard search.count >= 2 else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let (page, cursor) = try await fetch(cursor: nil)
            try Task.checkCancellation()
            rows = page
            next = cursor
            loaded = true
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func loadMore() async {
        guard let cursor = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let key = "\(category)|\(search)"
        do {
            let (page, nextCursor) = try await fetch(cursor: cursor)
            guard key == "\(category)|\(search)" else { return }
            let known = Set(rows.map(\.id))
            rows += page.filter { !known.contains($0.id) }
            next = nextCursor
            moreFailed = false
        } catch {
            moreFailed = true
        }
    }

    private func fetch(cursor: String?) async throws -> ([Row], String?) {
        switch category {
        case .users:
            let page = try await flow.profiles.searchUsers(search, cursor: cursor)
            return (page.users.map { Row(id: $0.id, name: $0.name, avatarURL: $0.avatarURL) }, page.nextCursor)
        case .communities:
            let page = try await flow.app.communities.search(search, cursor: cursor)
            return (page.items.map {
                Row(id: $0.id, name: $0.name, detail: $0.memberCount.map { Format.members($0) + " · Открытое" }, joined: $0.isMember)
            }, page.nextCursor)
        }
    }
}
