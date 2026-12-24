import SwiftUI

/// Colours sampled from the catalog and collection mockups.
enum ShelfColor {
    static let primary = Color(red: 230/255, green: 128/255, blue: 74/255)
    static let soft = Color(red: 1, green: 236/255, blue: 225/255)
    static let selected = Color(red: 1, green: 238/255, blue: 228/255)
    static let card = Color.white
    static let successBackground = Color(red: 240/255, green: 245/255, blue: 238/255)
    static let successText = Color(red: 70/255, green: 108/255, blue: 78/255)
    static let errorBackground = Color(red: 1, green: 243/255, blue: 238/255)
    static let errorBorder = Color(red: 236/255, green: 196/255, blue: 180/255)
    static let disabled = Color(red: 238/255, green: 224/255, blue: 216/255)
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(enabled ? .white : ProfileColor.muted)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(enabled ? ShelfColor.primary : ShelfColor.disabled, in: RoundedRectangle(cornerRadius: 13))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct SoftButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.accent)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(ShelfColor.soft, in: RoundedRectangle(cornerRadius: 13))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Filled button for deleting and rejecting. The size and fill belong to the label, so the whole button reacts to
/// a tap: a `.frame` or `.background` put on the `Button` itself leaves only its text tappable.
struct DangerButtonStyle: ButtonStyle {
    var color = Palette.rust
    var height: CGFloat = 50
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(color, in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Small button sized by its text, tappable over its whole fill; without a fill it is a text link with a larger tap area.
struct CompactButtonStyle: ButtonStyle {
    var fill = Color.clear
    var font: Font?
    var padding: CGFloat = 12
    var height: CGFloat = 44
    var radius: CGFloat = 10
    var wide = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(font)
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, padding).frame(maxWidth: wide ? .infinity : nil, minHeight: height)
            .background(fill, in: RoundedRectangle(cornerRadius: radius))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// "← Лента" link above a large page title.
struct ScreenHeader: View {
    var backTitle: String?
    let title: String
    var trailing: String? = nil
    var back: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let backTitle {
                Button(action: back) {
                    Label(backTitle, systemImage: "arrow.left").font(.subheadline)
                        .labelStyle(.titleAndIcon).frame(minHeight: 30)
                }
                .buttonStyle(.plain).foregroundStyle(Palette.accent)
                .accessibilityLabel("Назад: " + backTitle)
                .accessibilityIdentifier("back")
            }
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 27, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let trailing { Text(trailing).font(.footnote).foregroundStyle(ProfileColor.muted) }
            }
        }
        .padding(.top, backTitle == nil ? 16 : 8)
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var id = "search"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(ProfileColor.muted)
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(ProfileColor.muted))
                .focused($focused).submitLabel(.search).autocorrectionDisabled()
                .accessibilityLabel(prompt).accessibilityIdentifier(id)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(ProfileColor.muted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
            }
        }
        .font(.subheadline)
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(minHeight: 52)
        .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(focused ? Palette.accent : ProfileColor.line) }
    }
}

/// Object image with the standard placeholder when there is no image or it fails to load.
struct ObjectCover: View {
    let url: URL?
    let title: String
    var width: CGFloat = 46
    var height: CGFloat = 62

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { placeholder }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [ProfileColor.cover, ProfileColor.peach], startPoint: .top, endPoint: .bottom)
            Text(title.prefix(14).uppercased()).font(.system(size: max(7, width / 7), weight: .bold))
                .foregroundStyle(Palette.secondary).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(4)
        }
    }
}

enum Format {
    static func rating(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// 1 объект, 2 объекта, 5 объектов.
    static func count(_ value: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = value % 100, units = value % 10
        let word = (11...14).contains(tens) ? many : units == 1 ? one : (2...4).contains(units) ? few : many
        return "\(value) \(word)"
    }

    static func objects(_ value: Int) -> String { count(value, "объект", "объекта", "объектов") }

    static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = .gmt
        formatter.dateFormat = "d MMMM yyyy"
        return formatter
    }()
}

/// "☆ 8,8 Полка" or "Нет оценок"; an unavailable average is not shown as zero.
struct RatingLine: View {
    let rating: RatingState

    var body: some View {
        switch rating {
        case .summary(let summary) where summary.average != nil && summary.count > 0:
            Label(Format.rating(summary.average!) + " Полка", systemImage: "star")
                .font(.caption).foregroundStyle(Palette.accent).labelStyle(.titleAndIcon)
        case .summary:
            Text("Нет оценок").font(.caption).foregroundStyle(ProfileColor.muted)
        case .unavailable:
            Text("Оценка Полки недоступна").font(.caption).foregroundStyle(ProfileColor.muted)
        }
    }
}

struct CategoryLabel: View {
    let name: String?
    var body: some View {
        if let name {
            Text(name.uppercased()).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
        }
    }
}

/// Catalog card: cover, category, title and the Полка average.
struct ObjectCard<Accessory: View>: View {
    let object: CatalogObject
    let category: String?
    var highlighted = false
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 14) {
            ObjectCover(url: object.imageURL, title: object.title, width: 46, height: 66)
            VStack(alignment: .leading, spacing: 4) {
                CategoryLabel(name: category)
                Text(object.title).font(.headline.weight(.semibold)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                RatingLine(rating: object.rating)
            }
            Spacer(minLength: 0)
            accessory()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? ShelfColor.selected : ShelfColor.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(highlighted ? ProfileColor.peach : ProfileColor.line) }
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

extension ObjectCard where Accessory == EmptyView {
    init(object: CatalogObject, category: String?) {
        self.init(object: object, category: category) { EmptyView() }
    }
}

struct RadioMark: View {
    let selected: Bool
    var disabled = false
    var body: some View {
        ZStack {
            Circle().strokeBorder(selected ? ShelfColor.primary : ProfileColor.line, lineWidth: 1.5)
            if selected { Circle().fill(ShelfColor.primary).padding(5) }
        }
        .frame(width: 22, height: 22).opacity(disabled ? 0.45 : 1).accessibilityHidden(true)
    }
}

/// Selectable card used for collections, statuses and visibility levels.
struct ChoiceCard: View {
    let title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                RadioMark(selected: selected).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(ProfileColor.muted) }
                }
                Spacer(minLength: 0)
                if let trailing { Text(trailing).font(.caption2).foregroundStyle(ProfileColor.muted) }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? ShelfColor.selected : ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? ShelfColor.primary : ProfileColor.line) }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Icon in a peach circle with a message and an optional action, for empty states and missing data.
struct StateMessage: View {
    let icon: String
    let text: String
    var detail: String? = nil
    var bold = false
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.title3).foregroundStyle(Palette.accent)
                .frame(width: 64, height: 64).background(ProfileColor.peach, in: Circle())
            Text(text).font(bold ? .headline : .subheadline).foregroundStyle(bold ? Palette.ink : ProfileColor.muted)
            if let detail { Text(detail).font(.footnote).foregroundStyle(ProfileColor.muted) }
            if let action {
                Button(action.title, action: action.run).buttonStyle(SoftButtonStyle(height: 48)).padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

/// Red-tinted message with "Повторить", as in "Каталог — ошибка загрузки".
struct ErrorBox: View {
    let text: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            Text(text).font(.subheadline).foregroundStyle(Palette.rust)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(ShelfColor.errorBackground, in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ShelfColor.errorBorder) }
            if let retry {
                Button("Повторить", action: retry)
                    .buttonStyle(CompactButtonStyle(fill: ShelfColor.soft, font: .subheadline.weight(.semibold), padding: 16, height: 38, radius: 19))
            }
        }
        .padding(.vertical, 12)
    }
}

struct InfoBox: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(ShelfColor.successText)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(ShelfColor.successBackground, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ShelfColor.successText.opacity(0.15)) }
    }
}

struct NoticeBanner: View {
    let notice: Notice
    var body: some View {
        Label(notice.text, systemImage: notice.isError ? "exclamationmark.circle" : "checkmark")
            .font(.subheadline).labelStyle(.titleAndIcon)
            .foregroundStyle(notice.isError ? Palette.rust : ShelfColor.successText)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(notice.isError ? ShelfColor.errorBackground : ShelfColor.successBackground,
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(notice.isError ? ShelfColor.errorBorder : ShelfColor.successText.opacity(0.15)) }
            .accessibilityIdentifier("notice")
    }
}

struct ShowMoreButton: View {
    let loading: Bool
    let action: () -> Void
    var body: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Button("Показать ещё", action: action).buttonStyle(SoftButtonStyle(height: 46))
                .accessibilityIdentifier("showMore")
        }
    }
}

/// Section card used on the object page ("Моя оценка", "Мой статус").
struct PanelCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(ProfileColor.line) }
    }
}

/// Phone-width column used by the new pages, consistent with the existing profile pages.
struct PageColumn<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16, content: content)
                .padding(.horizontal, 20).padding(.bottom, 28)
                .frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        // Content scrolls under an opaque status bar, as on the profile pages.
        .overlay(alignment: .top) {
            Color.clear.frame(height: 0)
                .background(ProfileColor.background.ignoresSafeArea(edges: .top))
        }
    }
}
