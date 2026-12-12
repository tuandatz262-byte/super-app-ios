import BackgroundTasks
import SwiftUI

@main
struct NexusBlxApp: App {
    @StateObject private var store = NexusStoreModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: Int = 0

    init() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: OrderAlertEngine.bgTaskId,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                OrderAlertEngine.shared.scheduleOSBackgroundRefresh()
                await NexusStoreModel.shared.pollAdminAlertsOnce()
                refreshTask.setTaskCompleted(success: true)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .top) {
                TabView(selection: $selectedTab) {
                    ExploreHomeView(selectedTab: $selectedTab)
                        .tabItem {
                            Label("Trang Chủ", systemImage: "sparkles.rectangle.stack.fill")
                        }
                        .tag(0)

                    RobuxOrderView(selectedTab: $selectedTab)
                        .tabItem {
                            Label("Mua Robux", systemImage: "cube.fill")
                        }
                        .tag(1)

                    BoostAndVaultView(selectedTab: $selectedTab)
                        .tabItem {
                            Label("Cày & Kho", systemImage: "bolt.shield.fill")
                        }
                        .tag(2)

                    WalletTopUpView(selectedTab: $selectedTab)
                        .tabItem {
                            Label("Nạp Ví", systemImage: "qrcode.viewfinder")
                        }
                        .tag(3)

                    AccountAndOrdersView()
                        .tabItem {
                            Label("Tài Khoản", systemImage: "person.crop.circle.fill")
                        }
                        .tag(4)

                    if store.isAdmin {
                        AdminCenterView()
                            .tabItem {
                                Label("Chủ Shop", systemImage: "bell.badge.fill")
                            }
                            .badge(store.pendingBadgeCount)
                            .tag(5)
                    }
                }
                .tint(NexusTheme.secondary)
                .environmentObject(store)

                if let msg = store.toastMessage {
                    Text(msg)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(store.toastIsError ? Color.red.opacity(0.92) : NexusTheme.primary.opacity(0.95))
                        .clipShape(Capsule())
                        .shadow(radius: 10)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .preferredColorScheme(.dark)
            .task {
                OrderAlertEngine.shared.requestPermissionIfNeeded()
                await store.bootstrapAll()
                if store.isAdmin {
                    selectedTab = 5
                }
            }
            .onChange(of: store.isAdmin) { isAdm in
                if isAdm {
                    selectedTab = 5
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background && store.isAdmin {
                    OrderAlertEngine.shared.scheduleOSBackgroundRefresh()
                } else if phase == .active {
                    Task {
                        await store.bootstrapAll()
                        if store.isAdmin {
                            await store.pollAdminAlertsOnce()
                        }
                    }
                }
            }
        }
    }
}
