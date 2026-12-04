import SwiftUI

/// A user's collections (L02). Visitors see only the collections their access allows, without
/// visibility labels; the owner can create a collection and sees each level.
struct CollectionsView: View {
    let userID: String
    let isOwner: Bool
    let flow: ShelfFlow
    @ObservedObject private var app: AppModel

    private enum LoadState { case loading, ready, denied, failed }
    @State private var state = LoadState.loading
    @State private var items: [ProfileCollection] = []
    @State private var total: Int?
    @State private var nextCursor: String?
    @State private var loadingMore = false
    @State private var moreFailed = false

    init(userID: String, isOwner: Bool, flow: ShelfFlow) {
        self.userID = userID
        self.isOwner = isOwner
        self.flow = flow
        _app = ObservedObject(wrappedValue: flow.app)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: flow.back) {
                    Image(systemName: "arrow.left").foregroundStyle(Palette.accent)
                        .frame(width: 38, height: 38).background(ProfileColor.peach, in: Circle())
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Назад")
                Text("Коллекции").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let total { Text(String(total)).font(.subheadline).foregroundStyle(ProfileColor.muted) }
            }.padding(.vertical, 3)

            GeometryReader { area in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if isOwner {
                            Text("Ваши коллекции").font(.footnote).foregroundStyle(ProfileColor.muted)
                                .padding(.vertical, 18)
                        }
                        ForEach(items) { collection in
                            Button { flow.show(.collection(id: collection.id)) } label: { collectionRow(collection) }
                                .buttonStyle(.plain).accessibilityIdentifier("collections.row." + collection.name)
                            Rectangle().fill(ProfileColor.line).frame(height: 0.8)
                        }
                        switch state {
                        case .loading:
                            ProgressView("Загрузка коллекций").frame(maxWidth: .infinity).padding()
                        case .denied:
                            notice("Список коллекций недоступен")
                        case .failed:
                            notice("Не удалось загрузить данные. Попробуйте позже")
                            Button("Повторить") { Task { await load() } }
                                .foregroundStyle(Palette.accent).frame(maxWidth: .infinity, minHeight: 44)
                        case .ready:
                            if items.isEmpty {
                                Text(isOwner ? "У вас пока нет коллекций" : "Нет доступных коллекций")
                                    .font(.subheadline).foregroundStyle(ProfileColor.muted)
                                    .frame(maxWidth: .infinity).padding(.top, area.size.height * 0.24)
                            }
                            if moreFailed {
                                notice("Не удалось загрузить коллекции")
                                Button("Повторить") { Task { await loadMore() } }
                                    .foregroundStyle(Palette.accent).frame(maxWidth: .infinity, minHeight: 44)
                            } else if nextCursor != nil {
                                ShowMoreButton(loading: loadingMore) { Task { await loadMore() } }.padding(.vertical, 12)
                            }
                            if isOwner {
                                Button { flow.show(.createCollection(objectID: nil)) } label: {
                                    Label("Создать коллекцию", systemImage: "plus")
                                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.accent)
                                        .padding(.horizontal, 18).frame(minHeight: 40)
                                        .background(ProfileColor.peach, in: Capsule())
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 20)
                                .accessibilityIdentifier("collections.create")
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden, axes: .vertical)
            }
        }
        .padding(.horizontal, 20).frame(maxWidth: 580).frame(maxWidth: .infinity)
        .foregroundStyle(Palette.ink).buttonStyle(.plain)
        .background(ProfileColor.background.ignoresSafeArea())
        .task(id: "\(userID)|\(app.userID ?? "-")|\(app.dataVersion)") { await load() }
    }

    private func collectionRow(_ collection: ProfileCollection) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(collection.name).font(.subheadline.weight(.medium))
                    Spacer(minLength: 0)
                    if isOwner, let visibility = collection.visibility {
                        Text(visibility.title).font(.caption2).foregroundStyle(ProfileColor.muted)
                    }
                }
                Text(Format.date.string(from: collection.date)).font(.caption).foregroundStyle(ProfileColor.muted)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .foregroundStyle(ProfileColor.muted).accessibilityHidden(true)
        }
        .padding(.vertical, 12).padding(.trailing, 4)
        .frame(minHeight: 62).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(.subheadline).padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ProfileColor.background, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
            .padding(.vertical, 12)
    }

    private func load() async {
        if items.isEmpty { state = .loading }
        do {
            let page = try await app.collections.collections(ownerID: userID, cursor: nil, limit: 20)
            try Task.checkCancellation()
            items = page.items
            total = page.total
            nextCursor = page.nextCursor
            moreFailed = false
            state = .ready
        } catch let error as APIError where error.status == 403 || error.status == 404 {
            items = []
            total = nil
            nextCursor = nil
            state = .denied
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }

    private func loadMore() async {
        guard let cursor = nextCursor, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await app.collections.collections(ownerID: userID, cursor: cursor, limit: 20)
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            nextCursor = page.nextCursor
            moreFailed = false
        } catch {
            moreFailed = true
        }
    }
}
