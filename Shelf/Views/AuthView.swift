import SwiftUI

/// Sign-in and registration through User Service. In the MVP registration needs no confirmation email:
/// the new account signs in right away.
struct AuthView: View {
    let registering: Bool
    let flow: ShelfFlow
    @State private var email = ""
    @State private var login = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var remember = true
    @State private var fieldErrors: [String: String] = [:]
    @State private var message: String?
    @State private var sending = false

    var body: some View {
        PageCanvas(centered: true) { u, _ in
            VStack(spacing: 0) {
                PageTitle(title: registering ? "Регистрация" : "Вход",
                          subtitle: registering ? "Добро пожаловать!" : "С возвращением :)")
                if let message {
                    Text(message).font(.system(size: 14*u)).foregroundStyle(Palette.rust)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 18*u).accessibilityIdentifier("auth.error")
                }
                VStack(spacing: 18*u) {
                    if registering {
                        AccountField(title: "Электронная почта", hint: "Введите email", value: $email, required: true, email: true,
                                     error: fieldErrors["email"], id: "email")
                    }
                    AccountField(title: registering ? "Имя пользователя" : "Email или имя",
                                 hint: registering ? "Введите имя пользователя" : "Введите email или имя",
                                 value: $login, required: registering,
                                 error: fieldErrors[registering ? "username" : "identifier"], id: "login")
                    AccountField(title: "Пароль", hint: "Введите пароль", value: $password, required: registering, secret: true,
                                 error: fieldErrors["password"], id: "password")
                    if registering {
                        AccountField(title: "Подтверждение пароля", hint: "Повторите пароль",
                                     value: $confirmation, required: true, secret: true,
                                     error: fieldErrors["password_confirmation"], id: "confirmation")
                    }
                }.padding(.top, 30*u)
                if registering {
                    Button("Зарегистрироваться") { Task { await submit() } }
                        .buttonStyle(ActionStyle()).padding(.top, 28*u).disabled(sending)
                    InlineAction(prefix: "Уже есть аккаунт?", label: "Войти", action: flow.login)
                        .padding(.top, 28*u)
                } else {
                    Button {
                        remember.toggle()
                    } label: {
                        HStack(spacing: 8*u) {
                            RoundedRectangle(cornerRadius: 5*u)
                                .fill(remember ? Palette.accent : Palette.field)
                                .overlay { RoundedRectangle(cornerRadius: 5*u).strokeBorder(Palette.accent) }
                                .overlay {
                                    if remember { Image(systemName: "checkmark").font(.system(size: 12*u, weight: .bold)).foregroundStyle(.white) }
                                }.frame(width: 18*u, height: 18*u)
                            Text("Запомнить меня").font(.system(size: 13*u, weight: .medium))
                        }.frame(minHeight: 32*u)
                    }.buttonStyle(.plain).accessibilityValue(remember ? "Включено" : "Выключено")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10*u)
                    HStack(spacing: 18*u) {
                        Button("FAQ") { flow.show(.faq) }.buttonStyle(ActionStyle(outlined: true)).frame(width: 56*u)
                        Button {
                            Task { await submit() }
                        } label: {
                            if sending { ProgressView().tint(.white) } else { Text("Войти") }
                        }
                        .buttonStyle(ActionStyle()).disabled(sending).accessibilityIdentifier("submit")
                    }.padding(.horizontal, 8*u).padding(.top, 22*u)
                    VStack(spacing: 9*u) {
                        InlineAction(prefix: "Потерял доступ к аккаунту?", label: "Восстановить") { flow.show(.recover) }
                        InlineAction(prefix: "Новый аккаунт?", label: "Зарегистрироваться") { flow.show(.register) }
                    }.padding(.top, 30*u)
                }
            }.padding(.vertical, 16*u)
        }
    }

    private func submit() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        fieldErrors = [:]
        message = nil
        do {
            if registering {
                try await flow.app.auth.register(email: email.trimmed, username: login.trimmed, password: password,
                                                 confirmation: confirmation)
            } else {
                try await flow.app.auth.login(identifier: login.trimmed, password: password, remember: remember)
            }
            flow.didSignIn()
        } catch let error as APIError where !error.fields.isEmpty {
            fieldErrors = error.fields
            clearPasswords()
        } catch {
            message = registering ? registrationMessage(error) : AuthMessages.login(error)
            clearPasswords()
        }
    }

    /// #17969, 4.3 and sign-in: passwords are typed again after every rejected attempt.
    private func clearPasswords() {
        password = ""
        confirmation = ""
    }

    private func registrationMessage(_ error: Error) -> String {
        guard let error = error as? APIError else { return "Не удалось зарегистрироваться. Попробуйте позже" }
        if error.code == "ACCOUNT_EXISTS" { return error.message }
        return error.isTransport ? "Нет соединения с сервером. Попробуйте позже" : "Не удалось зарегистрироваться. Попробуйте позже"
    }
}
