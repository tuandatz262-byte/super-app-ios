import Foundation

// MARK: - Storefront & Bootstrap Models

struct ShopInfo: Codable {
    var name: String = "NEXUSBLX.SITE"
    var tagline: String = ""
    var announcement: String = ""
    var discord_url: String = ""
    var youtube_url: String = ""
    var working_hours: String = "08:30 - 23:30"
    var ipa_url: String = "https://nexusaivn.site/downloads/NexusBlx-iOS-v1.0.0.ipa"
    var app_version: String = "1.0.0"
    var card_fee_pct: Int = 15
}

struct BankConfig: Codable {
    var bank_code: String = "MB"
    var bank_name: String = "MBBank"
    var bank_account: String = "0999888777"
    var bank_owner: String = "NEXUSBLX OFFICIAL"
}

struct RobuxTier: Codable, Identifiable, Hashable {
    let id: Int
    let slug: String
    let title: String
    let subtitle: String
    let rate_per_1000: Int
    let stock_robux: Int
    let min_robux: Int
    let max_robux: Int
    let preorder_discount_pct: Int
    let requires_tax_30: Bool
}

struct StoreProduct: Codable, Identifiable, Hashable {
    let id: Int
    let kind: String
    let category: String
    let title: String
    let subtitle: String
    let requirement: String
    let price_vnd: Int
    let badge: String
    let sold_count: Int
    let stock_available: Int
}

struct RecentOrderItem: Codable, Identifiable {
    var id: String { "\(user_masked)-\(created_at)-\(item_title)" }
    let user_masked: String
    let order_type: String
    let item_title: String
    let robux_net: Int
    let price_vnd: Int
    let status: String
    let created_at: Int
}

struct TopDepositorItem: Codable, Identifiable {
    var id: String { user_masked }
    let user_masked: String
    let total_deposited: Int
    let vip_tier: String
}

struct ReviewItem: Codable, Identifiable {
    var id: String { "\(username_masked)-\(created_at)-\(item_title)" }
    let username_masked: String
    let item_title: String
    let rating: Int
    let comment: String
    let created_at: Int
}

struct ReviewSummary: Codable {
    var count: Int = 0
    var average: Double = 5.0
}

struct HealthResponse: Codable {
    let ok: Bool
    let service: String
    let users: Int
    let orders: Int
}

struct StoreBootstrapResponse: Codable {
    let ok: Bool
    let shop: ShopInfo
    let bank_config: BankConfig
    let robux_tiers: [RobuxTier]
    let boost_packages: [StoreProduct]
    let vault_products: [StoreProduct]
    let recent_orders: [RecentOrderItem]
    let top_depositors: [TopDepositorItem]
    let reviews: [ReviewItem]
    let review_summary: ReviewSummary
}

// MARK: - Auth & Roblox Lookup

struct UserProfile: Codable {
    let id: Int
    let username: String
    let display_name: String
    let role: String
    var balance: Int
    let total_deposited: Int
    let total_spent: Int
    let vip_tier: String
    let vip_discount_pct: Int
}

struct AuthResponse: Codable {
    let ok: Bool
    let token: String
    let user: UserProfile
}

struct MeResponse: Codable {
    let ok: Bool
    let user: UserProfile
    let deposit_memo: String
}

struct RobloxProfile: Codable {
    let roblox_id: Int
    let username: String
    let display_name: String
    let avatar_url: String
    let verified_live: Bool
}

struct RobloxLookupResponse: Codable {
    let ok: Bool
    let profile: RobloxProfile
}

// MARK: - Customer Orders, Wallet & Support

struct CustomerOrder: Codable, Identifiable {
    let id: Int
    let order_code: String
    let order_type: String
    let item_title: String
    let category: String
    let price_vnd: Int
    let robux_net: Int
    let gross_robux: Int
    let roblox_username: String
    let has_credentials: Bool
    let delivered_secret: String
    let customer_note: String
    let admin_note: String
    let proof_image_url: String
    let status: String
    let is_reviewed: Bool
    let created_at: Int
}

struct OrderCreateResponse: Codable {
    let ok: Bool
    let new_balance: Int
    let order: CustomerOrder
}

struct OrdersListResponse: Codable {
    let ok: Bool
    let orders: [CustomerOrder]
}

struct DepositCreated: Codable {
    let id: Int
    let deposit_code: String
    let method: String
    let amount: Int
    let net_amount: Int
    let sender_note: String
    let status: String
    let vietqr_url: String
}

struct DepositCreateResponse: Codable {
    let ok: Bool
    let deposit: DepositCreated
}

struct LedgerTransaction: Codable, Identifiable {
    let id: Int
    let delta: Int
    let balance_after: Int
    let reason: String
    let ref_code: String
    let created_at: Int
}

struct WalletHistoryResponse: Codable {
    let ok: Bool
    let transactions: [LedgerTransaction]
}

struct SupportMessageItem: Codable, Identifiable {
    let id: Int
    let sender_role: String
    let message: String
    let created_at: Int

    enum CodingKeys: String, CodingKey {
        case id, sender_role, message, created_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intId = try? c.decode(Int.self, forKey: .id) {
            self.id = intId
        } else {
            self.id = Int((try? c.decode(String.self, forKey: .id)) ?? "0") ?? 0
        }
        self.sender_role = (try? c.decode(String.self, forKey: .sender_role)) ?? "user"
        self.message = (try? c.decode(String.self, forKey: .message)) ?? ""
        if let intTs = try? c.decode(Int.self, forKey: .created_at) {
            self.created_at = intTs
        } else {
            self.created_at = Int((try? c.decode(String.self, forKey: .created_at)) ?? "0") ?? 0
        }
    }
}

struct SupportListResponse: Codable {
    let ok: Bool
    let messages: [SupportMessageItem]
}

// MARK: - Admin & Real-Time 24/7 iOS Alert Stream

struct AdminAlertEvent: Codable, Identifiable {
    let id: Int
    let event_type: String
    let title: String
    let body: String
    let amount_vnd: Int
    let ref_id: Int
    let created_at: Int
}

struct AdminAlertPollResponse: Codable {
    let ok: Bool
    let max_id: Int
    let pending_orders: Int
    let pending_deposits: Int
    let events: [AdminAlertEvent]
}

struct AdminStats: Codable {
    var revenue_completed: Int = 0
    var pending_orders: Int = 0
    var pending_deposits: Int = 0
    var total_users: Int = 0
    var total_orders: Int = 0
}

struct AdminOrder: Codable, Identifiable {
    let id: Int
    let order_code: String
    let user_id: Int
    let username: String
    let order_type: String
    let item_title: String
    let price_vnd: Int
    let robux_net: Int
    let gross_robux: Int
    let roblox_username: String
    let roblox_password: String
    let backup_code_2fa: String
    let delivered_secret: String
    let customer_note: String
    let admin_note: String
    let proof_image_url: String
    let status: String
    let created_at: Int
}

struct AdminDeposit: Codable, Identifiable {
    let id: Int
    let deposit_code: String
    let user_id: Int
    let username: String
    let method: String
    let amount: Int
    let net_amount: Int
    let card_telco: String
    let card_serial: String
    let card_pin: String
    let sender_note: String
    let status: String
    let created_at: Int
}

struct AdminUserItem: Codable, Identifiable {
    let id: Int
    let username: String
    let display_name: String
    let role: String
    let balance: Int
    let total_deposited: Int
    let vip_tier: String
}

struct AdminSupportThread: Codable, Identifiable {
    var id: Int { user_id }
    let user_id: Int
    let username: String
    let last_at: Int
    let messages: [SupportMessageItem]
}

struct AdminProductItem: Codable, Identifiable {
    let id: Int
    let kind: String
    let category: String
    let title: String
    let price_vnd: Int
    let stock_available: Int
    let is_active: Bool
}

struct AdminDashboardResponse: Codable {
    let ok: Bool
    let stats: AdminStats
    let orders: [AdminOrder]
    let deposits: [AdminDeposit]
    let users: [AdminUserItem]
    let products: [AdminProductItem]
    let support_threads: [AdminSupportThread]
}
