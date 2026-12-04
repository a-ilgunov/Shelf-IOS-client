import Foundation

/// Initial collections of the test backend. Offline mode keeps the profiles used by the UI tests;
/// with real services every other user gets the QA set of user U-04 (Книги / Фильмы / Игры).
enum MockCollections {
    typealias Seed = CollectionBackendStub.SeedCollection
    typealias Item = CollectionBackendStub.SeedItem

    static let own: [Seed] = [
        item("Книги", 2026, 10, 23, .public, description: "Истории, к которым хочется возвращаться.", items: [
            Item(objectID: "17", status: "Прочитано", rating: 9), Item(objectID: "1", status: "Читаю", rating: 0),
            Item(objectID: "12")
        ]),
        item("Фильмы", 2026, 10, 16, .private, items: [Item(objectID: "14", status: "Просмотрено", rating: 9), Item(objectID: "2")]),
        item("Сериалы", 2026, 10, 4, .friends, items: [Item(objectID: "8", status: "Смотрю")]),
        item("Аниме", 2026, 9, 20, .private)
    ]

    static let guest: [Seed] = {
        let names: [(String, Int, Int, Int, CollectionVisibility)] = [
            ("Книги", 2026, 10, 24, .public), ("Фильмы", 2026, 10, 21, .friends), ("Сериалы", 2026, 10, 17, .public),
            ("Открытки", 2026, 10, 12, .public), ("Музыка", 2026, 10, 5, .public), ("Аниме", 2026, 9, 28, .public),
            ("Мультфильмы", 2026, 9, 19, .public), ("Кассеты", 2026, 9, 11, .public),
            ("Компьютерные игры", 2026, 8, 30, .public), ("Настольные игры", 2026, 8, 18, .public),
            ("Фигурки", 2026, 8, 3, .public), ("Манга", 2026, 7, 24, .public), ("Комиксы", 2026, 7, 9, .public),
            ("Значки", 2026, 3, 8, .public), ("Наклейки", 2026, 2, 14, .public), ("Марки", 2026, 1, 19, .public),
            ("Афиши", 2025, 12, 12, .public), ("Артбуки", 2025, 12, 9, .public), ("Пазлы", 2025, 11, 8, .public),
            ("Картины", 2025, 10, 25, .public), ("Пластинки", 2025, 10, 12, .public), ("Журналы", 2025, 9, 24, .public),
            ("Монеты", 2025, 9, 10, .public), ("Минералы", 2025, 8, 19, .public), ("Модели", 2025, 8, 3, .public),
            ("Фотографии", 2025, 7, 21, .public), ("Игрушки", 2025, 7, 8, .public), ("Карточки", 2025, 6, 12, .public),
            ("Личный архив", 2025, 5, 2, .private)
        ]
        let samples: [String: [Item]] = [
            "Книги": [Item(objectID: "17", status: "Прочитано", rating: 9), Item(objectID: "11", rating: 0)],
            "Фильмы": [Item(objectID: "14", status: "Просмотрено", rating: 9)],
            "Аниме": [Item(objectID: "4"), Item(objectID: "15", status: "Смотрю")],
            "Фигурки": [Item(objectID: "10")]
        ]
        return names.map { item($0.0, $0.1, $0.2, $0.3, $0.4, items: samples[$0.0] ?? []) }
    }()

    /// QA user U-04: one collection per visibility level.
    static func qaSet(objects: [String]) -> [Seed] {
        let take = { (range: Range<Int>) in objects.indices.contains(range.lowerBound) ? Array(objects[range.clamped(to: objects.indices)]) : [] }
        return [
            item("Книги", 2026, 11, 20, .public, items: take(0..<3).enumerated().map { Item(objectID: $1, rating: $0 == 0 ? 0 : nil) }),
            item("Фильмы", 2026, 11, 18, .friends, items: take(3..<5).map { Item(objectID: $0, rating: 8) }),
            item("Игры", 2026, 11, 10, .private, items: take(5..<7).map { Item(objectID: $0) })
        ]
    }

    static func offlineSeed(owner: String) -> [Seed] {
        switch owner {
        case MockProfileService.ownerID: own
        case "masha": guest
        case "ilya": []
        default: Array(guest.prefix(3))
        }
    }

    private static func item(_ name: String, _ year: Int, _ month: Int, _ day: Int, _ visibility: CollectionVisibility,
                             description: String? = nil, items: [Item] = []) -> Seed {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
        return Seed(name: name, description: description, visibility: visibility, createdAt: date, items: items)
    }
}
