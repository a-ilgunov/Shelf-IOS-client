import SwiftUI

/// Object page (#18678) with adding to a collection (#18052), status (#18054) and personal rating (#18055).
/// External ratings, progress and reviews from the mockups are not in the MVP API and are not shown.
struct ObjectView: View {
    let objectID: String
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel

    private enum LoadState { case loading, loaded, notFound, failed }

    @State private var state = LoadState.loading
    @State private var object: CatalogObject?
    @State private var category: CatalogCategory?
    @State private var interaction: ObjectInteraction?
    @State private var interactionFailed = false
    @State private var myCollections: [ProfileCollection] = []
    @State private var choosing = false
    @State private var selectedCollection: String?
    @State private var addKey = UUID().uuidString
    @State private var editingStatus = false
    @State private var selectedStatus: String?
    @State private var busy = false
    @State private var confirmRatingRemoval = false
    @State private var confirmStatusRemoval = false
    @State private var reload = 0

    init(objectID: String, flow: ShelfFlow) {
        self.objectID = objectID
        self.flow = flow
        _app = ObservedObject(wrappedValue: flow.app)
    }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .object(id: objectID)), title: "Об объекте") { flow.back() }
            switch state {
            case .loading:
                ProgressView("Загрузка").frame(maxWidth: .infinity).padding(.vertical, 60)
            case .notFound:
                StateMessage(icon: "questionmark.folder", text: "Объект не найден", action: ("Назад", flow.back))
            case .failed:
                ErrorBox(text: "Не удалось загрузить информацию об объекте. Попробуйте позже") { reload += 1 }
            case .loaded:
                if let object { details(object) }
            }
        }
        .task(id: "\(objectID)|\(app.userID ?? "-")|\(app.dataVersion)|\(reload)") { await load() }
        .confirmationDialog("Удалить оценку", isPresented: $confirmRatingRemoval, titleVisibility: .visible) {
            Button("Удалить оценку", role: .destructive) { Task { await removeRating() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Ваша оценка будет удалена из всех коллекций и больше не будет учитываться в средней оценке этого объекта.")
        }
        .confirmationDialog("Убрать статус", isPresented: $confirmStatusRemoval, titleVisibility: .visible) {
            Button("Убрать статус", role: .destructive) { Task { await removeStatus() } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Объект останется в ваших коллекциях, оценка не изменится.") }
    }

    // MARK: Layout

    @ViewBuilder private func details(_ object: CatalogObject) -> some View {
        HStack(alignment: .center, spacing: 16) {
            ObjectCover(url: object.imageURL, title: object.title, width: 110, height: 156)
            VStack(alignment: .leading, spacing: 6) {
                CategoryLabel(name: category?.name)
                Text(object.title).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }
        }
        if let description = object.description {
            Text(description).font(.subheadline).foregroundStyle(ProfileColor.muted).fixedSize(horizontal: false, vertical: true)
        }
        ratingSummary(object.rating)
        if let names = containingCollections, !names.isEmpty {
            InfoBox(text: (names.count == 1 ? "Этот объект есть в коллекции " : "Этот объект есть в коллекциях ")
                    + names.map { "«\($0)»" }.joined(separator: ", "))
        }
        if !app.isSignedIn {
            Button { flow.requireLogin() } label: {
                VStack(spacing: 2) {
                    Text("Добавить в коллекцию")
                    Text("Вход по нажатию").font(.caption)
                }
            }
            .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("object.add")
        } else if interactionFailed {
            ErrorBox(text: "Не удалось загрузить ваши данные об объекте") { reload += 1 }
        } else {
            if choosing { collectionChooser } else {
                Button { openChooser() } label: { Label("Добавить в коллекцию", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle()).accessibilityIdentifier("object.add")
            }
            myRating
            if category?.supportsStatus == true { statusCard }
        }
    }

    private func ratingSummary(_ rating: RatingState) -> some View {
        let title: String, subtitle: String
        switch rating {
        case .summary(let summary) where summary.average != nil && summary.count > 0:
            title = Format.rating(summary.average!) + " / 10"
            subtitle = "Полка · " + Format.count(summary.count, "действующая оценка", "действующие оценки", "действующих оценок")
        case .summary:
            title = "Нет оценок"
            subtitle = "Станьте первым, кто оценит объект"
        case .unavailable:
            title = "Оценка недоступна"
            subtitle = "Не удалось загрузить среднюю оценку Полки"
        }
        return HStack(spacing: 14) {
            Image(systemName: "star").font(.title2).foregroundStyle(ShelfColor.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(ProfileColor.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(ProfileColor.line) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("object.summary")
    }

    @ViewBuilder private var collectionChooser: some View {
        Text("В какую коллекцию добавить?").font(.title3.weight(.semibold)).padding(.top, 8)
        if myCollections.isEmpty {
            StateMessage(icon: "books.vertical", text: "У вас пока нет коллекций",
                         detail: "Создайте первую коллекцию, чтобы сохранить этот объект.", bold: true)
            Button { flow.show(.createCollection(objectID: objectID)) } label: { Label("Создать коллекцию", systemImage: "plus") }
                .buttonStyle(PrimaryButtonStyle())
            Button("Отмена") { choosing = false }.buttonStyle(SoftButtonStyle())
        } else {
            Text("Показаны только ваши коллекции.").font(.footnote).foregroundStyle(ProfileColor.muted)
            ForEach(myCollections) { collection in
                let added = interaction?.collectionIDs?.contains(collection.id) == true
                ChoiceCard(title: collection.name,
                           subtitle: added ? "Объект уже в коллекции" : collection.itemCount.map(Format.objects),
                           trailing: collection.visibility?.title, selected: selectedCollection == collection.id) {
                    selectedCollection = collection.id
                    addKey = UUID().uuidString
                }
                .disabled(added || busy)
                .accessibilityIdentifier("object.collection." + collection.name)
            }
            Button("Добавить в выбранную коллекцию") { Task { await addToCollection() } }
                .buttonStyle(PrimaryButtonStyle()).disabled(selectedCollection == nil || busy)
                .accessibilityIdentifier("object.addSelected")
            Button { flow.show(.createCollection(objectID: objectID)) } label: { Label("Создать коллекцию", systemImage: "plus") }
                .buttonStyle(SoftButtonStyle())
            Button("Отмена") { choosing = false }.buttonStyle(SoftButtonStyle())
        }
    }

    private var myRating: some View {
        PanelCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "star").font(.title3).foregroundStyle(ShelfColor.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Моя оценка").font(.caption).foregroundStyle(ProfileColor.muted)
                    if let rating = interaction?.rating {
                        Text("\(rating) / 10").font(.title3.weight(.semibold)).foregroundStyle(Palette.accent)
                    } else {
                        Text("Не оценено").font(.title3.weight(.semibold)).foregroundStyle(ProfileColor.muted)
                    }
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("object.myRating")
            }
            if interaction?.rating == nil {
                Button("Оценить объект") { flow.show(.rate(objectID: objectID)) }.buttonStyle(SoftButtonStyle(height: 46))
                    .accessibilityIdentifier("object.rate")
            } else {
                Button("Изменить оценку") { flow.show(.rate(objectID: objectID)) }.buttonStyle(SoftButtonStyle(height: 46))
                    .accessibilityIdentifier("object.rate")
                Button("Удалить оценку") { confirmRatingRemoval = true }.buttonStyle(SoftButtonStyle(height: 46))
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private var statusCard: some View {
        let inCollection = interaction?.collectionIDs.map { !$0.isEmpty } ?? true
        if editingStatus, let category {
            Text("Что-то поменялось? Выберите новый статус:").font(.subheadline).foregroundStyle(ProfileColor.muted)
            ForEach(category.allowedStatuses, id: \.self) { status in
                ChoiceCard(title: status, selected: selectedStatus == status) { selectedStatus = status }
                    .accessibilityIdentifier("object.status." + status)
            }
            Button("Сохранить статус") { Task { await saveStatus() } }
                .buttonStyle(PrimaryButtonStyle()).disabled(selectedStatus == nil || selectedStatus == interaction?.status || busy)
            if interaction?.status != nil {
                Button("Убрать статус") { confirmStatusRemoval = true }.buttonStyle(SoftButtonStyle())
            }
            Button("Отмена") { editingStatus = false }.buttonStyle(SoftButtonStyle())
        } else {
            PanelCard {
                Text("Мой статус").font(.caption).foregroundStyle(ProfileColor.muted)
                if let status = interaction?.status {
                    Text(status).font(.title3.weight(.semibold)).foregroundStyle(Palette.accent)
                        .accessibilityIdentifier("object.status")
                } else {
                    Text("Не установлен").font(.title3.weight(.semibold)).foregroundStyle(ProfileColor.muted)
                        .accessibilityIdentifier("object.status")
                }
                if inCollection {
                    Button("Изменить статус") {
                        selectedStatus = interaction?.status
                        editingStatus = true
                    }
                    .buttonStyle(SoftButtonStyle(height: 46)).accessibilityIdentifier("object.changeStatus")
                    if interaction?.status != nil {
                        Button("Убрать статус") { confirmStatusRemoval = true }.buttonStyle(SoftButtonStyle(height: 46))
                    }
                } else {
                    Text("Добавьте объект в коллекцию, чтобы указать статус.").font(.footnote).foregroundStyle(ProfileColor.muted)
                }
            }
            .disabled(busy)
        }
    }

    private var containingCollections: [String]? {
        guard let ids = interaction?.collectionIDs else { return nil }
        return myCollections.filter { ids.contains($0.id) }.map(\.name)
    }

    // MARK: Actions

    private func load() async {
        if object == nil { state = .loading }
        do {
            async let loadedObject = app.catalog.object(id: objectID)
            async let categories = app.catalog.categories()
            let object = try await loadedObject
            self.object = object
            category = try? await categories.first { $0.id == object.categoryID }
            state = .loaded
        } catch CatalogError.objectNotFound {
            state = .notFound
            return
        } catch {
            if !Task.isCancelled, object == nil { state = .failed }
            return
        }
        guard let userID = app.userID else {
            interaction = nil
            myCollections = []
            return
        }
        do {
            async let personal = app.collections.interaction(objectID: objectID)
            async let collections = allCollections(of: userID)
            interaction = try await personal
            myCollections = try await collections
            interactionFailed = false
        } catch {
            if !Task.isCancelled { interactionFailed = true }
        }
    }

    private func allCollections(of userID: String) async throws -> [ProfileCollection] {
        var result: [ProfileCollection] = []
        var cursor: String?
        repeat {
            let page = try await app.collections.collections(ownerID: userID, cursor: cursor, limit: 20)
            result += page.items
            cursor = page.nextCursor
        } while cursor != nil && result.count < 200
        return result
    }

    private func openChooser() {
        selectedCollection = nil
        choosing = true
    }

    private func addToCollection() async {
        guard let collectionID = selectedCollection, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await app.collections.addItem(collectionID: collectionID, objectID: objectID, idempotencyKey: addKey)
            app.notify("Объект добавлен в коллекцию")
            choosing = false
            addKey = UUID().uuidString
            app.dataChanged()
        } catch {
            app.notify(CollectionMessages.add(error), error: true)
        }
    }

    private func saveStatus() async {
        guard let status = selectedStatus, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            interaction = try await app.collections.setStatus(status, objectID: objectID)
            editingStatus = false
            app.notify("Статус объекта изменён")
            app.dataChanged()
        } catch {
            app.notify(CollectionMessages.status(error), error: true)
        }
    }

    private func removeStatus() async {
        busy = true
        defer { busy = false }
        do {
            try await app.collections.clearStatus(objectID: objectID)
            interaction?.status = nil
            editingStatus = false
            app.notify("Статус удалён")
            app.dataChanged()
        } catch {
            app.notify("Не удалось удалить статус. Попробуйте позже", error: true)
        }
    }

    private func removeRating() async {
        busy = true
        defer { busy = false }
        do {
            try await app.collections.clearRating(objectID: objectID)
            interaction?.rating = nil
            app.notify("Оценка удалена")
            app.dataChanged()
        } catch {
            app.notify("Не удалось удалить оценку. Попробуйте позже", error: true)
        }
    }
}

/// Personal rating 0–10 (#18055). Zero is a valid rating; "no rating" is a separate state.
struct RatingView: View {
    let objectID: String
    let flow: ShelfFlow
    @State private var object: CatalogObject?
    @State private var category: CatalogCategory?
    @State private var current: Int?
    @State private var selected: Int?
    @State private var loaded = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .rate(objectID: objectID)), title: "Об объекте") { flow.back() }
            if let object {
                HStack(spacing: 14) {
                    ObjectCover(url: object.imageURL, title: object.title)
                    VStack(alignment: .leading, spacing: 4) {
                        CategoryLabel(name: category?.name)
                        Text(object.title).font(.headline)
                    }
                }
                Text(question).font(.title3.weight(.semibold)).padding(.top, 8)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                    ForEach(0...10, id: \.self) { value in
                        Button { selected = value } label: {
                            Text(String(value)).font(.headline)
                                .foregroundStyle(selected == value ? .white : Palette.ink)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(selected == value ? ShelfColor.primary : ShelfColor.card, in: RoundedRectangle(cornerRadius: 12))
                                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected == value ? .clear : ProfileColor.line) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Оценка \(value)")
                        .accessibilityAddTraits(selected == value ? .isSelected : [])
                        .accessibilityIdentifier("rating.\(value)")
                    }
                }
                Text(selected.map { "\($0) / 10" } ?? "— / 10").font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.accent).frame(maxWidth: .infinity, minHeight: 64)
                    .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
                    .accessibilityIdentifier("rating.value")
                if let error { ErrorBox(text: error) }
                Button("Сохранить оценку") { Task { await save() } }
                    .buttonStyle(PrimaryButtonStyle()).disabled(selected == nil || selected == current || saving)
                    .accessibilityIdentifier("rating.save")
                Button("Отмена", action: flow.back).buttonStyle(SoftButtonStyle())
            } else if loaded {
                StateMessage(icon: "questionmark.folder", text: "Объект не найден", action: ("Назад", flow.back))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
            }
        }
        .task { await load() }
    }

    private var question: String {
        switch category?.name.lowercased() {
        case "книги": "Как вам эта книга?"
        case "манга": "Как вам эта манга?"
        case "фильмы": "Как вам этот фильм?"
        case "аниме": "Как вам это аниме?"
        case "сериалы": "Как вам этот сериал?"
        case "мультфильмы": "Как вам этот мультфильм?"
        case "видеоигры": "Как вам эта игра?"
        case "фигурки": "Как вам эта фигурка?"
        default: "Как вам этот объект?"
        }
    }

    private func load() async {
        defer { loaded = true }
        guard let object = try? await flow.app.catalog.object(id: objectID) else { return }
        self.object = object
        category = await flow.app.catalog.category(for: object)
        current = try? await flow.app.collections.interaction(objectID: objectID).rating
        selected = current
    }

    private func save() async {
        guard let value = selected, !saving else { return }
        guard flow.app.isSignedIn else { flow.requireLogin(); return }
        saving = true
        defer { saving = false }
        error = nil
        do {
            _ = try await flow.app.collections.setRating(value, objectID: objectID)
            flow.app.notify(current == nil ? "Оценка сохранена" : "Оценка изменена")
            flow.app.dataChanged()
            flow.back()
        } catch let failure as APIError where failure.code == "INVALID_RATING" {
            error = "Оценка должна быть целым числом от 0 до 10"
        } catch let failure as APIError where failure.code == "OBJECT_NOT_FOUND" {
            error = "Объект не найден"
        } catch {
            self.error = "Не удалось сохранить оценку. Попробуйте позже"
        }
    }
}

/// Messages from the collection requirements for Collection Service error codes.
enum CollectionMessages {
    static func add(_ error: Error) -> String {
        switch (error as? APIError)?.code {
        case "ALREADY_ADDED": "Этот объект уже добавлен в коллекцию"
        case "OBJECT_NOT_FOUND": "Объект не найден"
        case "COLLECTION_NOT_FOUND": "Коллекция не найдена"
        case "FORBIDDEN": "Недостаточно прав для изменения коллекции"
        default: "Не удалось добавить объект в коллекцию. Попробуйте позже"
        }
    }

    static func status(_ error: Error) -> String {
        switch (error as? APIError)?.code {
        case "INVALID_STATUS": "Недопустимый статус для данного раздела каталога"
        case "OBJECT_NOT_FOUND": "Объект не найден"
        case "FORBIDDEN", "OBJECT_NOT_IN_COLLECTION": "Недостаточно прав для изменения объекта"
        default: "Не удалось изменить статус. Попробуйте позже"
        }
    }
}
