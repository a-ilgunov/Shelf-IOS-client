import XCTest

final class ShelfFlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-ShelfMocks", "YES"]
        app.launch()
        tap("tab.TabProfile")
    }

    /// Signing in opens the feed (#18383, 1.1); the profile is in its tab.
    private func submitAndOpenProfile() {
        tap("submit")
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 5))
        tap("tab.TabProfile")
    }

    private func tap(_ button: String) {
        let target = app.buttons[button].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 4), button)
        target.tap()
    }

    private func see(_ title: String) {
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 4), title)
    }

    private func capture(_ title: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTabsAndEmptyMockLogin() {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 4))
        for (tab, title) in [("TabFeed", "Лента"), ("TabSearch", "Введите имя пользователя для поиска"), ("TabMessages", "Экран сообщений")] {
            tap("tab." + tab)
            see(title)
        }
        tap("tab.TabProfile")
        see("Вход")
        capture("01-login")
        tap("password.visibility")
        XCTAssertTrue(app.textFields["password"].exists)
        tap("password.visibility")
        submitAndOpenProfile()
        see("Anna")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 5), "the app opens on the feed")
        tap("tab.TabProfile")
        see("Вход")
        tap("Запомнить меня")
        submitAndOpenProfile()
        see("Anna")
        tap("tab.TabFeed")
        tap("tab.TabProfile")
        see("Anna")
        tap("profile.menu")
        tap("Выйти")
        see("Вход")
    }

    func testOwnAndGuestProfiles() {
        submitAndOpenProfile()
        see("Anna")
        see("Ваш профиль")
        capture("11-own-profile")
        see("Только я")
        tap("profile.friend.masha")
        see("Профиль Маша")
        XCTAssertFalse(app.staticTexts["Ваш профиль"].exists)
        XCTAssertFalse(app.staticTexts["Только я"].exists)
        capture("12-guest-profile")
        tap("Сообщение")
        see("Экран сообщений")
        tap("tab.TabProfile")
        tap("Назад")
        tap("profile.friend.ilya")
        see("Профиль Илья")
        tap("Заблокировать")
        app.alerts.buttons["Заблокировать"].tap()
        XCTAssertFalse(app.buttons["Сообщение"].isEnabled)
        tap("Разблокировать")
        see("У вас в друзьях")
        tap("profile.friendRequest")
        app.alerts.buttons["Удалить"].tap()
        XCTAssertTrue(app.buttons["Добавить в друзья"].waitForExistence(timeout: 4))
        tap("profile.friendRequest")
        see("Заявка отправлена")
        XCTAssertTrue(app.buttons["profile.friendRequest"].label.contains("Отменить"))
        tap("Назад")
        tap("profile.friend.masha")
        see("Профиль Маша")
        see("У вас в друзьях")
        XCTAssertEqual(app.buttons["profile.friendRequest"].label, "Удалить из друзей")
        tap("profile.friendRequest")
        app.alerts.buttons["Удалить"].tap()
        XCTAssertTrue(app.buttons["profile.friendRequest"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["profile.friendRequest"].label, "Добавить в друзья")
        XCTAssertFalse(app.staticTexts["У вас в друзьях"].exists)
        tap("Назад")
        see("Ваш профиль")
        XCTAssertFalse(app.buttons["profile.friend.masha"].exists)
    }

    func testRegistrationMailAndEdgeSwipe() {
        tap("Зарегистрироваться")
        see("Регистрация")
        capture("02-registration")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.52))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.52)))
        see("Вход")
        tap("Зарегистрироваться")
        tap("Зарегистрироваться")
        // MVP: the account is ready right away (no confirmation email), so registration signs in.
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 5))
        tap("tab.TabProfile")
        see("Ваш профиль")
        capture("05-registered")
    }

    func testBlockedUsersList() {
        submitAndOpenProfile()
        tap("profile.friend.ilya")
        tap("Заблокировать")
        app.alerts.buttons["Заблокировать"].tap()
        XCTAssertTrue(app.buttons["Разблокировать"].waitForExistence(timeout: 4))
        tap("Назад")
        // Blocking keeps the friendship, so the friend stays in the list with a mark.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Друзья'")).firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Заблокирован'")).firstMatch.waitForExistence(timeout: 4))
        capture("14-blocked-friend")
        tap("Назад")
        tap("profile.menu")
        tap("profile.blocked")
        XCTAssertTrue(app.buttons["blocked.user.ilya"].waitForExistence(timeout: 4))
        capture("13-blocked")
        tap("blocked.user.ilya")
        see("Профиль Илья")
        tap("Назад")
        tap("blocked.unblock.ilya")
        see("Вы никого не заблокировали")
    }

    func testRecoveryAndFAQ() {
        tap("Восстановить")
        capture("03-recovery")
        tap("Отправить письмо")
        see("Изменение пароля")
        capture("04-change")
        tap("Изменить пароль")
        tap("FAQ")
        capture("09-faq")
        tap("Не пришло письмо с подтверждением")
        tap("Отправить письмо повторно")
        capture("10-resend")
        let field = app.textFields["email"]
        field.tap()
        field.typeText("abc\n")
        tap("Отправить письмо повторно")
        see("Попробуйте позже")
        capture("06-send-error")
        tap("ОК")
        XCTAssertEqual(field.value as? String, "abc")
        tap("Назад к FAQ")
        see("FAQ")
    }

    func testExpiredLinkAndResend() {
        app.open(URL(string: "shelf://mail/expired")!)
        see("Что-то пошло не так")
        capture("08-expired")
        tap("Отправить письмо заново")
        tap("Отправить письмо повторно")
        see("Проверьте почту")
        tap("Закрыть")
        see("Вход")
    }
}
