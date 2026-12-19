import Foundation

/// Catalog test data for UI tests and offline runs; objects and statuses follow the Figma mockups.
@MainActor
final class MockCatalogService: CatalogService {
    /// Ratings stored by the collection test backend, so the average reacts to the user's own rating.
    var storedRatings: (String) -> [Int] = { _ in [] }

    private static let reading = ["Хочу прочитать", "Читаю", "Прочитано", "Отложено", "Не дочитано"]
    private static let watching = ["Хочу посмотреть", "Смотрю", "Просмотрено", "Отложено", "Не досмотрено"]
    private static let playing = ["Хочу пройти", "Прохожу", "Пройдено", "Отложено", "Брошено"]

    static let categoryList: [CatalogCategory] = [
        .init(id: "1", name: "Книги", supportsStatus: true, allowedStatuses: reading),
        .init(id: "2", name: "Манга", supportsStatus: true, allowedStatuses: reading),
        .init(id: "3", name: "Мультфильмы", supportsStatus: true, allowedStatuses: watching),
        .init(id: "4", name: "Фильмы", supportsStatus: true, allowedStatuses: watching),
        .init(id: "5", name: "Аниме", supportsStatus: true, allowedStatuses: watching),
        .init(id: "6", name: "Видеоигры", supportsStatus: true, allowedStatuses: playing),
        .init(id: "7", name: "Фигурки", supportsStatus: false, allowedStatuses: []),
        .init(id: "8", name: "Сериалы", supportsStatus: true, allowedStatuses: watching)
    ]

    private struct Seed {
        let title: String
        let category: String
        let average: Double?
        let count: Int
        var description: String? = nil
    }

    private static let seeds: [Seed] = [
        .init(title: "1984", category: "1", average: 8.8, count: 1420,
              description: "Антиутопия о тотальной слежке, переписанной истории и человеке, который решился сомневаться."),
        .init(title: "Аватар", category: "4", average: 8.1, count: 980),
        .init(title: "Акира", category: "2", average: 8.7, count: 310),
        .init(title: "Атака титанов", category: "5", average: 9.1, count: 2140),
        .init(title: "Ведьмак 3", category: "6", average: 9.4, count: 1875),
        .init(title: "Ведьмак. Последнее желание", category: "1", average: 8.9, count: 640),
        .init(title: "Вино из одуванчиков", category: "1", average: 8.7, count: 410),
        .init(title: "Во все тяжкие", category: "8", average: 9.3, count: 1730),
        .init(title: "Ван-Пис", category: "2", average: 8.9, count: 530),
        .init(title: "Геральт из Ривии", category: "7", average: nil, count: 0),
        .init(title: "Гордость и предубеждение", category: "1", average: 8.8, count: 720),
        .init(title: "Дюна", category: "1", average: 8.9, count: 860),
        .init(title: "Дюна", category: "4", average: 8.3, count: 1210),
        .init(title: "Интерстеллар", category: "4", average: 9.2, count: 2600,
              description: "Команда исследователей отправляется через червоточину, чтобы найти человечеству новый дом."),
        .init(title: "Магическая битва", category: "5", average: 8.6, count: 940),
        .init(title: "Магическая битва", category: "2", average: 8.5, count: 380),
        .init(title: "Маленький принц", category: "1", average: 8.9, count: 326,
              description: "История о дружбе, ответственности и умении видеть самое важное. Легендарная повесть с рисунками автора."),
        .init(title: "Мастер и Маргарита", category: "1", average: 9.0, count: 1580),
        .init(title: "Наруто", category: "5", average: 8.2, count: 1320),
        .init(title: "Начало", category: "4", average: 8.9, count: 1990),
        .init(title: "Офис", category: "8", average: 8.8, count: 870),
        .init(title: "Очень странные дела", category: "8", average: 8.4, count: 1110),
        .init(title: "Пикник на обочине", category: "1", average: 8.6, count: 450),
        .init(title: "Портал 2", category: "6", average: 9.3, count: 760),
        .init(title: "Рик и Морти", category: "3", average: 8.7, count: 690),
        .init(title: "Тетрадь смерти", category: "2", average: 8.8, count: 820),
        .init(title: "Тоторо, виниловая фигурка", category: "7", average: 9.0, count: 12),
        .init(title: "Унесённые призраками", category: "3", average: 9.1, count: 1430),
        .init(title: "Хоббит", category: "1", average: 8.6, count: 990),
        .init(title: "Холодное сердце", category: "3", average: 7.9, count: 1040),
        .init(title: "Шерлок", category: "8", average: 9.0, count: 1500),
        .init(title: "Шрек", category: "3", average: 8.4, count: 1770),
        .init(title: "Elden Ring", category: "6", average: 9.0, count: 1220),
        .init(title: "Hades", category: "6", average: 9.2, count: 540),
        .init(title: "Мику Хацунэ, фигурка", category: "7", average: 8.1, count: 9),
        .init(title: "Ковбой Бибоп", category: "5", average: 9.0, count: 610),
        .init(title: "Берсерк", category: "2", average: 9.2, count: 470),
        .init(title: "Остров сокровищ", category: "1", average: 8.0, count: 300),
        .init(title: "Тёмный рыцарь", category: "4", average: 9.0, count: 2210),
        .init(title: "ВАЛЛ-И", category: "3", average: 8.8, count: 1310)
    ]

    private var objects: [CatalogObject] = seeds.enumerated().map { index, seed in
        CatalogObject(id: String(index + 1), title: seed.title, description: seed.description, categoryID: seed.category,
                      imageURL: nil, rating: .summary(RatingSummary(average: seed.average, count: seed.count)))
    }

    func categories() async throws -> [CatalogCategory] { Self.categoryList }

    /// An approved submission becomes a catalog object, as Catalog does on the administrator's decision.
    func addApproved(title: String, description: String?, categoryID: String) -> String {
        let id = String(objects.count + 1)
        objects.append(CatalogObject(id: id, title: title, description: description, categoryID: categoryID, imageURL: nil,
                                     rating: .summary(RatingSummary(average: nil, count: 0))))
        return id
    }

    func objects(query: String?, categoryID: String?, from token: PageToken?, limit: Int) async throws -> CatalogPage {
        var list = objects.sorted {
            let order = $0.title.localizedCaseInsensitiveCompare($1.title)
            return order == .orderedSame ? Int($0.id)! < Int($1.id)! : order == .orderedAscending
        }
        if let categoryID { list = list.filter { $0.categoryID == categoryID } }
        if let query { list = MockProfileService.ranked(list, query: query, name: \.title) }
        let start: Int
        if case .cursor(let cursor) = token { start = Int(cursor) ?? 0 } else { start = 0 }
        let page = Array(list.dropFirst(start).prefix(limit))
        let end = start + page.count
        return CatalogPage(items: page.map(withRatings), next: end < list.count ? .cursor(String(end)) : nil)
    }

    func object(id: String) async throws -> CatalogObject {
        guard let object = objects.first(where: { $0.id == id }) else { throw CatalogError.objectNotFound }
        return withRatings(object)
    }

    private func withRatings(_ object: CatalogObject) -> CatalogObject {
        let extra = storedRatings(object.id)
        guard !extra.isEmpty, case .summary(let base) = object.rating else { return object }
        let total = (base.average ?? 0) * Double(base.count) + Double(extra.reduce(0, +))
        let count = base.count + extra.count
        var copy = object
        copy.rating = .summary(RatingSummary(average: total / Double(count), count: count))
        return copy
    }
}
