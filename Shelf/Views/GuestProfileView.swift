import SwiftUI

// A nil ID loads the signed-in user. Other profiles are loaded by their stable ID.
struct ProfilePage: View {
    var userID: String?
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel
    @State private var profile: UserProfile?
    @State private var loadError: String?
    @State private var notFound = false
    @State private var attempt = 0

    init(userID: String? = nil, flow: ShelfFlow) {
        self.userID = userID
        self.flow = flow
        _app = ObservedObject(wrappedValue: flow.app)
    }

    var body: some View {
        Group {
            if let profile {
                if userID == nil {
                    ProfileView(profile: profile, isOwner: true, flow: flow) { EmptyView() }
                } else {
                    GuestProfileView(profile: profile, flow: flow) { self.profile = $0 }
                }
            } else if notFound {
                VStack(alignment: .leading) {
                    ScreenHeader(backTitle: "Назад", title: "Профиль") { flow.back() }
                    StateMessage(icon: "person.crop.circle.badge.questionmark", text: "Профиль не найден",
                                 action: ("Назад", flow.back))
                    Spacer()
                }.padding(.horizontal, 20)
            } else if let loadError {
                VStack(spacing: 16) {
                    Text(loadError).multilineTextAlignment(.center)
                    Button("Повторить") { attempt += 1 }
                    Button("Назад") {
                        if userID == nil { flow.selectTab(.catalog) } else { flow.back() }
                    }
                }.padding()
            } else {
                ProgressView("Загрузка профиля")
            }
        }
        .task(id: "\(attempt)|\(app.userID ?? "-")|\(app.dataVersion)") {
            loadError = nil
            do {
                let loaded = try await app.loadProfile(id: userID)
                try Task.checkCancellation()
                profile = loaded
            } catch ProfileError.notFound {
                notFound = true
            } catch {
                guard !Task.isCancelled, profile == nil else { return }
                loadError = (error as? APIError)?.isTransport == true
                    ? "Нет соединения с сервером. Попробуйте позже" : "Не удалось загрузить профиль. Попробуйте позже"
            }
        }
    }
}

struct GuestProfileView: View {
    let profile: UserProfile
    let flow: ShelfFlow
    let onUpdate: (UserProfile) -> Void
    @State private var confirmingBlock = false
    @State private var confirmingRemoval = false
    @State private var pendingAction: ProfileAction?
    @State private var actionError: String?

    var body: some View {
        ProfileView(profile: profile, isOwner: false, flow: flow) {
            VStack(spacing: 8) {
                friendshipButtons
                Button { flow.selectTab(.messages) } label: {
                    Label {
                        Text("Сообщение")
                    } icon: {
                        Image(systemName: "bubble.left").foregroundStyle(Palette.accent)
                    }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(ProfileColor.line) }
                }.disabled(profile.relationship == .blocked)
                Button {
                    guard flow.app.isSignedIn else { flow.requireLogin(); return }
                    if profile.relationship == .blocked { send(.unblock) }
                    else { confirmingBlock = true }
                } label: {
                    Label(profile.relationship == .blocked ? "Разблокировать" : "Заблокировать", systemImage: "nosign")
                        .font(.caption2).foregroundStyle(ProfileColor.muted).frame(minHeight: 34)
                }
                if pendingAction != nil { ProgressView() }
                if let actionError { Text(actionError).font(.footnote).foregroundStyle(Palette.rust) }
            }
            .disabled(pendingAction != nil)
            .font(.subheadline.weight(.semibold)).buttonStyle(.plain).padding(.bottom, 10)
        }
        .alert("Заблокировать пользователя \(profile.name)?", isPresented: $confirmingBlock) {
            Button("Заблокировать", role: .destructive) { send(.block) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Отправка сообщений и заявок в друзья будет недоступна.") }
        .alert("Удалить \(profile.name) из друзей?", isPresented: $confirmingRemoval) {
            Button("Удалить", role: .destructive) { send(.removeFriend) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Материалы с доступом «Только друзья» станут вам недоступны.") }
    }

    private static let requestFill = Color(red: 0.97, green: 0.78, blue: 0.68)

    @ViewBuilder private var friendshipButtons: some View {
        switch profile.relationship {
        case .none:
            wideButton("Добавить в друзья", icon: "person.badge.plus", fill: Self.requestFill) { send(.requestFriendship) }
                .accessibilityIdentifier("profile.friendRequest")
        case .requested:
            Label("Заявка отправлена", systemImage: "clock").foregroundStyle(ProfileColor.muted)
                .frame(maxWidth: .infinity, minHeight: 47)
                .background(Color(red: 0.95, green: 0.93, blue: 0.91), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityIdentifier("profile.requestSent")
            wideButton("Отменить заявку", fill: ProfileColor.peach) { send(.cancelRequest) }
                .accessibilityIdentifier("profile.friendRequest")
        case .incoming:
            wideButton("Принять заявку", icon: "person.badge.plus", fill: Self.requestFill) { send(.acceptRequest) }
                .accessibilityIdentifier("profile.friendRequest")
            wideButton("Отклонить заявку", fill: ProfileColor.peach) { send(.declineRequest) }
                .accessibilityIdentifier("profile.declineRequest")
        case .friends:
            wideButton("Удалить из друзей", icon: "person.badge.minus", fill: ProfileColor.peach) { confirmingRemoval = true }
                .accessibilityIdentifier("profile.friendRequest")
        case .blocked:
            EmptyView()
        }
    }

    private func wideButton(_ title: String, icon: String? = nil, fill: Color, action: @escaping () -> Void) -> some View {
        Button {
            guard flow.app.isSignedIn else { flow.requireLogin(); return }
            action()
        } label: {
            Label {
                Text(title)
            } icon: {
                if let icon { Image(systemName: icon).foregroundStyle(Palette.accent) }
            }
            .frame(maxWidth: .infinity, minHeight: 47)
            .background(fill, in: RoundedRectangle(cornerRadius: 13))
        }
    }

    private func send(_ action: ProfileAction) {
        guard pendingAction == nil else { return }
        pendingAction = action
        actionError = nil
        Task {
            defer { pendingAction = nil }
            do {
                let updated = try await flow.profiles.perform(action, for: profile.id)
                onUpdate(try await flow.app.loadProfile(id: updated.id))
                flow.app.dataChanged()
            } catch FriendshipError.noLongerCurrent {
                actionError = "Заявка больше не актуальна"
                if let updated = try? await flow.app.loadProfile(id: profile.id) { onUpdate(updated) }
            } catch FriendshipError.blocked {
                actionError = "Взаимодействие с этим пользователем недоступно"
            } catch {
                actionError = action.failureMessage
            }
        }
    }
}
