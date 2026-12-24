import XCTest

/// Catalog submissions and the administrator queue on the offline test data (`-ShelfMocks YES`). Anna is an administrator.
final class ShelfSubmissionTests: XCTestCase {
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
        for _ in 0..<4 where !target.isHittable { app.swipeUp() }
        target.tap()
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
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

    private func signIn() {
        tap("tab.TabProfile")
        tap("submit")
        // Signing in opens the feed.
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 5))
        tap("tab.TabProfile")
        see("Anna")
    }

    func testSuggestObjectAndOwnSubmissions() {
        signIn()
        tap("tab.TabFeed")
        tap("feed.catalog")
        tap("catalog.suggest")
        see("Объект появится в каталоге только после одобрения администратором.")
        tap("submission.submit")
        see("Введите название объекта")
        see("Выберите раздел каталога")
        capture("90-suggest-errors")
        type("Пиранези", into: "submission.title")
        tap("submission.category")
        tap("category.1")
        type("Роман Сюзанны Кларк", into: "submission.description")
        capture("91-suggest-filled")
        tap("submission.submit")
        see("Заявка отправлена")
        capture("92-suggest-sent")
        tap("submission.mine")
        see("Пиранези")
        see("Моя фигурка")
        capture("93-my-submissions")

        tap("submission.row.s3")
        see("Причина отклонения")
        see("добавьте производителя")
        capture("94-rejected")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Мои заявки'")).firstMatch.tap()
        tap("submission.row.s2")
        see("Объект добавлен в каталог")
        tap("submission.openObject")
        see("Унесённые призраками")
    }

    func testAdministratorApprovesAndRejects() {
        signIn()
        tap("profile.admin")
        see("Административная панель")
        see("Пикник на обочине")
        capture("95-admin-queue")

        tap("submission.row.s4")
        see("Окончательный раздел")
        capture("96-admin-submission")
        tap("admin.approve")
        see("Заявка одобрена. Объект добавлен в каталог")
        see("Перейти к объекту в каталоге")
        capture("97-admin-approved")
        app.buttons["Перейти к объекту в каталоге"].tap()
        see("Пикник на обочине")
        see("Повесть братьев Стругацких")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Заявка'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Заявки'")).firstMatch.tap()

        tap("submission.row.s6")
        see("Название раздела")
        tap("admin.reject")
        tap("admin.rejectSubmit")
        see("Укажите причину отклонения")
        type("Нужны год выпуска и издатель", into: "admin.reason")
        capture("98-admin-reject")
        tap("admin.rejectSubmit")
        see("Заявка отклонена")
        see("Нужны год выпуска и издатель")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Заявки'")).firstMatch.tap()

        tap("admin.status")
        tap("admin.status.rejected")
        see("Моя фигурка")
        see("Виниловая пластинка")
        capture("99-admin-rejected")
    }
}
