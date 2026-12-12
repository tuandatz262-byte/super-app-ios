import Foundation
import SwiftUI

private struct ApiErrorPayload: Decodable {
    let ok: Bool?
    let error: String?
}

struct NexusTheme {
    static let bg = Color(red: 0.043, green: 0.067, blue: 0.125)          // #0B1120 Carbon Slate
    static let bgDeep = Color(red: 0.055, green: 0.086, blue: 0.157)      // #0E1628
    static let card = Color(red: 0.075, green: 0.110, blue: 0.180)        // #131C2E Matte Slate Card
    static let cardElevated = Color(red: 0.102, green: 0.145, blue: 0.231)// #1A253B
    static let primary = Color(red: 0.055, green: 0.647, blue: 0.914)     // #0EA5E9 Ocean Sky Blue
    static let secondary = Color(red: 0.220, green: 0.741, blue: 0.973)   // #38BDF8 Crisp Sky
    static let accent = Color(red: 0.008, green: 0.518, blue: 0.780)      // #0284C7 Deep Ocean
    static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506)     // #10B981 Robux Emerald
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)       // #F59E0B Gold Rating
    static let textPrimary = Color(red: 0.973, green: 0.980, blue: 0.988) // #F8FAFC
    static let textMuted = Color(red: 0.580, green: 0.639, blue: 0.722)   // #94A3B8
    static let border = Color(red: 0.580, green: 0.639, blue: 0.722).opacity(0.16)

    static func vnd(_ value: Int) -> String {
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        fmt.groupingSeparator = "."
        let s = fmt.string(from: NSNumber(value: value)) ?? "\(value)"
        return "\(s) ₫"
    }

    static func grossRobux(forNet net: Int, requiresTax: Bool) -> Int {
        guard requiresTax else { return net }
        return (net * 10 + 6) / 7
    }

    static func timeAgo(_ ts: Int) -> String {
        let diff = max(1, Int(Date().timeIntervalSince1970) - ts)
        if diff < 60 { return "Vừa xong" }
        if diff < 3600 { return "\(diff / 60) phút trước" }
        if diff < 86400 { return "\(diff / 3600) giờ trước" }
        return "\(diff / 86400) ngày trước"
    }
}

@MainActor
final class NexusStoreModel: ObservableObject {
    static let shared = NexusStoreModel()

    @Published var apiEndpoint: String {
        didSet { UserDefaults.standard.set(apiEndpoint, forKey: "nexusblx_api_endpoint") }
    }
    @Published var authToken: String {
        didSet { UserDefaults.standard.set(authToken, forKey: "nexusblx_auth_token") }
    }

    @Published var totalRegisteredUsers: Int = 1
    @Published var shop: ShopInfo = ShopInfo()
    @Published var bankConfig: BankConfig = BankConfig()
    @Published var robuxTiers: [RobuxTier] = []
    @Published var boostPackages: [StoreProduct] = []
    @Published var vaultProducts: [StoreProduct] = []
    @Published var recentOrders: [RecentOrderItem] = []
    @Published var topDepositors: [TopDepositorItem] = []
    @Published var reviews: [ReviewItem] = []
    @Published var reviewSummary: ReviewSummary = ReviewSummary()

    @Published var currentUser: UserProfile? = nil
    @Published var myOrders: [CustomerOrder] = []
    @Published var walletTransactions: [LedgerTransaction] = []
    @Published var supportMessages: [SupportMessageItem] = []

    // Admin State
    @Published var adminStats: AdminStats = AdminStats()
    @Published var adminOrders: [AdminOrder] = []
    @Published var adminDeposits: [AdminDeposit] = []
    @Published var adminUsers: [AdminUserItem] = []
    @Published var adminProducts: [AdminProductItem] = []
    @Published var adminSupportThreads: [AdminSupportThread] = []
    @Published var pendingBadgeCount: Int = 0

    // Toast feedback
    @Published var toastMessage: String? = nil
    @Published var toastIsError: Bool = false
    @Published var deliveredSecretOrder: CustomerOrder? = nil

    private var lastAlertId: Int {
        get { UserDefaults.standard.integer(forKey: "nexusblx_ios_last_alert_id") }
        set { UserDefaults.standard.set(newValue, forKey: "nexusblx_ios_last_alert_id") }
    }
    private var hasPrimedAlertCursor: Bool = false
    private var alertPollTask: Task<Void, Never>? = nil

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 18
        cfg.networkServiceType = .responsiveData
        return URLSession(configuration: cfg)
    }()

    private init() {
        self.apiEndpoint = UserDefaults.standard.string(forKey: "nexusblx_api_endpoint") ?? "https://nexusaivn.site/api/index.php"
        self.authToken = UserDefaults.standard.string(forKey: "nexusblx_auth_token") ?? ""
    }

    var isAdmin: Bool {
        currentUser?.role == "admin"
    }

    var depositMemo: String {
        "NEXUS " + (currentUser?.username.uppercased() ?? "KHACH")
    }

    func vietQrUrl(amount: Int) -> URL? {
        let bank = bankConfig.bank_code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "MB"
        let acc = bankConfig.bank_account.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "0999888777"
        let owner = bankConfig.bank_owner.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "NEXUSBLX"
        let info = depositMemo.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "NEXUS"
        return URL(string: "https://img.vietqr.io/image/\(bank)-\(acc)-compact2.png?amount=\(max(10000, amount))&addInfo=\(info)&accountName=\(owner)")
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastMessage = message
        toastIsError = isError
        Task {
            try? await Task.sleep(nanoseconds: 3_800_000_000)
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    // MARK: - Generic HTTP Helper

    private func request<T: Decodable>(
        route: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: [String: Any]? = nil
    ) async throws -> T {
        guard var comps = URLComponents(string: apiEndpoint) else {
            throw NSError(domain: "NexusBlx", code: -1, userInfo: [NSLocalizedDescriptionKey: "Địa chỉ máy chủ không hợp lệ"])
        }
        var items = [URLQueryItem(name: "route", value: route)]
        for (k, v) in query {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        guard let url = comps.url else {
            throw NSError(domain: "NexusBlx", code: -2, userInfo: [NSLocalizedDescriptionKey: "URL lỗi"])
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) NexusBlx/1.0", forHTTPHeaderField: "User-Agent")
        if !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(code) {
            if let errObj = try? JSONDecoder().decode(ApiErrorPayload.self, from: data),
               let msg = errObj.error, !msg.isEmpty {
                throw NSError(domain: "NexusBlx", code: code, userInfo: [NSLocalizedDescriptionKey: msg])
            }
            throw NSError(domain: "NexusBlx", code: code, userInfo: [NSLocalizedDescriptionKey: "Máy chủ trả về mã HTTP \(code)"])
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Store Bootstrap & Auth

    func bootstrapAll() async {
        await loadStoreBootstrap()
        if !authToken.isEmpty {
            await refreshProfile()
        }
    }

    func loadStoreBootstrap() async {
        do {
            async let healthReq: HealthResponse = request(route: "/health")
            async let bootReq: StoreBootstrapResponse = request(route: "/store/bootstrap")
            let (h, b) = try await (healthReq, bootReq)
            self.totalRegisteredUsers = h.users
            self.shop = b.shop
            self.bankConfig = b.bank_config
            self.robuxTiers = b.robux_tiers
            self.boostPackages = b.boost_packages
            self.vaultProducts = b.vault_products
            self.recentOrders = b.recent_orders
            self.topDepositors = b.top_depositors
            self.reviews = b.reviews
            self.reviewSummary = b.review_summary
        } catch {
            showToast("Chưa kết nối được máy chủ: \(error.localizedDescription)", isError: true)
        }
    }

    func login(username: String, password: String) async {
        do {
            let res: AuthResponse = try await request(
                route: "/auth/login",
                method: "POST",
                body: ["username": username, "password": password]
            )
            authToken = res.token
            currentUser = res.user
            configureAdminWatcher()
            showToast(res.user.role == "admin" ? "Chào Chủ Shop! Đã bật trực chuông báo đơn 24/7." : "Đăng nhập thành công!")
            await refreshCustomerData()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func register(username: String, displayName: String, password: String) async {
        do {
            let res: AuthResponse = try await request(
                route: "/auth/register",
                method: "POST",
                body: ["username": username, "display_name": displayName, "password": password]
            )
            authToken = res.token
            currentUser = res.user
            totalRegisteredUsers = max(1, totalRegisteredUsers + 1)
            configureAdminWatcher()
            showToast(res.user.role == "admin" ? "Đã kích hoạt tài khoản Chủ Shop (Admin)!" : "Tạo tài khoản thành công!")
            await refreshCustomerData()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func refreshProfile() async {
        do {
            let res: MeResponse = try await request(route: "/auth/me")
            currentUser = res.user
            configureAdminWatcher()
            await refreshCustomerData()
        } catch {
            logout()
        }
    }

    func logout() {
        authToken = ""
        currentUser = nil
        myOrders = []
        walletTransactions = []
        supportMessages = []
        pendingBadgeCount = 0
        alertPollTask?.cancel()
        alertPollTask = nil
        OrderAlertEngine.shared.setAdminMonitoring(active: false)
    }

    func refreshCustomerData() async {
        guard currentUser != nil else { return }
        await loadMyOrders()
        await loadWalletHistory()
        await loadSupportMessages()
        if isAdmin {
            await loadAdminDashboard()
        }
    }

    // MARK: - Customer Storefront Actions

    func lookupRoblox(username: String) async throws -> RobloxProfile {
        let res: RobloxLookupResponse = try await request(
            route: "/roblox/lookup",
            query: ["username": username]
        )
        return res.profile
    }

    func buyRobux(tierId: Int, robloxUsername: String, robuxAmount: Int, gamepassName: String, isPreorder: Bool) async -> Bool {
        do {
            let res: OrderCreateResponse = try await request(
                route: "/orders/robux",
                method: "POST",
                body: [
                    "tier_id": tierId,
                    "roblox_username": robloxUsername,
                    "robux_amount": robuxAmount,
                    "gamepass_name": gamepassName,
                    "is_preorder": isPreorder,
                ]
            )
            currentUser?.balance = res.new_balance
            showToast("Đặt đơn #\(res.order.order_code) thành công!")
            await loadMyOrders()
            await loadStoreBootstrap()
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func buyBoost(packageId: Int, robloxUser: String, robloxPass: String, backup2fa: String, note: String) async -> Bool {
        do {
            let res: OrderCreateResponse = try await request(
                route: "/orders/boost",
                method: "POST",
                body: [
                    "package_id": packageId,
                    "roblox_username": robloxUser,
                    "roblox_password": robloxPass,
                    "backup_code_2fa": backup2fa,
                    "customer_note": note,
                ]
            )
            currentUser?.balance = res.new_balance
            showToast("Đã gửi đơn cày #\(res.order.order_code) tới Chủ Shop!")
            await loadMyOrders()
            await loadStoreBootstrap()
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func buyVault(productId: Int) async {
        do {
            let res: OrderCreateResponse = try await request(
                route: "/orders/vault",
                method: "POST",
                body: ["product_id": productId]
            )
            currentUser?.balance = res.new_balance
            deliveredSecretOrder = res.order
            showToast("Giao tự động thành công #\(res.order.order_code)!")
            await loadMyOrders()
            await loadStoreBootstrap()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func submitDeposit(method: String, amount: Int, telco: String = "", serial: String = "", pin: String = "") async {
        do {
            let res: DepositCreateResponse = try await request(
                route: "/wallet/deposit",
                method: "POST",
                body: [
                    "method": method,
                    "amount": amount,
                    "sender_note": depositMemo,
                    "card_telco": telco,
                    "card_serial": serial,
                    "card_pin": pin,
                ]
            )
            showToast("Đã gửi lệnh nạp #\(res.deposit.deposit_code)! Chờ Chủ Shop duyệt.")
            await loadWalletHistory()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func loadMyOrders() async {
        guard !authToken.isEmpty else { return }
        if let res: OrdersListResponse = try? await request(route: "/orders/my") {
            myOrders = res.orders
        }
    }

    func submitReview(orderId: Int, rating: Int, comment: String) async {
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(
                route: "/orders/review",
                method: "POST",
                body: ["order_id": orderId, "rating": rating, "comment": comment]
            )
            showToast("Cảm ơn bạn đã đánh giá 5 sao!")
            await loadMyOrders()
            await loadStoreBootstrap()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func loadWalletHistory() async {
        guard !authToken.isEmpty else { return }
        if let res: WalletHistoryResponse = try? await request(route: "/wallet/history") {
            walletTransactions = res.transactions
        }
    }

    func loadSupportMessages() async {
        guard !authToken.isEmpty else { return }
        if let res: SupportListResponse = try? await request(route: "/support/messages") {
            supportMessages = res.messages
        }
    }

    func sendSupport(text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(route: "/support/send", method: "POST", body: ["message": clean])
            await loadSupportMessages()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 24/7 Admin Real-Time Order Alert Watcher & Operations

    private func configureAdminWatcher() {
        guard isAdmin else {
            alertPollTask?.cancel()
            alertPollTask = nil
            OrderAlertEngine.shared.setAdminMonitoring(active: false)
            return
        }
        OrderAlertEngine.shared.setAdminMonitoring(active: true)
        if alertPollTask == nil {
            alertPollTask = Task {
                while !Task.isCancelled {
                    await self.pollAdminAlertsOnce()
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                }
            }
        }
    }

    func pollAdminAlertsOnce() async {
        guard isAdmin, !authToken.isEmpty else { return }
        do {
            let cursor = lastAlertId
            let res: AdminAlertPollResponse = try await request(
                route: "/admin/alerts/poll",
                query: ["since_id": "\(cursor)"]
            )
            pendingBadgeCount = res.pending_orders + res.pending_deposits

            if !hasPrimedAlertCursor && cursor == 0 {
                lastAlertId = res.max_id
                hasPrimedAlertCursor = true
                return
            }
            hasPrimedAlertCursor = true

            if !res.events.isEmpty {
                for ev in res.events {
                    OrderAlertEngine.shared.playLocalChimeAndNotify(event: ev)
                }
                if res.max_id > lastAlertId {
                    lastAlertId = res.max_id
                }
                await loadAdminDashboard()
            } else if res.max_id > lastAlertId {
                lastAlertId = res.max_id
            }
        } catch {}
    }

    func triggerTestOrderAlert() async {
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(route: "/admin/alerts/test", method: "POST")
            await pollAdminAlertsOnce()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func loadAdminDashboard() async {
        guard isAdmin else { return }
        do {
            let res: AdminDashboardResponse = try await request(route: "/admin/dashboard")
            adminStats = res.stats
            adminOrders = res.orders
            adminDeposits = res.deposits
            adminUsers = res.users
            adminProducts = res.products
            adminSupportThreads = res.support_threads
            pendingBadgeCount = res.stats.pending_orders + res.stats.pending_deposits
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func adminUpdateOrder(orderId: Int, status: String, note: String, proofJpegData: Data? = nil) async {
        var payload: [String: Any] = [
            "order_id": orderId,
            "status": status,
            "admin_note": note,
        ]
        if let jpeg = proofJpegData {
            payload["proof_image_b64"] = jpeg.base64EncodedString()
        }
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(route: "/admin/orders/update", method: "POST", body: payload)
            showToast("Đã cập nhật đơn hàng sang \(status.uppercased())!")
            await loadAdminDashboard()
            await loadStoreBootstrap()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func adminDecideDeposit(depositId: Int, action: String) async {
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(
                route: "/admin/deposits/decide",
                method: "POST",
                body: ["deposit_id": depositId, "action": action]
            )
            showToast(action == "approve" ? "Đã duyệt cộng tiền ví!" : "Đã từ chối lệnh nạp.")
            await loadAdminDashboard()
            await refreshProfile()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func adminSaveRobuxTier(id: Int, rate: Int, stock: Int) async {
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(
                route: "/admin/robux-tiers/save",
                method: "POST",
                body: ["id": id, "rate_per_1000": rate, "stock_robux": stock]
            )
            showToast("Đã lưu tỷ giá & kho Robux!")
            await loadStoreBootstrap()
            await loadAdminDashboard()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func adminImportVault(productId: Int, lines: String) async {
        do {
            struct ImportRes: Decodable { let ok: Bool; let imported: Int }
            let res: ImportRes = try await request(
                route: "/admin/vault/import",
                method: "POST",
                body: ["product_id": productId, "lines": lines]
            )
            showToast("Đã mã hoá AES-256 & nạp \(res.imported) sản phẩm vào kho!")
            await loadAdminDashboard()
            await loadStoreBootstrap()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func adminReplySupport(userId: Int, message: String) async {
        let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        do {
            struct SimpleOk: Decodable { let ok: Bool }
            let _: SimpleOk = try await request(
                route: "/admin/support/reply",
                method: "POST",
                body: ["user_id": userId, "message": clean]
            )
            showToast("Đã phản hồi tin nhắn khách!")
            await loadAdminDashboard()
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }
}
