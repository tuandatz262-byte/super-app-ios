import SwiftUI
import UserNotifications

/// Đảm bảo thông báo cuộc gọi đến hiển thị biểu ngữ + âm thanh ngay cả khi đang mở SuperApp,
/// đồng thời hỗ trợ nút Chấp nhận / Từ chối nhanh ngay từ thông báo iOS.
final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotificationDelegate()

    static let callCategoryId = "SUPERAPP_INCOMING_CALL"
    static let acceptActionId = "SUPERAPP_CALL_ACCEPT"
    static let declineActionId = "SUPERAPP_CALL_DECLINE"

    func registerCategories() {
        let accept = UNNotificationAction(
            identifier: Self.acceptActionId,
            title: "Chấp nhận",
            options: [.foreground]
        )
        let decline = UNNotificationAction(
            identifier: Self.declineActionId,
            title: "Từ chối",
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: Self.callCategoryId,
            actions: [accept, decline],
            intentIdentifiers: [],
            options: []
        )
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([category])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            if action == Self.acceptActionId {
                CoreBridge.shared.acceptPendingIncomingCall()
            } else if action == Self.declineActionId {
                CoreBridge.shared.declinePendingIncomingCall()
            }
        }
        completionHandler()
    }
}

@main
struct SuperAppEntry: App {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var perms = PermissionsManager.shared

    init() {
        AppNotificationDelegate.shared.registerCategories()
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
