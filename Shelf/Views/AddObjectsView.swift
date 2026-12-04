import SwiftUI

/// "Добавить объект" from a collection (#18052, compact search from #18681): the whole catalog when the
/// field is empty, up to 10 suggestions from two characters; several objects can be selected at once.
struct AddObjectsView: View {
    let collectionID: String
    let flow: ShelfFlow

    @State private var collection: ShelfCollection?
    @State private var existing: Set<String> = []
    @State private var categories: [CatalogCategory] = []
    @State private var query = ""
    @State private var items: [CatalogObject] = []
    @State private var next: PageToken?
    @State private var listFailed = false
    @State private var loadingMore = false
    @State private var loadFailed = false
    @State private var selected: [String] = []
    @State private var keys: [String: String] = [:]
    @State private var adding = false

    private var search: String { query.trimmed }
    private var compact: Bool { !search.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            PageColumn {
                ScreenHeader(backTitle: flow.previousTitle(before: .addObjects(collectionID: collectionID)), title: "Добавить объект") {
                    flow.back()
                }
                if loadFailed {
                    ErrorBox(text: "Не удалось загрузить коллекцию. Попробуйте позже") { Task { await loadCollection() } }
                } else if let collection {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("В коллекцию «\(collection.name)»").font(.subheadline.weight(.semibold))
                        if let owner = collection.ownerName {
                            Button { flow.openProfile(id: collection.ownerID) } label: {
                                Text("Владелец: " + owner).font(.caption).foregroundStyle(Palette.accent)
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("addObjects.owner")
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ShelfColor.soft, in: RoundedRectangle(cornerRadius: 14))
                    if compact { Text("Найти объект в каталоге").font(.headline) }
                    SearchField(text: $query, prompt: "Поиск объектов по названию", id: "addObjects.search")
                    results
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
                }
            }
            if collection != nil {
                Button(selected.count > 1 ? "Добавить в коллекцию (\(selected.count))" : "Добавить в коллекцию") {
                    Task { await addSelected() }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(selected.isEmpty || adding)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .frame(maxWidth: 580)
                .accessibilityIdentifier("addObjects.submit")
            }
        }
        .task { await loadCollection() }
        .task(id: search) { await loadObjects() }
    }

    @ViewBuilder private var results: some View {
        if search.count == 1 {
            EmptyView()
        } else if listFailed && items.isEmpty {
            ErrorBox(text: compact ? "Не удалось найти объекты. Попробуйте ещё раз" : "Не удалось загрузить каталог. Попробуйте позже") {
                Task { await loadObjects() }
            }
        } else if items.isEmpty && !listFailed {
            if compact { StateMessage(icon: "magnifyingglass", text: "Объекты не найдены") }
        } else if compact {
            VStack(spacing: 0) {
                ForEach(items) { object in
                    suggestion(object)
                    Rectangle().fill(ProfileColor.line).frame(height: 0.8)
                }
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(items) { object in
                    let inCollection = existing.contains(object.id)
                    let isSelected = selected.contains(object.id)
                    Button { toggle(object.id) } label: {
                        ObjectCard(object: object, category: categoryName(object), highlighted: isSelected) {
                            RadioMark(selected: isSelected, disabled: inCollection)
                        }
                        .overlay(alignment: .bottomLeading) {
                            if inCollection, let name = collection?.name {
                                Text("Уже в «\(name)»").font(.caption2).foregroundStyle(ProfileColor.muted)
                                    .padding(.leading, 72).padding(.bottom, 8)
                            }
                        }
                    }
                    .buttonStyle(.plain).disabled(inCollection)
                    .accessibilityIdentifier("addObjects.object." + object.id)
                }
            }
            if listFailed {
                ErrorBox(text: "Не удалось загрузить объекты") { Task { await loadMore() } }
            } else if next != nil {
                ShowMoreButton(loading: loadingMore) { Task { await loadMore() } }
            }
        }
    }

    private func suggestion(_ object: CatalogObject) -> some View {
        let inCollection = existing.contains(object.id)
        let isSelected = selected.contains(object.id)
        return Button { toggle(object.id) } label: {
            HStack(spacing: 14) {
                ObjectCover(url: object.imageURL, title: object.title, width: 40, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(object.title).font(.subheadline.weight(.medium))
                    Text(inCollection ? "Уже в коллекции" : categoryName(object) ?? "")
                        .font(.caption).foregroundStyle(ProfileColor.muted)
                }
                Spacer()
                RadioMark(selected: isSelected, disabled: inCollection)
            }
            .padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(inCollection)
        .accessibilityIdentifier("addObjects.suggestion." + object.id)
    }

    private func categoryName(_ object: CatalogObject) -> String? { categories.first { $0.id == object.categoryID }?.name }

    private func toggle(_ id: String) {
        if let index = selected.firstIndex(of: id) { selected.remove(at: index) } else { selected.append(id) }
    }

    private func loadCollection() async {
        loadFailed = false
        do {
            var cursor: String?
            var ids: Set<String> = []
            var first: ShelfCollection?
            repeat {
                let page = try await flow.app.collections.collection(id: collectionID, query: nil, cursor: cursor)
                first = first ?? page.collection
                ids.formUnion(page.items.map(\.objectID))
                cursor = page.nextCursor
            } while cursor != nil && ids.count < 1000
            collection = first
            existing = ids
            categories = (try? await flow.app.catalog.categories()) ?? []
        } catch {
            loadFailed = true
        }
    }

    private func loadObjects() async {
        guard search.count != 1 else { items = []; return }
        if compact { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled else { return }
        listFailed = false
        do {
            let page = try await flow.app.catalog.objects(query: compact ? search : nil, categoryID: nil, from: nil,
                                                          limit: compact ? 10 : 20)
            try Task.checkCancellation()
            items = page.items
            next = compact ? nil : page.next
        } catch {
            if !Task.isCancelled { items = []; listFailed = true }
        }
    }

    private func loadMore() async {
        guard let token = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await flow.app.catalog.objects(query: nil, categoryID: nil, from: token, limit: 20)
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            next = page.next
            listFailed = false
        } catch {
            listFailed = true
        }
    }

    private func addSelected() async {
        guard !adding else { return }
        adding = true
        defer { adding = false }
        let app = flow.app
        var failures: [String] = []
        var added = 0
        for objectID in selected {
            let key = keys[objectID] ?? UUID().uuidString
            keys[objectID] = key
            do {
                _ = try await app.collections.addItem(collectionID: collectionID, objectID: objectID, idempotencyKey: key)
                added += 1
                existing.insert(objectID)
            } catch let error as APIError where error.code == "ALREADY_ADDED" {
                existing.insert(objectID)
                failures.append(CollectionMessages.add(error))
            } catch {
                failures.append(CollectionMessages.add(error))
            }
        }
        selected.removeAll { existing.contains($0) }
        if added > 0 { app.dataChanged() }
        if let failure = failures.first {
            app.notify(failure, error: true)
        } else {
            app.notify(added > 1 ? "Объекты добавлены в коллекцию" : "Объект добавлен в коллекцию")
            flow.back()
        }
    }
}
