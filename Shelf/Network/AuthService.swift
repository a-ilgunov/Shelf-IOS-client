import Foundation

@MainActor
protocol AuthService: AnyObject {
    func login(identifier: String, password: String, remember: Bool) async throws
    /// In the MVP an account is ready right after registration (no confirmation email), so the user is signed in.
    func register(email: String, username: String, password: String, confirmation: String) async throws
    func logout() async
}

@MainActor
final class RemoteAuthService: AuthService {
    private let client: APIClient
    private let session: SessionStore

    init(client: APIClient, session: SessionStore) {
        self.client = client
        self.session = session
    }

    func login(identifier: String, password: String, remember: Bool) async throws {
        struct Body: Encodable { let identifier: String; let password: String }
        struct User: Decodable { let id: String }
        struct Response: Decodable { let accessToken: String; let refreshToken: String; let expiresIn: Double; let user: User }
        let response: Response = try await client.send(
            APIRequest("POST", "auth/login", auth: .none).json(Body(identifier: identifier, password: password)))
        session.start(accessToken: response.accessToken, refreshToken: response.refreshToken,
                      expiresIn: response.expiresIn, userID: response.user.id, remember: remember)
    }

    func register(email: String, username: String, password: String, confirmation: String) async throws {
        struct Body: Encodable { let email: String; let username: String; let password: String; let passwordConfirmation: String }
        try await client.send(APIRequest("POST", "auth/register", auth: .none)
            .json(Body(email: email, username: username, password: password, passwordConfirmation: confirmation)))
        try await login(identifier: email, password: password, remember: true)
    }

    func logout() async {
        // The session ends locally even if the server cannot be reached.
        try? await client.send(APIRequest("POST", "auth/logout", auth: .required))
        session.end()
    }
}

/// Offline sign-in: any credentials open the test user "Anna".
@MainActor
final class MockAuthService: AuthService {
    private let session: SessionStore
    init(session: SessionStore) { self.session = session }

    func login(identifier: String, password: String, remember: Bool) async throws {
        session.start(accessToken: "mock:" + MockProfileService.ownerID, refreshToken: "", expiresIn: 86_400 * 30,
                      userID: MockProfileService.ownerID, remember: remember)
    }

    func register(email: String, username: String, password: String, confirmation: String) async throws {
        try await login(identifier: email, password: password, remember: true)
    }

    func logout() async { session.end() }
}

enum AuthMessages {
    static func login(_ error: Error) -> String {
        guard let error = error as? APIError else { return "Не удалось войти. Попробуйте позже" }
        switch error.code {
        case "BAD_CREDENTIALS": return "Неверный адрес электронной почты, имя пользователя или пароль"
        case "LOGIN_LOCKED": return "Вход по этому идентификатору временно заблокирован на 1 час"
        case "INVALID_LOGIN": return error.fields.values.first ?? "Введите корректный адрес электронной почты или имя пользователя"
        default: return error.isTransport ? "Нет соединения с сервером. Попробуйте позже" : "Не удалось войти. Попробуйте позже"
        }
    }
}
