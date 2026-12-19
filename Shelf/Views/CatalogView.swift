import SwiftUI

/// Catalog (#18677, #18681): sections, search by title from two characters, pages of 20.
struct CatalogView: View {
    let flow: ShelfFlow
    let backTitle: String?

    private enum Phase: Equatable { case loading, loaded, failed, failedMore }

    @State private var query = ""
    @State private var categories: [CatalogCategory] = []
    @State private var categoryID: String?
    @State private var items: [CatalogObject] = []
    @State private var next: PageToken?
    @State private var phase = Phase.loading
    @State private var loadingMore = false
    @State private var reload = 0

    private var trimmedQuery: String { query.trimmed }
    private var searching: Bool { !trimmedQuery.isEmpty }
    private var request: String { "\(trimmedQuery)|\(categoryID ?? "")|\(reload)" }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: backTitle, title: "Каталог") { flow.back() }
            SearchField(text: $query, prompt: "Поиск объектов по названию", id: "catalog.search")
            if !categories.isEmpty { chips }
            submissionLinks
            content
        }
        .task(id: request) { await loadFirstPage() }
    }

    /// "Предложить объект +" and "Мои заявки ›" from "Каталог — все разделы (через ленту)".
    private var submissionLinks: some View {
        VStack(spacing: 0) {
            ForEach([("Предложить объект", "plus", ShelfPage.suggestObject, "catalog.suggest"),
                     ("Мои заявки", "chevron.right", ShelfPage.mySubmissions, "catalog.mySubmissions")], id: \.0) { title, icon, page, id in
                Button {
                    if flow.app.isSignedIn { flow.show(page) } else { flow.requireLogin() }
                } label: {
                    HStack {
                        Text(title).font(.subheadline)
                        Spacer()
                        Image(systemName: icon).font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(Palette.accent).frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier(id)
            }
        }
    }

    private var chips: some View {
        FlowLayout(spacing: 8) {
            chip("Все разделы", id: nil)
            ForEach(categories) { chip($0.name, id: $0.id) }
        }
    }

    private func chip(_ title: String, id: String?) -> some View {
        let selected = categoryID == id
        return Button {
            categoryID = id
        } label: {
            Text(title).font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Palette.accent : ProfileColor.muted)
                .padding(.horizontal, 10).frame(minHeight: 34)
                .background(selected ? ProfileColor.peach : ShelfColor.card, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? .clear : ProfileColor.line) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("catalog.category." + (id ?? "all"))
    }

    @ViewBuilder private var content: some View {
        if trimmedQuery.count == 1 {
            StateMessage(icon: "magnifyingglass", text: "Введите не менее 2 символов для поиска", bold: true)
        } else if phase == .loading && items.isEmpty {
            ProgressView("Загрузка").frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if phase == .failed {
            ErrorBox(text: searching ? "Не удалось выполнить поиск. Попробуйте позже"
                     : categoryID == nil ? "Не удалось загрузить каталог. Попробуйте позже"
                     : "Не удалось загрузить объекты. Попробуйте позже") { reload += 1 }
        } else if items.isEmpty {
            StateMessage(icon: searching ? "magnifyingglass" : "books.vertical",
                         text: searching ? "Объекты не найдены"
                         : categoryID == nil ? "В каталоге пока нет объектов" : "В этом разделе пока нет объектов")
        } else {
            LazyVStack(spacing: 12) {
                ForEach(items) { object in
                    Button { flow.show(.object(id: object.id)) } label: {
                        ObjectCard(object: object, category: categoryName(object.categoryID))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("catalog.object." + object.id)
                }
            }
            if phase == .failedMore {
                ErrorBox(text: "Не удалось загрузить объекты") { Task { await loadMore() } }
            } else if next != nil {
                ShowMoreButton(loading: loadingMore) { Task { await loadMore() } }
            }
        }
    }

    private func categoryName(_ id: String) -> String? { categories.first { $0.id == id }?.name }

    private func loadFirstPage() async {
        guard trimmedQuery.count != 1 else { return }
        // Typing is debounced; a newer request cancels this task, so stale answers never replace newer ones.
        if searching { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled else { return }
        phase = .loading
        items = []
        next = nil
        do {
            if categories.isEmpty { categories = try await flow.app.catalog.categories() }
            if let categoryID, !categories.contains(where: { $0.id == categoryID }) { self.categoryID = nil; return }
            let page = try await flow.app.catalog.objects(query: searching ? trimmedQuery : nil,
                                                          categoryID: searching ? nil : categoryID, from: nil, limit: 20)
            try Task.checkCancellation()
            items = page.items
            next = page.next
            phase = .loaded
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
    }

    private func loadMore() async {
        guard !loadingMore, let token = next else { return }
        loadingMore = true
        defer { loadingMore = false }
        let key = request
        do {
            let page = try await flow.app.catalog.objects(query: searching ? trimmedQuery : nil,
                                                          categoryID: searching ? nil : categoryID, from: token, limit: 20)
            guard key == request else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            next = page.next
            phase = .loaded
        } catch {
            if key == request { phase = .failedMore }
        }
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                let y = rows[rows.count - 1].y + rows[rows.count - 1].height + spacing
                rows.append(Row(y: y))
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
