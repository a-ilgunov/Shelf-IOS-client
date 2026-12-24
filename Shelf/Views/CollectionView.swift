import SwiftUI

/// Collection page (#18049): owner and visitor views, search inside the collection, owner actions.
struct CollectionView: View {
    let collectionID: String
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel

    private enum LoadState { case loading, loaded, notFound, failed }

    @State private var state = LoadState.loading
    @State private var collection: ShelfCollection?
    @State private var items: [CollectionItem] = []
    @State private var next: String?
    /// Objects in the whole collection; a search does not change it.
    @State private var itemCount: Int?
    @State private var categories: [CatalogCategory] = []
    @State private var query = ""
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var confirmDelete = false
    @State private var busy = false
    @State private var reload = 0

    init(collectionID: String, flow: ShelfFlow) {
        self.collectionID = collectionID
        self.flow = flow
        _app = ObservedObject(wrappedValue: flow.app)
    }

    private var isOwner: Bool { collection != nil && collection?.ownerID == app.userID }
    private var search: String { query.trimmed }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .collection(id: collectionID)),
                         title: collection?.name ?? "Коллекция",
                         trailing: isOwner && state == .loaded ? collection?.visibility?.title : nil) { flow.back() }
            switch state {
            case .loading:
                ProgressView("Загрузка коллекции").frame(maxWidth: .infinity).padding(.vertical, 60)
            case .notFound:
                StateMessage(icon: "folder", text: "Коллекция не найдена", action: ("Назад", flow.back))
            case .failed:
                ErrorBox(text: "Не удалось загрузить коллекцию. Попробуйте позже") { reload += 1 }
            case .loaded:
                if let collection { content(collection) }
            }
        }
        .task(id: "\(collectionID)|\(search)|\(app.userID ?? "-")|\(app.dataVersion)|\(reload)") { await load() }
        .alert("Удалить коллекцию «\(collection?.name ?? "")»?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) { Task { await deleteCollection() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Вы действительно хотите удалить коллекцию «\(collection?.name ?? "")»? Коллекция и её элементы будут удалены. Статусы, прогресс, оценки и отзывы об объектах сохранятся. Это действие нельзя отменить.")
        }
    }

    @ViewBuilder private func content(_ collection: ShelfCollection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                // The owner's name opens their profile, like every name in the app.
                Button { flow.openProfile(id: collection.ownerID) } label: {
                    Text("Владелец: " + (collection.ownerName ?? (isOwner ? "вы" : "пользователь")))
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain).accessibilityIdentifier("collection.owner")
                if !isOwner {
                    Button { flow.openProfile(id: collection.ownerID) } label: {
                        Label("Открыть профиль", systemImage: "chevron.right").labelStyle(TrailingIconLabel())
                    }
                    .font(.footnote).buttonStyle(.plain).foregroundStyle(Palette.accent)
                    .accessibilityIdentifier("collection.ownerProfile")
                }
            }
            if let description = collection.description {
                Text(description).font(.subheadline).foregroundStyle(ProfileColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let count = itemCount { Text(Format.objects(count)).font(.footnote).foregroundStyle(ProfileColor.muted) }
        }
        .padding(.top, -6)
        SearchField(text: $query, prompt: "Поиск объектов по названию", id: "collection.search")
        if items.isEmpty {
            if search.isEmpty {
                StateMessage(icon: "tray", text: "В коллекции пока нет объектов")
            } else {
                StateMessage(icon: "magnifyingglass", text: "В коллекции нет объектов по вашему запросу")
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(items) { item in itemCard(item) }
            }
            if moreFailed {
                ErrorBox(text: "Не удалось загрузить объекты") { Task { await loadMore() } }
            } else if next != nil {
                ShowMoreButton(loading: loadingMore) { Task { await loadMore() } }
            }
        }
        if isOwner { ownerActions }
    }

    private func itemCard(_ item: CollectionItem) -> some View {
        let category = item.object.flatMap { object in categories.first { $0.id == object.categoryID } }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ObjectCover(url: item.object?.imageURL, title: item.object?.title ?? "?", width: 58, height: 78)
                VStack(alignment: .leading, spacing: 4) {
                    CategoryLabel(name: category?.name)
                    switch item.objectState {
                    case .available:
                        Text(item.object?.title ?? "").font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    case .unavailable:
                        Text("Объект временно недоступен").font(.headline).foregroundStyle(ProfileColor.muted)
                    case .notFound:
                        Text("Объект удалён из каталога").font(.headline).foregroundStyle(ProfileColor.muted)
                    }
                }
                Spacer(minLength: 0)
                if isOwner {
                    Menu {
                        Button("Удалить из коллекции", systemImage: "trash", role: .destructive) {
                            Task { await removeItem(item) }
                        }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(ProfileColor.muted).frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Действия с объектом").accessibilityIdentifier("collection.itemMenu")
                }
            }
            if item.status != nil || item.rating != nil {
                HStack {
                    if let status = item.status {
                        Label(status, systemImage: "checkmark").font(.footnote).labelStyle(.titleAndIcon)
                            .foregroundStyle(Palette.accent).padding(.horizontal, 8).frame(minHeight: 26)
                            .background(ShelfColor.soft, in: RoundedRectangle(cornerRadius: 7))
                    }
                    Spacer()
                    // 0 is a real rating and is shown; a missing rating is not shown at all.
                    if let rating = item.rating {
                        Text("Оценка \(rating)/10").font(.footnote.weight(.semibold)).foregroundStyle(Palette.accent)
                    }
                }
            }
        }
        .padding(14)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(ProfileColor.line) }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture {
            if item.objectState == .available { flow.show(.object(id: item.objectID)) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("collection.item." + item.objectID)
    }

    @ViewBuilder private var ownerActions: some View {
        Button { flow.show(.addObjects(collectionID: collectionID)) } label: {
            Label("Добавить объект", systemImage: "plus")
        }
        .buttonStyle(SoftButtonStyle(height: 54)).accessibilityIdentifier("collection.addObject")
        VStack(spacing: 0) {
            actionRow("Редактировать коллекцию", icon: "pencil") { flow.show(.editCollection(id: collectionID)) }
            actionRow("Настройки доступа", icon: "lock") { flow.show(.collectionAccess(id: collectionID)) }
            actionRow("Удалить коллекцию", icon: "trash") { confirmDelete = true }
        }
        .padding(.vertical, 4)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
        .disabled(busy)
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                Text(title).font(.subheadline)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(ProfileColor.muted)
            }
            .foregroundStyle(Palette.accent).padding(.horizontal, 14).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("collection.action." + title)
    }

    // MARK: Loading and actions

    private func load() async {
        if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled else { return }
        do {
            async let contents = app.collections.collection(id: collectionID, query: search.isEmpty ? nil : search, cursor: nil)
            if categories.isEmpty { categories = (try? await app.catalog.categories()) ?? [] }
            let loaded = try await contents
            collection = loaded.collection
            items = loaded.items
            next = loaded.nextCursor
            if let count = loaded.collection.itemCount { itemCount = count } else if search.isEmpty { itemCount = nil }
            moreFailed = false
            state = .loaded
        // 403: the requirements show a closed collection the same way as a missing one.
        } catch let error as APIError where error.status == 404 || error.status == 403 {
            state = .notFound
        } catch {
            if !Task.isCancelled, collection == nil || state != .loaded { state = .failed }
        }
    }

    private func loadMore() async {
        guard let cursor = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await app.collections.collection(id: collectionID, query: search.isEmpty ? nil : search, cursor: cursor)
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            next = page.nextCursor
            moreFailed = false
        } catch {
            moreFailed = true
        }
    }

    private func removeItem(_ item: CollectionItem) async {
        busy = true
        defer { busy = false }
        do {
            try await app.collections.removeItem(collectionID: collectionID, itemID: item.id)
            app.notify("Объект удалён из коллекции")
            app.dataChanged()
        } catch let error as APIError where error.code == "ITEM_NOT_FOUND" {
            app.notify("Объект не найден в коллекции", error: true)
            app.dataChanged()
        } catch let error as APIError where error.code == "FORBIDDEN" {
            app.notify("Недостаточно прав для изменения коллекции", error: true)
        } catch {
            app.notify("Не удалось удалить объект из коллекции. Попробуйте позже", error: true)
        }
    }

    private func deleteCollection() async {
        busy = true
        defer { busy = false }
        do {
            try await app.collections.delete(id: collectionID)
            app.notify("Коллекция удалена")
            app.dataChanged()
            flow.back { if case .collections = $0 { true } else { false } }
        } catch let error as APIError where error.status == 404 {
            app.notify("Коллекция не найдена", error: true)
        } catch {
            app.notify("Не удалось удалить коллекцию. Попробуйте позже", error: true)
        }
    }
}

struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon.font(.caption2.weight(.bold)) }
    }
}

/// Creating (#18048) and editing (#18050) a collection.
struct CollectionFormView: View {
    enum Mode: Equatable {
        case create(addingObject: String?)
        case edit(String)
    }

    let mode: Mode
    let flow: ShelfFlow
    @State private var name = ""
    @State private var description = ""
    @State private var visibility = CollectionVisibility.private
    @State private var original: ShelfCollection?
    @State private var nameError: String?
    @State private var descriptionError: String?
    @State private var missing = false
    @State private var visibilityError: String?
    @State private var failure: String?
    @State private var loadFailed = false
    @State private var saving = false
    /// One key per form: a retry after a lost response cannot create a second collection.
    @State private var createKey = UUID().uuidString

    private var isCreating: Bool { if case .create = mode { true } else { false } }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: page), title: isCreating ? "Создать коллекцию" : "Редактировать коллекцию") {
                flow.back()
            }
            if loadFailed {
                ErrorBox(text: "Не удалось загрузить данные коллекции. Попробуйте позже") { Task { await load() } }
            } else if missing {
                StateMessage(icon: "folder", text: "Коллекция не найдена", action: ("Назад", flow.back))
            } else if !isCreating && original == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
            } else {
                form
            }
        }
        .task { await load() }
    }

    private var page: ShelfPage {
        switch mode {
        case .create(let object): .createCollection(objectID: object)
        case .edit(let id): .editCollection(id: id)
        }
    }

    @ViewBuilder private var form: some View {
        if let failure { ErrorBox(text: failure) }
        FormField(title: "Название коллекции", required: true, error: nameError) {
            TextField("", text: $name, prompt: Text("Введите название (1–100 символов)").foregroundColor(ProfileColor.muted))
                .accessibilityIdentifier("collection.name")
        } counter: { "\(name.count) / 100" }
        FormField(title: "Описание коллекции", error: descriptionError) {
            TextField("", text: $description, prompt: Text("Добавьте описание (до 1000 символов)").foregroundColor(ProfileColor.muted),
                      axis: .vertical)
                .lineLimit(6...10).accessibilityIdentifier("collection.description")
        } counter: { "\(description.count) / 1000" }
        if isCreating {
            Text("Уровень видимости").font(.title3.weight(.semibold)).padding(.top, 6)
            VisibilityChoice(selection: $visibility)
            if let visibilityError { Text(visibilityError).font(.footnote).foregroundStyle(Palette.rust) }
        }
        Button(isCreating ? "Создать" : "Сохранить") { Task { await submit() } }
            .buttonStyle(PrimaryButtonStyle()).disabled(saving).padding(.top, 6)
            .accessibilityIdentifier("collection.submit")
        Button("Отмена", action: flow.back).buttonStyle(SoftButtonStyle())
    }

    private func load() async {
        guard case .edit(let id) = mode, original == nil else { return }
        loadFailed = false
        do {
            let contents = try await flow.app.collections.collection(id: id, query: nil, cursor: nil)
            original = contents.collection
            name = contents.collection.name
            description = contents.collection.description ?? ""
        } catch let error as APIError where error.status == 404 || error.status == 403 {
            missing = true
        } catch {
            loadFailed = true
        }
    }

    private func validate() -> Bool {
        let trimmed = name.trimmed
        nameError = trimmed.isEmpty ? "Введите название коллекции"
            : trimmed.count > 100 ? "Название коллекции не должно превышать 100 символов" : nil
        descriptionError = description.count > 1000 ? "Описание коллекции не должно превышать 1000 символов" : nil
        return nameError == nil && descriptionError == nil
    }

    private func submit() async {
        failure = nil
        guard validate(), !saving else { return }
        saving = true
        defer { saving = false }
        let app = flow.app
        let text = description.trimmed.isEmpty ? nil : description
        do {
            switch mode {
            case .create(let objectID):
                let created = try await app.collections.create(name: name.trimmed, description: text, visibility: visibility,
                                                               idempotencyKey: createKey)
                app.dataChanged()
                if let objectID {
                    do {
                        _ = try await app.collections.addItem(collectionID: created.id, objectID: objectID,
                                                              idempotencyKey: createKey + "-item")
                        app.notify("Коллекция создана. Объект добавлен в коллекцию")
                    } catch {
                        app.notify("Коллекция создана. " + CollectionMessages.add(error), error: true)
                    }
                    app.dataChanged()
                    flow.back()
                } else {
                    app.notify("Коллекция создана")
                    flow.replace(with: .collection(id: created.id))
                }
            case .edit(let id):
                guard let original else { return }
                let newName = name.trimmed == original.name ? nil : name.trimmed
                let newDescription: String?? = text == original.description ? nil : .some(text)
                if newName == nil, newDescription == nil { flow.back(); return }
                _ = try await app.collections.update(id: id, name: newName, description: newDescription, visibility: nil)
                app.notify("Коллекция обновлена")
                app.dataChanged()
                flow.back()
            }
        } catch let error as APIError where error.status == 400 && !error.fields.isEmpty {
            nameError = error.fields["name"]
            descriptionError = error.fields["description"]
            visibilityError = error.fields["visibility"]
        } catch let error as APIError where error.status == 404 {
            failure = "Коллекция не найдена"
        } catch {
            failure = isCreating ? "Не удалось создать коллекцию. Попробуйте позже" : "Не удалось сохранить изменения. Попробуйте позже"
        }
    }
}

struct FormField<Input: View>: View {
    let title: String
    var required = false
    let error: String?
    @ViewBuilder let input: () -> Input
    let counter: () -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title + (required ? " *" : "")).font(.subheadline.weight(.medium))
            input()
                .font(.subheadline).padding(14).frame(minHeight: 50, alignment: .topLeading)
                .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(error == nil ? ProfileColor.line : Palette.rust, lineWidth: error == nil ? 1 : 1.4) }
            HStack(alignment: .top) {
                if let error { Text(error).foregroundStyle(Palette.rust).accessibilityIdentifier("field.error") }
                Spacer()
                Text(counter()).foregroundStyle(ProfileColor.muted)
            }
            .font(.caption)
        }
    }
}

struct VisibilityChoice: View {
    @Binding var selection: CollectionVisibility

    var body: some View {
        VStack(spacing: 12) {
            ForEach([CollectionVisibility.private, .friends, .public], id: \.self) { level in
                ChoiceCard(title: level.title, subtitle: level.hint, selected: selection == level) { selection = level }
                    .accessibilityIdentifier("visibility." + level.rawValue)
            }
        }
    }
}

/// Access settings (#18216).
struct CollectionAccessView: View {
    let collectionID: String
    let flow: ShelfFlow
    @State private var collection: ShelfCollection?
    @State private var selection = CollectionVisibility.private
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var saving = false

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .collectionAccess(id: collectionID)), title: "Настройки доступа") { flow.back() }
            if let loadError {
                ErrorBox(text: loadError) { Task { await load() } }
            } else if let collection {
                Text("Коллекция: " + collection.name).font(.subheadline).foregroundStyle(ProfileColor.muted)
                Text("Уровень видимости").font(.title3.weight(.semibold)).padding(.top, 4)
                VisibilityChoice(selection: $selection)
                if let saveError { ErrorBox(text: saveError) }
                Button("Сохранить") { Task { await save() } }.buttonStyle(PrimaryButtonStyle()).disabled(saving)
                    .accessibilityIdentifier("access.save")
                Button("Отмена", action: flow.back).buttonStyle(SoftButtonStyle())
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
            }
        }
        .task { await load() }
    }

    private func load() async {
        loadError = nil
        do {
            let contents = try await flow.app.collections.collection(id: collectionID, query: nil, cursor: nil)
            collection = contents.collection
            selection = contents.collection.visibility ?? .private
        } catch let error as APIError where error.status == 404 || error.status == 403 {
            loadError = "Коллекция не найдена"
        } catch {
            loadError = "Не удалось загрузить настройки доступа. Попробуйте позже"
        }
    }

    private func save() async {
        guard let collection, !saving else { return }
        guard selection != collection.visibility else { flow.back(); return }
        saving = true
        defer { saving = false }
        saveError = nil
        do {
            _ = try await flow.app.collections.update(id: collectionID, name: nil, description: nil, visibility: selection)
            flow.app.notify("Настройки доступа сохранены")
            flow.app.dataChanged()
            flow.back()
        } catch let error as APIError where error.status == 404 {
            saveError = "Коллекция не найдена"
        } catch {
            saveError = "Не удалось сохранить настройки доступа. Попробуйте позже"
        }
    }
}
