import Foundation

/// Where the app sends requests. Values come from launch arguments (`-ShelfAPIBaseURL http://…`),
/// then from Info.plist. All public routes live behind the Nginx gateway under `/api/v1`;
/// per-service URLs are only for local runs without the gateway.
struct AppConfig {
    enum Service: String, CaseIterable {
        case user = "User", catalog = "Catalog", collection = "Collection", community = "Community", moderation = "Moderation"
    }

    let gateway: URL
    let overrides: [Service: URL]
    /// Run every service on in-memory test data (UI tests and offline demos).
    let useMocks: Bool
    /// Until Collection Service is deployed its agreed test responses are served inside the app.
    let collectionServiceReady: Bool

    func baseURL(for service: Service) -> URL { overrides[service] ?? gateway }

    static func load(bundle: Bundle = .main, defaults: UserDefaults = .standard) -> AppConfig {
        func text(_ key: String) -> String? {
            let raw = defaults.string(forKey: key) ?? bundle.object(forInfoDictionaryKey: key) as? String
            guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        func flag(_ key: String) -> Bool {
            if let value = defaults.object(forKey: key) ?? bundle.object(forInfoDictionaryKey: key) {
                if let number = value as? NSNumber { return number.boolValue }
                if let string = value as? String { return ["yes", "true", "1"].contains(string.lowercased()) }
            }
            return false
        }
        var overrides: [Service: URL] = [:]
        for service in Service.allCases {
            if let value = text("Shelf\(service.rawValue)ServiceURL"), let url = URL(string: value) {
                overrides[service] = url
            }
        }
        let gateway = text("ShelfAPIBaseURL").flatMap(URL.init(string:)) ?? URL(string: "http://localhost:8080/api/v1")!
        return AppConfig(gateway: gateway, overrides: overrides, useMocks: flag("ShelfMocks"),
                         collectionServiceReady: flag("ShelfCollectionServiceReady"))
    }
}
