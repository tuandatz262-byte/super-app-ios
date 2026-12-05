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
            ZStack {
                if session.isSignedIn {
                    MainSuperAppView()
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else {
                    AuthFlowView()
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: session.isSignedIn)
            .preferredColorScheme(bridge.preferredScheme)
            .fullScreenCover(isPresented: $perms.shouldShowOnboarding) {
                PermissionOnboardingView()
            }
        }
    }
}
