import PhotosUI
import SwiftUI

/// Picked image prepared for upload: JPEG, PNG, WebP and GIF go as is, anything else (HEIC) is converted to JPEG.
enum ImageUpload {
    static func file(from data: Data, limit: Int) -> Result<UploadFile, ImageUploadError> {
        var data = data
        var type = mimeType(of: data)
        if type == nil, let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.9) {
            data = jpeg
            type = "image/jpeg"
        }
        guard let type else { return .failure(.format) }
        guard data.count <= limit else { return .failure(.size) }
        let ext = type.replacingOccurrences(of: "image/", with: "").replacingOccurrences(of: "jpeg", with: "jpg")
        return .success(UploadFile(fileName: "image." + ext, mimeType: type, data: data))
    }

    private static func mimeType(of data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "image/gif" }
        if bytes.count >= 12, bytes.starts(with: [0x52, 0x49, 0x46, 0x46]), Array(bytes[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return "image/webp" }
        return nil
    }
}

enum ImageUploadError: Error {
    case format, size

    var text: String {
        switch self {
        case .format: "Неподдерживаемый формат изображения"
        case .size: "Размер файла более 10 МБ"
        }
    }
}

/// Image button with preview and removal, as "Добавить изображение" in the post and submission forms.
struct ImagePickerField: View {
    @Binding var image: UploadFile?
    var hint = "Одно изображение JPEG, PNG, WebP или GIF, не более 10 МБ"
    @State private var pick: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image, let preview = UIImage(data: image.data) {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: preview).resizable().scaledToFill().frame(width: 120, height: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button { self.image = nil; pick = nil } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Palette.ink)
                            .frame(width: 28, height: 28).background(.white.opacity(0.9), in: Circle())
                    }
                    .buttonStyle(.plain).padding(4).accessibilityLabel("Удалить изображение")
                }
            }
            PhotosPicker(selection: $pick, matching: .images) {
                Text(image == nil ? "Добавить изображение" : "Заменить изображение")
            }
            .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("image.pick")
            Text(hint).font(.caption2).foregroundStyle(ProfileColor.muted)
            if let error { ErrorBox(text: error) }
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    error = "Повреждённое изображение"; return
                }
                switch ImageUpload.file(from: data, limit: CommunityLimits.imageBytes) {
                case .success(let file): image = file; error = nil
                case .failure(let failure): error = failure.text
                }
            }
        }
    }
}

/// "#18377 · 02 · Создание публикации" limited to the API: text, one image, one catalog object (O10).
struct PostFormView: View {
    let communityID: String
    let communityName: String
    let flow: ShelfFlow
    @State private var post = NewPost()
    @State private var object: CatalogObject?
    @State private var query = ""
    @State private var found: [CatalogObject] = []
    @State private var error: String?
    @State private var sending = false
    @State private var confirmCancel = false
    @State private var key = UUID().uuidString

    private var tooLong: Bool { post.text.count > CommunityLimits.postText }
    private var hasContent: Bool { !post.text.trimmed.isEmpty || post.image != nil }

    var body: some View {
        PageColumn {
            ScreenHeader(backTitle: flow.previousTitle(before: .createPost(communityID: communityID, communityName: communityName)),
                         title: "Создать публикацию", back: cancel)
            Text("Сообщество «\(communityName)»").font(.subheadline).foregroundStyle(ProfileColor.muted)
            if let error { ErrorBox(text: error).accessibilityIdentifier("post.error") }

            HStack {
                Text("Текст публикации").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(post.text.count)/10 000").font(.caption).foregroundStyle(tooLong ? Palette.rust : ProfileColor.muted)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $post.text).font(.body).scrollContentBackground(.hidden).frame(minHeight: 150)
                    .padding(8).accessibilityIdentifier("post.text")
                if post.text.isEmpty {
                    Text("О чём хотите рассказать участникам сообщества?").foregroundStyle(ProfileColor.muted)
                        .padding(.horizontal, 13).padding(.vertical, 16).allowsHitTesting(false)
                }
            }
            .background(ShelfColor.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(tooLong ? Palette.rust : ProfileColor.line) }
            if tooLong { Text("Текст публикации не должен превышать 10 000 символов").font(.caption).foregroundStyle(Palette.rust) }

            ImagePickerField(image: $post.image)

            Text("Объект каталога").font(.subheadline.weight(.semibold)).padding(.top, 4)
            if let object {
                PostObjectRow(object: PostObject(id: object.id, title: object.title, categoryID: object.categoryID, imageURL: object.imageURL),
                              onRemove: { self.object = nil })
            } else {
                SearchField(text: $query, prompt: "Поиск объекта", id: "post.objectSearch")
                Text("Введите не менее 2 символов").font(.caption2).foregroundStyle(ProfileColor.muted)
                ForEach(found) { item in
                    Button { object = item; query = ""; found = [] } label: {
                        HStack(spacing: 10) {
                            ObjectCover(url: item.imageURL, title: item.title, width: 30, height: 40)
                            Text(item.title).font(.subheadline).lineLimit(1)
                            Spacer()
                            Image(systemName: "plus").foregroundStyle(Palette.accent)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("post.object.\(item.id)")
                }
            }

            Text("Добавьте текст или изображение. Объект каталога сам по себе недостаточен.").font(.caption)
                .foregroundStyle(ProfileColor.muted)
            Button(sending ? "Публикуем…" : "Опубликовать") { Task { await publish() } }
                .buttonStyle(PrimaryButtonStyle()).disabled(!hasContent || tooLong || sending)
                .accessibilityIdentifier("post.publish")
            Button("Отмена", action: cancel).buttonStyle(SoftButtonStyle())
        }
        .task(id: query) { await search() }
        .confirmDialog($confirmCancel, title: "Отменить публикацию?", message: "Введённые данные не сохранятся",
                       confirm: "Да, отменить", cancel: "Продолжить редактирование", action: flow.back)
    }

    private func cancel() {
        if hasContent || object != nil { confirmCancel = true } else { flow.back() }
    }

    private func search() async {
        let text = query.trimmed
        guard text.count >= 2 else { found = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        found = (try? await flow.app.catalog.objects(query: text, categoryID: nil, from: nil, limit: 5).items) ?? []
    }

    private func publish() async {
        sending = true
        defer { sending = false }
        var new = post
        new.objectID = object?.id
        do {
            let created = try await flow.app.communities.createPost(communityID: communityID, new, idempotencyKey: key)
            flow.app.notify("Публикация опубликована")
            flow.app.dataChanged()
            flow.replace(with: .post(id: created.id))
        } catch {
            if let api = error as? APIError, api.code == "IDEMPOTENCY_CONFLICT" { key = UUID().uuidString }
            let text: String = switch (error as? APIError)?.code {
            case "POST_CREATION_LIMIT_EXCEEDED": "Вы достигли лимита: 10 публикаций за последние 60 минут"
            case "FORBIDDEN": "У вас нет права публиковать в этом сообществе"
            default: CommunityMessages.text(for: error, fallback: "Не удалось опубликовать. Попробуйте позже")
            }
            self.error = text
        }
    }
}
