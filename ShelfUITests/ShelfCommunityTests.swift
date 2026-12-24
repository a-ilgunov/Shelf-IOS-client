import XCTest

/// Communities, feed, posts and comments on the offline test data (`-ShelfMocks YES`).
final class ShelfCommunityTests: XCTestCase {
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

    private func goBack() {
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Назад'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }

    private func signIn() {
        tap("tab.TabProfile")
        tap("submit")
        // Signing in opens the feed.
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 5))
        tap("tab.TabProfile")
        see("Anna")
    }

    func testFeedPostAndComments() {
        tap("tab.TabFeed")
        see("Войдите, чтобы видеть публикации своих сообществ")
        capture("60-feed-guest")
        signIn()
        tap("tab.TabFeed")
        see("Мир книгоманов")
        capture("61-feed")

        // In a card with an image, the community and the author open their pages, only the image opens the viewer.
        let author = app.buttons.matching(NSPredicate(format: "identifier == 'post.author' AND label CONTAINS 'Алиса'")).firstMatch
        XCTAssertTrue(author.waitForExistence(timeout: 5))
        XCTAssertTrue(element("post.image").waitForExistence(timeout: 5))
        author.tap()
        see("Профиль Алиса")
        XCTAssertFalse(app.buttons["Закрыть"].exists)
        goBack()
        tap("post.image")
        XCTAssertTrue(app.buttons["Закрыть"].waitForExistence(timeout: 5))
        capture("61b-image")
        app.buttons["Закрыть"].tap()
        let community = app.buttons.matching(NSPredicate(format: "identifier == 'post.community' AND label CONTAINS 'Фильмы Нолана'")).firstMatch
        community.tap()
        see("Вы — владелец")
        XCTAssertFalse(app.buttons["Закрыть"].exists)
        tap("tab.TabFeed")

        app.buttons["post.community"].firstMatch.tap()
        see("Вы — владелец")
        capture("62-community-owner")
        tap("community.createPost")
        see("Создать публикацию")
        type("Новая подборка на зиму", into: "post.text")
        type("Магич", into: "post.objectSearch")
        let object = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'post.object.'")).firstMatch
        XCTAssertTrue(object.waitForExistence(timeout: 5))
        object.tap()
        capture("63-post-form")
        tap("post.publish")
        see("Публикация опубликована")
        see("Комментарии 0")
        see("Магическая битва")
        capture("64-post-page")

        type("Отличная подборка!", into: "comment.field")
        tap("comment.send")
        see("Комментарии 1")
        see("Отличная подборка!")
        capture("65-comment")
        tap("comment.menu")
        app.buttons["Удалить комментарий"].tap()
        see("Удалить комментарий?")
        capture("66-delete-comment")
        tap("confirm")
        see("Комментарии 0")

        tap("post.menu")
        app.buttons["Удалить публикацию"].tap()
        // The edge of the button, not its text: the whole button must react.
        XCTAssertTrue(app.buttons["confirm"].waitForExistence(timeout: 5))
        app.buttons["confirm"].coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        see("Публикация удалена")
        see("Вы — владелец")
    }

    func testCreateManageAndDeleteCommunity() {
        signIn()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Сообщества'")).firstMatch.tap()
        see("Аниме и саундтреки")
        capture("67-own-communities")
        tap("Создать сообщество")
        tap("community.save")
        see("Название должно содержать от 3 до 64 символов")
        type("Мир книгоманов", into: "community.nameField")
        tap("community.save")
        see("Сообщество с таким названием уже существует")
        capture("68-create-errors")
        // iOS may select the unknown word on a second tap, so the whole name is typed again.
        let nameField = element("community.nameField")
        nameField.tap()
        nameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        if let left = nameField.value as? String, left.contains("Мир") || left.contains("книг") {
            nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            nameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        }
        nameField.typeText("Мир книгоманов 2")
        tap("policy.owner_only")
        tap("community.save")
        see("Сообщество создано")
        see("Вы — владелец")
        see("1 участник")
        capture("69-community-created")

        tap("community.manage")
        see("Управление сообществом")
        capture("70-manage")
        tap("manage.delete")
        type("Мир книгоманов 2", into: "delete.confirmation")
        capture("71-delete-community")
        tap("delete.submit")
        see("Сообщество удалено")
        see("Аниме и саундтреки")
    }

    func testJoinFromSearchAndLeave() {
        signIn()
        tap("tab.TabSearch")
        tap("search.category.communities")
        type("кино", into: "search.query")
        see("Классическое кино")
        capture("72-search-communities")
        let join = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.join.'")).firstMatch
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        join.tap()
        see("Вы подписались на сообщество")
        app.buttons["search.community.community-14"].tap()
        see("Классическое кино")
        tap("community.subscribed")
        capture("73-community-member")
        tap("community.leave")
        see("Вы отписались от сообщества")
        tap("community.join")
        see("Вы подписались на сообщество")
    }
}
