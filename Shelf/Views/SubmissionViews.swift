import SwiftUI

extension SubmissionStatus {
    var tint: (text: Color, background: Color) {
        switch self {
        case .pending: (Palette.accent, ProfileColor.peach)
        case .approved: (ShelfColor.successText, ShelfColor.successBackground)
        case .rejected: (Palette.rust, ShelfColor.errorBackground)
        }
    }
}

struct SubmissionStatusBadge: View {
    let status: SubmissionStatus
    var body: some View {
        Text(status.title).font(.caption.weight(.semibold)).foregroundStyle(status.tint.text)
            .padding(.horizontal, 10).frame(minHeight: 28)
            .background(status.tint.background, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityIdentifier("submission.status")
    }
}

/// Catalog sections loaded once per page, for "Книги" instead of a section id.
@MainActor
final class CategoryNames: ObservableObject {
    @Published private(set) var all: [CatalogCategory] = []
    func load(_ catalog: CatalogService) async {
        if all.isEmpty { all = (try? await catalog.categories()) ?? [] }
    }
    func name(_ id: String?) -> String? { all.first { $0.id == id }?.name }
    func section(of submission: CatalogSubmission) -> String {
        submission.proposedCategoryName.map { "Предложен раздел: " + $0 } ?? name(submission.categoryID) ?? "Раздел не указан"
    }
}

/// Section list as "#18057 · 04 · Выбор раздела каталога"; `other` adds the row for a new section.
struct CategoryPicker: View {
    let title: String
    let categories: [CatalogCategory]
    let selected: String?
    let otherTitle: String
    let pick: (CatalogCategory?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: "Назад", title: title) { dismiss() }
            ForEach(categories) { category in
                ChoiceCard(title: category.name, selected: category.id == selected) { pick(category); dismiss() }
                    .accessibilityIdentifier("category." + category.id)
            }
            ChoiceCard(title: otherTitle, selected: false) { pick(nil); dismiss() }
                .accessibilityIdentifier("category.other")
        }
        .background(ProfileColor.background.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
    }
}

private struct CardField: View {
    let title: String
    let value: String
    var body: some View {
        Text(title + ": " + value).font(.subheadline)
    }
}

// MARK: - Author

/// "#18057 · Предложить объект" (C04) with the success state "Заявка отправлена".
struct SuggestObjectView: View {
    let flow: ShelfFlow
    @StateObject private var names = CategoryNames()
    @State private var form = NewSubmission()
    @State private var otherSection = false
    @State private var picking = false
    @State private var errors: [String: String] = [:]
    @State private var error: String?
    @State private var sending = false
    @State private var sent: CatalogSubmission?
    /// The last attempt whose result is unknown: the answer was lost, but the submission may have been saved.
    @State private var unconfirmed: (request: NewSubmission, time: Date)?

    var body: some View {
        PageColumn {
            if let sent { success(sent) } else { formBody }
        }
        .task { await names.load(flow.app.catalog) }
        .onChange(of: form.title) { errors["title"] = nil }
        .onChange(of: form.proposedCategoryName) { errors["proposed_category_name"] = nil }
        .onChange(of: form.description) { errors["description"] = nil }
        .sheet(isPresented: $picking) {
            CategoryPicker(title: "Раздел каталога", categories: names.all, selected: form.categoryID, otherTitle: "Другой раздел") {
                form.categoryID = $0?.id
                otherSection = $0 == nil
                errors["category_id"] = nil
            }
        }
    }

    @ViewBuilder private var formBody: some View {
        ScreenHeader(backTitle: flow.previousTitle(before: .suggestObject), title: "Предложить объект") { flow.back() }
        if let error { ErrorBox(text: error).accessibilityIdentifier("submission.error") }
        else { InfoBox(text: "Объект появится в каталоге только после одобрения администратором.") }
        FormField(title: "Название объекта", required: true, error: errors["title"]) {
            TextField("", text: $form.title, prompt: Text("Введите название объекта").foregroundColor(ProfileColor.muted))
                .accessibilityIdentifier("submission.title")
        } counter: { "\(form.title.count) / 200" }
        VStack(alignment: .leading, spacing: 7) {
            Text("Раздел каталога *").font(.subheadline.weight(.medium))
            Button { picking = true } label: {
                HStack {
                    Text(otherSection ? "Другой раздел" : names.name(form.categoryID) ?? "Выберите раздел каталога")
                        .foregroundStyle(form.categoryID == nil && !otherSection ? ProfileColor.muted : Palette.ink)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(ProfileColor.muted)
                }
                .font(.subheadline).padding(14).frame(minHeight: 50)
                .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(errors["category_id"] == nil ? ProfileColor.line : Palette.rust) }
            }
            .buttonStyle(.plain).accessibilityIdentifier("submission.category")
            if let message = errors["category_id"] { Text(message).font(.caption).foregroundStyle(Palette.rust) }
        }
        if otherSection {
            FormField(title: "Название нового раздела", required: true, error: errors["proposed_category_name"]) {
                TextField("", text: Binding(get: { form.proposedCategoryName ?? "" }, set: { form.proposedCategoryName = $0 }),
                          prompt: Text("Введите название нового раздела").foregroundColor(ProfileColor.muted))
                    .accessibilityIdentifier("submission.newSection")
            } counter: { "\((form.proposedCategoryName ?? "").count) / 100" }
            Text("Новый раздел будет создан только при необходимости и после одобрения администратором.")
                .font(.caption).foregroundStyle(ProfileColor.muted)
        }
        FormField(title: "Описание объекта", error: errors["description"]) {
            TextField("", text: $form.description, prompt: Text("Расскажите об объекте").foregroundColor(ProfileColor.muted),
                      axis: .vertical).lineLimit(4...10).accessibilityIdentifier("submission.description")
        } counter: { "\(form.description.count) / 5000" }
        Text("Изображение объекта").font(.subheadline.weight(.medium))
        ImagePickerField(image: $form.image, hint: "Необязательно. JPEG, PNG, WebP или GIF, не более 10 МБ")
        Button(sending ? "Отправляем…" : "Отправить на модерацию") { Task { await submit() } }
            .buttonStyle(PrimaryButtonStyle()).disabled(sending).accessibilityIdentifier("submission.submit")
        Button("Отмена") { flow.back() }.buttonStyle(SoftButtonStyle())
    }

    @ViewBuilder private func success(_ submission: CatalogSubmission) -> some View {
        ScreenHeader(backTitle: flow.previousTitle(before: .suggestObject), title: "Заявка отправлена") { flow.back() }
        InfoBox(text: "Заявка на добавление объекта отправлена на модерацию")
        SubmissionCard(submission: submission, section: names.section(of: submission)) {
            flow.replace(with: .submission(id: submission.id))
        }
        Text("Объекта пока нет в общем каталоге. Результат рассмотрения появится в ваших заявках.")
            .font(.subheadline).foregroundStyle(ProfileColor.muted)
        Button("Мои заявки") { flow.replace(with: .mySubmissions) }.buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("submission.mine")
    }

    private func submit() async {
        var found: [String: String] = [:]
        let title = form.title.trimmed
        if title.isEmpty { found["title"] = "Введите название объекта" }
        else if title.count > 200 { found["title"] = "Название должно содержать от 1 до 200 символов" }
        if !otherSection && form.categoryID == nil { found["category_id"] = "Выберите раздел каталога" }
        if otherSection {
            let name = (form.proposedCategoryName ?? "").trimmed
            if name.isEmpty { found["proposed_category_name"] = "Укажите название нового раздела" }
            else if name.count > 100 { found["proposed_category_name"] = "Название раздела должно содержать от 1 до 100 символов" }
        }
        if form.description.count > SubmissionLimits.description { found["description"] = "Описание не должно превышать 5000 символов" }
        errors = found
        guard found.isEmpty else { return }
        var request = form
        if otherSection { request.categoryID = nil } else { request.proposedCategoryName = nil }
        sending = true
        defer { sending = false }
        let started = Date()
        if let unconfirmed, unconfirmed.request.sameContent(as: request) {
            request.idempotencyKey = unconfirmed.request.idempotencyKey
            // Catalog does not check the key yet, so look for the submission before sending it again.
            if let saved = try? await flow.app.submissions.mySubmissions().first(where: {
                $0.title == title && $0.status == .pending && $0.createdAt > unconfirmed.time.addingTimeInterval(-120)
            }) {
                sent = saved
                flow.app.dataChanged()
                return
            }
        } else {
            request.idempotencyKey = UUID().uuidString
            unconfirmed = nil
        }
        do {
            sent = try await flow.app.submissions.submit(request)
            flow.app.dataChanged()
        } catch let api as APIError where !api.fields.isEmpty {
            errors = Dictionary(uniqueKeysWithValues: api.fields.map { (key, value) in
                (key.lowercased().replacingOccurrences(of: "categoryid", with: "category_id")
                    .replacingOccurrences(of: "proposedcategoryname", with: "proposed_category_name"), value)
            })
            error = api.message
        } catch {
            let api = error as? APIError
            if unconfirmed == nil, api == nil || api?.isTransport == true || (api?.status ?? 0) >= 500 { unconfirmed = (request, started) }
            self.error = api?.isTransport == true ? "Нет соединения с сервером. Проверьте интернет и попробуйте снова"
                : "Не удалось отправить заявку. Попробуйте позже"
        }
    }
}

private extension NewSubmission {
    func sameContent(as other: NewSubmission) -> Bool {
        title.trimmed == other.title.trimmed && categoryID == other.categoryID && proposedCategoryName == other.proposedCategoryName
            && description == other.description && image == other.image
    }
}

/// Row of "Мои заявки" and the admin queue: title, section, number and author, date, status.
struct SubmissionCard: View {
    let submission: CatalogSubmission
    let section: String
    var author: String?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(submission.title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(ProfileColor.muted)
                }
                Text(section).font(.footnote).foregroundStyle(ProfileColor.muted)
                if let author { Text("№ \(submission.id) \(author)").font(.footnote).foregroundStyle(ProfileColor.muted) }
                Text(Format.postDate.string(from: submission.createdAt)).font(.footnote).foregroundStyle(ProfileColor.muted)
                SubmissionStatusBadge(status: submission.status)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("submission.row." + submission.id)
    }
}

/// "#18057 · 11 · Мои заявки" (C05).
struct MySubmissionsView: View {
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @StateObject private var names = CategoryNames()
    @State private var items: [CatalogSubmission]?
    @State private var failed = false

    init(flow: ShelfFlow) {
        self.flow = flow
        app = flow.app
    }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .mySubmissions), title: "Мои заявки") { flow.back() }
            if let items {
                if items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("У вас пока нет заявок").font(.headline)
                        Text("Не нашли нужный объект? Предложите добавить его в общий каталог.").font(.subheadline)
                            .foregroundStyle(ProfileColor.muted)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
                    Button("Предложить объект") { flow.show(.suggestObject) }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Text("Ваши предложения и результаты рассмотрения.").font(.subheadline).foregroundStyle(ProfileColor.muted)
                    ChoiceRow(title: "Предложить объект") { flow.show(.suggestObject) }
                    ForEach(items) { item in
                        SubmissionCard(submission: item, section: names.section(of: item)) { flow.show(.submission(id: item.id)) }
                    }
                }
            } else if failed {
                ErrorBox(text: "Не удалось загрузить заявки. Попробуйте позже") { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            }
        }
        .task(id: app.dataVersion) { await load() }
        .refreshes { await load() }
    }

    private func load() async {
        await names.load(app.catalog)
        do {
            items = try await app.submissions.mySubmissions()
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// White row with a chevron, as "Предложить объект ›" and "Административная панель ›".
struct ChoiceRow: View {
    let title: String
    var trailing = "chevron.right"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Image(systemName: trailing).font(.caption).foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, 16).frame(minHeight: 52)
            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Facts of a submission: title, author, date, section, description, image.
struct SubmissionDetails: View {
    let submission: CatalogSubmission
    let section: String
    var author: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(submission.title).font(.headline)
            if let author { Text("Автор: " + author).font(.subheadline) }
            Text("Отправлена " + Format.postDate.string(from: submission.createdAt)).font(.footnote).foregroundStyle(ProfileColor.muted)
            if let name = submission.proposedCategoryName {
                CardField(title: "Предложенный раздел", value: "Другой раздел")
                CardField(title: "Название нового раздела", value: name)
            } else {
                CardField(title: "Предложенный раздел", value: section)
            }
            if let description = submission.description { Text(description).font(.subheadline) }
            if let url = submission.imageURL {
                Text("Изображение объекта").font(.subheadline.weight(.semibold))
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                    .frame(maxWidth: 160, maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
    }
}

/// "#18057 · 14–17 · Подробная заявка" for the author.
struct SubmissionView: View {
    let submissionID: String
    let flow: ShelfFlow
    @StateObject private var names = CategoryNames()
    @State private var submission: CatalogSubmission?
    @State private var missing = false
    @State private var failed = false

    var body: some View {
        PageColumn {
            if let submission {
                ScreenHeader(backTitle: flow.previousTitle(before: .submission(id: submissionID)), title: "Моя заявка") { flow.back() }
                HStack {
                    Text("Заявка № " + submission.id).font(.footnote).foregroundStyle(ProfileColor.muted)
                    Spacer()
                    SubmissionStatusBadge(status: submission.status)
                }
                SubmissionDetails(submission: submission, section: names.section(of: submission))
                switch submission.status {
                case .pending:
                    Text("Заявка ожидает рассмотрения. Объект появится в каталоге после одобрения администратором.")
                        .font(.subheadline).foregroundStyle(ProfileColor.muted)
                case .approved:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Результат рассмотрения").font(.headline)
                        Text("Объект добавлен в каталог.").font(.subheadline)
                        if let id = submission.resultObjectID {
                            Text("Объект № " + id).font(.footnote).foregroundStyle(ProfileColor.muted)
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
                    if let id = submission.resultObjectID {
                        Button("Перейти к объекту в каталоге") { flow.show(.object(id: id)) }.buttonStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("submission.openObject")
                    }
                case .rejected:
                    Text("Причина отклонения").font(.headline)
                    ErrorBox(text: submission.rejectionReason ?? "Причина не указана").accessibilityIdentifier("submission.reason")
                    Text("Новый объект в каталоге не создан.").font(.footnote).foregroundStyle(ProfileColor.muted)
                }
            } else if missing {
                ScreenHeader(backTitle: flow.previousTitle(before: .submission(id: submissionID)), title: "Заявка недоступна") { flow.back() }
                ErrorBox(text: "Не удалось открыть заявку. Она недоступна или не существует.")
                Button("Мои заявки") { flow.back() }.buttonStyle(SoftButtonStyle())
            } else if failed {
                ErrorBox(text: "Не удалось загрузить заявку. Попробуйте позже") { Task { await load() } }.padding(.top, 60)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
            }
        }
        .task { await load() }
        .refreshes { await load() }
    }

    private func load() async {
        await names.load(flow.app.catalog)
        do {
            submission = try await flow.app.submissions.mySubmissions().first { $0.id == submissionID }
            missing = submission == nil
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

// MARK: - Administrator

/// Shows "Административная панель ›" on the own profile only for a platform administrator: the queue answers 403 to others.
struct AdminEntry: View {
    let flow: ShelfFlow
    @State private var allowed = false

    var body: some View {
        // A zero-height spacer keeps the view on screen, so that the access check runs while the row is hidden.
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            if allowed {
                ChoiceRow(title: "Административная панель") { flow.show(.adminPanel) }
                    .accessibilityIdentifier("profile.admin").padding(.top, 8)
            }
        }
        .task(id: flow.app.userID) {
            allowed = await flow.app.submissions.isAdministrator()
        }
    }
}

/// "#18623 · 19 · Административная панель — список заявок" (A01).
struct AdminPanelView: View {
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @StateObject private var names = CategoryNames()
    @State private var status = SubmissionStatus.pending
    @State private var items: [CatalogSubmission] = []
    @State private var cursor: String?
    @State private var authors: [String: String] = [:]
    @State private var state = Load.loading
    @State private var choosing = false

    private enum Load { case loading, ready, failed, forbidden }

    init(flow: ShelfFlow) {
        self.flow = flow
        app = flow.app
    }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .adminPanel), title: "Административная панель") { flow.back() }
            if state == .forbidden {
                ErrorBox(text: "Доступ закрыт. Этот раздел доступен только администратору платформы.")
                    .accessibilityIdentifier("admin.forbidden")
                Button("Вернуться в профиль") { flow.back() }.buttonStyle(SoftButtonStyle())
            } else {
                Text("Заявки на добавление объектов").font(.headline)
                Text("Статус").font(.subheadline.weight(.medium))
                Button { withAnimation { choosing.toggle() } } label: {
                    HStack {
                        Text(status.title)
                        Spacer()
                        Image(systemName: choosing ? "chevron.up" : "chevron.down").font(.caption)
                    }
                    .font(.subheadline).padding(14).frame(minHeight: 50)
                    .background(ShelfColor.selected, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
                }
                .buttonStyle(.plain).accessibilityIdentifier("admin.status")
                if choosing {
                    ForEach(SubmissionStatus.allCases, id: \.self) { option in
                        ChoiceCard(title: option.title, selected: option == status) { status = option; choosing = false }
                            .accessibilityIdentifier("admin.status." + option.rawValue)
                    }
                } else {
                    Text("Сначала ранние заявки").font(.caption).foregroundStyle(ProfileColor.muted)
                    list
                }
            }
        }
        .task(id: "\(status.rawValue)|\(app.dataVersion)") { await load(reset: true) }
        .refreshes { await load(reset: true) }
    }

    @ViewBuilder private var list: some View {
        switch state {
        case .loading: ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        case .failed: ErrorBox(text: "Не удалось загрузить заявки. Попробуйте позже") { Task { await load(reset: true) } }
        default:
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Заявки не найдены").font(.headline)
                    Text("По выбранному статусу заявок нет. Попробуйте изменить фильтр.").font(.subheadline)
                        .foregroundStyle(ProfileColor.muted)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
                .accessibilityIdentifier("admin.empty")
            }
            ForEach(items) { item in
                SubmissionCard(submission: item, section: names.section(of: item), author: item.authorID.flatMap { authors[$0] }) {
                    flow.show(.adminSubmission(id: item.id))
                }
            }
            if cursor != nil { ShowMoreButton(loading: false) { Task { await load(reset: false) } } }
        }
    }

    private func load(reset: Bool) async {
        await names.load(app.catalog)
        if reset && items.isEmpty { state = .loading }
        do {
            let page = try await app.submissions.queue(status: status, cursor: reset ? nil : cursor)
            items = reset ? page.items : items + page.items
            cursor = page.nextCursor
            state = .ready
            for id in Set(page.items.compactMap(\.authorID)) where authors[id] == nil {
                authors[id] = try? await app.profiles.profile(id: id).name
            }
        } catch let api as APIError where api.status == 403 {
            state = .forbidden
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }
}

/// "#18623 · 23–36 · Подробная заявка" with the final section, approval and rejection (A02).
struct AdminSubmissionView: View {
    let submissionID: String
    let flow: ShelfFlow
    @StateObject private var names = CategoryNames()
    @State private var submission: CatalogSubmission?
    @State private var author: String?
    @State private var categoryID: String?
    @State private var newSection = ""
    @State private var creatingSection = false
    @State private var picking = false
    @State private var rejecting = false
    @State private var reason = ""
    @State private var reasonError: String?
    @State private var busy = false
    @State private var error: String?
    @State private var done: String?

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .adminSubmission(id: submissionID)),
                         title: rejecting ? "Отклонить заявку" : "Заявка № " + submissionID) {
                if rejecting { rejecting = false } else { flow.back() }
            }
            if let submission {
                if rejecting { rejectForm(submission) } else { details(submission) }
            } else {
                ErrorBox(text: "Заявка не найдена")
                Button("К списку заявок") { flow.back() }.buttonStyle(SoftButtonStyle())
            }
        }
        .task { await load() }
        .onChange(of: reason) { reasonError = nil }
        .sheet(isPresented: $picking) {
            CategoryPicker(title: "Окончательный раздел", categories: names.all, selected: creatingSection ? nil : categoryID,
                           otherTitle: "Создать раздел каталога") { category in
                if let category { categoryID = category.id; creatingSection = false } else { creatingSection = true }
            }
        }
    }

    @ViewBuilder private func details(_ submission: CatalogSubmission) -> some View {
        HStack { Spacer(); SubmissionStatusBadge(status: submission.status) }
        if let done { InfoBox(text: done).accessibilityIdentifier("admin.done") }
        if let error { ErrorBox(text: error).accessibilityIdentifier("admin.error") }
        SubmissionDetails(submission: submission, section: names.section(of: submission), author: author)
        switch submission.status {
        case .pending:
            Text("Окончательный раздел").font(.subheadline.weight(.medium))
            Button { picking = true } label: {
                HStack {
                    Text(creatingSection ? "Новый раздел" : names.name(categoryID) ?? "Выберите раздел")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline).padding(14).frame(minHeight: 50)
                .background(ShelfColor.selected, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
            }
            .buttonStyle(.plain).accessibilityIdentifier("admin.section")
            if creatingSection {
                FormField(title: "Название раздела", required: true, error: nil) {
                    TextField("", text: $newSection).accessibilityIdentifier("admin.newSection")
                } counter: { "\(newSection.count) / 100" }
                InfoBox(text: "Раздел ещё не создан. Он будет создан только при успешном одобрении заявки.")
            }
            Button(busy ? "Сохраняем…" : "Одобрить") { Task { await approve(submission) } }
                .buttonStyle(PrimaryButtonStyle()).disabled(busy || (creatingSection && newSection.trimmed.isEmpty))
                .accessibilityIdentifier("admin.approve")
            Button("Отклонить") { reason = ""; reasonError = nil; rejecting = true }
                .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("admin.reject")
        case .approved:
            VStack(alignment: .leading, spacing: 8) {
                Text("Результат рассмотрения").font(.headline)
                Text("Объект добавлен в каталог.").font(.subheadline)
                if let id = submission.resultObjectID { Text("ID объекта: " + id).font(.footnote).foregroundStyle(ProfileColor.muted) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ProfileColor.line) }
            if let id = submission.resultObjectID {
                Button("Перейти к объекту в каталоге") { flow.show(.object(id: id)) }.buttonStyle(PrimaryButtonStyle())
            }
            Text("Рассмотрение завершено. Повторное решение недоступно.").font(.footnote).foregroundStyle(ProfileColor.muted)
        case .rejected:
            Text("Причина отклонения").font(.headline)
            ErrorBox(text: submission.rejectionReason ?? "Причина не указана")
            Text("Объект не создан. Повторное рассмотрение недоступно.").font(.footnote).foregroundStyle(ProfileColor.muted)
            Button("К списку заявок") { flow.back() }.buttonStyle(SoftButtonStyle())
        }
    }

    @ViewBuilder private func rejectForm(_ submission: CatalogSubmission) -> some View {
        HStack {
            Text(submission.title + " заявка № " + submission.id).font(.subheadline.weight(.semibold))
            Spacer()
            SubmissionStatusBadge(status: submission.status)
        }
        if let error { ErrorBox(text: error) }
        FormField(title: "Причина отклонения", required: true, error: reasonError) {
            TextField("", text: $reason, prompt: Text("Укажите причину").foregroundColor(ProfileColor.muted), axis: .vertical)
                .lineLimit(4...10).accessibilityIdentifier("admin.reason")
        } counter: { "\(reason.count) / 1000" }
        Text("Автор увидит причину в своей заявке.").font(.caption).foregroundStyle(ProfileColor.muted)
        Button("Отклонить заявку") { Task { await reject(submission) } }
            .buttonStyle(DangerButtonStyle()).disabled(busy)
            .accessibilityIdentifier("admin.rejectSubmit")
        Button("Отмена") { rejecting = false }.buttonStyle(SoftButtonStyle())
    }

    private func load() async {
        await names.load(flow.app.catalog)
        if flow.app.submissions.queueItem(submissionID) == nil {
            _ = try? await flow.app.submissions.queue(status: .pending, cursor: nil)
        }
        submission = flow.app.submissions.queueItem(submissionID)
        categoryID = submission?.categoryID
        if let name = submission?.proposedCategoryName { creatingSection = true; newSection = name }
        if let id = submission?.authorID { author = try? await flow.app.profiles.profile(id: id).name }
    }

    private func approve(_ submission: CatalogSubmission) async {
        let name = newSection.trimmed
        let decision: SubmissionDecision = creatingSection
            ? .approve(categoryID: nil, newCategoryName: name == submission.proposedCategoryName ? nil : name)
            : .approve(categoryID: categoryID == submission.categoryID ? nil : categoryID, newCategoryName: nil)
        await decide(decision, success: "Заявка одобрена. Объект добавлен в каталог")
    }

    private func reject(_ submission: CatalogSubmission) async {
        let text = reason.trimmed
        guard !text.isEmpty else { reasonError = "Укажите причину отклонения"; return }
        guard text.count <= 1000 else { reasonError = "Причина не должна превышать 1000 символов"; return }
        await decide(.reject(reason: text), success: "Заявка отклонена")
    }

    private func decide(_ decision: SubmissionDecision, success: String) async {
        busy = true
        defer { busy = false }
        do {
            let result = try await flow.app.submissions.decide(submissionID, decision)
            submission?.status = result.status
            submission?.resultObjectID = result.objectID
            if case .reject(let text) = decision { submission?.rejectionReason = text }
            rejecting = false
            error = nil
            done = success
            flow.app.dataChanged()
        } catch let api as APIError {
            error = switch api.code {
            case "DECISION_CONFLICT": "Заявка уже рассмотрена"
            case "NOT_FOUND", "SUBMISSION_NOT_FOUND": "Заявка не найдена"
            case "FORBIDDEN": "Доступ закрыт. Этот раздел доступен только администратору платформы."
            case "INVALID_DECISION", "INVALID_JSON": "Проверьте раздел и причину решения"
            default: api.isTransport ? "Нет соединения с сервером. Проверьте интернет и попробуйте снова"
                : "Не удалось сохранить решение. Попробуйте позже"
            }
        } catch {
            self.error = "Не удалось сохранить решение. Попробуйте позже"
        }
    }
}
