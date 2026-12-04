import SwiftUI

@main
struct SuperAppEntry: App {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var perms = PermissionsManager.shared

    init() {
        CoreBridge.shared.bootstrap()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if session.isSignedIn {
                    MainSuperAppView()
                } else {
                    AuthFlowView()
                }
            }
            .preferredColorScheme(bridge.preferredScheme)
            .fullScreenCover(isPresented: $perms.shouldShowOnboarding) {
                PermissionOnboardingView()
            }
        }
    }
}
