import XCTest

/// Collections on the local stand (real User and Catalog, Collection test responses).
/// Skipped unless the stand is named: `TEST_RUNNER_SHELF_STAND_URL=http://localhost:8080/api/v1`.
final class ShelfStandTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        guard let stand = ProcessInfo.processInfo.environment["SHELF_STAND_URL"] else {
            throw XCTSkip("SHELF_STAND_URL is not set")
        }
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-ShelfMocks", "NO", "-ShelfAPIBaseURL", stand]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.buttons[id].exists ? app.buttons[id].firstMatch : element(id)
        XCTAssertTrue(target.waitForExistence(timeout: 10), id, file: file, line: line)
        if !target.isHittable { app.swipeUp() }
        target.tap()
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10), text, file: file, line: line)
    }

    private func type(_ text: String, into id: String) {
        let field = element(id)
        XCTAssertTrue(field.waitForExistence(timeout: 10), id)
        field.tap()
        field.typeText(text)
    }

    private func capture(_ title: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCollectionsOnTheStand() {
        tap("tab.TabProfile")
        if app.buttons["logout"].exists || app.buttons["profile.menu"].exists {
            tap("profile.menu")
            tap("logout")
        }
        let name = "ios" + String(Int(Date().timeIntervalSince1970) % 1_000_000)
        tap("Зарегистрироваться")
        type(name + "@polka.test", into: "email")
        type(name, into: "login")
        // Secure fields do not take typed text reliably in the simulator; reveal them first.
        tap("password.visibility")
        type("Polka2026Test", into: "password")
        tap("confirmation.visibility")
        type("Polka2026Test", into: "confirmation")
        app.buttons.matching(NSPredicate(format: "label == 'Зарегистрироваться'")).element(boundBy: 0).tap()
        see("Ваш профиль")
        capture("s1-profile")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Коллекции'")).firstMatch.tap()
        see("Ваши коллекции")
        capture("s2-collections-empty")
        tap("collections.create")
        type("Стенд", into: "collection.name")
        tap("visibility.public")
        tap("collection.submit")
        see("Коллекция создана")
        capture("s3-collection-created")

        tap("collection.addObject")
        see("В коллекцию «Стенд»")
        capture("s4-add-objects")
        type("дюна", into: "addObjects.search")
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'addObjects.suggestion.'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10), "suggestions from the real catalog")
        suggestion.tap()
        capture("s5-suggestion-selected")
        tap("addObjects.submit")
        see("Дюна")
        capture("s6-collection-with-object")

        let item = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'collection.item.'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        see("Об объекте")
        see("Этот объект есть в коллекции «Стенд»")
        tap("object.rate")
        tap("rating.0")
        tap("rating.save")
        see("Оценка сохранена")
        capture("s7-object-rated")
    }
}
