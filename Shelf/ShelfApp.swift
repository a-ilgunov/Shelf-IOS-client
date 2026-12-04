import SwiftUI

@main
struct ShelfApp: App {
    var body: some Scene {
        WindowGroup {
            ShelfTabs(app: AppModel())
                .preferredColorScheme(.light)
                .onOpenURL { ShelfFlow.linkHandler?($0) }
        }
    }
}
