import Foundation

enum SubmissionStatus: String, Decodable, CaseIterable {
    case pending, approved, rejected

    var title: String {
        switch self {
        case .pending: "На модерации"
        case .approved: "Одобрена"
        case .rejected: "Отклонена"
        }
    }
}

/// A proposal of a new catalog object (C04/C05 for the author, A01/A02 for the platform administrator).
struct CatalogSubmission: Identifiable, Hashable {
    let id: String
    let title: String
    var description: String?
    var categoryID: String?
    var proposedCategoryName: String?
    var status: SubmissionStatus
    let createdAt: Date
    var imageURL: URL?
    var authorID: String?
    var resultObjectID: String?
    var rejectionReason: String?
}

struct SubmissionsPage {
    let items: [CatalogSubmission]
    let nextCursor: String?
}

struct NewSubmission {
    var title = ""
    var categoryID: String?
    var proposedCategoryName: String?
    var description = ""
    var image: UploadFile?
    /// The same for repeated attempts to send the same form.
    var idempotencyKey = UUID().uuidString
}

enum SubmissionDecision {
    case approve(categoryID: String?, newCategoryName: String?)
    case reject(reason: String)
}

struct DecisionResult {
    let status: SubmissionStatus
    var objectID: String?
    var categoryID: String?
}

enum SubmissionLimits {
    static let title = 1...200
    static let description = 5_000
    static let categoryName = 1...100
    static let imageBytes = 10 * 1024 * 1024
}

@MainActor
protocol SubmissionService: AnyObject {
    func submit(_ submission: NewSubmission) async throws -> CatalogSubmission
    func mySubmissions() async throws -> [CatalogSubmission]
    /// Throws `APIError` 403 `FORBIDDEN` for anyone but a platform administrator.
    func queue(status: SubmissionStatus, cursor: String?) async throws -> SubmissionsPage
    func decide(_ id: String, _ decision: SubmissionDecision) async throws -> DecisionResult
    /// True for a platform administrator: Moderation answers 403 to everyone else before anything can fail.
    func isAdministrator() async -> Bool
    /// A submission from the last loaded queue: Moderation has no endpoint for a single one.
    func queueItem(_ id: String) -> CatalogSubmission?
}

final class RemoteSubmissionService: SubmissionService {
    private let catalog: APIClient
    private let moderation: APIClient
    private var queued: [String: CatalogSubmission] = [:]

    init(catalog: APIClient, moderation: APIClient) {
        self.catalog = catalog
        self.moderation = moderation
    }

    private struct SubmissionDTO: Decodable {
        let id: FlexibleID
        let title: String
        let description: String?
        let categoryId: FlexibleID?
        let proposedCategoryName: String?
        let status: SubmissionStatus?
        let createdAt: Date
        let imageUrl: String?
        let authorId: String?
        let resultObjectId: FlexibleID?
        let rejectionReason: String?

        var model: CatalogSubmission {
            CatalogSubmission(id: id.value, title: title, description: description, categoryID: categoryId?.value,
                              proposedCategoryName: proposedCategoryName, status: status ?? .pending, createdAt: createdAt,
                              imageURL: imageUrl.flatMap(URL.init(string:)), authorID: authorId,
                              resultObjectID: resultObjectId?.value, rejectionReason: rejectionReason)
        }
    }

    private struct CreatedDTO: Decodable {
        let id: FlexibleID
        let status: SubmissionStatus?
        let createdAt: Date
    }

    private struct ListDTO: Decodable {
        let items: [SubmissionDTO]
        let nextCursor: String?
    }

    /// C04 `POST /catalog/submissions`, multipart.
    func submit(_ submission: NewSubmission) async throws -> CatalogSubmission {
        var fields = [("title", submission.title.trimmed)]
        if let id = submission.categoryID { fields.append(("category_id", id)) }
        if let name = submission.proposedCategoryName?.trimmed { fields.append(("proposed_category_name", name)) }
        if let description = submission.description.trimmed.nilIfBlank { fields.append(("description", description)) }
        let created: CreatedDTO = try await catalog.send(
            APIRequest("POST", "catalog/submissions", auth: .required).multipart(fields, file: submission.image).idempotent(submission.idempotencyKey))
        return CatalogSubmission(id: created.id.value, title: submission.title.trimmed,
                                 description: submission.description.trimmed.nilIfBlank, categoryID: submission.categoryID,
                                 proposedCategoryName: submission.proposedCategoryName?.trimmed,
                                 status: created.status ?? .pending, createdAt: created.createdAt)
    }

    /// C05 `GET /catalog/submissions/me`.
    func mySubmissions() async throws -> [CatalogSubmission] {
        let list: ListDTO = try await catalog.send(APIRequest("GET", "catalog/submissions/me", auth: .required))
        return list.items.map(\.model).sorted { $0.createdAt > $1.createdAt }
    }

    /// A01 `GET /moderation/catalog-submissions`.
    func queue(status: SubmissionStatus, cursor: String?) async throws -> SubmissionsPage {
        var query = [URLQueryItem(name: "status", value: status.rawValue), .init(name: "limit", value: "20")]
        if let cursor { query.append(.init(name: "cursor", value: cursor)) }
        let list: ListDTO = try await moderation.send(APIRequest("GET", "moderation/catalog-submissions", query: query, auth: .required))
        let items = list.items.map(\.model)
        for item in items { queued[item.id] = item }
        return SubmissionsPage(items: items, nextCursor: list.nextCursor)
    }

    func queueItem(_ id: String) -> CatalogSubmission? { queued[id] }

    func isAdministrator() async -> Bool {
        let request = APIRequest("GET", "moderation/catalog-submissions", query: [.init(name: "limit", value: "1")], auth: .required).silent()
        do {
            try await moderation.send(request)
            return true
        } catch let error as APIError {
            // 503: the role was accepted, only Catalog can't give the queue yet.
            return error.status == 503 && error.code == "SERVICE_UNAVAILABLE"
        } catch {
            return false
        }
    }

    /// A02 `POST /moderation/catalog-submissions/{id}/decision`. Moderation answers 202 while Catalog is still
    /// applying the decision; repeating the same decision is safe and returns the result.
    func decide(_ id: String, _ decision: SubmissionDecision) async throws -> DecisionResult {
        struct Body: Encodable {
            let action: String
            var reason: String?
            var resolvedCategoryId: String?
            var resolvedCategoryName: String?
        }
        struct Result: Decodable {
            let status: String
            let resultObjectId: FlexibleID?
            let resultCategoryId: FlexibleID?
        }
        let body: Body = switch decision {
        case let .approve(categoryID, name): Body(action: "approve", resolvedCategoryId: categoryID, resolvedCategoryName: name)
        case let .reject(reason): Body(action: "reject", reason: reason)
        }
        let request = APIRequest("POST", "moderation/catalog-submissions/\(id)/decision", auth: .required).json(body)
        for attempt in 0..<5 {
            let result: Result = try await moderation.send(request)
            if let status = SubmissionStatus(rawValue: result.status) {
                return DecisionResult(status: status, objectID: result.resultObjectId?.value, categoryID: result.resultCategoryId?.value)
            }
            try await Task.sleep(for: .seconds(attempt == 0 ? 1 : 3))
        }
        throw APIError(status: 503, code: "SERVICE_UNAVAILABLE", message: "Decision is still processing")
    }
}

/// Offline submissions: Anna is the author of a few and also a platform administrator.
final class MockSubmissionService: SubmissionService {
    private let session: SessionStore
    private let catalog: CatalogService
    private var items: [CatalogSubmission]

    init(session: SessionStore, catalog: CatalogService) {
        self.session = session
        self.catalog = catalog
        let now = Date()
        items = [
            CatalogSubmission(id: "s1", title: "Задача трёх тел", description: "Научная фантастика Лю Цысиня.", categoryID: "1",
                              status: .pending, createdAt: now.addingTimeInterval(-3_600), authorID: "anna"),
            CatalogSubmission(id: "s2", title: "Унесённые призраками", categoryID: "3", status: .approved,
                              createdAt: now.addingTimeInterval(-86_400 * 3), authorID: "anna", resultObjectID: "28"),
            CatalogSubmission(id: "s3", title: "Моя фигурка", proposedCategoryName: "Коллекционные фигурки", status: .rejected,
                              createdAt: now.addingTimeInterval(-86_400 * 5), authorID: "anna",
                              rejectionReason: "Недостаточно сведений об объекте: добавьте производителя и год выпуска."),
            CatalogSubmission(id: "s4", title: "Пикник на обочине", description: "Повесть братьев Стругацких.", categoryID: "1",
                              status: .pending, createdAt: now.addingTimeInterval(-7_200), authorID: "masha"),
            CatalogSubmission(id: "s5", title: "Hollow Knight", categoryID: "4", status: .pending,
                              createdAt: now.addingTimeInterval(-9_000), authorID: "ilya"),
            CatalogSubmission(id: "s6", title: "Виниловая пластинка «Кино — Группа крови»", proposedCategoryName: "Винил",
                              status: .pending, createdAt: now.addingTimeInterval(-12_000), authorID: "sonya"),
        ]
    }

    private func viewer() throws -> String {
        guard let id = session.userID else { throw APIError(status: 401, code: "UNAUTHORIZED", message: "Требуется вход") }
        return id
    }

    func submit(_ new: NewSubmission) async throws -> CatalogSubmission {
        let author = try viewer()
        var fields: [String: String] = [:]
        if !SubmissionLimits.title.contains(new.title.trimmed.count) { fields["title"] = "Название должно содержать от 1 до 200 символов" }
        if (new.categoryID == nil) == (new.proposedCategoryName == nil) {
            fields["category_id"] = "Необходимо указать либо ID существующей категории, либо название новой категории"
        }
        if let name = new.proposedCategoryName, !SubmissionLimits.categoryName.contains(name.trimmed.count) {
            fields["proposed_category_name"] = "Название категории должно содержать от 1 до 100 символов"
        }
        if new.description.count > SubmissionLimits.description { fields["description"] = "Описание не должно превышать 5000 символов" }
        guard fields.isEmpty else {
            throw APIError(status: 400, code: "VALIDATION_FAILED", message: "Проверьте поля формы", fields: fields)
        }
        var imageURL: URL?
        if let image = new.image {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + image.fileName)
            try? image.data.write(to: url)
            imageURL = url
        }
        let item = CatalogSubmission(id: UUID().uuidString, title: new.title.trimmed, description: new.description.trimmed.nilIfBlank,
                                     categoryID: new.categoryID, proposedCategoryName: new.proposedCategoryName?.trimmed,
                                     status: .pending, createdAt: Date(), imageURL: imageURL, authorID: author)
        items.insert(item, at: 0)
        return item
    }

    func mySubmissions() async throws -> [CatalogSubmission] {
        let author = try viewer()
        return items.filter { $0.authorID == author }
    }

    func queue(status: SubmissionStatus, cursor: String?) async throws -> SubmissionsPage {
        guard try viewer() == "anna" else {
            throw APIError(status: 403, code: "FORBIDDEN", message: "Недостаточно прав")
        }
        // The queue shows the earliest submissions first.
        return SubmissionsPage(items: items.filter { $0.status == status }.sorted { $0.createdAt < $1.createdAt }, nextCursor: nil)
    }

    func queueItem(_ id: String) -> CatalogSubmission? { items.first { $0.id == id } }

    func isAdministrator() async -> Bool { session.userID == "anna" }

    func decide(_ id: String, _ decision: SubmissionDecision) async throws -> DecisionResult {
        guard try viewer() == "anna" else { throw APIError(status: 403, code: "FORBIDDEN", message: "Недостаточно прав") }
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            throw APIError(status: 404, code: "NOT_FOUND", message: "Заявка не найдена")
        }
        switch decision {
        case let .approve(categoryID, name):
            if items[index].status == .rejected { throw APIError(status: 409, code: "DECISION_CONFLICT", message: "Для заявки уже сохранено другое решение") }
            let item = items[index]
            if item.status == .approved { return DecisionResult(status: .approved, objectID: item.resultObjectID) }
            // A new section is not added to the offline catalog: the object goes to the first section there.
            let section = categoryID ?? (name == nil && item.proposedCategoryName == nil ? item.categoryID : nil) ?? "1"
            let objectID = (catalog as? MockCatalogService)?.addApproved(title: item.title, description: item.description,
                                                                          categoryID: section)
            items[index].status = .approved
            items[index].resultObjectID = objectID
            return DecisionResult(status: .approved, objectID: objectID, categoryID: section)
        case let .reject(reason):
            if items[index].status == .approved { throw APIError(status: 409, code: "DECISION_CONFLICT", message: "Для заявки уже сохранено другое решение") }
            guard !reason.trimmed.isEmpty else {
                throw APIError(status: 400, code: "INVALID_DECISION", message: "Укажите причину отклонения")
            }
            items[index].status = .rejected
            items[index].rejectionReason = reason.trimmed
            return DecisionResult(status: .rejected)
        }
    }
}
