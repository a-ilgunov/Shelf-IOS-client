import SwiftUI

/// "Создание сообщества" (O01) and "Управление — Настройки, владелец" with deletion (O04, O05), limited to the
/// fields of the API: name and who can publish.
struct CommunityFormView: View {
    let communityID: String?
    let flow: ShelfFlow
    @State private var community: Community?
    @State private var name = ""
    @State private var policy = PostingPolicy.allMembers
    @State private var nameError: String?
    @State private var error: String?
    @State private var busy = false
    @State private var section = Section.settings
    @State private var confirmation = ""
    @State private var loadFailed = false

    private enum Section { case settings, delete }

    private var editing: Bool { communityID != nil }
    private var page: ShelfPage { communityID.map { .manageCommunity(id: $0) } ?? .createCommunity }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: page), title: editing ? "Управление сообществом" : "Создать сообщество",
                         back: flow.back)
            if editing {
                if let community {
                    summary(community)
                    if section == .settings { settings } else { deletion(community) }
                } else if loadFailed {
                    ErrorBox(text: "Не удалось загрузить данные. Попробуйте позже") { Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            } else {
                settings
            }
        }
        .task { await load() }
    }

    private func summary(_ community: Community) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CommunityAvatar(size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(community.name).font(.headline)
                    Text("Открытое сообщество" + (community.memberCount.map { " · " + Format.members($0) } ?? ""))
                        .font(.caption).foregroundStyle(ProfileColor.muted)
                }
            }
            Text("Ваша роль: Владелец").font(.caption).foregroundStyle(ProfileColor.muted)
            Rectangle().fill(ProfileColor.line).frame(height: 0.8)
            ForEach([(Section.settings, "Настройки"), (Section.delete, "Удаление сообщества")], id: \.1) { item, title in
                Button(title) { section = item; error = nil }
                    .font(.subheadline).foregroundStyle(section == item ? Palette.accent : ProfileColor.muted)
                    .buttonStyle(.plain).accessibilityIdentifier(item == .settings ? "manage.settings" : "manage.delete")
            }
            Rectangle().fill(ProfileColor.line).frame(height: 0.8)
        }
    }

    @ViewBuilder private var settings: some View {
        if let error { ErrorBox(text: error).accessibilityIdentifier("community.error") }
        FormField(title: "Название сообщества", required: true, error: nameError) {
            TextField("", text: $name, prompt: Text("Введите название (3–64 символа)").foregroundColor(ProfileColor.muted))
                .accessibilityIdentifier("community.nameField")
        } counter: { "\(name.count) / 64" }
        .onChange(of: name) { nameError = nil }
        Text("Кто может публиковать *").font(.subheadline.weight(.medium))
        VStack(spacing: 10) {
            ForEach(PostingPolicy.allCases, id: \.self) { option in
                ChoiceCard(title: option.title, selected: policy == option) { policy = option }
                    .accessibilityIdentifier("policy." + option.rawValue)
            }
        }
        Text("Выберите «Только владелец», если хотите вести персональный канал.").font(.caption).foregroundStyle(ProfileColor.muted)
        Button(busy ? "Сохраняем…" : editing ? "Сохранить" : "Создать") { Task { await save() } }
            .buttonStyle(PrimaryButtonStyle()).disabled(busy).accessibilityIdentifier("community.save")
        if !editing { Button("Отмена", action: flow.back).buttonStyle(SoftButtonStyle()) }
    }

    private func deletion(_ community: Community) -> some View {
        VStack(spacing: 16) {
            Icon(name: "triangle_alert", size: 30).frame(width: 60, height: 60).background(ProfileColor.peach, in: Circle())
            Text("Сообщество, все его публикации и комментарии будут удалены без возможности восстановления")
                .font(.title3).multilineTextAlignment(.center)
            TextField("", text: $confirmation, prompt: Text("Введите название сообщества для подтверждения").foregroundColor(ProfileColor.muted))
                .font(.subheadline).padding(14)
                .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
                .accessibilityIdentifier("delete.confirmation")
            if let error { ErrorBox(text: error) }
            Button("Удалить сообщество") { Task { await delete() } }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(confirmation.trimmed == community.name ? Palette.rust : ShelfColor.disabled, in: RoundedRectangle(cornerRadius: 13))
                .buttonStyle(.plain).disabled(confirmation.trimmed != community.name || busy)
                .accessibilityIdentifier("delete.submit")
        }
        .padding(.top, 12)
    }

    private func load() async {
        guard let communityID, community == nil else { return }
        do {
            let loaded = try await flow.app.communities.community(id: communityID)
            community = loaded
            name = loaded.name
            policy = loaded.postingPolicy
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    private func save() async {
        let trimmed = name.trimmed
        guard CommunityLimits.name.contains(trimmed.count) else {
            nameError = "Название должно содержать от 3 до 64 символов"
            return
        }
        busy = true
        defer { busy = false }
        do {
            if let community {
                self.community = try await flow.app.communities.update(
                    id: community.id, name: trimmed == community.name ? nil : trimmed,
                    policy: policy == community.postingPolicy ? nil : policy)
                flow.app.notify("Изменения сохранены")
                flow.app.dataChanged()
            } else {
                let created = try await flow.app.communities.create(name: trimmed, policy: policy)
                flow.app.notify("Сообщество создано")
                flow.app.dataChanged()
                flow.replace(with: .community(id: created.id))
            }
            error = nil
        } catch let api as APIError where api.code == "COMMUNITY_NAME_TAKEN" || api.code == "VALIDATION_FAILED" {
            nameError = api.code == "VALIDATION_FAILED" ? "Название должно содержать от 3 до 64 символов"
                : "Сообщество с таким названием уже существует"
        } catch {
            self.error = CommunityMessages.text(for: error, fallback: editing ? "Не удалось сохранить изменения. Попробуйте позже"
                                                                             : "Не удалось создать сообщество. Попробуйте позже")
        }
    }

    private func delete() async {
        guard let community else { return }
        busy = true
        defer { busy = false }
        do {
            try await flow.app.communities.delete(id: community.id)
            flow.app.notify("Сообщество удалено")
            flow.app.dataChanged()
            flow.back {
                switch $0 {
                case .community, .manageCommunity, .post, .createPost: false
                default: true
                }
            }
        } catch {
            self.error = CommunityMessages.text(for: error, fallback: "Не удалось удалить сообщество. Попробуйте позже")
        }
    }
}
