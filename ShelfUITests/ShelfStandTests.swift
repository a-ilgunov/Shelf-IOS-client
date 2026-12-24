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

    /// Signs in on the simulator for a manual check and leaves the session saved («Запомнить меня» is on by default):
    /// `TEST_RUNNER_SHELF_SIGN_IN=login:password`.
    func testSignInForManualCheck() throws {
        guard let pair = ProcessInfo.processInfo.environment["SHELF_SIGN_IN"], let colon = pair.firstIndex(of: ":") else {
            throw XCTSkip("SHELF_SIGN_IN is not set")
        }
        tap("tab.TabProfile")
        if app.buttons["profile.menu"].waitForExistence(timeout: 3) {
            tap("profile.menu")
            tap("logout")
        }
        type(String(pair[..<colon]), into: "login")
        tap("password.visibility")
        type(String(pair[pair.index(after: colon)...]), into: "password")
        tap("submit")
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 10))
        tap("tab.TabProfile")
        see("Ваш профиль")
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
        XCTAssertTrue(app.buttons["feed.catalog"].waitForExistence(timeout: 10))
        tap("tab.TabProfile")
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

    /// Calls the stand directly, as another person would do from their phone.
    private func api(_ method: String, _ path: String, token: String? = nil, json: [String: Any]) -> [String: Any] {
        let base = ProcessInfo.processInfo.environment["SHELF_STAND_URL"]!
        var request = URLRequest(url: URL(string: base + "/" + path)!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        var result: [String: Any] = [:]
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            result = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    private func post(_ text: String, to community: String, token: String) {
        let base = ProcessInfo.processInfo.environment["SHELF_STAND_URL"]!
        var request = URLRequest(url: URL(string: base + "/communities/\(community)/posts")!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
        request.setValue("multipart/form-data; boundary=b", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("--b\r\nContent-Disposition: form-data; name=\"text\"\r\n\r\n\(text)\r\n--b--\r\n".utf8)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { _, _, _ in done.signal() }.resume()
        done.wait()
    }

    private func pullToRefresh() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
    }

    func testPullToRefreshShowsPostsOfOthers() {
        let name = "rf" + String(Int(Date().timeIntervalSince1970) % 10_000_000)
        _ = api("POST", "auth/register", json: ["email": name + "@polka.test", "username": name,
                                                "password": "Polka2026Test", "password_confirmation": "Polka2026Test"])
        let token = api("POST", "auth/login", json: ["identifier": name, "password": "Polka2026Test"])["access_token"] as? String ?? ""
        let community = api("POST", "communities", token: token, json: ["name": "Обновление " + name])["id"] as? String ?? ""
        XCTAssertFalse(community.isEmpty)

        tap("tab.TabSearch")
        tap("search.category.communities")
        type(name, into: "search.query")
        tap("search.community." + community)
        see("В сообществе пока нет публикаций")

        post("Первый пост " + name, to: community, token: token)
        pullToRefresh()
        see("Первый пост " + name)
        post("Второй пост " + name, to: community, token: token)
        pullToRefresh()
        see("Второй пост " + name)
        capture("80-refreshed-community")
    }
}
