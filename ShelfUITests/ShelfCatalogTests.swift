import XCTest

/// Catalog, collections and friendship on the offline test data (`-ShelfMocks YES`).
final class ShelfCatalogTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-ShelfMocks", "YES"]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.buttons[id].exists ? app.buttons[id].firstMatch : element(id)
        XCTAssertTrue(target.waitForExistence(timeout: 5), id, file: file, line: line)
        if !target.isHittable { app.swipeUp() }
        target.tap()
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let match = app.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5), text, file: file, line: line)
    }

    private func type(_ text: String, into id: String) {
        let field = element(id)
        XCTAssertTrue(field.waitForExistence(timeout: 5), id)
        field.tap()
        field.typeText(text)
    }

    private func capture(_ title: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCatalogObjectRatingCollectionAndStatus() {
        tap("tab.TabFeed")
        tap("feed.catalog")
        see("Каталог")
        see("1984")
        capture("20-catalog")
        tap("catalog.category.1")
        see("Гордость и предубеждение")
        XCTAssertTrue(app.buttons["catalog.object.2"].waitForNonExistence(timeout: 5), "films are hidden in the books section")
        capture("21-catalog-books")
        type("м", into: "catalog.search")
        see("Введите не менее 2 символов для поиска")
        capture("22-catalog-one-char")
        app.typeText("аг")
        see("Магическая битва")
        capture("23-catalog-search")
        app.typeText("zzz")
        see("Объекты не найдены")
        tap("Очистить поиск")
        tap("catalog.category.all")
        type("ведьмак", into: "catalog.search")
        tap("catalog.object.5")
        see("Ведьмак 3")
        see("Вход по нажатию")
        capture("24-object-guest")
        tap("object.add")
        see("С возвращением")
        tap("submit")
        see("Моя оценка")
        see("Не оценено")
        see("Добавьте объект в коллекцию")
        capture("25-object")

        tap("object.rate")
        see("Как вам эта игра?")
        tap("rating.0")
        XCTAssertEqual(element("rating.value").label, "0 / 10")
        capture("26-rating-zero")
        tap("rating.save")
        see("Оценка сохранена")
        XCTAssertTrue(element("object.myRating").waitForExistence(timeout: 5))
        XCTAssertTrue(element("object.myRating").label.contains("0 / 10"), "zero is shown as a rating, not as «Не оценено»")

        tap("object.add")
        see("В какую коллекцию добавить?")
        tap("object.collection.Книги")
        capture("27-choose-collection")
        tap("object.addSelected")
        see("Объект добавлен в коллекцию")
        see("Этот объект есть в коллекции «Книги»")
        tap("object.changeStatus")
        tap("object.status.Прохожу")
        capture("28-status-choice")
        tap("Сохранить статус")
        see("Статус объекта изменён")
        XCTAssertTrue(element("object.status").label.contains("Прохожу"))
        capture("29-object-with-status")
    }

    func testCollectionLifecycle() {
        tap("tab.TabProfile")
        tap("submit")
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 5))
        tap("tab.TabProfile")
        see("Ваш профиль")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Коллекции'")).firstMatch.tap()
        see("Ваши коллекции")
        capture("30-collections")
        tap("collections.create")
        see("Уровень видимости")
        tap("collection.submit")
        see("Введите название коллекции")
        capture("31-create-errors")
        type("Любимые", into: "collection.name")
        type("Истории, к которым хочется возвращаться.", into: "collection.description")
        tap("visibility.public")
        tap("collection.submit")
        see("Коллекция создана")
        see("В коллекции пока нет объектов")
        capture("32-collection-empty")

        tap("collection.addObject")
        see("В коллекцию «Любимые»")
        capture("33-add-objects-catalog")
        type("инт", into: "addObjects.search")
        tap("addObjects.suggestion.14")
        tap("Очистить поиск")
        app.typeText("мал")
        tap("addObjects.suggestion.17")
        capture("34-add-objects-compact")
        tap("addObjects.submit")
        see("Объекты добавлены в коллекцию")
        see("Интерстеллар")
        see("Маленький принц")
        see("Оценка 9/10")
        capture("35-collection")

        type("инт", into: "collection.search")
        XCTAssertTrue(element("collection.item.14").waitForExistence(timeout: 5))
        XCTAssertFalse(element("collection.item.17").exists)
        app.typeText("zzz")
        see("В коллекции нет объектов по вашему запросу")
        tap("Очистить поиск")

        tap("collection.action.Настройки доступа")
        see("Коллекция: Любимые")
        tap("visibility.friends")
        capture("36-access")
        tap("access.save")
        see("Настройки доступа сохранены")
        see("Только друзья")

        tap("collection.action.Редактировать коллекцию")
        let name = element("collection.name")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        name.typeText(" истории")
        tap("collection.submit")
        see("Коллекция обновлена")
        see("Любимые истории")

        tap("collection.action.Удалить коллекцию")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        capture("37-delete-confirm")
        app.alerts.buttons["Удалить"].tap()
        see("Коллекция удалена")
        see("Ваши коллекции")
        XCTAssertFalse(app.buttons["collections.row.Любимые истории"].exists)
    }

    func testUserSearchFriendshipAndCollectionAccess() {
        tap("tab.TabSearch")
        see("Введите имя пользователя для поиска")
        capture("40-search")
        type("м", into: "search.query")
        see("Введите не менее 2 символов для поиска")
        app.typeText("а")
        see("Маша")
        capture("41-search-results")
        tap("Очистить поиск")
        app.typeText("maks")
        tap("search.user.maksim")
        see("Профиль Maksim")
        tap("profile.friendRequest")
        see("С возвращением")
        tap("submit")
        see("Профиль Maksim")
        tap("profile.friendRequest")
        see("Заявка отправлена")
        capture("42-request-sent")

        tap("Назад")
        tap("Очистить поиск")
        type("user04", into: "search.query")
        tap("search.user.user04")
        see("Профиль user04")
        see("Книги")
        XCTAssertFalse(app.buttons["profile.collection.Фильмы"].exists, "friends-only collection is hidden from a stranger")
        capture("43-stranger-collections")
        // The owner's name on a collection page opens the owner's profile.
        tap("profile.collection.Книги")
        see("Владелец: user04")
        tap("collection.owner")
        see("Профиль user04")

        tap("tab.TabProfile")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Друзья'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Исходящие'")).firstMatch.tap()
        see("Maksim")
        capture("44-outgoing")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Входящие'")).firstMatch.tap()
        see("Лена")
        app.buttons["Принять"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Лена"].waitForNonExistence(timeout: 5))
        // The name in a request opens the profile, where the request can be answered too.
        tap("friends.request.sasha")
        see("Профиль Саша")
        XCTAssertTrue(app.buttons["profile.friendRequest"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["profile.friendRequest"].label, "Принять заявку")
        capture("44b-incoming-profile")
        tap("profile.declineRequest")
        see("Добавить в друзья")
        tap("Назад")
        XCTAssertTrue(app.buttons["friends.request.sasha"].waitForNonExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Мои'")).firstMatch.tap()
        tap("friends.menu.masha")
        app.buttons["Удалить из друзей"].firstMatch.tap()
        app.alerts.buttons["Удалить"].tap()
        XCTAssertTrue(app.staticTexts["Маша"].waitForNonExistence(timeout: 5))
        capture("45-friends")
    }
}
