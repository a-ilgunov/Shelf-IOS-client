import SwiftUI

enum ProfileColor {
    static let background = Color(red: 1, green: 0.977, blue: 0.962)
    static let muted = Color(red: 0.50, green: 0.44, blue: 0.41)
    static let peach = Color(red: 1, green: 0.91, blue: 0.86)
    static let cover = Color(red: 0.95, green: 0.84, blue: 0.77)
    static let line = Color(red: 0.92, green: 0.86, blue: 0.82)
    static let initials = [
        Color(red: 0.91, green: 0.84, blue: 0.79), Color(red: 0.85, green: 0.89, blue: 0.84),
        Color(red: 0.95, green: 0.82, blue: 0.77), Color(red: 0.85, green: 0.88, blue: 0.90),
        Color(red: 0.90, green: 0.86, blue: 0.92)
    ]
}

struct ProfileView<Actions: View>: View {
    let profile: UserProfile
    let isOwner: Bool
    let flow: ShelfFlow
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    actions()
                    if profile.isPrivate {
                        Text("Этот профиль является приватным").font(.footnote).foregroundStyle(ProfileColor.muted)
                            .padding(.top, 4).accessibilityIdentifier("profile.private")
                    } else {
                        sections
                    }
                    if isOwner { AdminEntry(flow: flow) }
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Palette.ink)
        .background(ProfileColor.background.ignoresSafeArea())
    }

    @ViewBuilder private var sections: some View {
        Button {
            flow.show(.friends(userID: profile.id, isOwner: isOwner))
        } label: {
            sectionHeading("Друзья", count: profile.friends?.total)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(profile.friends == nil)
        if let friends = profile.friends {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 5),
                      alignment: .leading, spacing: 8) {
                ForEach(Array(friends.preview.enumerated()), id: \.element.id) { index, friend in
                    Button {
                        flow.openProfile(id: friend.id)
                    } label: {
                        VStack(spacing: 6) {
                            initial(friend.name, index: index)
                            Text(friend.name).font(.caption2).foregroundStyle(ProfileColor.muted).lineLimit(1)
                        }
                        .frame(width: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(friend.name)
                    .accessibilityIdentifier("profile.friend." + friend.id)
                }
            }
        } else {
            missingSection(.friends, hidden: "Список друзей скрыт настройками приватности", failed: "Не удалось загрузить список друзей")
        }
        divider
        Button {
            flow.show(.communities(userID: profile.id, isOwner: isOwner))
        } label: {
            sectionHeading("Сообщества", count: profile.communities?.total)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        if let communities = profile.communities {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(communities.preview.enumerated()), id: \.element.id) { index, community in
                    Button { flow.show(.community(id: community.id)) } label: {
                        CommunityRow(community: community, index: index).frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        } else {
            missingSection(.communities, hidden: "Список сообществ скрыт настройками приватности", failed: "Не удалось загрузить список сообществ")
        }
        divider
        Button {
            flow.show(.collections(userID: profile.id, isOwner: isOwner))
        } label: {
            sectionHeading("Коллекции", count: profile.collections?.total)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(profile.collections == nil)
        if let collections = profile.collections {
            HStack(alignment: .top, spacing: 12) {
                ForEach(collections.preview) { collection in
                    Button { flow.show(.collection(id: collection.id)) } label: { collectionCard(collection) }
                        .buttonStyle(.plain).accessibilityIdentifier("profile.collection." + collection.name)
                }
            }
        } else {
            missingSection(.collections, hidden: "Список коллекций недоступен", failed: "Не удалось загрузить список коллекций")
        }
    }

    private func missingSection(_ part: ProfilePart, hidden: String, failed: String) -> some View {
        let unavailable = profile.unavailable.contains(part)
        return HStack(spacing: 12) {
            Text(unavailable ? failed : hidden).font(.footnote).foregroundStyle(ProfileColor.muted)
            if unavailable {
                Button("Повторить") { flow.app.dataChanged() }
                    .buttonStyle(CompactButtonStyle(font: .footnote.weight(.semibold), padding: 4, height: 36))
            }
        }.padding(.vertical, 4)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                if isOwner { flow.selectTab(.catalog) } else { flow.back() }
            } label: {
                Image(systemName: "arrow.left").frame(width: 38, height: 38)
                    .background(ProfileColor.peach, in: Circle()).frame(width: 44, height: 44)
            }.accessibilityLabel("Назад")
            Text(isOwner ? "Профиль" : "Профиль " + profile.name)
                .font(.headline).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            if isOwner {
                Menu {
                    Button("Заблокированные пользователи", systemImage: "nosign") { flow.show(.blockedUsers) }
                        .accessibilityIdentifier("profile.blocked")
                    Button("Выйти", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive,
                           action: flow.signOut).accessibilityIdentifier("logout")
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .frame(width: 38, height: 38)
                        .background(ProfileColor.peach, in: RoundedRectangle(cornerRadius: 10))
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Меню профиля").accessibilityIdentifier("profile.menu")
            }
        }
        .buttonStyle(.plain).foregroundStyle(Palette.accent)
        .padding(.horizontal, 17).padding(.vertical, 3)
        .frame(maxWidth: 580)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 18).fill(ProfileColor.cover)
                .aspectRatio(3.02, contentMode: .fit)
            HStack(alignment: .bottom) {
                Image(systemName: "person").font(.system(size: 30, weight: .light))
                    .foregroundStyle(Palette.accent).frame(width: 80, height: 80)
                    .background(ProfileColor.peach, in: Circle()).padding(4)
                    .background(ProfileColor.background, in: Circle()).accessibilityHidden(true)
                Spacer()
                if isOwner {
                    Label("Ваш профиль", systemImage: "person").font(.caption2)
                        .foregroundStyle(ProfileColor.muted).padding(.bottom, 14)
                } else if profile.relationship == .friends {
                    Label("У вас в друзьях", systemImage: "checkmark").font(.caption2)
                        .foregroundStyle(Palette.accent).padding(.bottom, 14)
                }
            }.padding(.leading, 10).padding(.top, -42)
            Text(profile.name).font(.system(size: 27, weight: .bold)).padding(.top, 6)
            if !profile.bio.isEmpty {
                Text(profile.bio).font(.footnote).foregroundStyle(ProfileColor.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 7)
            }
        }.padding(.bottom, isOwner ? 25 : 14)
    }

    private func sectionHeading(_ title: String, count: Int?) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.headline)
            if let count { Text(String(count)).font(.subheadline).foregroundStyle(ProfileColor.muted) }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .foregroundStyle(ProfileColor.muted).padding(.trailing, 6).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var divider: some View {
        Rectangle().fill(ProfileColor.line).frame(height: 0.8).padding(.top, 18).padding(.bottom, 5)
    }

    private func initial(_ name: String, index: Int) -> some View {
        let colors = ProfileColor.initials
        return Text(String(name.prefix(1))).font(.headline.weight(.medium)).frame(width: 44, height: 44)
            .background(colors[index % colors.count], in: Circle()).accessibilityHidden(true)
    }

    private func collectionCard(_ collection: ProfileCollection) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(collection.name).font(.subheadline.weight(.semibold))
            if isOwner, let visibility = collection.visibility {
                Label(visibility.title, systemImage: visibility.symbol)
                    .font(.caption2).foregroundStyle(ProfileColor.muted)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(ProfileColor.line) }
    }
}
