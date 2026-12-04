import SwiftUI

@main
struct SuperAppEntry: App {
    @ObservedObject private var bridge = CoreBridge.shared

    init() {
        CoreBridge.shared.bootstrap()
    }

    var body: some Scene {
        WindowGroup {
            MainSuperAppView()
                .preferredColorScheme(bridge.preferredScheme)
        }
    }
}
