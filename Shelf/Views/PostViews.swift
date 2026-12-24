import SwiftUI

extension Format {
    /// "25.10.2026 09:20" in the device time zone, as on the post cards.
    static let postDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        return formatter
    }()

    /// #18379, 5.1: http and https addresses open as links; everything else stays plain text.
    static func linked(_ text: String) -> AttributedString {
        guard text.localizedCaseInsensitiveContains("http"),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return AttributedString(text) }
        var result = AttributedString()
        var position = text.startIndex
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, let range = Range(match.range, in: text),
                  text[range].lowercased().hasPrefix("http://") || text[range].lowercased().hasPrefix("https://") else { continue }
            result += AttributedString(String(text[position..<range.lowerBound]))
            var link = AttributedString(String(text[range]))
            link.link = url
            link.underlineStyle = .single
            result += link
            position = range.upperBound
        }
        return result + AttributedString(String(text[position...]))
    }

    static func members(_ value: Int) -> String { count(value, "участник", "участника", "участников") }
}

/// Android drawable converted to a vector asset (see Assets.xcassets).
struct Icon: View {
    let name: String
    var size: CGFloat = 20
    var body: some View {
        Image(name).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Initials in a circle: "АЛ" for "Анна Лебедева", "M" for "masha".
struct InitialsAvatar: View {
    let name: String
    var size: CGFloat = 32

    private var initials: String {
        let words = name.split(separator: " ").prefix(2)
        return words.map { String($0.prefix(1)) }.joined().uppercased()
    }

    var body: some View {
        Text(initials).font(.system(size: size * 0.38)).foregroundStyle(Palette.accent)
            .frame(width: size, height: size).background(ProfileColor.peach, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Square community picture; the API has no community images yet, so it is always the standard one.
struct CommunityAvatar: View {
    var size: CGFloat = 40
    var body: some View {
        Icon(name: "community_not_found_and_standard_avatar", size: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.25))
    }
}

/// Catalog object attached to a post: "Объект каталога · Книги / Название ›".
struct PostObjectRow: View {
    let object: PostObject
    var category: String?
    var onRemove: (() -> Void)?
    var open: () -> Void = {}

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                ObjectCover(url: object.imageURL, title: object.title, width: 52, height: 66)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Объект каталога" + (category.map { " " + $0 } ?? "")).font(.caption2).foregroundStyle(Palette.accent)
                    Text(object.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if let average = object.ratingAverage {
                        Label(Format.rating(average) + " Полка", systemImage: "star").font(.caption2)
                            .foregroundStyle(ProfileColor.muted)
                    }
                }
                Spacer(minLength: 4)
                if let onRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(.footnote).foregroundStyle(ProfileColor.muted).frame(width: 36, height: 36)
                    }.accessibilityLabel("Убрать объект")
                } else {
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(ProfileColor.muted)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ProfileColor.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PostImage: View {
    let url: URL
    let open: () -> Void

    var body: some View {
        // A fixed frame holds the image: scaledToFill draws beyond it, and without the frame, the clip and
        // `allowsHitTesting(false)` the overflow took taps meant for the community and author above.
        Color.clear.frame(maxWidth: .infinity).frame(height: 210)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil {
                        Label("Изображение недоступно", systemImage: "lock").font(.footnote).foregroundStyle(ProfileColor.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(ShelfColor.selected)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(ShelfColor.selected)
                    }
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .onTapGesture(perform: open)
            .accessibilityElement().accessibilityLabel("Изображение публикации").accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("post.image")
    }
}

/// Post card as in "#18379 · 29 · Карточка публикации": community, author, text, image, object, comments.
struct PostCard: View {
    let post: Post
    let flow: ShelfFlow
    var canDelete = false
    var showsCommunity = true
    var fullText = false
    var onDelete: () -> Void = {}
    @State private var expanded = false
    @State private var overflows = false
    /// Lists carry at most 300 characters of a post; the rest is read when the card is expanded.
    @State private var wholeText: String?
    @State private var loadingText = false
    @State private var showsImage = false

    private var isShortened: Bool { !fullText && post.text.hasSuffix("...") && post.text.unicodeScalars.count >= 300 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if showsCommunity {
                    Button { flow.show(.community(id: post.communityID)) } label: {
                        HStack(spacing: 10) {
                            CommunityAvatar(size: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(post.communityName ?? "Сообщество").font(.subheadline).lineLimit(1)
                                Text("Открытое сообщество").font(.caption2).foregroundStyle(ProfileColor.muted)
                            }
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("post.community")
                }
                Spacer(minLength: 0)
                if canDelete {
                    Menu {
                        Button(role: .destructive, action: onDelete) { Label("Удалить публикацию", systemImage: "trash") }
                    } label: {
                        Icon(name: "feed_post_menu", size: 20).frame(width: 40, height: 36)
                    }
                    .accessibilityLabel("Действия с публикацией").accessibilityIdentifier("post.menu")
                }
            }
            Button { flow.openProfile(id: post.author.id) } label: {
                HStack(spacing: 8) {
                    InitialsAvatar(name: post.author.name, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(post.author.name).font(.footnote)
                        Text(Format.postDate.string(from: post.createdAt)).font(.caption2).foregroundStyle(ProfileColor.muted)
                    }
                }
            }.buttonStyle(.plain).accessibilityIdentifier("post.author")

            if !post.text.isEmpty {
                let text = Text(Format.linked(expanded ? wholeText ?? post.text : post.text)).font(.body)
                text.lineLimit(fullText || expanded ? nil : 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        // The second view is chosen only when the whole text does not fit into six lines.
                        if !fullText && !expanded {
                            ViewThatFits(in: .vertical) {
                                text.frame(maxWidth: .infinity, alignment: .leading).hidden()
                                Color.clear.onAppear { overflows = true }
                            }
                        }
                    }
                if !fullText && !expanded && (overflows || isShortened) {
                    Button(loadingText ? "Загружаем…" : "Показать полностью") { Task { await expand() } }
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.accent).disabled(loadingText)
                        .accessibilityIdentifier("post.expand")
                }
            }
            if let url = post.imageURL {
                PostImage(url: url) { showsImage = true }
            }
            if let object = post.object {
                PostObjectRow(object: object) { flow.show(.object(id: object.id)) }
            }
            Rectangle().fill(ProfileColor.line).frame(height: 0.8)
            HStack {
                Spacer()
                Button { flow.show(.post(id: post.id)) } label: {
                    HStack(spacing: 5) {
                        Icon(name: "feed_comment", size: 17)
                        Text(String(post.commentCount)).font(.caption).foregroundStyle(ProfileColor.muted)
                    }.frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Format.count(post.commentCount, "комментарий", "комментария", "комментариев"))
                .accessibilityIdentifier("post.comments")
            }
        }
        .padding(16)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(ProfileColor.line) }
        .contentShape(Rectangle())
        .onTapGesture { if !fullText { flow.show(.post(id: post.id)) } }
        .fullScreenCover(isPresented: $showsImage) {
            if let url = post.imageURL { FullImageView(url: url, caption: post.author.name) }
        }
    }

    private func expand() async {
        if isShortened && wholeText == nil {
            loadingText = true
            defer { loadingText = false }
            do {
                wholeText = try await flow.app.communities.post(id: post.id).text
            } catch {
                flow.app.notify(CommunityMessages.text(for: error, fallback: "Не удалось загрузить текст публикации. Попробуйте позже"), error: true)
                return
            }
        }
        expanded = true
    }
}

/// "#18379 · 32 · Полноэкранный просмотр изображений" with one image.
struct FullImageView: View {
    let url: URL
    let caption: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.17, green: 0.13, blue: 0.11).ignoresSafeArea()
            AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { ProgressView().tint(.white) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.title3).foregroundStyle(.white).frame(width: 48, height: 48)
            }
            .accessibilityLabel("Закрыть").padding(.leading, 8)
            Text(caption).font(.footnote).foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 24)
        }
    }
}

/// Card dialog over a dimmed page, as "Удалить публикацию?" and "Отменить публикацию?" in the mockups.
struct ConfirmDialog: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    var message: String?
    let confirm: String
    var cancel = "Отмена"
    let action: () -> Void

    func body(content: Content) -> some View {
        content.overlay {
            if isPresented {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea().onTapGesture { isPresented = false }
                    VStack(alignment: .leading, spacing: 14) {
                        Text(title).font(.title3.weight(.semibold))
                        if let message { Text(message).font(.subheadline).foregroundStyle(ProfileColor.muted) }
                        // The action runs first: closing resets the state that tells it what to delete.
                        Button(confirm) { action(); isPresented = false }
                            .buttonStyle(DangerButtonStyle(height: 48)).accessibilityIdentifier("confirm")
                        Button(cancel) { isPresented = false }.buttonStyle(SoftButtonStyle(height: 48))
                    }
                    .padding(22).background(ProfileColor.background, in: RoundedRectangle(cornerRadius: 22))
                    .shadow(color: .black.opacity(0.08), radius: 20, y: 6)
                    .padding(.horizontal, 24).frame(maxWidth: 440)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

extension View {
    func confirmDialog(_ isPresented: Binding<Bool>, title: String, message: String? = nil, confirm: String,
                       cancel: String = "Отмена", action: @escaping () -> Void) -> some View {
        modifier(ConfirmDialog(isPresented: isPresented, title: title, message: message, confirm: confirm, cancel: cancel, action: action))
    }
}

extension View {
    /// Pull to refresh that finishes its requests: SwiftUI cancels the refresh task when the page redraws
    /// during loading, and a cancelled request left the old posts on screen.
    func refreshes(_ action: @escaping @MainActor () async -> Void) -> some View {
        refreshable { await Task { await action() }.value }
    }
}

/// Paged list state shared by the feed, community posts and comments.
struct Paged<Item: Identifiable> {
    var items: [Item] = []
    var cursor: String?
    var loaded = false
    var loading = false
    var failed = false

    mutating func apply(_ page: [Item], next: String?, reset: Bool) {
        if reset { items = [] }
        let known = Set(items.map(\.id))
        items.append(contentsOf: page.filter { !known.contains($0.id) })
        cursor = next
        loaded = true
        failed = false
    }
}
